import CoreGraphics
import Foundation
import MacMaxxingCore

// Pure logic of the element capture feature: coordinate maths, hit-test chains,
// window picking, area dragging, file naming and the mode state machine.
// Nothing here touches the screen, Accessibility or the file system.

enum ElementCaptureMode: String, CaseIterable, Identifiable, Sendable {
    case element, window, area, display

    var id: String { rawValue }

    var title: String {
        switch self {
        case .element: return L10n.tr("Öğe")
        case .window: return L10n.tr("Pencere")
        case .area: return L10n.tr("Alan")
        case .display: return L10n.tr("Ekran")
        }
    }

    var symbol: String {
        switch self {
        case .element: return "cursorarrow.rays"
        case .window: return "macwindow"
        case .area: return "rectangle.dashed"
        case .display: return "display"
        }
    }

    /// Single key that switches to this mode.
    var key: Character {
        switch self {
        case .element: return "e"
        case .window: return "w"
        case .area: return "a"
        case .display: return "s"
        }
    }

    static func mode(forKey key: Character) -> ElementCaptureMode? {
        let lowered = Character(key.lowercased())
        return allCases.first { $0.key == lowered }
    }
}

/// A display in the global CG space: points, origin at the top-left of the primary display.
struct CaptureDisplay: Equatable, Sendable {
    var id: UInt32
    var frame: CGRect
    /// Backing scale (pixels per point).
    var scale: CGFloat
}

enum CaptureGeometry {
    /// AppKit (bottom-left origin) <-> CG/AX (top-left origin of the primary display). Self-inverse.
    static func flip(_ rect: CGRect, primaryHeight: CGFloat) -> CGRect {
        CGRect(x: rect.minX, y: primaryHeight - rect.maxY, width: rect.width, height: rect.height)
    }

    static func flip(_ point: CGPoint, primaryHeight: CGFloat) -> CGPoint {
        CGPoint(x: point.x, y: primaryHeight - point.y)
    }

    static func display(containing point: CGPoint, in displays: [CaptureDisplay]) -> CaptureDisplay? {
        displays.first { $0.frame.contains(point) }
    }

    /// The display that shows most of `rect`; the pointer's display wins ties when `point` is given.
    static func display(bestFor rect: CGRect, in displays: [CaptureDisplay]) -> CaptureDisplay? {
        var best: (display: CaptureDisplay, area: CGFloat)?
        for display in displays {
            let overlap = display.frame.intersection(rect)
            let area = overlap.isNull ? 0 : overlap.width * overlap.height
            if area > (best?.area ?? 0) { best = (display, area) }
        }
        return best?.display
    }

    /// Display-local pixel rectangle (top-left origin, integral) for a global point rectangle,
    /// clipped to the display. `nil` when nothing of the rectangle is on the display.
    static func pixelRect(forGlobal rect: CGRect, on display: CaptureDisplay) -> CGRect? {
        let clipped = rect.standardized.intersection(display.frame)
        guard !clipped.isNull, clipped.width > 0, clipped.height > 0, display.scale > 0 else { return nil }
        let local = CGRect(x: (clipped.minX - display.frame.minX) * display.scale,
                           y: (clipped.minY - display.frame.minY) * display.scale,
                           width: clipped.width * display.scale, height: clipped.height * display.scale)
        let minX = local.minX.rounded(.down), minY = local.minY.rounded(.down)
        let maxX = local.maxX.rounded(.up), maxY = local.maxY.rounded(.up)
        let pixelBounds = CGRect(x: 0, y: 0, width: (display.frame.width * display.scale).rounded(),
                                 height: (display.frame.height * display.scale).rounded())
        let result = CGRect(x: minX, y: minY, width: maxX - minX, height: maxY - minY).intersection(pixelBounds)
        guard !result.isNull, result.width >= 1, result.height >= 1 else { return nil }
        return result
    }

    /// Pixel size of a display's full capture.
    static func pixelSize(of display: CaptureDisplay) -> CGSize {
        CGSize(width: (display.frame.width * display.scale).rounded(), height: (display.frame.height * display.scale).rounded())
    }
}

// MARK: - Element hit-test chain

protocol AccessibilityElementNode {
    var frame: CGRect? { get }
    var role: String? { get }
    func parentNode() -> Self?
}

/// The element under the pointer plus its ancestors. Up selects the parent, down returns toward the leaf.
/// Ancestors without a frame, or with the same frame as the selection, are skipped so every step changes the outline.
struct ElementSelection<Node: AccessibilityElementNode> {
    static var maximumDepth: Int { 40 }

    private(set) var chain: [Node]
    private(set) var index = 0
    private var exhausted = false

    init(leaf: Node) { chain = [leaf] }

    var current: Node { chain[index] }
    var canGoUp: Bool { !exhausted || index < chain.count - 1 }
    var canGoDown: Bool { index > 0 }

    @discardableResult
    mutating func up() -> Bool {
        if index < chain.count - 1 { index += 1; return true }
        guard !exhausted else { return false }
        var candidate = chain[chain.count - 1]
        var hops = 0
        while hops < Self.maximumDepth, let parent = candidate.parentNode() {
            hops += 1
            candidate = parent
            guard let frame = candidate.frame, frame.width > 0, frame.height > 0 else { continue }
            if let existing = chain.last?.frame, existing == frame { continue }
            chain.append(candidate)
            index = chain.count - 1
            return true
        }
        exhausted = true
        return false
    }

    @discardableResult
    mutating func down() -> Bool {
        guard index > 0 else { return false }
        index -= 1
        return true
    }
}

// MARK: - Window picking

struct PickedWindow: Equatable, Sendable {
    var id: UInt32
    var frame: CGRect
    var ownerPID: Int32
    var ownerName: String
    var title: String
}

enum WindowPicker {
    /// `windows` is `CGWindowListCopyWindowInfo` output, front to back. Picks the first normal
    /// (layer 0), visible window containing `point` that does not belong to `ownPID`.
    static func window(at point: CGPoint, in windows: [[String: Any]], ownPID: Int32) -> PickedWindow? {
        for entry in windows {
            guard let picked = parse(entry), picked.ownerPID != ownPID, picked.frame.contains(point) else { continue }
            return picked
        }
        return nil
    }

    static func parse(_ entry: [String: Any]) -> PickedWindow? {
        let layer = (entry["kCGWindowLayer"] as? NSNumber)?.intValue ?? 0
        guard layer == 0 else { return nil }
        let alpha = (entry["kCGWindowAlpha"] as? NSNumber)?.doubleValue ?? 1
        guard alpha > 0.01 else { return nil }
        guard let number = (entry["kCGWindowNumber"] as? NSNumber)?.uint32Value,
              let pid = (entry["kCGWindowOwnerPID"] as? NSNumber)?.int32Value,
              let bounds = entry["kCGWindowBounds"] as? [String: Any] ?? (entry["kCGWindowBounds"] as? NSDictionary) as? [String: Any],
              let x = (bounds["X"] as? NSNumber)?.doubleValue, let y = (bounds["Y"] as? NSNumber)?.doubleValue,
              let w = (bounds["Width"] as? NSNumber)?.doubleValue, let h = (bounds["Height"] as? NSNumber)?.doubleValue,
              w >= 8, h >= 8 else { return nil }
        return PickedWindow(id: number, frame: CGRect(x: x, y: y, width: w, height: h), ownerPID: pid,
                            ownerName: entry["kCGWindowOwnerName"] as? String ?? "",
                            title: entry["kCGWindowName"] as? String ?? "")
    }
}

// MARK: - Area dragging

/// Rubber-band rectangle. Shift makes it square, holding Space moves it instead of resizing.
struct ElementCaptureAreaSelection: Equatable {
    private(set) var anchor: CGPoint
    private var rawCurrent: CGPoint
    private var lastPoint: CGPoint

    init(start: CGPoint) {
        anchor = start
        rawCurrent = start
        lastPoint = start
    }

    mutating func update(to point: CGPoint, shift: Bool, space: Bool) {
        if space {
            let dx = point.x - lastPoint.x, dy = point.y - lastPoint.y
            anchor = CGPoint(x: anchor.x + dx, y: anchor.y + dy)
            rawCurrent = CGPoint(x: rawCurrent.x + dx, y: rawCurrent.y + dy)
        } else {
            rawCurrent = point
        }
        lastPoint = point
        constrainsToSquare = shift
    }

    private(set) var constrainsToSquare = false

    var current: CGPoint {
        guard constrainsToSquare else { return rawCurrent }
        let dx = rawCurrent.x - anchor.x, dy = rawCurrent.y - anchor.y
        let side = max(abs(dx), abs(dy))
        return CGPoint(x: anchor.x + (dx < 0 ? -side : side), y: anchor.y + (dy < 0 ? -side : side))
    }

    /// Normalised rectangle (positive size).
    var rect: CGRect {
        let end = current
        return CGRect(x: min(anchor.x, end.x), y: min(anchor.y, end.y),
                      width: abs(end.x - anchor.x), height: abs(end.y - anchor.y))
    }

    /// Too small to be an intentional selection.
    var isDegenerate: Bool { rect.width < 3 || rect.height < 3 }
}

// MARK: - File naming

enum CaptureFileNaming {
    static func fileName(for date: Date, calendar: Calendar = .current, timeZone: TimeZone = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = timeZone
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "\(L10n.tr("Yakalama")) \(formatter.string(from: date)).png"
    }

    /// Never overwrites: a taken name gets " 2", " 3" ... before the extension.
    static func uniqueURL(in directory: URL, date: Date, timeZone: TimeZone = .current,
                          exists: (URL) -> Bool = { FileManager.default.fileExists(atPath: $0.path) }) -> URL {
        let name = fileName(for: date, timeZone: timeZone)
        let base = (name as NSString).deletingPathExtension
        var candidate = directory.appendingPathComponent(name)
        var index = 2
        while exists(candidate) {
            candidate = directory.appendingPathComponent("\(base) \(index).png")
            index += 1
        }
        return candidate
    }
}

// MARK: - Mode state machine

enum CaptureKey: Equatable, Sendable {
    case character(Character), escape, up, down
}

enum CaptureEffect: Equatable, Sendable {
    case none
    case cancel
    case modeChanged(ElementCaptureMode)
    case selectParent
    case selectChild
    case commit
}

/// Which mode is active and whether the session is still running. Pointer details live in the views.
struct CaptureStateMachine: Equatable {
    enum Phase: Equatable { case selecting, finished, cancelled }

    private(set) var mode: ElementCaptureMode
    private(set) var phase: Phase = .selecting
    private(set) var isDragging = false

    init(mode: ElementCaptureMode) { self.mode = mode }

    var isActive: Bool { phase == .selecting }

    mutating func send(key: CaptureKey) -> CaptureEffect {
        guard isActive else { return .none }
        switch key {
        case .escape:
            phase = .cancelled
            isDragging = false
            return .cancel
        case .up: return mode == .element ? .selectParent : .none
        case .down: return mode == .element ? .selectChild : .none
        case .character(let character):
            guard let next = ElementCaptureMode.mode(forKey: character) else { return .none }
            return select(mode: next)
        }
    }

    @discardableResult
    mutating func select(mode next: ElementCaptureMode) -> CaptureEffect {
        guard isActive else { return .none }
        // Switching mode abandons a half-finished area drag.
        isDragging = false
        guard next != mode else { return .none }
        mode = next
        return .modeChanged(next)
    }

    mutating func beginDrag() {
        guard isActive, mode == .area else { return }
        isDragging = true
    }

    /// Mouse up / click. Returns `.commit` when the interaction produces a capture.
    mutating func click() -> CaptureEffect {
        guard isActive else { return .none }
        if mode == .area, !isDragging { return .none }
        phase = .finished
        isDragging = false
        return .commit
    }
}
