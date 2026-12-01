import AppKit
import MacMaxxingCore
import CoreText
import Foundation

/// One markup item on a screenshot. Coordinates are normalised to the image
/// with the origin at the top-left (x right, y down), exactly like the
/// original freehand strokes, so old requests keep their meaning.
struct ScreenshotAnnotation: Equatable, Identifiable, Sendable, Codable {
    enum Kind: String, Codable, CaseIterable, Sendable {
        case freehand, arrow, rectangle, text, blur, step
    }

    enum TextSize: String, Codable, CaseIterable, Sendable {
        case small, medium, large

        /// Font height as a fraction of the shorter image side.
        var fraction: CGFloat {
            switch self {
            case .small: return 0.026
            case .medium: return 0.042
            case .large: return 0.066
            }
        }

        var label: String {
            switch self {
            case .small: return "S"
            case .medium: return "M"
            case .large: return "L"
            }
        }
    }

    let id: UUID
    var kind: Kind
    /// freehand: the path. arrow: [start, end]. rectangle/blur: two opposite corners.
    /// text: [top-left of the text box]. step: [centre].
    var points: [CGPoint]
    var color: ScreenshotAnnotationColor
    var widthFraction: CGFloat
    var text: String
    var textSize: TextSize
    var number: Int

    init(id: UUID = UUID(), kind: Kind, points: [CGPoint], color: ScreenshotAnnotationColor,
         widthFraction: CGFloat, text: String = "", textSize: TextSize = .medium, number: Int = 1) {
        self.id = id
        self.kind = kind
        self.points = points
        self.color = color
        self.widthFraction = widthFraction
        self.text = text
        self.textSize = textSize
        self.number = number
    }

    init(stroke: ScreenshotAnnotationStroke) {
        self.init(id: stroke.id, kind: .freehand, points: stroke.points, color: stroke.color,
                  widthFraction: stroke.widthFraction)
    }

    private enum CodingKeys: String, CodingKey {
        case id, kind, points, color, widthFraction, text, textSize, number
    }

    /// Decodes both the new format and the legacy stroke format (no `kind`).
    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        kind = try container.decodeIfPresent(Kind.self, forKey: .kind) ?? .freehand
        points = try container.decode([CGPoint].self, forKey: .points)
        color = try container.decodeIfPresent(ScreenshotAnnotationColor.self, forKey: .color) ?? .red
        widthFraction = try container.decodeIfPresent(CGFloat.self, forKey: .widthFraction) ?? 0.008
        text = try container.decodeIfPresent(String.self, forKey: .text) ?? ""
        textSize = try container.decodeIfPresent(TextSize.self, forKey: .textSize) ?? .medium
        number = try container.decodeIfPresent(Int.self, forKey: .number) ?? 1
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(kind, forKey: .kind)
        try container.encode(points, forKey: .points)
        try container.encode(color, forKey: .color)
        try container.encode(widthFraction, forKey: .widthFraction)
        if kind == .text {
            try container.encode(text, forKey: .text)
            try container.encode(textSize, forKey: .textSize)
        }
        if kind == .step { try container.encode(number, forKey: .number) }
    }

    /// The legacy stroke view of a freehand annotation.
    var asStroke: ScreenshotAnnotationStroke? {
        guard kind == .freehand else { return nil }
        return ScreenshotAnnotationStroke(id: id, points: points, color: color, widthFraction: widthFraction)
    }

    /// Corner rectangle for rectangle and blur annotations (normalised).
    var normalizedRect: CGRect? {
        guard points.count >= 2 else { return nil }
        return CGRect(x: min(points[0].x, points[1].x), y: min(points[0].y, points[1].y),
                      width: abs(points[0].x - points[1].x), height: abs(points[0].y - points[1].y))
    }
}

// MARK: - Arrow geometry

struct ScreenshotArrowGeometry: Equatable {
    /// Where the shaft stops so it does not poke through the head.
    var shaftEnd: CGPoint
    var tip: CGPoint
    var left: CGPoint
    var right: CGPoint
    var headLength: CGFloat

    static let headHalfAngle: CGFloat = 28 * .pi / 180

    /// Pure arrow-head layout in any 2D space. Returns `nil` for a zero-length arrow.
    static func make(from start: CGPoint, to end: CGPoint, lineWidth: CGFloat) -> ScreenshotArrowGeometry? {
        let dx = end.x - start.x, dy = end.y - start.y
        let length = (dx * dx + dy * dy).squareRoot()
        guard length > 0.0001, length.isFinite else { return nil }
        let head = min(max(lineWidth * 4.5, 10), length * 0.6)
        let angle = atan2(dy, dx)
        let a = headHalfAngle
        let left = CGPoint(x: end.x - head * cos(angle - a), y: end.y - head * sin(angle - a))
        let right = CGPoint(x: end.x - head * cos(angle + a), y: end.y - head * sin(angle + a))
        let inset = head * cos(a)
        let shaftEnd = CGPoint(x: end.x - inset * cos(angle), y: end.y - inset * sin(angle))
        return ScreenshotArrowGeometry(shaftEnd: shaftEnd, tip: end, left: left, right: right, headLength: head)
    }
}

// MARK: - Layout, hit testing and editing maths

struct ScreenshotTextLayout: Equatable {
    /// Bounding box in image pixels, top-left origin, always inside the image.
    var rect: CGRect
    var fontSize: CGFloat
    var lines: [String]
}

enum ScreenshotAnnotationHandle: Equatable, Sendable {
    case start, end, topLeft, topRight, bottomLeft, bottomRight
}

enum ScreenshotAnnotationGeometry {
    static func lineWidth(_ widthFraction: CGFloat, imageSize: CGSize) -> CGFloat {
        max(1, min(imageSize.width, imageSize.height) * widthFraction)
    }

    static func stepRadius(for annotation: ScreenshotAnnotation, imageSize: CGSize) -> CGFloat {
        max(9, min(imageSize.width, imageSize.height) * (0.014 + annotation.widthFraction * 2))
    }

    /// Pixelation block edge; relative to the image so text stays unreadable at any resolution.
    static func pixelationBlock(imageSize: CGSize, regionSize: CGSize) -> Int {
        let relative = Int((min(imageSize.width, imageSize.height) * 0.02).rounded())
        return max(1, min(max(4, relative), Int(max(regionSize.width, regionSize.height).rounded(.up))))
    }

    static func font(size: CGFloat) -> CTFont {
        CTFontCreateWithName("HelveticaNeue-Bold" as CFString, size, nil)
    }

    private static func lineWidthOf(_ line: String, font: CTFont) -> CGFloat {
        let attributes: [NSAttributedString.Key: Any] = [.font: font]
        let ctLine = CTLineCreateWithAttributedString(NSAttributedString(string: line, attributes: attributes))
        return CTLineGetTypographicBounds(ctLine, nil, nil, nil)
    }

    /// Text box in image pixels (top-left origin). The font shrinks until the box fits
    /// the image and the box is moved inside it, so text never leaves the picture.
    static func textLayout(for annotation: ScreenshotAnnotation, imageSize: CGSize) -> ScreenshotTextLayout {
        let lines = annotation.text.isEmpty ? [" "] : annotation.text.components(separatedBy: .newlines)
        var fontSize = max(8, min(imageSize.width, imageSize.height) * annotation.textSize.fraction)
        func measure(_ size: CGFloat) -> CGSize {
            let font = Self.font(size: size)
            let width = lines.map { lineWidthOf($0, font: font) }.max() ?? 0
            let pad = size * 0.14
            let height = (CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)) * CGFloat(lines.count)
            return CGSize(width: width + pad * 2, height: height + pad * 2)
        }
        var box = measure(fontSize)
        let maxWidth = imageSize.width * 0.98, maxHeight = imageSize.height * 0.98
        var guardCount = 0
        while (box.width > maxWidth || box.height > maxHeight), fontSize > 4, guardCount < 40 {
            fontSize *= 0.9
            box = measure(fontSize)
            guardCount += 1
        }
        box.width = min(box.width, imageSize.width)
        box.height = min(box.height, imageSize.height)
        let anchor = annotation.points.first ?? .zero
        let x = min(max(anchor.x * imageSize.width, 0), max(0, imageSize.width - box.width))
        let y = min(max(anchor.y * imageSize.height, 0), max(0, imageSize.height - box.height))
        return ScreenshotTextLayout(rect: CGRect(origin: CGPoint(x: x, y: y), size: box), fontSize: fontSize, lines: lines)
    }

    /// Normalised (top-left) bounds used for selection and hit testing.
    static func bounds(of annotation: ScreenshotAnnotation, imageSize: CGSize) -> CGRect {
        guard imageSize.width > 0, imageSize.height > 0, !annotation.points.isEmpty else { return .zero }
        switch annotation.kind {
        case .freehand, .arrow, .rectangle, .blur:
            let xs = annotation.points.map(\.x), ys = annotation.points.map(\.y)
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        case .text:
            let r = textLayout(for: annotation, imageSize: imageSize).rect
            return CGRect(x: r.minX / imageSize.width, y: r.minY / imageSize.height,
                          width: r.width / imageSize.width, height: r.height / imageSize.height)
        case .step:
            let radius = stepRadius(for: annotation, imageSize: imageSize)
            let c = annotation.points[0]
            return CGRect(x: c.x - radius / imageSize.width, y: c.y - radius / imageSize.height,
                          width: 2 * radius / imageSize.width, height: 2 * radius / imageSize.height)
        }
    }

    static func handles(of annotation: ScreenshotAnnotation) -> [(handle: ScreenshotAnnotationHandle, point: CGPoint)] {
        switch annotation.kind {
        case .arrow where annotation.points.count >= 2:
            return [(.start, annotation.points[0]), (.end, annotation.points[1])]
        case .rectangle, .blur:
            guard let r = annotation.normalizedRect else { return [] }
            return [(.topLeft, CGPoint(x: r.minX, y: r.minY)), (.topRight, CGPoint(x: r.maxX, y: r.minY)),
                    (.bottomLeft, CGPoint(x: r.minX, y: r.maxY)), (.bottomRight, CGPoint(x: r.maxX, y: r.maxY))]
        default:
            return []
        }
    }

    static func handle(of annotation: ScreenshotAnnotation, near point: CGPoint, imageSize: CGSize,
                       tolerancePixels: CGFloat = 12) -> ScreenshotAnnotationHandle? {
        for item in handles(of: annotation) {
            let dx = (item.point.x - point.x) * imageSize.width, dy = (item.point.y - point.y) * imageSize.height
            if (dx * dx + dy * dy).squareRoot() <= tolerancePixels { return item.handle }
        }
        return nil
    }

    static func resized(_ annotation: ScreenshotAnnotation, handle: ScreenshotAnnotationHandle,
                        to rawPoint: CGPoint) -> ScreenshotAnnotation {
        var result = annotation
        let p = clamp(rawPoint)
        switch (annotation.kind, handle) {
        case (.arrow, .start) where result.points.count >= 2: result.points[0] = p
        case (.arrow, .end) where result.points.count >= 2: result.points[1] = p
        case (.rectangle, _), (.blur, _):
            guard let r = annotation.normalizedRect else { return result }
            let corners: [ScreenshotAnnotationHandle: CGPoint] = [
                .topLeft: CGPoint(x: r.minX, y: r.minY), .topRight: CGPoint(x: r.maxX, y: r.minY),
                .bottomLeft: CGPoint(x: r.minX, y: r.maxY), .bottomRight: CGPoint(x: r.maxX, y: r.maxY)]
            let opposite: [ScreenshotAnnotationHandle: ScreenshotAnnotationHandle] = [
                .topLeft: .bottomRight, .bottomRight: .topLeft, .topRight: .bottomLeft, .bottomLeft: .topRight]
            guard let fixed = opposite[handle].flatMap({ corners[$0] }) else { return result }
            result.points = [fixed, p]
        default: break
        }
        return result
    }

    /// Moves every point by `delta`, stopping when the bounds would leave the image.
    static func translated(_ annotation: ScreenshotAnnotation, by delta: CGPoint, imageSize: CGSize) -> ScreenshotAnnotation {
        let b = bounds(of: annotation, imageSize: imageSize)
        guard !b.isEmpty || annotation.kind == .step || annotation.kind == .text else { return annotation }
        let dx = min(max(delta.x, -b.minX), 1 - b.maxX)
        let dy = min(max(delta.y, -b.minY), 1 - b.maxY)
        var result = annotation
        result.points = annotation.points.map { CGPoint(x: $0.x + dx, y: $0.y + dy) }
        return result
    }

    /// Top-most annotation under `point`, searching from the last drawn.
    static func hitTest(_ annotations: [ScreenshotAnnotation], at point: CGPoint, imageSize: CGSize,
                        tolerancePixels: CGFloat = 10) -> UUID? {
        for annotation in annotations.reversed() where hits(annotation, point: point, imageSize: imageSize, tolerance: tolerancePixels) {
            return annotation.id
        }
        return nil
    }

    private static func hits(_ a: ScreenshotAnnotation, point: CGPoint, imageSize: CGSize, tolerance: CGFloat) -> Bool {
        let px = CGPoint(x: point.x * imageSize.width, y: point.y * imageSize.height)
        func pixel(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * imageSize.width, y: p.y * imageSize.height) }
        let slack = tolerance + lineWidth(a.widthFraction, imageSize: imageSize) / 2
        switch a.kind {
        case .freehand:
            guard let first = a.points.first else { return false }
            if a.points.count == 1 { return distance(px, pixel(first)) <= slack }
            return zip(a.points, a.points.dropFirst()).contains { distanceToSegment(px, pixel($0), pixel($1)) <= slack }
        case .arrow:
            guard a.points.count >= 2 else { return false }
            return distanceToSegment(px, pixel(a.points[0]), pixel(a.points[1])) <= slack
        case .rectangle:
            guard let r = a.normalizedRect else { return false }
            let rect = CGRect(x: r.minX * imageSize.width, y: r.minY * imageSize.height,
                              width: r.width * imageSize.width, height: r.height * imageSize.height)
            return rect.insetBy(dx: -slack, dy: -slack).contains(px) && !rect.insetBy(dx: slack, dy: slack).contains(px)
        case .blur:
            guard let r = a.normalizedRect else { return false }
            return CGRect(x: r.minX * imageSize.width, y: r.minY * imageSize.height,
                          width: r.width * imageSize.width, height: r.height * imageSize.height)
                .insetBy(dx: -tolerance, dy: -tolerance).contains(px)
        case .text:
            let r = textLayout(for: a, imageSize: imageSize).rect
            return r.insetBy(dx: -tolerance / 2, dy: -tolerance / 2).contains(px)
        case .step:
            return distance(px, pixel(a.points[0])) <= stepRadius(for: a, imageSize: imageSize) + tolerance / 2
        }
    }

    static func clamp(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), 1), y: min(max(p.y, 0), 1))
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot()
    }

    private static func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return distance(p, a) }
        let t = min(max(((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared, 0), 1)
        return distance(p, CGPoint(x: a.x + t * dx, y: a.y + t * dy))
    }

    /// Black or white, whichever reads better on `color`.
    static func contrastingColor(for color: NSColor) -> NSColor {
        let rgb = color.usingColorSpace(.sRGB) ?? color
        let luminance = 0.2126 * rgb.redComponent + 0.7152 * rgb.greenComponent + 0.0722 * rgb.blueComponent
        return luminance > 0.6 ? .black : .white
    }
}

// MARK: - Undo / redo

/// Snapshot history for the markup editor. A drag is one undo step: `beginGesture`
/// remembers the state, `update` changes it live, `endGesture` commits one entry.
struct ScreenshotAnnotationHistory: Equatable {
    private(set) var current: [ScreenshotAnnotation] = []
    private(set) var undoStack: [[ScreenshotAnnotation]] = []
    private(set) var redoStack: [[ScreenshotAnnotation]] = []
    private var gestureBase: [ScreenshotAnnotation]?

    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }
    var isInGesture: Bool { gestureBase != nil }

    init(_ annotations: [ScreenshotAnnotation] = []) { current = annotations }

    mutating func record(_ new: [ScreenshotAnnotation]) {
        guard new != current else { return }
        undoStack.append(current)
        redoStack.removeAll()
        current = new
    }

    mutating func beginGesture() {
        if gestureBase == nil { gestureBase = current }
    }

    mutating func update(_ new: [ScreenshotAnnotation]) { current = new }

    mutating func endGesture() {
        guard let base = gestureBase else { return }
        gestureBase = nil
        if base != current {
            undoStack.append(base)
            redoStack.removeAll()
        }
    }

    mutating func cancelGesture() {
        if let base = gestureBase { current = base }
        gestureBase = nil
    }

    @discardableResult
    mutating func undo() -> Bool {
        endGesture()
        guard let previous = undoStack.popLast() else { return false }
        redoStack.append(current)
        current = previous
        return true
    }

    @discardableResult
    mutating func redo() -> Bool {
        endGesture()
        guard let next = redoStack.popLast() else { return false }
        undoStack.append(current)
        current = next
        return true
    }

    mutating func reset(_ annotations: [ScreenshotAnnotation] = []) {
        current = annotations
        undoStack = []
        redoStack = []
        gestureBase = nil
    }
}

// MARK: - Rendering

/// Pure drawing of annotations into a bitmap context. The on-screen preview and
/// the saved file both go through `render`, so they cannot drift apart.
enum ScreenshotAnnotationRenderer {
    /// Draws the base image and then every annotation. `excluding` skips one item
    /// (the text box that is being edited in place).
    static func render(base: CGImage, annotations: [ScreenshotAnnotation], excluding: UUID? = nil,
                       maximumPixels: Int = Int.max) throws -> CGImage {
        guard base.width > 0, base.height > 0, maximumPixels > 0,
              base.width <= maximumPixels / base.height else { throw CocoaError(.fileReadTooLarge) }
        guard let context = CGContext(data: nil, width: base.width, height: base.height,
                                      bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
            throw CocoaError(.fileWriteUnknown)
        }
        let size = CGSize(width: base.width, height: base.height)
        context.draw(base, in: CGRect(origin: .zero, size: size))
        try draw(annotations.filter { $0.id != excluding }, in: context, size: size)
        guard let result = context.makeImage() else { throw CocoaError(.fileWriteUnknown) }
        return result
    }

    static func draw(_ annotations: [ScreenshotAnnotation], in context: CGContext, size: CGSize) throws {
        for annotation in annotations {
            try Task.checkCancellation()
            guard !annotation.points.isEmpty else { continue }
            guard annotation.widthFraction.isFinite, annotation.widthFraction > 0,
                  annotation.points.allSatisfy({ $0.x.isFinite && $0.y.isFinite }) else {
                throw CocoaError(.fileWriteUnknown)
            }
            switch annotation.kind {
            case .freehand: drawFreehand(annotation, in: context, size: size)
            case .arrow: drawArrow(annotation, in: context, size: size)
            case .rectangle: drawRectangle(annotation, in: context, size: size)
            case .text: drawText(annotation, in: context, size: size)
            case .blur: pixelate(annotation, in: context, size: size)
            case .step: drawStep(annotation, in: context, size: size)
            }
        }
    }

    private static func imagePoint(from normalizedPoint: CGPoint, size: CGSize) -> CGPoint {
        CGPoint(x: min(max(normalizedPoint.x, 0), 1) * size.width,
                y: (1 - min(max(normalizedPoint.y, 0), 1)) * size.height)
    }

    /// Keep the operation order identical to the original stroke renderer.
    private static func drawFreehand(_ stroke: ScreenshotAnnotation, in context: CGContext, size: CGSize) {
        let path = CGMutablePath()
        let first = imagePoint(from: stroke.points[0], size: size)
        path.move(to: first)
        for point in stroke.points.dropFirst() { path.addLine(to: imagePoint(from: point, size: size)) }
        if stroke.points.count == 1 { path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y + 0.01)) }
        context.setStrokeColor(stroke.color.color.cgColor)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(max(1, min(size.width, size.height) * stroke.widthFraction))
        context.addPath(path)
        context.strokePath()
    }

    private static func drawArrow(_ a: ScreenshotAnnotation, in context: CGContext, size: CGSize) {
        guard a.points.count >= 2 else { return }
        let width = ScreenshotAnnotationGeometry.lineWidth(a.widthFraction, imageSize: size)
        let start = imagePoint(from: a.points[0], size: size), end = imagePoint(from: a.points[1], size: size)
        context.setStrokeColor(a.color.color.cgColor)
        context.setFillColor(a.color.color.cgColor)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(width)
        guard let geometry = ScreenshotArrowGeometry.make(from: start, to: end, lineWidth: width) else {
            context.addPath({ let p = CGMutablePath(); p.move(to: start); p.addLine(to: CGPoint(x: start.x + 0.01, y: start.y)); return p }())
            context.strokePath()
            return
        }
        context.move(to: start)
        context.addLine(to: geometry.shaftEnd)
        context.strokePath()
        context.move(to: geometry.tip)
        context.addLine(to: geometry.left)
        context.addLine(to: geometry.right)
        context.closePath()
        context.fillPath()
    }

    private static func drawRectangle(_ a: ScreenshotAnnotation, in context: CGContext, size: CGSize) {
        guard let r = a.normalizedRect else { return }
        let rect = CGRect(x: r.minX * size.width, y: (1 - r.maxY) * size.height,
                          width: r.width * size.width, height: r.height * size.height)
        context.setStrokeColor(a.color.color.cgColor)
        context.setLineJoin(.round)
        context.setLineWidth(ScreenshotAnnotationGeometry.lineWidth(a.widthFraction, imageSize: size))
        context.stroke(rect)
    }

    private static func drawStep(_ a: ScreenshotAnnotation, in context: CGContext, size: CGSize) {
        let radius = ScreenshotAnnotationGeometry.stepRadius(for: a, imageSize: size)
        let center = imagePoint(from: a.points[0], size: size)
        let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
        let contrast = ScreenshotAnnotationGeometry.contrastingColor(for: a.color.color)
        context.setFillColor(a.color.color.cgColor)
        context.fillEllipse(in: rect)
        context.setStrokeColor(contrast.cgColor)
        context.setLineWidth(max(1.5, radius * 0.12))
        context.strokeEllipse(in: rect.insetBy(dx: radius * 0.06, dy: radius * 0.06))
        let fontSize = radius * (a.number >= 10 ? 1.0 : 1.2)
        let font = ScreenshotAnnotationGeometry.font(size: fontSize)
        drawLine(String(a.number), font: font, fill: contrast, outline: nil, outlineWidth: 0,
                 centeredAt: center, in: context)
    }

    private static func drawText(_ a: ScreenshotAnnotation, in context: CGContext, size: CGSize) {
        guard !a.text.isEmpty else { return }
        let layout = ScreenshotAnnotationGeometry.textLayout(for: a, imageSize: size)
        let font = ScreenshotAnnotationGeometry.font(size: layout.fontSize)
        let lineHeight = CTFontGetAscent(font) + CTFontGetDescent(font) + CTFontGetLeading(font)
        let pad = layout.fontSize * 0.14
        let fill = a.color.color
        let outline = ScreenshotAnnotationGeometry.contrastingColor(for: fill)
        for (index, line) in layout.lines.enumerated() {
            // Baseline in bottom-left space.
            let top = layout.rect.minY + pad + CGFloat(index) * lineHeight
            let baselineY = size.height - (top + CTFontGetAscent(font))
            drawLine(line, font: font, fill: fill, outline: outline, outlineWidth: layout.fontSize * 0.16,
                     baselineOrigin: CGPoint(x: layout.rect.minX + pad, y: baselineY), in: context)
        }
    }

    private static func ctLine(_ string: String, font: CTFont, color: NSColor) -> CTLine {
        let attributes: [NSAttributedString.Key: Any] = [
            .font: font, NSAttributedString.Key(kCTForegroundColorFromContextAttributeName as String): true]
        return CTLineCreateWithAttributedString(NSAttributedString(string: string, attributes: attributes))
    }

    private static func drawLine(_ string: String, font: CTFont, fill: NSColor, outline: NSColor?, outlineWidth: CGFloat,
                                 centeredAt center: CGPoint, in context: CGContext) {
        let line = ctLine(string, font: font, color: fill)
        let width = CTLineGetTypographicBounds(line, nil, nil, nil)
        let ascent = CTFontGetAscent(font), descent = CTFontGetDescent(font)
        let origin = CGPoint(x: center.x - width / 2, y: center.y - (ascent - descent) / 2)
        drawLine(string, font: font, fill: fill, outline: outline, outlineWidth: outlineWidth,
                 baselineOrigin: origin, in: context)
    }

    private static func drawLine(_ string: String, font: CTFont, fill: NSColor, outline: NSColor?, outlineWidth: CGFloat,
                                 baselineOrigin: CGPoint, in context: CGContext) {
        let line = ctLine(string, font: font, color: fill)
        context.saveGState()
        context.textMatrix = .identity
        context.textPosition = baselineOrigin
        if let outline {
            context.setLineJoin(.round)
            context.setLineWidth(outlineWidth)
            context.setStrokeColor(outline.cgColor)
            context.setTextDrawingMode(.stroke)
            CTLineDraw(line, context)
            context.textPosition = baselineOrigin
        }
        context.setFillColor(fill.cgColor)
        context.setTextDrawingMode(.fill)
        CTLineDraw(line, context)
        context.restoreGState()
    }

    /// Replaces the region with flat blocks of its average colour.
    private static func pixelate(_ a: ScreenshotAnnotation, in context: CGContext, size: CGSize) {
        guard let r = a.normalizedRect else { return }
        let bounds = CGRect(x: 0, y: 0, width: size.width, height: size.height)
        // Top-left pixel rect, snapped to whole pixels.
        let topLeft = CGRect(x: (r.minX * size.width).rounded(.down), y: (r.minY * size.height).rounded(.down),
                             width: (r.width * size.width).rounded(.up), height: (r.height * size.height).rounded(.up))
            .intersection(bounds)
        guard !topLeft.isNull, topLeft.width >= 1, topLeft.height >= 1,
              let snapshot = context.makeImage(), let crop = snapshot.cropping(to: topLeft) else { return }
        let w = crop.width, h = crop.height
        guard let sample = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let data = sample.data else { return }
        sample.draw(crop, in: CGRect(x: 0, y: 0, width: w, height: h))
        let pixels = data.bindMemory(to: UInt8.self, capacity: w * h * 4)
        let block = ScreenshotAnnotationGeometry.pixelationBlock(
            imageSize: size, regionSize: CGSize(width: w, height: h))
        // Bottom-left origin of the region in the destination context.
        let originY = size.height - topLeft.maxY
        // `sample` rows are stored top row first when bitmap data is read linearly.
        var by = 0
        while by < h {
            let bh = min(block, h - by)
            var bx = 0
            while bx < w {
                let bw = min(block, w - bx)
                var sums = (r: 0, g: 0, b: 0)
                for y in by..<(by + bh) {
                    for x in bx..<(bx + bw) {
                        let i = (y * w + x) * 4
                        sums.r += Int(pixels[i]); sums.g += Int(pixels[i + 1]); sums.b += Int(pixels[i + 2])
                    }
                }
                let count = CGFloat(bw * bh) * 255
                context.setFillColor(red: CGFloat(sums.r) / count, green: CGFloat(sums.g) / count,
                                     blue: CGFloat(sums.b) / count, alpha: 1)
                // Row `by` from the top maps to bottom-left space.
                context.fill(CGRect(x: topLeft.minX + CGFloat(bx),
                                    y: originY + CGFloat(h - by - bh), width: CGFloat(bw), height: CGFloat(bh)))
                bx += block
            }
            by += block
        }
    }
}
