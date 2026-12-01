import AppKit
import MacMaxxingCore
import Combine
import Foundation
import SwiftUI

enum ScreenshotAnnotationTool: String, CaseIterable, Identifiable, Sendable {
    case select, freehand, arrow, rectangle, text, blur, step

    var id: String { rawValue }

    var symbol: String {
        switch self {
        case .select: return "cursorarrow"
        case .freehand: return "pencil.tip"
        case .arrow: return "arrow.up.right"
        case .rectangle: return "rectangle"
        case .text: return "textformat"
        case .blur: return "squareshape.split.3x3"
        case .step: return "1.circle.fill"
        }
    }

    var title: String {
        switch self {
        case .select: return L10n.tr("Seç")
        case .freehand: return L10n.tr("Kalem")
        case .arrow: return L10n.tr("Ok")
        case .rectangle: return L10n.tr("Dikdörtgen")
        case .text: return L10n.tr("Metin")
        case .blur: return L10n.tr("Bulanıklaştır")
        case .step: return L10n.tr("Adım numarası")
        }
    }

    /// Single-letter shortcut.
    var shortcut: Character {
        switch self {
        case .select: return "v"
        case .freehand: return "p"
        case .arrow: return "a"
        case .rectangle: return "r"
        case .text: return "t"
        case .blur: return "b"
        case .step: return "n"
        }
    }

    static func tool(forKey key: Character) -> ScreenshotAnnotationTool? {
        let lowered = Character(key.lowercased())
        return allCases.first { $0.shortcut == lowered }
    }

    var annotationKind: ScreenshotAnnotation.Kind? {
        switch self {
        case .select: return nil
        case .freehand: return .freehand
        case .arrow: return .arrow
        case .rectangle: return .rectangle
        case .text: return .text
        case .blur: return .blur
        case .step: return .step
        }
    }
}

@MainActor
final class ScreenshotAnnotationEditor: ObservableObject {
    private enum Drag {
        case drawing(UUID)
        case moving(UUID, origin: ScreenshotAnnotation, start: CGPoint)
        case resizing(UUID, ScreenshotAnnotationHandle)
    }

    @Published private(set) var image: NSImage
    @Published private(set) var history = ScreenshotAnnotationHistory()
    @Published var savedName: String?
    @Published private(set) var tool: ScreenshotAnnotationTool = .freehand
    @Published private(set) var color: ScreenshotAnnotationColor = .red
    @Published private(set) var widthFraction: CGFloat = 0.008
    @Published private(set) var textSize: ScreenshotAnnotation.TextSize = .medium
    @Published private(set) var selection: UUID?
    @Published private(set) var editingTextID: UUID?
    private var drag: Drag?
    /// Downscaled copy for the live preview; rebuilt lazily.
    private var previewBase: CGImage?

    init(image: NSImage) { self.image = image }

    var annotations: [ScreenshotAnnotation] { history.current }
    var canUndo: Bool { history.canUndo }
    var canRedo: Bool { history.canRedo }
    var selectedAnnotation: ScreenshotAnnotation? { annotations.first { $0.id == selection } }

    /// Pixel size used for geometry that depends on the image (text boxes, hit radii).
    var imageSize: CGSize {
        if let rep = image.representations.first, rep.pixelsWide > 0, rep.pixelsHigh > 0 {
            return CGSize(width: rep.pixelsWide, height: rep.pixelsHigh)
        }
        return image.size
    }

    // MARK: Bulk access

    /// Freehand-only view kept for callers written before annotations existed.
    var strokes: [ScreenshotAnnotationStroke] {
        get { annotations.compactMap(\.asStroke) }
        set { setAnnotations(newValue.map(ScreenshotAnnotation.init(stroke:))) }
    }

    func setAnnotations(_ new: [ScreenshotAnnotation]) {
        history.record(new)
        savedName = nil
    }

    func replaceImageAfterOverwrite(_ cgImage: CGImage) {
        image = NSImage(cgImage: cgImage, size: .zero)
        previewBase = nil
        history.reset()
        selection = nil
        editingTextID = nil
    }

    // MARK: Style

    func setColor(_ value: ScreenshotAnnotationColor) {
        color = value
        applyToSelection { $0.color = value }
    }

    func setWidthFraction(_ value: CGFloat) {
        widthFraction = value
        applyToSelection { $0.widthFraction = value }
    }

    func setTextSize(_ value: ScreenshotAnnotation.TextSize) {
        textSize = value
        applyToSelection { if $0.kind == .text { $0.textSize = value } }
    }

    private func applyToSelection(_ change: (inout ScreenshotAnnotation) -> Void) {
        guard let id = selection, let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        var updated = annotations
        change(&updated[index])
        guard updated != annotations else { return }
        history.record(updated)
        savedName = nil
    }

    func selectTool(_ new: ScreenshotAnnotationTool) {
        commitTextEditing()
        tool = new
        if new != .select, let selected = selectedAnnotation, selected.kind != new.annotationKind {
            selection = nil
        }
    }

    // MARK: Undo, redo, delete

    func undo() {
        cancelEditingState()
        if history.undo() { savedName = nil; fixSelection() }
    }

    func redo() {
        cancelEditingState()
        if history.redo() { savedName = nil; fixSelection() }
    }

    func clearAll() {
        cancelEditingState()
        history.record([])
        selection = nil
        savedName = nil
    }

    func deleteSelection() {
        guard let id = selection else { return }
        cancelEditingState()
        history.record(annotations.filter { $0.id != id })
        selection = nil
        savedName = nil
    }

    private func cancelEditingState() {
        drag = nil
        editingTextID = nil
        history.cancelGesture()
    }

    private func fixSelection() {
        if let selection, !annotations.contains(where: { $0.id == selection }) { self.selection = nil }
    }

    // MARK: Pointer (normalised, top-left origin)

    func pointerDown(at raw: CGPoint) {
        let point = ScreenshotAnnotationGeometry.clamp(raw)
        let size = imageSize
        commitTextEditing()
        savedName = nil
        if let selected = selectedAnnotation,
           let handle = ScreenshotAnnotationGeometry.handle(of: selected, near: point, imageSize: size) {
            history.beginGesture()
            drag = .resizing(selected.id, handle)
            return
        }
        if tool == .select {
            if let hit = ScreenshotAnnotationGeometry.hitTest(annotations, at: point, imageSize: size),
               let target = annotations.first(where: { $0.id == hit }) {
                selection = hit
                history.beginGesture()
                drag = .moving(hit, origin: target, start: point)
            } else {
                selection = nil
            }
            return
        }
        // A click on an existing text with the text tool edits it instead of adding a new one.
        if tool == .text, let hit = ScreenshotAnnotationGeometry.hitTest(annotations, at: point, imageSize: size),
           let existing = annotations.first(where: { $0.id == hit }), existing.kind == .text {
            selection = hit
            beginEditingText(hit)
            return
        }
        guard let kind = tool.annotationKind else { return }
        var created = ScreenshotAnnotation(kind: kind, points: [point], color: color, widthFraction: widthFraction,
                                           textSize: textSize)
        switch kind {
        case .arrow, .rectangle, .blur: created.points = [point, point]
        case .step: created.number = (annotations.filter { $0.kind == .step }.map(\.number).max() ?? 0) + 1
        case .text, .freehand: break
        }
        history.beginGesture()
        history.update(annotations + [created])
        switch kind {
        case .text:
            selection = created.id
            editingTextID = created.id
            drag = nil
        case .freehand:
            selection = nil
            drag = .drawing(created.id)
        default:
            selection = created.id
            drag = .drawing(created.id)
        }
    }

    func pointerDragged(to raw: CGPoint) {
        guard let drag else { return }
        let point = ScreenshotAnnotationGeometry.clamp(raw)
        var updated = annotations
        switch drag {
        case .drawing(let id):
            guard let index = updated.firstIndex(where: { $0.id == id }) else { return }
            switch updated[index].kind {
            case .freehand: updated[index].points.append(point)
            case .arrow, .rectangle, .blur: updated[index].points[1] = point
            case .step: updated[index].points = [point]
            case .text: return
            }
        case .moving(let id, let origin, let start):
            guard let index = updated.firstIndex(where: { $0.id == id }) else { return }
            updated[index] = ScreenshotAnnotationGeometry.translated(
                origin, by: CGPoint(x: point.x - start.x, y: point.y - start.y), imageSize: imageSize)
        case .resizing(let id, let handle):
            guard let index = updated.firstIndex(where: { $0.id == id }) else { return }
            updated[index] = ScreenshotAnnotationGeometry.resized(updated[index], handle: handle, to: point)
        }
        history.update(updated)
    }

    func pointerUp() {
        defer { drag = nil }
        guard let drag else { return }
        // Drop shapes that were only clicked, not dragged.
        if case .drawing(let id) = drag, let item = annotations.first(where: { $0.id == id }),
           [.arrow, .rectangle, .blur].contains(item.kind), item.points.count >= 2 {
            let dx = (item.points[0].x - item.points[1].x) * imageSize.width
            let dy = (item.points[0].y - item.points[1].y) * imageSize.height
            if (dx * dx + dy * dy).squareRoot() < 4 {
                history.update(annotations.filter { $0.id != id })
                selection = nil
            }
        }
        history.endGesture()
    }

    // MARK: Text editing in place

    func beginEditingText(_ id: UUID) {
        guard annotations.contains(where: { $0.id == id && $0.kind == .text }) else { return }
        if !history.isInGesture { history.beginGesture() }
        editingTextID = id
        selection = id
    }

    func updateEditingText(_ value: String) {
        guard let id = editingTextID, let index = annotations.firstIndex(where: { $0.id == id }) else { return }
        var updated = annotations
        updated[index].text = value
        history.update(updated)
    }

    func commitTextEditing() {
        guard let id = editingTextID else { return }
        editingTextID = nil
        if let item = annotations.first(where: { $0.id == id }),
           item.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            history.update(annotations.filter { $0.id != id })
            if selection == id { selection = nil }
        }
        history.endGesture()
    }

    // MARK: Preview rendering

    /// Annotated preview at a bounded size; shares the saved file's renderer.
    func previewImage(maximumDimension: Int = 1800) -> CGImage? {
        if previewBase == nil {
            var rect = NSRect(origin: .zero, size: image.size)
            guard let full = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return nil }
            previewBase = Self.downscaled(full, maximumDimension: maximumDimension) ?? full
        }
        guard let base = previewBase else { return nil }
        guard !annotations.isEmpty else { return base }
        return try? ScreenshotAnnotationRenderer.render(base: base, annotations: annotations, excluding: editingTextID)
    }

    nonisolated static func downscaled(_ image: CGImage, maximumDimension: Int) -> CGImage? {
        let longest = max(image.width, image.height)
        guard longest > maximumDimension, maximumDimension > 0 else { return image }
        let scale = CGFloat(maximumDimension) / CGFloat(longest)
        let w = max(1, Int(CGFloat(image.width) * scale)), h = max(1, Int(CGFloat(image.height) * scale))
        guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpaceCreateDeviceRGB(),
                                      bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return context.makeImage()
    }

    // MARK: Saving and copying

    func save(using session: ScreenshotAnnotationSession, sourceURL: URL, overwrite: Bool,
              onOverwrite: @escaping @MainActor () -> Void,
              onError: @escaping @MainActor (Error) -> Void = ScreenshotAnnotationService.reportSaveError) {
        commitTextEditing()
        let submitted = annotations
        do {
            let request = try ScreenshotAnnotationService.request(image: image, sourceURL: sourceURL,
                                                                   annotations: submitted, overwrite: overwrite)
            session.save(request, onSaved: { [weak self] saved in
                guard let self else { return }
                // Keep the original base and every editable annotation if drawing
                // or undo changed while this snapshot was being written.
                if self.annotations == submitted {
                    withAnimation(.easeOut(duration: 0.16)) {
                        if overwrite { self.replaceImageAfterOverwrite(saved.image.image) }
                        self.savedName = overwrite ? L10n.tr("Kaydedildi") : saved.url.lastPathComponent
                    }
                }
                if overwrite { onOverwrite() }
            }, onError: onError)
        } catch { onError(error) }
    }

    /// Puts the annotated picture (or the untouched one when nothing was drawn) on the pasteboard.
    @discardableResult
    func copyRendered(to pasteboard: NSPasteboard = .general) -> Bool {
        commitTextEditing()
        do {
            let rep: NSBitmapImageRep
            if annotations.isEmpty {
                var rect = NSRect(origin: .zero, size: image.size)
                guard let cg = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else { return false }
                rep = NSBitmapImageRep(cgImage: cg)
            } else {
                rep = try ScreenshotAnnotationService.render(image: image, annotations: annotations)
            }
            guard let data = rep.representation(using: .png, properties: [:]) else { return false }
            pasteboard.clearContents()
            return pasteboard.setData(data, forType: .png)
        } catch { return false }
    }
}
