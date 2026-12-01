import AppKit
import SwiftUI
import XCTest
@testable import MacMaxxingApp

private func solidImage(width: Int, height: Int, gray: CGFloat = 0.8) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    context.setFillColor(red: gray, green: gray, blue: gray, alpha: 1)
    context.fill(CGRect(x: 0, y: 0, width: width, height: height))
    return context.makeImage()!
}

/// Vertical 1 px stripes: stand-in for small text that pixelation must destroy.
private func stripedImage(width: Int, height: Int) -> CGImage {
    let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    for x in 0..<width {
        let value: CGFloat = x % 2 == 0 ? 0 : 1
        context.setFillColor(red: value, green: value, blue: value, alpha: 1)
        context.fill(CGRect(x: x, y: 0, width: 1, height: height))
    }
    return context.makeImage()!
}

private func rgba(_ image: CGImage) -> [UInt8] {
    var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
    data.withUnsafeMutableBytes { buffer in
        let context = CGContext(data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
    }
    return data
}

/// The renderer the app used before annotations existed; freehand output must stay pixel-identical.
private func legacyRender(_ image: CGImage, strokes: [ScreenshotAnnotationStroke]) -> CGImage {
    let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
    let size = CGSize(width: image.width, height: image.height)
    context.draw(image, in: CGRect(origin: .zero, size: size))
    func point(_ p: CGPoint) -> CGPoint {
        CGPoint(x: min(max(p.x, 0), 1) * size.width, y: (1 - min(max(p.y, 0), 1)) * size.height)
    }
    for stroke in strokes where !stroke.points.isEmpty {
        let path = CGMutablePath()
        let first = point(stroke.points[0])
        path.move(to: first)
        for p in stroke.points.dropFirst() { path.addLine(to: point(p)) }
        if stroke.points.count == 1 { path.addLine(to: CGPoint(x: first.x + 0.01, y: first.y + 0.01)) }
        context.setStrokeColor(stroke.color.color.cgColor)
        context.setLineCap(.round)
        context.setLineJoin(.round)
        context.setLineWidth(max(1, min(size.width, size.height) * stroke.widthFraction))
        context.addPath(path)
        context.strokePath()
    }
    return context.makeImage()!
}

final class ScreenshotAnnotationModelTests: LocalizedTestCase {
    // MARK: Codable

    func testEveryKindRoundTripsThroughJSON() throws {
        let items = [
            ScreenshotAnnotation(kind: .freehand, points: [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.3, y: 0.4)], color: .red, widthFraction: 0.008),
            ScreenshotAnnotation(kind: .arrow, points: [CGPoint(x: 0.1, y: 0.1), CGPoint(x: 0.8, y: 0.7)], color: .blue, widthFraction: 0.014),
            ScreenshotAnnotation(kind: .rectangle, points: [CGPoint(x: 0.2, y: 0.2), CGPoint(x: 0.6, y: 0.5)], color: .green, widthFraction: 0.004),
            ScreenshotAnnotation(kind: .text, points: [CGPoint(x: 0.3, y: 0.3)], color: .yellow, widthFraction: 0.008, text: "Merhaba İ", textSize: .large),
            ScreenshotAnnotation(kind: .blur, points: [CGPoint(x: 0.5, y: 0.5), CGPoint(x: 0.9, y: 0.9)], color: .white, widthFraction: 0.008),
            ScreenshotAnnotation(kind: .step, points: [CGPoint(x: 0.4, y: 0.4)], color: .red, widthFraction: 0.008, number: 3)
        ]
        let data = try JSONEncoder().encode(items)
        XCTAssertEqual(try JSONDecoder().decode([ScreenshotAnnotation].self, from: data), items)
    }

    func testLegacyStrokeJSONDecodesAsFreehand() throws {
        let stroke = ScreenshotAnnotationStroke(points: [CGPoint(x: 0.1, y: 0.25), CGPoint(x: 0.9, y: 0.25)],
                                                color: .yellow, widthFraction: 0.014)
        let legacyData = try JSONEncoder().encode([stroke])
        let decoded = try JSONDecoder().decode([ScreenshotAnnotation].self, from: legacyData)
        XCTAssertEqual(decoded.count, 1)
        XCTAssertEqual(decoded[0].kind, .freehand)
        XCTAssertEqual(decoded[0].asStroke, stroke)
        XCTAssertEqual(decoded[0], ScreenshotAnnotation(stroke: stroke))

        let handWritten = """
        [{"points":[[0.1,0.2],[0.3,0.4]],"color":"green","widthFraction":0.008}]
        """
        let minimal = try JSONDecoder().decode([ScreenshotAnnotation].self, from: Data(handWritten.utf8))
        XCTAssertEqual(minimal[0].kind, .freehand)
        XCTAssertEqual(minimal[0].color, .green)
        XCTAssertEqual(minimal[0].points.count, 2)
    }

    @MainActor
    func testRequestFromStrokesKeepsStrokesView() throws {
        let stroke = ScreenshotAnnotationStroke(points: [CGPoint(x: 0.1, y: 0.1)], color: .red, widthFraction: 0.01)
        let request = ScreenshotAnnotationService.Request(image: LoadedScreenshotImage(image: solidImage(width: 4, height: 4)),
                                                          sourceURL: URL(fileURLWithPath: "/tmp/x.png"),
                                                          strokes: [stroke], overwrite: false)
        XCTAssertEqual(request.strokes, [stroke])
        XCTAssertEqual(request.annotations.first?.kind, .freehand)
    }

    // MARK: Rendering

    func testFreehandRenderingIsPixelIdenticalToTheOldPath() throws {
        let base = solidImage(width: 160, height: 90, gray: 0.5)
        let strokes = [
            ScreenshotAnnotationStroke(points: [CGPoint(x: 0.1, y: 0.2), CGPoint(x: 0.5, y: 0.7), CGPoint(x: 0.9, y: 0.3)],
                                       color: .red, widthFraction: 0.03),
            ScreenshotAnnotationStroke(points: [CGPoint(x: 0.5, y: 0.5)], color: .blue, widthFraction: 0.05),
            ScreenshotAnnotationStroke(points: [CGPoint(x: -0.2, y: 1.4), CGPoint(x: 1.3, y: -0.1)], color: .yellow, widthFraction: 0.004)
        ]
        let expected = rgba(legacyRender(base, strokes: strokes))
        let actual = rgba(try ScreenshotAnnotationRenderer.render(base: base, annotations: strokes.map(ScreenshotAnnotation.init(stroke:))))
        XCTAssertEqual(actual, expected)
        XCTAssertNotEqual(actual, rgba(base))
    }

    func testArrowHeadGeometry() throws {
        let geometry = try XCTUnwrap(ScreenshotArrowGeometry.make(from: .zero, to: CGPoint(x: 100, y: 0), lineWidth: 4))
        XCTAssertEqual(geometry.tip, CGPoint(x: 100, y: 0))
        XCTAssertEqual(geometry.headLength, 18, accuracy: 0.001)
        func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat { ((a.x - b.x) * (a.x - b.x) + (a.y - b.y) * (a.y - b.y)).squareRoot() }
        XCTAssertEqual(distance(geometry.left, geometry.tip), 18, accuracy: 0.001)
        XCTAssertEqual(distance(geometry.right, geometry.tip), 18, accuracy: 0.001)
        XCTAssertEqual(geometry.left.y, -geometry.right.y, accuracy: 0.001)
        XCTAssertEqual(geometry.left.x, geometry.right.x, accuracy: 0.001)
        XCTAssertLessThan(geometry.left.x, 100)
        // Half opening angle between the shaft direction and a head edge.
        let angle = atan2(abs(geometry.left.y), 100 - geometry.left.x)
        XCTAssertEqual(angle, 28 * .pi / 180, accuracy: 0.001)
        XCTAssertEqual(geometry.shaftEnd.x, 100 - 18 * cos(28 * .pi / 180), accuracy: 0.001)
        XCTAssertEqual(geometry.shaftEnd.y, 0, accuracy: 0.001)
    }

    func testArrowHeadShrinksOnShortArrowsAndRotatesWithDirection() throws {
        let short = try XCTUnwrap(ScreenshotArrowGeometry.make(from: .zero, to: CGPoint(x: 0, y: 10), lineWidth: 8))
        XCTAssertLessThanOrEqual(short.headLength, 6.0001)
        XCTAssertNil(ScreenshotArrowGeometry.make(from: CGPoint(x: 5, y: 5), to: CGPoint(x: 5, y: 5), lineWidth: 4))
        let vertical = try XCTUnwrap(ScreenshotArrowGeometry.make(from: .zero, to: CGPoint(x: 0, y: 100), lineWidth: 4))
        XCTAssertEqual(vertical.left.y, vertical.right.y, accuracy: 0.001)
        XCTAssertEqual(vertical.left.x, -vertical.right.x, accuracy: 0.001)
    }

    func testArrowRectangleAndStepDrawPixelsWithoutTouchingFarCorners() throws {
        let base = solidImage(width: 200, height: 120, gray: 0.5)
        let items = [
            ScreenshotAnnotation(kind: .arrow, points: [CGPoint(x: 0.1, y: 0.5), CGPoint(x: 0.6, y: 0.5)], color: .red, widthFraction: 0.03),
            ScreenshotAnnotation(kind: .rectangle, points: [CGPoint(x: 0.65, y: 0.2), CGPoint(x: 0.95, y: 0.4)], color: .blue, widthFraction: 0.02),
            ScreenshotAnnotation(kind: .step, points: [CGPoint(x: 0.15, y: 0.2)], color: .green, widthFraction: 0.008, number: 2)
        ]
        let before = rgba(base)
        let after = rgba(try ScreenshotAnnotationRenderer.render(base: base, annotations: items))
        XCTAssertNotEqual(before, after)
        // The bottom-right corner is far from every item.
        let corner = ((120 - 2) * 200 + 198) * 4
        XCTAssertEqual(Array(after[corner..<(corner + 4)]), Array(before[corner..<(corner + 4)]))
    }

    func testPixelationChangesOnlyTheRegionAndMakesBlocks() throws {
        let base = stripedImage(width: 100, height: 100)
        let blur = ScreenshotAnnotation(kind: .blur, points: [CGPoint(x: 0.25, y: 0.25), CGPoint(x: 0.75, y: 0.75)],
                                        color: .red, widthFraction: 0.008)
        let rendered = try ScreenshotAnnotationRenderer.render(base: base, annotations: [blur])
        let before = rgba(base), after = rgba(rendered)
        let region = 25..<75
        for y in 0..<100 {
            for x in 0..<100 where !(region.contains(x) && region.contains(y)) {
                let i = (y * 100 + x) * 4
                XCTAssertEqual(Array(after[i..<(i + 4)]), Array(before[i..<(i + 4)]), "Outside pixel changed at \(x),\(y)")
            }
        }
        // Inside, neighbouring stripe pixels are now equal within a block and the stripes are gone.
        var changed = 0
        for y in region { for x in region {
            let i = (y * 100 + x) * 4
            if after[i] != before[i] { changed += 1 }
        } }
        XCTAssertGreaterThan(changed, 500)
        let block = ScreenshotAnnotationGeometry.pixelationBlock(imageSize: CGSize(width: 100, height: 100), regionSize: CGSize(width: 50, height: 50))
        XCTAssertGreaterThanOrEqual(block, 4)
        for y in stride(from: 25, to: 25 + block, by: 1) {
            let a = (y * 100 + 25) * 4, b = (y * 100 + 26) * 4
            XCTAssertEqual(after[a], after[b], "Stripes survived inside one block")
        }
    }

    func testPixelationBlockGrowsWithTheImage() {
        let small = ScreenshotAnnotationGeometry.pixelationBlock(imageSize: CGSize(width: 400, height: 300), regionSize: CGSize(width: 300, height: 200))
        let large = ScreenshotAnnotationGeometry.pixelationBlock(imageSize: CGSize(width: 4000, height: 3000), regionSize: CGSize(width: 3000, height: 2000))
        XCTAssertGreaterThan(large, small)
        XCTAssertEqual(ScreenshotAnnotationGeometry.pixelationBlock(imageSize: CGSize(width: 4000, height: 3000), regionSize: CGSize(width: 10, height: 6)), 10)
    }

    func testTextStaysInsideTheImageEvenWhenLongAndAtTheEdge() throws {
        let width = 200, height = 100
        let base = solidImage(width: width, height: height, gray: 0.5)
        let text = ScreenshotAnnotation(kind: .text, points: [CGPoint(x: 0.95, y: 0.95)], color: .white, widthFraction: 0.008,
                                        text: "Bu çok uzun bir metin satırı ve taşmamalı çünkü görüntü genişliğinden çok daha fazla yer kaplar", textSize: .large)
        let layout = ScreenshotAnnotationGeometry.textLayout(for: text, imageSize: CGSize(width: width, height: height))
        XCTAssertGreaterThanOrEqual(layout.rect.minX, 0)
        XCTAssertGreaterThanOrEqual(layout.rect.minY, 0)
        XCTAssertLessThanOrEqual(layout.rect.maxX, CGFloat(width) + 0.001)
        XCTAssertLessThanOrEqual(layout.rect.maxY, CGFloat(height) + 0.001)
        let fullSize = ScreenshotAnnotationGeometry.textLayout(
            for: ScreenshotAnnotation(kind: .text, points: [.zero], color: .white, widthFraction: 0.008, text: "A", textSize: .large),
            imageSize: CGSize(width: width, height: height)).fontSize
        XCTAssertLessThan(layout.fontSize, fullSize, "A long line must shrink to fit")

        let before = rgba(base)
        let after = rgba(try ScreenshotAnnotationRenderer.render(base: base, annotations: [text]))
        var minX = width, minY = height, maxX = -1, maxY = -1
        for y in 0..<height { for x in 0..<width {
            let i = (y * width + x) * 4
            if Array(after[i..<(i + 4)]) != Array(before[i..<(i + 4)]) {
                minX = min(minX, x); maxX = max(maxX, x); minY = min(minY, y); maxY = max(maxY, y)
            }
        } }
        XCTAssertGreaterThan(maxX, minX, "Text drew nothing")
        let box = layout.rect.insetBy(dx: -2, dy: -2)
        XCTAssertTrue(box.contains(CGPoint(x: minX, y: minY)) && box.contains(CGPoint(x: maxX, y: maxY)),
                      "Ink \(minX),\(minY)-\(maxX),\(maxY) outside \(layout.rect)")
    }

    func testTextUsesAContrastingOutline() {
        XCTAssertEqual(ScreenshotAnnotationGeometry.contrastingColor(for: .white), .black)
        XCTAssertEqual(ScreenshotAnnotationGeometry.contrastingColor(for: .systemBlue), .white)
        XCTAssertEqual(ScreenshotAnnotationGeometry.contrastingColor(for: .systemYellow), .black)
    }

    func testEmptyTextDrawsNothing() throws {
        let base = solidImage(width: 60, height: 40)
        let empty = ScreenshotAnnotation(kind: .text, points: [CGPoint(x: 0.2, y: 0.2)], color: .red, widthFraction: 0.008)
        XCTAssertEqual(rgba(try ScreenshotAnnotationRenderer.render(base: base, annotations: [empty])), rgba(base))
    }

    func testInvalidAnnotationsThrow() {
        let base = solidImage(width: 20, height: 20)
        let bad = ScreenshotAnnotation(kind: .arrow, points: [CGPoint(x: CGFloat.nan, y: 0), CGPoint(x: 1, y: 1)], color: .red, widthFraction: 0.01)
        XCTAssertThrowsError(try ScreenshotAnnotationRenderer.render(base: base, annotations: [bad]))
    }

    // MARK: History

    func testHistoryUndoRedoAndRedoClearedByNewEdit() {
        let a = ScreenshotAnnotation(kind: .step, points: [CGPoint(x: 0.1, y: 0.1)], color: .red, widthFraction: 0.008)
        let b = ScreenshotAnnotation(kind: .step, points: [CGPoint(x: 0.2, y: 0.2)], color: .red, widthFraction: 0.008, number: 2)
        var history = ScreenshotAnnotationHistory()
        history.record([a])
        history.record([a, b])
        XCTAssertTrue(history.canUndo)
        XCTAssertTrue(history.undo())
        XCTAssertEqual(history.current, [a])
        XCTAssertTrue(history.canRedo)
        XCTAssertTrue(history.redo())
        XCTAssertEqual(history.current, [a, b])
        history.undo(); history.undo()
        XCTAssertEqual(history.current, [])
        XCTAssertFalse(history.undo())
        history.record([b])
        XCTAssertFalse(history.canRedo)
        history.record([b])  // identical state is not a new step
        XCTAssertEqual(history.undoStack.count, 1)
    }

    func testHistoryGestureIsOneUndoStep() {
        var history = ScreenshotAnnotationHistory()
        let a = ScreenshotAnnotation(kind: .freehand, points: [.zero], color: .red, widthFraction: 0.008)
        history.beginGesture()
        history.update([a])
        var grown = a
        grown.points.append(CGPoint(x: 0.5, y: 0.5))
        history.update([grown])
        history.endGesture()
        XCTAssertEqual(history.undoStack.count, 1)
        history.undo()
        XCTAssertEqual(history.current, [])
        history.redo()
        XCTAssertEqual(history.current, [grown])
        history.beginGesture()
        history.update([])
        history.cancelGesture()
        XCTAssertEqual(history.current, [grown])
    }

    // MARK: Editor behaviour

    @MainActor
    private func editor() -> ScreenshotAnnotationEditor {
        let image = NSImage(cgImage: solidImage(width: 400, height: 300), size: .zero)
        return ScreenshotAnnotationEditor(image: image)
    }

    @MainActor
    func testDrawingAnArrowUndoRedoAndClickOnlyDrawsNothing() {
        let editor = editor()
        editor.selectTool(.arrow)
        editor.pointerDown(at: CGPoint(x: 0.1, y: 0.1))
        editor.pointerDragged(to: CGPoint(x: 0.8, y: 0.6))
        editor.pointerUp()
        XCTAssertEqual(editor.annotations.count, 1)
        XCTAssertEqual(editor.annotations[0].kind, .arrow)
        XCTAssertEqual(editor.annotations[0].points[1], CGPoint(x: 0.8, y: 0.6))
        editor.undo()
        XCTAssertTrue(editor.annotations.isEmpty)
        editor.redo()
        XCTAssertEqual(editor.annotations.count, 1)

        editor.pointerDown(at: CGPoint(x: 0.5, y: 0.9))
        editor.pointerUp()
        XCTAssertEqual(editor.annotations.count, 1, "A click without a drag must not leave a zero-size arrow")
        XCTAssertEqual(editor.history.undoStack.count, 1)
    }

    @MainActor
    func testFreehandStrokeIsOneUndoStep() {
        let editor = editor()
        editor.selectTool(.freehand)
        editor.pointerDown(at: CGPoint(x: 0.1, y: 0.1))
        for i in 1...5 { editor.pointerDragged(to: CGPoint(x: 0.1 + Double(i) * 0.1, y: 0.3)) }
        editor.pointerUp()
        XCTAssertEqual(editor.annotations.count, 1)
        XCTAssertEqual(editor.annotations[0].points.count, 6)
        editor.undo()
        XCTAssertTrue(editor.annotations.isEmpty)
    }

    @MainActor
    func testSelectMoveResizeAndDelete() {
        let editor = editor()
        editor.selectTool(.rectangle)
        editor.pointerDown(at: CGPoint(x: 0.2, y: 0.2))
        editor.pointerDragged(to: CGPoint(x: 0.5, y: 0.5))
        editor.pointerUp()
        XCTAssertNotNil(editor.selection)

        // Resize with the bottom-right handle while the rectangle tool is still active.
        editor.pointerDown(at: CGPoint(x: 0.5, y: 0.5))
        editor.pointerDragged(to: CGPoint(x: 0.7, y: 0.6))
        editor.pointerUp()
        let resized = editor.annotations[0].normalizedRect!
        XCTAssertEqual(resized.minX, 0.2, accuracy: 0.001)
        XCTAssertEqual(resized.minY, 0.2, accuracy: 0.001)
        XCTAssertEqual(resized.width, 0.5, accuracy: 0.001)
        XCTAssertEqual(resized.height, 0.4, accuracy: 0.001)
        XCTAssertEqual(editor.annotations.count, 1)

        // Move by dragging the border with the select tool.
        editor.selectTool(.select)
        editor.pointerDown(at: CGPoint(x: 0.45, y: 0.2))
        editor.pointerDragged(to: CGPoint(x: 0.55, y: 0.3))
        editor.pointerUp()
        let moved = editor.annotations[0].normalizedRect!
        XCTAssertEqual(moved.minX, 0.3, accuracy: 0.001)
        XCTAssertEqual(moved.minY, 0.3, accuracy: 0.001)
        XCTAssertEqual(moved.width, 0.5, accuracy: 0.001)

        editor.undo()
        XCTAssertEqual(editor.annotations[0].normalizedRect?.minX ?? 0, 0.2, accuracy: 0.001)
        editor.redo()
        editor.deleteSelection()
        XCTAssertTrue(editor.annotations.isEmpty)
        XCTAssertNil(editor.selection)
        editor.undo()
        XCTAssertEqual(editor.annotations.count, 1)
    }

    @MainActor
    func testMovingNeverLeavesTheImage() {
        let editor = editor()
        editor.selectTool(.rectangle)
        editor.pointerDown(at: CGPoint(x: 0.6, y: 0.6))
        editor.pointerDragged(to: CGPoint(x: 0.9, y: 0.9))
        editor.pointerUp()
        editor.selectTool(.select)
        editor.pointerDown(at: CGPoint(x: 0.75, y: 0.6))
        editor.pointerDragged(to: CGPoint(x: 5, y: 5))
        editor.pointerUp()
        let rect = editor.annotations[0].normalizedRect!
        XCTAssertLessThanOrEqual(rect.maxX, 1.0001)
        XCTAssertLessThanOrEqual(rect.maxY, 1.0001)
        XCTAssertEqual(rect.width, 0.3, accuracy: 0.001)
    }

    @MainActor
    func testTextToolEditsInPlaceAndEmptyTextVanishes() {
        let editor = editor()
        editor.selectTool(.text)
        editor.setTextSize(.large)
        editor.pointerDown(at: CGPoint(x: 0.2, y: 0.3))
        editor.pointerUp()
        let id = editor.editingTextID
        XCTAssertNotNil(id)
        editor.updateEditingText("Merhaba")
        editor.commitTextEditing()
        XCTAssertNil(editor.editingTextID)
        XCTAssertEqual(editor.annotations.map(\.text), ["Merhaba"])
        XCTAssertEqual(editor.annotations[0].textSize, .large)
        XCTAssertEqual(editor.history.undoStack.count, 1)

        // Clicking the same text with the text tool edits it, not a new one.
        editor.pointerDown(at: CGPoint(x: 0.21, y: 0.31))
        editor.pointerUp()
        XCTAssertEqual(editor.editingTextID, id)
        editor.updateEditingText("")
        editor.commitTextEditing()
        XCTAssertTrue(editor.annotations.isEmpty)

        let stepsBefore = editor.history.undoStack.count
        editor.pointerDown(at: CGPoint(x: 0.6, y: 0.6))
        editor.commitTextEditing()
        XCTAssertTrue(editor.annotations.isEmpty)
        XCTAssertEqual(editor.history.undoStack.count, stepsBefore, "Abandoned empty text leaves no history entry")
    }

    @MainActor
    func testStepNumbersCountUp() {
        let editor = editor()
        editor.selectTool(.step)
        for x in [0.2, 0.4, 0.6] {
            editor.pointerDown(at: CGPoint(x: x, y: 0.5))
            editor.pointerUp()
        }
        XCTAssertEqual(editor.annotations.map(\.number), [1, 2, 3])
    }

    @MainActor
    func testColorAndWidthApplyToSelectionWithHistory() {
        let editor = editor()
        editor.selectTool(.arrow)
        editor.pointerDown(at: CGPoint(x: 0.1, y: 0.1))
        editor.pointerDragged(to: CGPoint(x: 0.8, y: 0.6))
        editor.pointerUp()
        editor.setColor(.blue)
        editor.setWidthFraction(0.014)
        XCTAssertEqual(editor.annotations[0].color, .blue)
        XCTAssertEqual(editor.annotations[0].widthFraction, 0.014, accuracy: 0.0001)
        editor.undo()
        editor.undo()
        XCTAssertEqual(editor.annotations[0].color, .red)
    }

    @MainActor
    func testToolShortcuts() {
        XCTAssertEqual(ScreenshotAnnotationTool.tool(forKey: "p"), .freehand)
        XCTAssertEqual(ScreenshotAnnotationTool.tool(forKey: "A"), .arrow)
        XCTAssertEqual(ScreenshotAnnotationTool.tool(forKey: "r"), .rectangle)
        XCTAssertEqual(ScreenshotAnnotationTool.tool(forKey: "t"), .text)
        XCTAssertEqual(ScreenshotAnnotationTool.tool(forKey: "b"), .blur)
        XCTAssertEqual(ScreenshotAnnotationTool.tool(forKey: "n"), .step)
        XCTAssertNil(ScreenshotAnnotationTool.tool(forKey: "q"))
    }

    @MainActor
    func testPreviewImageUsesTheSameRendererAsTheSavedFile() throws {
        let editor = editor()
        editor.selectTool(.rectangle)
        editor.pointerDown(at: CGPoint(x: 0.2, y: 0.2))
        editor.pointerDragged(to: CGPoint(x: 0.6, y: 0.6))
        editor.pointerUp()
        let preview = try XCTUnwrap(editor.previewImage())
        let saved = try ScreenshotAnnotationService.render(image: editor.image, annotations: editor.annotations)
        XCTAssertEqual(preview.width, saved.pixelsWide)
        XCTAssertEqual(rgba(preview), rgba(try XCTUnwrap(saved.cgImage)))
    }

    // MARK: Toolbar rendering

    @MainActor
    func testToolbarFitsWithoutOverflowAtMinimumAndDefaultWidths() throws {
        for width in [480.0, 760.0] {
            for state in ["plain", "text", "saved"] {
                let editor = editor()
                editor.selectTool(state == "text" ? .text : .freehand)
                if state == "saved" {
                    editor.setAnnotations([ScreenshotAnnotation(kind: .step, points: [CGPoint(x: 0.5, y: 0.5)], color: .red, widthFraction: 0.008)])
                    editor.savedName = "Yakalama çok uzun dosya adı — 日本語 — 2026-11-05 12.00.00-İşaretli.png"
                }
                let toolbar = ScreenshotAnnotationToolbar(editor: editor, isSaving: false, onSave: { _ in })
                let size = NSSize(width: width, height: 150)
                let rendered = try renderTestBitmap(AnyView(toolbar.frame(width: size.width, height: size.height, alignment: .top)),
                                                    size: size, scale: 2)
                XCTAssertTrue(hasInk(rendered), "Toolbar empty at \(width) \(state)")
                // Nothing may touch the left or right edge; the toolbar keeps a margin around its glass.
                XCTAssertTrue(sideEdgesAreClear(rendered, margin: 6), "Toolbar overflows at width \(width), state \(state)")
            }
        }
    }
}

private func sideEdgesAreClear(_ rep: NSBitmapImageRep, margin: Int) -> Bool {
    let scale = max(1, rep.pixelsWide / max(1, Int(rep.size.width)))
    let m = margin * scale
    for x in 0..<rep.pixelsWide where x < m || x >= rep.pixelsWide - m {
        for y in 0..<rep.pixelsHigh where (rep.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.02 { return false }
    }
    return true
}
