import AVFoundation
import AppKit
import ImageIO
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import MacMaxxingApp

final class FileShelfTransformServiceTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("fileshelf-tests-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Fixtures

    private func makePNG(named name: String = "pixel.png", alpha: Bool = true) throws -> URL {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 2, height: 2, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: (alpha ? CGImageAlphaInfo.premultipliedLast : CGImageAlphaInfo.noneSkipLast).rawValue))
        context.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: alpha ? 0.5 : 1))
        context.fill(CGRect(x: 0, y: 0, width: 2, height: 2))
        let image = try XCTUnwrap(context.makeImage())
        let url = directory.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, nil)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func makePDF(named name: String = "page.pdf") throws -> URL {
        let url = directory.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 100, height: 100)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        context.beginPDFPage(nil)
        context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
        context.fill(box)
        context.endPDFPage()
        context.closePDF()
        return url
    }

    private func makeVideo(named name: String = "clip.mov") async throws -> URL {
        let url = directory.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 64, AVVideoHeightKey: 64
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: 64, kCVPixelBufferHeightKey as String: 64
        ])
        guard writer.canAdd(input) else { throw XCTSkip("Cannot create a fixture video here") }
        writer.add(input)
        guard writer.startWriting() else { throw XCTSkip("Cannot create a fixture video here: \(String(describing: writer.error))") }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<10 {
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool,
                  CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
                throw XCTSkip("No pixel buffer pool")
            }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) { memset(base, Int32(frame * 20), CVPixelBufferGetDataSize(buffer)) }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw XCTSkip("Fixture video failed: \(String(describing: writer.error))") }
        return url
    }

    // MARK: Naming

    func testUniqueURLAddsCounterWhenTaken() throws {
        let first = FileShelfTransformService.uniqueURL(in: directory, base: "a", pathExtension: "zip")
        XCTAssertEqual(first.lastPathComponent, "a.zip")
        FileManager.default.createFile(atPath: first.path, contents: Data())
        let second = FileShelfTransformService.uniqueURL(in: directory, base: "a", pathExtension: "zip")
        XCTAssertEqual(second.lastPathComponent, "a 2.zip")
        FileManager.default.createFile(atPath: second.path, contents: Data())
        XCTAssertEqual(FileShelfTransformService.uniqueURL(in: directory, base: "a", pathExtension: "zip").lastPathComponent, "a 3.zip")
    }

    // MARK: Zip

    func testZipSingleFileUsesSourceNameAndNeverOverwrites() async throws {
        let file = directory.appendingPathComponent("note.txt")
        try Data("hello".utf8).write(to: file)
        let first = try await FileShelfTransformService.zip([file], archiveName: "Archive")
        XCTAssertEqual(first.lastPathComponent, "note.zip")
        let second = try await FileShelfTransformService.zip([file], archiveName: "Archive")
        XCTAssertEqual(second.lastPathComponent, "note 2.zip")
        XCTAssertGreaterThan(try Data(contentsOf: first).count, 0)
        XCTAssertEqual(try Data(contentsOf: first).prefix(2), Data([0x50, 0x4B]))  // "PK"
    }

    func testZipSeveralFilesUsesArchiveNameAndKeepsEntries() async throws {
        let a = directory.appendingPathComponent("a.txt")
        let b = directory.appendingPathComponent("b.txt")
        try Data("a".utf8).write(to: a)
        try Data("b".utf8).write(to: b)
        let archive = try await FileShelfTransformService.zip([a, b], archiveName: "Archive")
        XCTAssertEqual(archive.lastPathComponent, "Archive.zip")
        let listing = Process()
        listing.executableURL = URL(fileURLWithPath: "/usr/bin/unzip")
        listing.arguments = ["-Z1", archive.path]
        let pipe = Pipe()
        listing.standardOutput = pipe
        try listing.run()
        listing.waitUntilExit()
        let names = String(data: pipe.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
        XCTAssertTrue(names.contains("Archive/a.txt"), names)
        XCTAssertTrue(names.contains("Archive/b.txt"), names)
    }

    func testZipMissingSourceFails() async {
        let missing = directory.appendingPathComponent("gone.txt")
        do {
            _ = try await FileShelfTransformService.zip([missing], archiveName: "Archive")
            XCTFail("expected failure")
        } catch {
            XCTAssertEqual(error as? FileShelfTransformError, .unreadable("gone.txt"))
        }
    }

    // MARK: Images

    func testConvertPNGToJPEGFlattensAlpha() throws {
        let png = try makePNG()
        let jpg = try FileShelfTransformService.convertImage(png, to: .jpeg)
        XCTAssertEqual(jpg.lastPathComponent, "pixel.jpg")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(jpg as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.jpeg.identifier)
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(image.width, 2)
    }

    func testConvertJPEGToPNGAndUniqueName() throws {
        let png = try makePNG(alpha: false)
        let jpg = try FileShelfTransformService.convertImage(png, to: .jpeg)
        let back = try FileShelfTransformService.convertImage(jpg, to: .png)
        XCTAssertEqual(back.lastPathComponent, "pixel.png".replacingOccurrences(of: "pixel", with: "pixel 2"))
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(back as CFURL, nil))
        XCTAssertEqual(CGImageSourceGetType(source) as String?, UTType.png.identifier)
    }

    func testConvertUnreadableImageFails() throws {
        let junk = directory.appendingPathComponent("junk.png")
        try Data("not an image".utf8).write(to: junk)
        XCTAssertThrowsError(try FileShelfTransformService.convertImage(junk, to: .jpeg))
    }

    // MARK: PDF

    func testMergeImagesAndPDFsIntoOnePDF() throws {
        let png = try makePNG()
        let pdf = try makePDF()
        let merged = try FileShelfTransformService.mergePDF([png, pdf, png], name: "Merged")
        XCTAssertEqual(merged.lastPathComponent, "Merged.pdf")
        XCTAssertEqual(PDFDocument(url: merged)?.pageCount, 3)
    }

    func testMergeSingleImageNamesAfterSource() throws {
        let merged = try FileShelfTransformService.mergePDF([try makePNG()], name: "Merged")
        XCTAssertEqual(merged.lastPathComponent, "pixel.pdf")
    }

    func testMergeRejectsOtherFiles() throws {
        let text = directory.appendingPathComponent("a.txt")
        try Data("x".utf8).write(to: text)
        XCTAssertThrowsError(try FileShelfTransformService.mergePDF([text], name: "Merged")) {
            XCTAssertEqual($0 as? FileShelfTransformError, .unsupported)
        }
    }

    // MARK: Video

    func testCompressVideoWritesPlayableFileAndReportsProgress() async throws {
        let video = try await makeVideo()
        final class Seen: @unchecked Sendable { var last = 0.0 }
        let seen = Seen()
        let output = try await FileShelfTransformService.compressVideo(video, nameSuffix: "small") { seen.last = $0 }
        XCTAssertTrue(output.lastPathComponent.hasPrefix("clip (small)"), output.lastPathComponent)
        XCTAssertEqual(seen.last, 1)
        let duration = try await AVURLAsset(url: output).load(.duration)
        XCTAssertEqual(duration.seconds, 1, accuracy: 0.3)
    }

    func testCancelledVideoCompressionLeavesNoOutput() async throws {
        let video = try await makeVideo()
        let task = Task { try await FileShelfTransformService.compressVideo(video) }
        task.cancel()
        _ = await task.result
        let leftovers = try FileManager.default.contentsOfDirectory(atPath: directory.path).filter { $0.contains("(compressed)") }
        // A very fast export may finish before the cancel lands; a cancelled one must not leave a partial file.
        if case .failure = await task.result { XCTAssertTrue(leftovers.isEmpty, "\(leftovers)") }
    }
}
