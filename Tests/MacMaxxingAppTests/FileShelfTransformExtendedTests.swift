import AVFoundation
import AppKit
import ImageIO
import MacMaxxingCore
import PDFKit
import UniformTypeIdentifiers
import XCTest
@testable import MacMaxxingApp

final class FileShelfTransformExtendedTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("fileshelf-ext-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: directory)
    }

    // MARK: Fixtures

    /// 160×90 H.264 movie of `frames` frames at 10 fps (no audio).
    private func makeSilentVideo(named name: String, frames: Int = 15) async throws -> URL {
        let url = directory.appendingPathComponent(name)
        let writer = try AVAssetWriter(outputURL: url, fileType: .mov)
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: [
            AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 160, AVVideoHeightKey: 90
        ])
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: input, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32ARGB,
            kCVPixelBufferWidthKey as String: 160, kCVPixelBufferHeightKey as String: 90
        ])
        guard writer.canAdd(input) else { throw XCTSkip("Cannot create a fixture video here") }
        writer.add(input)
        guard writer.startWriting() else { throw XCTSkip("Cannot create a fixture video here: \(String(describing: writer.error))") }
        writer.startSession(atSourceTime: .zero)
        for frame in 0..<frames {
            var buffer: CVPixelBuffer?
            guard let pool = adaptor.pixelBufferPool,
                  CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer) == kCVReturnSuccess, let buffer else {
                throw XCTSkip("No pixel buffer pool")
            }
            CVPixelBufferLockBaseAddress(buffer, [])
            if let base = CVPixelBufferGetBaseAddress(buffer) { memset(base, Int32((frame * 17) % 255), CVPixelBufferGetDataSize(buffer)) }
            CVPixelBufferUnlockBaseAddress(buffer, [])
            while !input.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(5)) }
            adaptor.append(buffer, withPresentationTime: CMTime(value: CMTimeValue(frame), timescale: 10))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else { throw XCTSkip("Fixture video failed: \(String(describing: writer.error))") }
        return url
    }

    /// 1.5 s of a 440 Hz tone as 16-bit WAV.
    private func makeWAV(named name: String = "tone.wav", seconds: Double = 1.5) throws -> URL {
        let url = directory.appendingPathComponent(name)
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatInt16, sampleRate: 44_100, channels: 1, interleaved: true))
        let frames = AVAudioFrameCount(seconds * 44_100)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames))
        buffer.frameLength = frames
        let samples = try XCTUnwrap(buffer.int16ChannelData)[0]
        for index in 0..<Int(frames) {
            samples[index] = Int16(sin(Double(index) * 2 * .pi * 440 / 44_100) * 8_000)
        }
        let file = try AVAudioFile(forWriting: url, settings: format.settings, commonFormat: .pcmFormatInt16, interleaved: true)
        try file.write(from: buffer)
        return url
    }

    /// The silent video muxed with the WAV (passthrough export of a composition).
    private func makeVideoWithAudio(named name: String = "talk.mov") async throws -> URL {
        let video = try await makeSilentVideo(named: "silent-\(name)")
        let audio = try makeWAV(named: "bed-\(name).wav")
        let composition = AVMutableComposition()
        let videoAsset = AVURLAsset(url: video)
        let audioAsset = AVURLAsset(url: audio)
        let duration = try await videoAsset.load(.duration)
        guard let videoTrack = try await videoAsset.loadTracks(withMediaType: .video).first,
              let audioTrack = try await audioAsset.loadTracks(withMediaType: .audio).first,
              let videoSlot = composition.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let audioSlot = composition.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            throw XCTSkip("Cannot build the fixture composition")
        }
        try videoSlot.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: videoTrack, at: .zero)
        try audioSlot.insertTimeRange(CMTimeRange(start: .zero, duration: duration), of: audioTrack, at: .zero)
        let url = directory.appendingPathComponent(name)
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality) else {
            throw XCTSkip("No export session")
        }
        try await session.export(to: url, as: .mov)
        return url
    }

    private func makeImage(named name: String, type: UTType, properties: [CFString: Any]?) throws -> URL {
        let context = try XCTUnwrap(CGContext(
            data: nil, width: 8, height: 4, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        context.setFillColor(CGColor(red: 0, green: 0.5, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 8, height: 4))
        let image = try XCTUnwrap(context.makeImage())
        let url = directory.appendingPathComponent(name)
        let destination = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
        CGImageDestinationAddImage(destination, image, properties as CFDictionary?)
        XCTAssertTrue(CGImageDestinationFinalize(destination))
        return url
    }

    private func makePDF(named name: String = "two.pdf", pages: Int = 2) throws -> URL {
        let url = directory.appendingPathComponent(name)
        var box = CGRect(x: 0, y: 0, width: 100, height: 100)
        let context = try XCTUnwrap(CGContext(url as CFURL, mediaBox: &box, nil))
        for _ in 0..<pages {
            context.beginPDFPage(nil)
            context.setFillColor(CGColor(red: 0, green: 0, blue: 1, alpha: 1))
            context.fill(box)
            context.endPDFPage()
        }
        context.closePDF()
        return url
    }

    private func seconds(of url: URL) async throws -> Double {
        try await AVURLAsset(url: url).load(.duration).seconds
    }

    // MARK: Audio

    func testExtractAudioFromVideoMakesReadableM4AWithSimilarDuration() async throws {
        let video = try await makeVideoWithAudio()
        let output = try await FileShelfTransformService.extractAudio(video)
        XCTAssertEqual(output.pathExtension, "m4a")
        XCTAssertEqual(output.deletingLastPathComponent().path, video.deletingLastPathComponent().path)
        let asset = AVURLAsset(url: output)
        let readable = try await asset.load(.isReadable)
        XCTAssertTrue(readable)
        let sourceDuration = try await seconds(of: video)
        let outputDuration = try await seconds(of: output)
        XCTAssertEqual(outputDuration, sourceDuration, accuracy: 0.3)
        // A second run never overwrites.
        let second = try await FileShelfTransformService.extractAudio(video)
        XCTAssertNotEqual(second, output)
    }

    func testExtractAudioRejectsVideoWithoutAudio() async throws {
        let video = try await makeSilentVideo(named: "mute.mov")
        do {
            _ = try await FileShelfTransformService.extractAudio(video)
            XCTFail("expected an error")
        } catch {
            XCTAssertEqual(error as? FileShelfTransformError, .unreadable("mute.mov"))
        }
    }

    func testWAVToM4AAndBackToWAV() async throws {
        let wav = try makeWAV()
        let m4a = try await FileShelfTransformService.extractAudio(wav)
        XCTAssertEqual(m4a.pathExtension, "m4a")
        let again = try await FileShelfTransformService.convertToWAV(m4a)
        XCTAssertEqual(again.pathExtension, "wav")
        let duration = try await seconds(of: again)
        XCTAssertEqual(duration, 1.5, accuracy: 0.2)
        XCTAssertEqual(Array(try Data(contentsOf: again).prefix(4)), Array("RIFF".utf8))
    }

    // MARK: GIF

    func testGIFHasSeveralFramesAndLoopsForever() async throws {
        let video = try await makeSilentVideo(named: "clip.mov")
        let gif = try await FileShelfTransformService.makeGIF(video)
        XCTAssertEqual(gif.pathExtension, "gif")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(gif as CFURL, nil))
        XCTAssertGreaterThanOrEqual(CGImageSourceGetCount(source), 2)
        let properties = CGImageSourceCopyProperties(source, nil) as? [CFString: Any]
        let loops = (properties?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFLoopCount] as? Int
        XCTAssertEqual(loops, 0)
        let frame = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let delay = (frame?[kCGImagePropertyGIFDictionary] as? [CFString: Any])?[kCGImagePropertyGIFDelayTime] as? Double
        XCTAssertEqual(try XCTUnwrap(delay), 0.1, accuracy: 0.001)
    }

    // MARK: Trim

    func testTrimVideoKeepsContainerAndShortensDuration() async throws {
        let video = try await makeSilentVideo(named: "long.mov", frames: 20)  // 2 s
        let output = try await FileShelfTransformService.trim(video, start: 0, end: 1)
        XCTAssertEqual(output.pathExtension, "mov")
        let duration = try await seconds(of: output)
        XCTAssertEqual(duration, 1, accuracy: 0.35)
    }

    func testTrimAudioToTheRequestedRange() async throws {
        let wav = try makeWAV(seconds: 2)
        let output = try await FileShelfTransformService.trim(wav, start: 0.5, end: 1.5)
        let duration = try await seconds(of: output)
        XCTAssertEqual(duration, 1, accuracy: 0.1)
    }

    func testTrimRejectsInvalidRanges() async throws {
        let wav = try makeWAV()
        for (start, end) in [(1.0, 0.5), (-1.0, 1.0), (0.0, 99.0), (1.0, 1.0)] {
            do {
                _ = try await FileShelfTransformService.trim(wav, start: start, end: end)
                XCTFail("expected an error for \(start)-\(end)")
            } catch {
                XCTAssertEqual(error as? FileShelfTransformError, .invalidRange)
            }
        }
    }

    func testTimeTextParsingAndRangeRule() {
        XCTAssertEqual(FileShelfTransformService.parseTimeText("90"), 90)
        XCTAssertEqual(FileShelfTransformService.parseTimeText("1:30"), 90)
        XCTAssertEqual(FileShelfTransformService.parseTimeText("01:02:03"), 3723)
        XCTAssertEqual(FileShelfTransformService.parseTimeText("12,5"), 12.5)
        XCTAssertNil(FileShelfTransformService.parseTimeText("abc"))
        XCTAssertNil(FileShelfTransformService.parseTimeText("-3"))
        XCTAssertNil(FileShelfTransformService.parseTimeText(""))
        XCTAssertEqual(FileShelfTransformService.timeText(75.5), "1:15.5")
        XCTAssertTrue(FileShelfTransformService.isValidTrimRange(start: 0, end: 10, duration: 10))
        XCTAssertFalse(FileShelfTransformService.isValidTrimRange(start: 5, end: 5, duration: 10))
        XCTAssertFalse(FileShelfTransformService.isValidTrimRange(start: 0, end: 11, duration: 10))
    }

    // MARK: MP4

    func testConvertToMP4ProducesReadableMP4() async throws {
        let video = try await makeSilentVideo(named: "movie.mov")
        let output = try await FileShelfTransformService.convertToMP4(video)
        XCTAssertEqual(output.pathExtension, "mp4")
        XCTAssertEqual(output.deletingPathExtension().lastPathComponent, "movie")
        let asset = AVURLAsset(url: output)
        let readable = try await asset.load(.isReadable)
        XCTAssertTrue(readable)
        let tracks = try await asset.loadTracks(withMediaType: .video)
        XCTAssertEqual(tracks.count, 1)
        XCTAssertTrue(FileShelfTransformService.isMP4Convertible(video))
        XCTAssertFalse(FileShelfTransformService.isMP4Convertible(output))
    }

    // MARK: Target size

    func testTargetBitrateMath() {
        // 8 MB over 60 s ≈ 1.06 Mbit/s in total; the audio takes 128 kbit/s of it.
        let bitrate = FileShelfTransformService.targetVideoBitrate(targetBytes: 8_000_000, duration: 60)
        XCTAssertEqual(bitrate, Int(8_000_000.0 * 8 * 0.97 / 60) - 128_000)
        XCTAssertLessThan(bitrate, 8_000_000 * 8 / 60)
        // The result never drops below the floor, and bad durations are safe.
        XCTAssertEqual(FileShelfTransformService.targetVideoBitrate(targetBytes: 8_000_000, duration: 100_000), 64_000)
        XCTAssertEqual(FileShelfTransformService.targetVideoBitrate(targetBytes: 8_000_000, duration: 0), 64_000)
        XCTAssertEqual(FileShelfTransformService.targetSizePresetsMB, [8, 25, 50, 100])
    }

    func testEncodedSizeShrinksOnlyWhenBitrateIsStarved() {
        let rich = FileShelfTransformService.encodedSize(width: 1920, height: 1080, videoBitrate: 20_000_000, frameRate: 30)
        XCTAssertEqual(rich.width, 1920)
        XCTAssertEqual(rich.height, 1080)
        let starved = FileShelfTransformService.encodedSize(width: 1920, height: 1080, videoBitrate: 500_000, frameRate: 30)
        XCTAssertLessThan(starved.width, 1920)
        XCTAssertEqual(starved.width % 2, 0)
        XCTAssertEqual(starved.height % 2, 0)
        XCTAssertEqual(Double(starved.width) / Double(starved.height), 16.0 / 9.0, accuracy: 0.05)
    }

    func testFFmpegTwoPassArguments() {
        let input = URL(fileURLWithPath: "/tmp/in.mov")
        let output = URL(fileURLWithPath: "/tmp/out.mp4")
        let passes = FileShelfTransformService.ffmpegTwoPassArguments(
            input: input, output: output, videoBitrate: 900_000, audioBitrate: 128_000, passLogPrefix: "/tmp/log")
        XCTAssertEqual(passes.count, 2)
        XCTAssertTrue(passes[0].contains("-an"))
        XCTAssertEqual(Array(passes[0].suffix(3)), ["-f", "null", "/dev/null"])
        XCTAssertEqual(passes[0][passes[0].firstIndex(of: "-pass")! + 1], "1")
        XCTAssertEqual(passes[1][passes[1].firstIndex(of: "-pass")! + 1], "2")
        for pass in passes {
            XCTAssertEqual(pass[pass.firstIndex(of: "-b:v")! + 1], "900000")
            XCTAssertEqual(pass[pass.firstIndex(of: "-passlogfile")! + 1], "/tmp/log")
            XCTAssertEqual(pass[pass.firstIndex(of: "-i")! + 1], "/tmp/in.mov")
        }
        XCTAssertEqual(passes[1].last, "/tmp/out.mp4")
        XCTAssertEqual(passes[1][passes[1].firstIndex(of: "-b:a")! + 1], "128000")
    }

    func testCompressToTargetSizeMeetsTheBudget() async throws {
        let video = try await makeSilentVideo(named: "big.mov", frames: 20)
        let result = try await FileShelfTransformService.compressToTargetSize(video, megabytes: 8)
        XCTAssertEqual(result.url.pathExtension, "mp4")
        XCTAssertEqual(result.targetBytes, 8_000_000)
        XCTAssertGreaterThan(result.bytes, 0)
        XCTAssertLessThanOrEqual(Double(result.bytes), Double(result.targetBytes) * 1.05)
        let asset = AVURLAsset(url: result.url)
        let readable = try await asset.load(.isReadable)
        XCTAssertTrue(readable)
    }

    // MARK: Metadata

    func testStripImageMetadataRemovesExifAndGPS() throws {
        let tagged = try makeImage(named: "photo.jpg", type: .jpeg, properties: [
            kCGImagePropertyExifDictionary: [kCGImagePropertyExifUserComment: "secret note",
                                             kCGImagePropertyExifDateTimeOriginal: "2026:01:02 03:04:05"],
            kCGImagePropertyGPSDictionary: [kCGImagePropertyGPSLatitude: 41.0, kCGImagePropertyGPSLatitudeRef: "N",
                                            kCGImagePropertyGPSLongitude: 29.0, kCGImagePropertyGPSLongitudeRef: "E"]
        ])
        // The fixture really carries the tags.
        let before = try XCTUnwrap(CGImageSourceCreateWithURL(tagged as CFURL, nil))
        let beforeProperties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(before, 0, nil) as? [CFString: Any])
        XCTAssertNotNil(beforeProperties[kCGImagePropertyGPSDictionary])
        XCTAssertEqual((beforeProperties[kCGImagePropertyExifDictionary] as? [CFString: Any])?[kCGImagePropertyExifUserComment] as? String, "secret note")

        let clean = try FileShelfTransformService.stripImageMetadata(tagged)
        XCTAssertEqual(clean.pathExtension, "jpg")
        XCTAssertNotEqual(clean, tagged)
        let after = try XCTUnwrap(CGImageSourceCreateWithURL(clean as CFURL, nil))
        let afterProperties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(after, 0, nil) as? [CFString: Any])
        XCTAssertNil(afterProperties[kCGImagePropertyGPSDictionary])
        let exif = afterProperties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        XCTAssertNil(exif?[kCGImagePropertyExifUserComment])
        XCTAssertNil(exif?[kCGImagePropertyExifDateTimeOriginal])
        XCTAssertEqual(afterProperties[kCGImagePropertyPixelWidth] as? Int, 8)
        // The original is untouched.
        XCTAssertTrue(FileManager.default.fileExists(atPath: tagged.path))
    }

    func testStripImageMetadataAppliesOrientation() throws {
        let rotated = try makeImage(named: "rot.jpg", type: .jpeg, properties: [kCGImagePropertyOrientation: 6])
        let clean = try FileShelfTransformService.stripImageMetadata(rotated)
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(clean as CFURL, nil))
        let properties = try XCTUnwrap(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
        // 8×4 rotated a quarter turn is 4×8 and no longer carries a rotation tag.
        XCTAssertEqual(properties[kCGImagePropertyPixelWidth] as? Int, 4)
        XCTAssertEqual(properties[kCGImagePropertyPixelHeight] as? Int, 8)
        XCTAssertNil(properties[kCGImagePropertyOrientation])
    }

    func testStripVideoMetadataKeepsPlayableVideo() async throws {
        let video = try await makeSilentVideo(named: "tagged.mov")
        let output = try await FileShelfTransformService.stripVideoMetadata(video)
        XCTAssertEqual(output.pathExtension, "mov")
        let asset = AVURLAsset(url: output)
        let readable = try await asset.load(.isReadable)
        XCTAssertTrue(readable)
        let metadata = try await asset.load(.metadata)
        XCTAssertTrue(metadata.isEmpty)
    }

    // MARK: PDF

    func testSplitPDFWritesOneFilePerPageInsideAFolder() throws {
        let pdf = try makePDF(pages: 3)
        let pages = try FileShelfTransformService.splitPDF(pdf)
        XCTAssertEqual(pages.count, 3)
        let folder = pages[0].deletingLastPathComponent()
        XCTAssertEqual(folder.deletingLastPathComponent().path, directory.path)
        XCTAssertTrue(pages.allSatisfy { $0.deletingLastPathComponent() == folder })
        for page in pages {
            XCTAssertEqual(PDFDocument(url: page)?.pageCount, 1)
        }
        // A second split gets a new folder instead of overwriting.
        let again = try FileShelfTransformService.splitPDF(pdf)
        XCTAssertNotEqual(again[0].deletingLastPathComponent(), folder)
    }

    func testSplitPDFNeedsMoreThanOnePage() throws {
        let single = try makePDF(named: "one.pdf", pages: 1)
        XCTAssertThrowsError(try FileShelfTransformService.splitPDF(single)) {
            XCTAssertEqual($0 as? FileShelfTransformError, .nothingToDo)
        }
    }

    // MARK: WebP

    func testWebPFormatAndWritabilityGate() throws {
        XCTAssertEqual(FileShelfImageFormat.webp.pathExtension, "webp")
        XCTAssertEqual(FileShelfImageFormat.webp.type, .webP)
        let identifiers = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        XCTAssertEqual(FileShelfImageFormat.webp.isWritable, identifiers.contains(UTType.webP.identifier))
        let png = try makeImage(named: "a.png", type: .png, properties: nil)
        let items = [FileShelfItem(name: png.lastPathComponent, path: png.path)]
        // The menu action is offered exactly when ImageIO can write WebP.
        XCTAssertEqual(FileShelfTrayAction.toWebP.isApplicable(to: items), FileShelfImageFormat.webp.isWritable)
        if FileShelfImageFormat.webp.isWritable {
            let output = try FileShelfTransformService.convertImage(png, to: .webp)
            XCTAssertEqual(output.pathExtension, "webp")
            XCTAssertGreaterThan(try Data(contentsOf: output).count, 0)
        } else {
            XCTAssertThrowsError(try FileShelfTransformService.convertImage(png, to: .webp)) {
                XCTAssertEqual($0 as? FileShelfTransformError, .unsupported)
            }
        }
    }

    // MARK: Menu grouping

    func testMenuSectionsGroupActionsByFileKind() async throws {
        let wav = try makeWAV()
        let audioSections = FileShelfTrayAction.menuSections(for: [FileShelfItem(name: wav.lastPathComponent, path: wav.path)])
        XCTAssertTrue(audioSections.contains { $0.group == .audio && $0.actions.contains(.trim) && $0.actions.contains(.extractAudio) })
        XCTAssertFalse(audioSections.contains { $0.group == .image })
        XCTAssertFalse(audioSections.flatMap(\.actions).contains(.toWAV))  // already WAV

        let pdf = try makePDF()
        let pdfSections = FileShelfTrayAction.menuSections(for: [FileShelfItem(name: pdf.lastPathComponent, path: pdf.path)], excluding: [.mergePDF])
        XCTAssertEqual(pdfSections.first { $0.group == .pdf }?.actions, [.splitPDF, .extractText])
        XCTAssertEqual(pdfSections.last?.group, .archive)

        let video = try await makeSilentVideo(named: "v.mov")
        let videoItems = [FileShelfItem(name: video.lastPathComponent, path: video.path)]
        let videoSections = FileShelfTrayAction.menuSections(for: videoItems)
        let videoActions = videoSections.first { $0.group == .video }?.actions ?? []
        XCTAssertTrue(videoActions.containsAll([.compressVideo, .compressTo8, .makeGIF, .convertMP4, .trim, .stripMetadata]))
        XCTAssertEqual(FileShelfTrayAction.stripMetadata.menuGroup(for: videoItems), .video)
    }
}

private extension Array where Element: Equatable {
    func containsAll(_ elements: [Element]) -> Bool { elements.allSatisfy(contains) }
}
