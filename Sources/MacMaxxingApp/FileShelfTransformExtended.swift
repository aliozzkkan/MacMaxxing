import AVFoundation
import AppKit
import Foundation
import ImageIO
import MacMaxxingCore
import PDFKit
import UniformTypeIdentifiers

/// Result of a target-size compression: the file and how close it came.
struct FileShelfTargetSizeResult: Equatable {
    let url: URL
    let bytes: Int64
    let targetBytes: Int64
}

/// Audio / video / metadata / PDF-split transforms of the file shelf. All on-device (AVFoundation,
/// ImageIO, PDFKit); FFmpeg is used only as an optional accelerator when the Video Downloader has
/// already installed it (never downloaded from here).
extension FileShelfTransformService {
    static let audioExtensions: Set<String> = ["mp3", "wav", "aac", "m4a", "flac", "aiff", "aif", "caf"]
    /// Containers that can be re-wrapped into MP4 (the source itself is excluded by the action).
    static let mp4ConvertibleExtensions: Set<String> = ["mov", "m4v", "webm", "mkv", "avi"]
    static let targetSizePresetsMB: [Int] = [8, 25, 50, 100]
    static let targetAudioBitrate = 128_000

    static func isAudio(_ url: URL) -> Bool { audioExtensions.contains(url.pathExtension.lowercased()) }
    static func isMP4Convertible(_ url: URL) -> Bool { mp4ConvertibleExtensions.contains(url.pathExtension.lowercased()) }

    // MARK: Time text

    /// "90", "12.5", "1:30", "01:02:03" → seconds. Nil for anything else.
    static func parseTimeText(_ text: String) -> Double? {
        let trimmed = text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: ":", omittingEmptySubsequences: false)
        guard parts.count <= 3 else { return nil }
        var total = 0.0
        for part in parts {
            guard let value = Double(part), value >= 0, value.isFinite else { return nil }
            total = total * 60 + value
        }
        return total
    }

    /// Seconds → "m:ss.s" style text for the trim form.
    static func timeText(_ seconds: Double) -> String {
        let clamped = max(0, seconds)
        let minutes = Int(clamped) / 60
        let rest = clamped - Double(minutes * 60)
        let restText = String(format: "%04.1f", rest)
        return "\(minutes):\(restText)"
    }

    /// 0 ≤ start < end ≤ duration (a hair of tolerance for the rounded duration text).
    static func isValidTrimRange(start: Double, end: Double, duration: Double) -> Bool {
        start >= 0 && start < end && end <= duration + 0.05
    }

    static func duration(of url: URL) async -> Double? {
        guard let value = try? await AVURLAsset(url: url).load(.duration).seconds, value.isFinite, value > 0 else { return nil }
        return value
    }

    // MARK: Shared export

    /// Runs one export session and removes the partial file on failure or cancellation.
    private static func runExport(
        asset: AVAsset, preset: String, fileType: AVFileType, output: URL, timeRange: CMTimeRange? = nil,
        stripMetadata: Bool = false, progress: Progress?
    ) async throws {
        guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { throw FileShelfTransformError.unsupported }
        if let timeRange { session.timeRange = timeRange }
        if stripMetadata {
            session.metadata = []
            session.metadataItemFilter = AVMetadataItemFilter.forSharing()
        }
        let box = SessionBox(session)
        do {
            if #available(macOS 15, *) {
                try await withTaskCancellationHandler {
                    try await exportModern(box, to: output, as: fileType, progress: progress)
                } onCancel: { box.cancel() }
            } else {
                try await exportLegacy(box, to: output, as: fileType, progress: progress)
            }
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw Task.isCancelled ? CancellationError() : error
        }
        progress?(1)
    }

    private static func baseName(_ url: URL) -> String { url.deletingPathExtension().lastPathComponent }

    // MARK: Audio

    /// Video or audio file → M4A (AAC) with `AVAssetExportPresetAppleM4A`.
    static func extractAudio(_ source: URL, progress: Progress? = nil) async throws -> URL {
        let asset = AVURLAsset(url: source)
        guard let tracks = try? await asset.loadTracks(withMediaType: .audio), !tracks.isEmpty else {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        let output = uniqueURL(in: outputDirectory(for: source), base: baseName(source), pathExtension: "m4a")
        try await runExport(asset: asset, preset: AVAssetExportPresetAppleM4A, fileType: .m4a, output: output, progress: progress)
        return output
    }

    /// Audio (or the audio of a video) → 16-bit Linear PCM WAV through `AVAssetReader`/`AVAssetWriter`.
    static func convertToWAV(_ source: URL, progress: Progress? = nil) async throws -> URL {
        let asset = AVURLAsset(url: source)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        let seconds = (try? await asset.load(.duration).seconds) ?? 0
        var sampleRate = 44_100.0
        var channels = 2
        if let description = try? await track.load(.formatDescriptions).first,
           let basic = CMAudioFormatDescriptionGetStreamBasicDescription(description)?.pointee {
            if basic.mSampleRate > 0 { sampleRate = basic.mSampleRate }
            channels = max(1, min(2, Int(basic.mChannelsPerFrame)))
        }
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: sampleRate, AVNumberOfChannelsKey: channels,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false
        ]
        let output = uniqueURL(in: outputDirectory(for: source), base: baseName(source), pathExtension: "wav")
        do {
            let reader = try AVAssetReader(asset: asset)
            let readerOutput = AVAssetReaderTrackOutput(track: track, outputSettings: settings)
            guard reader.canAdd(readerOutput) else { throw FileShelfTransformError.unsupported }
            reader.add(readerOutput)
            let writer = try AVAssetWriter(outputURL: output, fileType: .wav)
            let input = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
            guard writer.canAdd(input) else { throw FileShelfTransformError.unsupported }
            writer.add(input)
            let box = TranscodeBox(reader: reader, writer: writer)
            box.add(readerOutput, input)
            try await withTaskCancellationHandler {
                try await box.run { time in
                    if seconds > 0 { progress?(min(1, time.seconds / seconds)) }
                }
            } onCancel: { box.cancel() }
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw Task.isCancelled ? CancellationError() : error
        }
        progress?(1)
        return output
    }

    /// One reader → writer pass over one or more tracks. The AVFoundation objects are confined to
    /// this box; it is only touched from its own queues and the cancellation handler.
    final class TranscodeBox: @unchecked Sendable {
        let reader: AVAssetReader
        let writer: AVAssetWriter
        private var pairs: [(output: AVAssetReaderOutput, input: AVAssetWriterInput)] = []
        private let lock = NSLock()
        private var remaining = 0
        private var finished: Set<Int> = []

        init(reader: AVAssetReader, writer: AVAssetWriter) {
            self.reader = reader
            self.writer = writer
        }

        func add(_ output: AVAssetReaderOutput, _ input: AVAssetWriterInput) {
            pairs.append((output, input))
        }

        func cancel() {
            reader.cancelReading()
            writer.cancelWriting()
        }

        /// Starts the session, copies every track (the first pair reports progress) and finishes the
        /// file. Throws the reader/writer error, or `CancellationError` when cancelled.
        func run(onProgress: @escaping @Sendable (CMTime) -> Void) async throws {
            guard reader.startReading(), writer.startWriting() else {
                throw reader.error ?? writer.error ?? FileShelfTransformError.failed("Encode failed")
            }
            writer.startSession(atSourceTime: .zero)
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                lock.withLock { remaining = pairs.count }
                if pairs.isEmpty { continuation.resume(); return }
                for index in pairs.indices {
                    let queue = DispatchQueue(label: "macmaxxing.shelf.transcode.\(index)")
                    pairs[index].input.requestMediaDataWhenReady(on: queue) { [self] in
                        let pair = pairs[index]
                        while pair.input.isReadyForMoreMediaData {
                            if lock.withLock({ finished.contains(index) }) { return }
                            if let sample = pair.output.copyNextSampleBuffer() {
                                if index == 0 { onProgress(CMSampleBufferGetPresentationTimeStamp(sample)) }
                                if pair.input.append(sample) { continue }
                            }
                            pair.input.markAsFinished()
                            let last = lock.withLock { () -> Bool in
                                finished.insert(index)
                                remaining -= 1
                                return remaining == 0
                            }
                            if last { continuation.resume() }
                            return
                        }
                    }
                }
            }
            try Task.checkCancellation()
            if reader.status == .failed { throw reader.error ?? FileShelfTransformError.failed("Encode failed") }
            await writer.finishWriting()
            if writer.status != .completed { throw writer.error ?? FileShelfTransformError.failed("Encode failed") }
        }
    }

    // MARK: GIF

    /// Video → animated GIF (looping forever). Frames come from `AVAssetImageGenerator`.
    static func makeGIF(
        _ source: URL, framesPerSecond: Int = 10, maxSeconds: Double = 15, maxEdge: Int = 480, progress: Progress? = nil
    ) async throws -> URL {
        let asset = AVURLAsset(url: source)
        guard let total = try? await asset.load(.duration).seconds, total.isFinite, total > 0 else {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        let fps = max(1, framesPerSecond)
        let length = min(total, maxSeconds)
        let count = max(1, Int((length * Double(fps)).rounded(.down)))
        let times = (0..<count).map { CMTime(seconds: Double($0) / Double(fps), preferredTimescale: 600) }
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: maxEdge, height: maxEdge)
        generator.requestedTimeToleranceBefore = .zero
        generator.requestedTimeToleranceAfter = .zero

        let output = uniqueURL(in: outputDirectory(for: source), base: baseName(source), pathExtension: "gif")
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.gif.identifier as CFString, count, nil) else {
            throw FileShelfTransformError.failed("Cannot create the output file")
        }
        CGImageDestinationSetProperties(destination, [
            kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFLoopCount: 0]
        ] as CFDictionary)
        let frameProperties = [kCGImagePropertyGIFDictionary: [
            kCGImagePropertyGIFDelayTime: 1.0 / Double(fps), kCGImagePropertyGIFUnclampedDelayTime: 1.0 / Double(fps)
        ]] as CFDictionary
        var added = 0
        do {
            for await result in generator.images(for: times) {
                try Task.checkCancellation()
                if case .success(_, let image, _) = result {
                    CGImageDestinationAddImage(destination, image, frameProperties)
                    added += 1
                }
                progress?(min(0.99, Double(added) / Double(count)))
            }
            try Task.checkCancellation()
            guard added > 0, CGImageDestinationFinalize(destination) else {
                throw FileShelfTransformError.failed("Cannot write the GIF")
            }
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
        progress?(1)
        return output
    }

    // MARK: Trim

    /// Video or audio → the same container (passthrough) between `start` and `end` seconds. Audio
    /// formats an export session cannot write fall back to M4A.
    static func trim(_ source: URL, start: Double, end: Double, progress: Progress? = nil) async throws -> URL {
        let asset = AVURLAsset(url: source)
        guard let total = try? await asset.load(.duration).seconds, total.isFinite, total > 0 else {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        guard isValidTrimRange(start: start, end: end, duration: total) else { throw FileShelfTransformError.invalidRange }
        let range = CMTimeRange(
            start: CMTime(seconds: start, preferredTimescale: 600),
            end: CMTime(seconds: min(end, total), preferredTimescale: 600)
        )
        let ext = source.pathExtension.lowercased()
        let wanted: AVFileType? = switch ext {
        case "mov": .mov
        case "mp4": .mp4
        case "m4v": .m4v
        case "m4a": .m4a
        case "wav": .wav
        case "aiff", "aif": .aiff
        case "caf": .caf
        case "mp3": .mp3
        case "aac": .m4a
        default: nil
        }
        let passthrough = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough)
        let name = baseName(source) + " (" + L10n.tr("kırpılmış") + ")"
        if let wanted, let passthrough, passthrough.supportedFileTypes.contains(wanted) {
            let outExt = ext == "aac" ? "m4a" : ext
            let output = uniqueURL(in: outputDirectory(for: source), base: name, pathExtension: outExt)
            try await runExport(asset: asset, preset: AVAssetExportPresetPassthrough, fileType: wanted, output: output,
                                timeRange: range, progress: progress)
            return output
        }
        if isAudio(source) {
            let output = uniqueURL(in: outputDirectory(for: source), base: name, pathExtension: "m4a")
            try await runExport(asset: asset, preset: AVAssetExportPresetAppleM4A, fileType: .m4a, output: output,
                                timeRange: range, progress: progress)
            return output
        }
        throw FileShelfTransformError.unsupported
    }

    // MARK: MP4

    /// mov/m4v/webm/mkv/avi → MP4. Passthrough when the streams allow it, else a highest-quality
    /// re-encode.
    static func convertToMP4(_ source: URL, progress: Progress? = nil) async throws -> URL {
        let asset = AVURLAsset(url: source)
        guard let readable = try? await asset.load(.isReadable), readable else {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        var preset: String?
        for candidate in [AVAssetExportPresetPassthrough, AVAssetExportPresetHighestQuality]
        where await AVAssetExportSession.compatibility(ofExportPreset: candidate, with: asset, outputFileType: .mp4) {
            preset = candidate
            break
        }
        guard let preset else { throw FileShelfTransformError.unsupported }
        let output = uniqueURL(in: outputDirectory(for: source), base: baseName(source), pathExtension: "mp4")
        try await runExport(asset: asset, preset: preset, fileType: .mp4, output: output, progress: progress)
        return output
    }

    // MARK: Target size

    /// Video bits per second that make `targetBytes` over `duration`, minus the audio track and
    /// ~3 % container overhead. Never below 64 kbps.
    static func targetVideoBitrate(targetBytes: Int64, duration: Double, audioBitrate: Int = targetAudioBitrate) -> Int {
        guard duration > 0 else { return 64_000 }
        let total = Double(targetBytes) * 8 * 0.97 / duration
        return max(64_000, Int(total) - audioBitrate)
    }

    /// Keeps the picture from collapsing at tiny bitrates: shrinks the frame (aspect kept, even
    /// sides) until there are at least ~0.04 bits per pixel per frame.
    static func encodedSize(width: Int, height: Int, videoBitrate: Int, frameRate: Double) -> (width: Int, height: Int) {
        let fps = max(1, frameRate)
        let bitsPerPixel = Double(videoBitrate) / (Double(max(1, width * height)) * fps)
        var scale = 1.0
        if bitsPerPixel < 0.04 { scale = (bitsPerPixel / 0.04).squareRoot() }
        func even(_ value: Double) -> Int { max(2, Int((value / 2).rounded()) * 2) }
        return (even(Double(width) * scale), even(Double(height) * scale))
    }

    /// Where an FFmpeg installed by the Video Downloader lives (bundled or in Application Support).
    /// Nothing is ever downloaded from here.
    static func installedFFmpeg() -> URL? {
        let manager = FileManager.default
        if let path = Bundle.main.path(forResource: "ffmpeg", ofType: nil, inDirectory: "Tools"), manager.isExecutableFile(atPath: path) {
            return URL(fileURLWithPath: path)
        }
        guard let support = try? manager.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: false) else {
            return nil
        }
        let tool = support.appendingPathComponent("MacMaxxing/Tools/ffmpeg")
        return manager.isExecutableFile(atPath: tool.path) ? tool : nil
    }

    /// The two argument lists of a two-pass x264 encode at `videoBitrate` bps.
    static func ffmpegTwoPassArguments(input: URL, output: URL, videoBitrate: Int, audioBitrate: Int, passLogPrefix: String) -> [[String]] {
        let video = ["-c:v", "libx264", "-b:v", "\(videoBitrate)", "-passlogfile", passLogPrefix]
        let first = ["-y", "-i", input.path] + video + ["-pass", "1", "-an", "-f", "null", "/dev/null"]
        let second = ["-y", "-i", input.path] + video + ["-pass", "2", "-c:a", "aac", "-b:a", "\(audioBitrate)",
                                                          "-movflags", "+faststart", output.path]
        return [first, second]
    }

    private static func runFFmpeg(_ tool: URL, arguments: [String]) async throws {
        let box = ProcessBox()
        box.process.executableURL = tool
        box.process.arguments = arguments
        // Never read, so a pipe would fill (64 KB) on a long encode and block ffmpeg forever.
        box.process.standardError = FileHandle.nullDevice
        box.process.standardOutput = FileHandle.nullDevice
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                box.process.terminationHandler = { process in
                    if process.terminationStatus == 0 {
                        continuation.resume()
                    } else if process.terminationReason == .uncaughtSignal {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        continuation.resume(throwing: FileShelfTransformError.failed("ffmpeg failed"))
                    }
                }
                do { try box.process.run() } catch { continuation.resume(throwing: error) }
            }
        } onCancel: {
            if box.process.isRunning { box.process.terminate() }
        }
    }

    /// Video → a file of about `megabytes` MB: H.264 at the bitrate the size allows. Fails (and
    /// removes the output) when the result is more than 5 % over the target.
    @discardableResult
    static func compressToTargetSize(_ source: URL, megabytes: Int, progress: Progress? = nil) async throws -> FileShelfTargetSizeResult {
        let asset = AVURLAsset(url: source)
        guard let seconds = try? await asset.load(.duration).seconds, seconds.isFinite, seconds > 0,
              let track = try? await asset.loadTracks(withMediaType: .video).first else {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        let targetBytes = Int64(megabytes) * 1_000_000
        let videoBitrate = targetVideoBitrate(targetBytes: targetBytes, duration: seconds)
        let output = uniqueURL(in: outputDirectory(for: source),
                               base: baseName(source) + " (\(megabytes) MB)", pathExtension: "mp4")

        var done = false
        if let ffmpeg = installedFFmpeg() {
            let prefix = FileManager.default.temporaryDirectory.appendingPathComponent("macmaxxing-2pass-\(UUID().uuidString)").path
            defer {
                for suffix in ["-0.log", "-0.log.mbtree"] { try? FileManager.default.removeItem(atPath: prefix + suffix) }
            }
            let passes = ffmpegTwoPassArguments(input: source, output: output, videoBitrate: videoBitrate,
                                                audioBitrate: targetAudioBitrate, passLogPrefix: prefix)
            do {
                for (index, arguments) in passes.enumerated() {
                    try await runFFmpeg(ffmpeg, arguments: arguments)
                    progress?(Double(index + 1) / Double(passes.count + 1))
                }
                done = true
            } catch is CancellationError {
                try? FileManager.default.removeItem(at: output)
                throw CancellationError()
            } catch {
                try? FileManager.default.removeItem(at: output)   // fall back to AVFoundation
            }
        }
        if !done {
            try await encodeWithAssetWriter(asset: asset, track: track, seconds: seconds, videoBitrate: videoBitrate,
                                            output: output, progress: progress)
        }
        let size = ((try? FileManager.default.attributesOfItem(atPath: output.path)[.size]) as? NSNumber)?.int64Value ?? 0
        if Double(size) > Double(targetBytes) * 1.05 {
            try? FileManager.default.removeItem(at: output)
            throw FileShelfTransformError.targetNotReached(size)
        }
        progress?(1)
        return FileShelfTargetSizeResult(url: output, bytes: size, targetBytes: targetBytes)
    }

    private static func encodeWithAssetWriter(
        asset: AVURLAsset, track: AVAssetTrack, seconds: Double, videoBitrate: Int, output: URL, progress: Progress?
    ) async throws {
        let natural = try await track.load(.naturalSize)
        let transform = try await track.load(.preferredTransform)
        let rate = Double((try? await track.load(.nominalFrameRate)) ?? 30)
        let size = encodedSize(width: Int(abs(natural.width)), height: Int(abs(natural.height)),
                               videoBitrate: videoBitrate, frameRate: rate > 0 ? rate : 30)
        let audioTrack = try? await asset.loadTracks(withMediaType: .audio).first

        do {
            let reader = try AVAssetReader(asset: asset)
            let videoOutput = AVAssetReaderTrackOutput(track: track, outputSettings: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange
            ])
            guard reader.canAdd(videoOutput) else { throw FileShelfTransformError.unsupported }
            reader.add(videoOutput)
            let writer = try AVAssetWriter(outputURL: output, fileType: .mp4)
            let videoInput = AVAssetWriterInput(mediaType: .video, outputSettings: [
                AVVideoCodecKey: AVVideoCodecType.h264,
                AVVideoWidthKey: size.width, AVVideoHeightKey: size.height,
                AVVideoScalingModeKey: AVVideoScalingModeResizeAspect,
                AVVideoCompressionPropertiesKey: [
                    AVVideoAverageBitRateKey: videoBitrate,
                    AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel
                ]
            ])
            videoInput.transform = transform
            videoInput.expectsMediaDataInRealTime = false
            guard writer.canAdd(videoInput) else { throw FileShelfTransformError.unsupported }
            writer.add(videoInput)

            let box = TranscodeBox(reader: reader, writer: writer)
            box.add(videoOutput, videoInput)
            if let audioTrack {
                let audioOutput = AVAssetReaderTrackOutput(track: audioTrack, outputSettings: [
                    AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
                    AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
                    AVSampleRateKey: 44_100, AVNumberOfChannelsKey: 2
                ])
                let audioInput = AVAssetWriterInput(mediaType: .audio, outputSettings: [
                    AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44_100,
                    AVNumberOfChannelsKey: 2, AVEncoderBitRateKey: targetAudioBitrate
                ])
                if reader.canAdd(audioOutput), writer.canAdd(audioInput) {
                    reader.add(audioOutput)
                    writer.add(audioInput)
                    box.add(audioOutput, audioInput)
                }
            }
            try await withTaskCancellationHandler {
                try await box.run { time in progress?(min(0.98, time.seconds / seconds)) }
            } onCancel: { box.cancel() }
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw Task.isCancelled ? CancellationError() : error
        }
    }

    // MARK: Metadata

    /// Image → same format (PNG when ImageIO cannot write the source's) without EXIF, GPS, XMP, IPTC
    /// or maker data. Orientation is applied to the pixels, the colour profile stays.
    static func stripImageMetadata(_ source: URL) throws -> URL {
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil), CGImageSourceGetCount(imageSource) > 0,
              let properties = CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int else {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: max(width, height)
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        try Task.checkCancellation()
        let sourceType = CGImageSourceGetType(imageSource).flatMap { UTType($0 as String) } ?? .png
        let writable = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        let type: UTType = (sourceType == .gif || !writable.contains(sourceType.identifier)) ? .png : sourceType
        var clean: [CFString: Any] = [:]
        if type == .jpeg || type == .heic { clean[kCGImageDestinationLossyCompressionQuality] = 0.92 }
        let sourceExtension = source.pathExtension
        let ext = (!sourceExtension.isEmpty && UTType(filenameExtension: sourceExtension) == type)
            ? sourceExtension : (type.preferredFilenameExtension ?? "png")
        let output = uniqueURL(in: outputDirectory(for: source),
                               base: baseName(source) + " (" + L10n.tr("meta verisiz") + ")", pathExtension: ext)
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type.identifier as CFString, 1, nil) else {
            throw FileShelfTransformError.failed("Cannot create the output file")
        }
        CGImageDestinationAddImage(destination, image, clean as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: output)
            throw FileShelfTransformError.failed("Cannot write the image")
        }
        return output
    }

    /// Video → re-export without metadata (`metadata = []` plus the sharing filter), same container.
    static func stripVideoMetadata(_ source: URL, progress: Progress? = nil) async throws -> URL {
        let asset = AVURLAsset(url: source)
        let ext = source.pathExtension.lowercased()
        let type: AVFileType = ext == "mp4" ? .mp4 : (ext == "m4v" ? .m4v : .mov)
        guard let session = AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough),
              session.supportedFileTypes.contains(type) else { throw FileShelfTransformError.unsupported }
        let output = uniqueURL(in: outputDirectory(for: source),
                               base: baseName(source) + " (" + L10n.tr("meta verisiz") + ")",
                               pathExtension: ext == "mp4" || ext == "m4v" ? ext : "mov")
        try await runExport(asset: asset, preset: AVAssetExportPresetPassthrough, fileType: type, output: output,
                            stripMetadata: true, progress: progress)
        return output
    }

    // MARK: PDF split

    /// One PDF per page, `<base> sayfa N.pdf`, inside `<base> sayfalar/` next to the source.
    static func splitPDF(_ source: URL) throws -> [URL] {
        guard let document = PDFDocument(url: source) else { throw FileShelfTransformError.unreadable(source.lastPathComponent) }
        guard document.pageCount > 1 else { throw FileShelfTransformError.nothingToDo }
        let base = baseName(source)
        let folder = uniqueURL(in: outputDirectory(for: source), base: base + " " + L10n.tr("sayfalar"), pathExtension: "")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var outputs: [URL] = []
        do {
            for index in 0..<document.pageCount {
                try Task.checkCancellation()
                guard let page = document.page(at: index)?.copy() as? PDFPage else { continue }
                let single = PDFDocument()
                single.insert(page, at: 0)
                let url = folder.appendingPathComponent("\(base) \(L10n.tr("sayfa")) \(index + 1).pdf")
                guard single.write(to: url) else { throw FileShelfTransformError.failed("Cannot write the PDF") }
                outputs.append(url)
            }
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
        return outputs
    }
}
