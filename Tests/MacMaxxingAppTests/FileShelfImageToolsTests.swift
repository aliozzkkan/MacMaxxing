import AppKit
import ImageIO
import MacMaxxingCore
import UniformTypeIdentifiers
import XCTest
@testable import MacMaxxingApp

/// HEIC/TIFF targets, resize, background removal, the new tray actions and the "Az önce eklendi" state.
@MainActor
final class FileShelfImageToolsTests: LocalizedTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("fileshelf-f1-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
        try super.tearDownWithError()
    }

    // MARK: Fixtures

    private func makeImage(
        width: Int, height: Int, type: UTType = .png, name: String, orientation: Int? = nil,
        colorSpace: CGColorSpace = CGColorSpaceCreateDeviceRGB()
    ) throws -> URL {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0, space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.9, green: 0.2, blue: 0.2, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.setFillColor(CGColor(red: 0.1, green: 0.3, blue: 0.9, alpha: 1))
        context.fillEllipse(in: CGRect(x: width / 4, y: height / 4, width: width / 2, height: height / 2))
        let image = try XCTUnwrap(context.makeImage())
        let url = directory.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        var properties: [CFString: Any] = [:]
        if let orientation { properties[kCGImagePropertyOrientation] = orientation }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func info(_ url: URL) throws -> (type: String, width: Int, height: Int, orientation: Int?, hasAlpha: Bool, colorSpace: String?) {
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(url as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        let alpha: Bool
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: alpha = false
        default: alpha = true
        }
        return (
            CGImageSourceGetType(source) as String? ?? "",
            properties[kCGImagePropertyPixelWidth] as? Int ?? 0,
            properties[kCGImagePropertyPixelHeight] as? Int ?? 0,
            properties[kCGImagePropertyOrientation] as? Int,
            alpha,
            image.colorSpace?.name as String?
        )
    }

    // MARK: Convert

    func testConvertToTIFFWritesTIFF() throws {
        let png = try makeImage(width: 40, height: 20, name: "a.png")
        let output = try FileShelfTransformService.convertImage(png, to: .tiff)
        XCTAssertEqual(output.pathExtension, "tiff")
        let result = try info(output)
        XCTAssertEqual(result.type, UTType.tiff.identifier)
        XCTAssertEqual(result.width, 40)
        XCTAssertEqual(result.height, 20)
    }

    func testConvertToHEICWritesHEICWhenSupported() throws {
        try XCTSkipUnless(FileShelfImageFormat.heic.isWritable, "HEIC encoding is not available here")
        let png = try makeImage(width: 64, height: 32, name: "a.png")
        let output = try FileShelfTransformService.convertImage(png, to: .heic)
        XCTAssertEqual(output.pathExtension, "heic")
        XCTAssertEqual(try info(output).type, UTType.heic.identifier)
        XCTAssertEqual(try info(output).width, 64)
    }

    // MARK: Resize

    func testResizeLimitsLongestEdgeAndKeepsFormat() throws {
        let jpeg = try makeImage(width: 3000, height: 1500, type: .jpeg, name: "big.jpg")
        let output = try FileShelfTransformService.resizeImage(jpeg, maxEdge: 1280)
        XCTAssertEqual(output.lastPathComponent, "big-1280px.jpg")
        let result = try info(output)
        XCTAssertEqual(result.type, UTType.jpeg.identifier)
        XCTAssertEqual(result.width, 1280)
        XCTAssertEqual(result.height, 640)
    }

    func testResizeNeverUpscales() throws {
        let png = try makeImage(width: 300, height: 200, name: "small.png")
        let output = try FileShelfTransformService.resizeImage(png, maxEdge: 2048)
        let result = try info(output)
        XCTAssertEqual(result.width, 300)
        XCTAssertEqual(result.height, 200)
        XCTAssertEqual(result.type, UTType.png.identifier)
    }

    func testResizeAppliesOrientationToPixelsAndResetsTag() throws {
        // Stored 400×200 with orientation 6 (rotated 90°): displayed 200×400.
        let jpeg = try makeImage(width: 400, height: 200, type: .jpeg, name: "rot.jpg", orientation: 6)
        let output = try FileShelfTransformService.resizeImage(jpeg, maxEdge: 100)
        let result = try info(output)
        XCTAssertEqual(result.width, 50)
        XCTAssertEqual(result.height, 100)
        XCTAssertTrue(result.orientation == nil || result.orientation == 1, "orientation tag \(String(describing: result.orientation))")
    }

    func testResizeKeepsColorProfile() throws {
        let p3 = try XCTUnwrap(CGColorSpace(name: CGColorSpace.displayP3))
        let png = try makeImage(width: 800, height: 400, name: "p3.png", colorSpace: p3)
        let output = try FileShelfTransformService.resizeImage(png, maxEdge: 400)
        XCTAssertEqual(try info(output).colorSpace, CGColorSpace.displayP3 as String)
    }

    func testResizeUnwritableFormatFallsBackToPNG() throws {
        // GIF keeps only one frame, so it is written as PNG.
        let gif = try makeImage(width: 100, height: 100, type: .gif, name: "anim.gif")
        let output = try FileShelfTransformService.resizeImage(gif, maxEdge: 50)
        XCTAssertEqual(output.pathExtension, "png")
        XCTAssertEqual(try info(output).type, UTType.png.identifier)
    }

    func testResizeRejectsNonImages() throws {
        let text = directory.appendingPathComponent("a.txt")
        try Data("x".utf8).write(to: text)
        XCTAssertThrowsError(try FileShelfTransformService.resizeImage(text, maxEdge: 640))
    }

    // MARK: Background removal

    func testRemoveBackgroundReturnsAlphaPNGOrNoSubjectError() throws {
        let source = try makeImage(width: 600, height: 600, name: "subject.png")
        do {
            let output = try FileShelfTransformService.removeBackground(source)
            XCTAssertEqual(output.lastPathComponent, "subject-arka-plansiz.png")
            let result = try info(output)
            XCTAssertEqual(result.type, UTType.png.identifier)
            XCTAssertTrue(result.hasAlpha)
        } catch let error as FileShelfTransformError {
            // Vision found no subject (or is unavailable here): a clear error, no output file.
            XCTAssertTrue(error == .noSubject || { if case .failed = error { return true } else { return false } }(), "\(error)")
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent("subject-arka-plansiz.png").path))
        }
    }

    func testNoSubjectErrorHasAReadableMessage() {
        XCTAssertFalse((FileShelfTransformError.noSubject.errorDescription ?? "").isEmpty)
    }

    func testRemoveBackgroundRejectsNonImages() throws {
        let text = directory.appendingPathComponent("a.txt")
        try Data("x".utf8).write(to: text)
        XCTAssertThrowsError(try FileShelfTransformService.removeBackground(text))
    }

    // MARK: Tray actions

    private func item(_ name: String) -> FileShelfItem {
        FileShelfItem(name: name, path: "/Users/test/\(name)")
    }

    func testNewActionsApplyToImagesOnly() {
        let image = [item("a.png")]
        let video = [item("a.mov")]
        let pdf = [item("a.pdf")]
        let imageActions: [FileShelfTrayAction] = [.toHEIC, .toTIFF, .resizeLarge, .resizeMedium, .resizeSmall, .removeBackground]
        for action in imageActions {
            XCTAssertTrue(action.isApplicable(to: image), "\(action)")
            XCTAssertFalse(action.isApplicable(to: video), "\(action)")
            XCTAssertFalse(action.isApplicable(to: pdf), "\(action)")
            XCTAssertFalse(action.isApplicable(to: [FileShelfItem(name: "x", path: "https://x.com", kind: .link)]), "\(action)")
        }
    }

    func testResizeActionsCarryTheirTargets() {
        XCTAssertEqual(FileShelfTrayAction.resizeActions.compactMap(\.resizeTarget?.rawValue), [2048, 1280, 640])
        XCTAssertEqual(FileShelfTrayAction.resizeSmall.call.method, "resizeImage")
        XCTAssertEqual(FileShelfTrayAction.resizeSmall.call.extra["maxEdge"]?.doubleValue, 640)
        XCTAssertEqual(FileShelfTrayAction.toHEIC.call.extra["format"]?.stringValue, "heic")
        XCTAssertEqual(FileShelfTrayAction.toTIFF.call.extra["format"]?.stringValue, "tiff")
        XCTAssertEqual(FileShelfTrayAction.removeBackground.call.method, "removeBackground")
    }

    func testPerformResizesSeveralFilesAndSkipsOthers() async throws {
        let a = try makeImage(width: 800, height: 400, name: "a.png")
        let b = try makeImage(width: 400, height: 800, name: "b.png")
        let text = directory.appendingPathComponent("c.txt")
        try Data("x".utf8).write(to: text)
        let outputs = try await FileShelfTrayAction.resizeSmall.perform(
            on: [a, b, text], archiveName: "A", compressedSuffix: "s", mergedName: "M")
        XCTAssertEqual(outputs.count, 2)
        XCTAssertEqual(try info(outputs[0]).width, 640)
        XCTAssertEqual(try info(outputs[1]).height, 640)
        do {
            _ = try await FileShelfTrayAction.toTIFF.perform(on: [text], archiveName: "A", compressedSuffix: "s", mergedName: "M")
            XCTFail("expected nothingToDo")
        } catch {
            XCTAssertEqual(error as? FileShelfTransformError, .nothingToDo)
        }
    }

    // MARK: Suggestions for freshly dropped items

    func testSuggestionsAreCappedAndRelevant() {
        let images = [item("a.png"), item("b.png")]
        let suggested = FileShelfTrayAction.suggestions(for: images)
        XCTAssertLessThanOrEqual(suggested.count, 4)
        XCTAssertEqual(suggested.first, .removeBackground)
        XCTAssertTrue(suggested.allSatisfy { $0.isApplicable(to: images) })

        let video = FileShelfTrayAction.suggestions(for: [item("a.mov")])
        XCTAssertEqual(video.first, .compressVideo)
        XCTAssertFalse(video.contains(.removeBackground))

        XCTAssertTrue(FileShelfTrayAction.suggestions(for: [FileShelfItem(name: "x", path: "https://x.com", kind: .link)]).isEmpty)
        XCTAssertEqual(FileShelfTrayAction.suggestions(for: images, limit: 2).count, 2)
        // A lone JPEG is not offered "JPG".
        XCTAssertFalse(FileShelfTrayAction.suggestions(for: [item("a.jpg")]).contains(.toJPEG))
    }

    func testPDFPairSuggestsMerge() {
        let pair = [item("a.pdf"), item("b.pdf")]
        XCTAssertTrue(FileShelfTrayAction.suggestions(for: pair).contains(.mergePDF))
        XCTAssertFalse(FileShelfTrayAction.suggestions(for: [item("a.pdf")]).contains(.mergePDF))
    }

    // MARK: Recent strip state

    private func makeModel() -> IslandModel {
        IslandModel(dataSource: IslandDataSource(
            readMedia: { nil }, readCalendar: { CalendarSnapshot(status: .unavailable, events: []) },
            sendCommand: { _, _ in }, seek: { _, _ in }
        ))
    }

    func testDroppedFilesShowUntilDismissed() {
        let model = makeModel()
        let items = [item("a.png"), item("b.zip")]
        model.setShelfItems(items)
        XCTAssertTrue(model.recentShelfItems.isEmpty, "programmatic changes do not open the strip")
        model.noteDroppedShelfFiles([URL(fileURLWithPath: "/Users/test/a.png")])
        XCTAssertEqual(model.recentShelfItems.map(\.name), ["a.png"])
        model.dismissRecentShelf()
        XCTAssertTrue(model.recentShelfItems.isEmpty)
        model.noteDroppedShelfFiles([URL(string: "https://example.com")!])
        XCTAssertTrue(model.recentShelfItems.isEmpty, "non-file URLs are ignored")
    }

    func testRecentStripExpires() async throws {
        let model = makeModel()
        model.recentShelfDuration = .milliseconds(40)
        model.setShelfItems([item("a.png")])
        model.noteDroppedShelfFiles([URL(fileURLWithPath: "/Users/test/a.png")])
        XCTAssertFalse(model.recentShelfItems.isEmpty)
        try await Task.sleep(for: .milliseconds(300))
        XCTAssertTrue(model.recentShelfItems.isEmpty)
    }

    func testNewerDropRestartsTheTimer() async throws {
        let model = makeModel()
        // Wide margins (±800 ms) so a slow CI runner oversleeping cannot flip the outcome:
        // the first timer would fire at 2.0 s, the restarted one at 3.2 s; we look at 2.4 s.
        model.recentShelfDuration = .seconds(2)
        model.setShelfItems([item("a.png"), item("b.png")])
        model.noteDroppedShelfFiles([URL(fileURLWithPath: "/Users/test/a.png")])
        try await Task.sleep(for: .milliseconds(1200))
        model.noteDroppedShelfFiles([URL(fileURLWithPath: "/Users/test/b.png")])
        try await Task.sleep(for: .milliseconds(1200))
        XCTAssertEqual(model.recentShelfItems.map(\.name), ["b.png"], "the first timer must not close the second strip")
    }
}
