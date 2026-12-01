import AVFoundation
import AppKit
import Foundation
import ImageIO
import MacMaxxingCore
import PDFKit
import UniformTypeIdentifiers
import Vision
import CoreImage

/// On-device file conversions for the file shelf: zip, image conversion, video compression and PDF
/// merging. Everything here is nonisolated and cancellable (cooperative `Task` cancellation); the
/// outputs are written next to the source with a unique name and never overwrite anything.
enum FileShelfTransformError: Error, Equatable, LocalizedError {
    case nothingToDo
    case unreadable(String)
    case failed(String)
    case unsupported
    case noSubject
    case invalidRange
    case targetNotReached(Int64)

    var errorDescription: String? {
        switch self {
        case .nothingToDo: return "Nothing to convert"
        case .unreadable(let name): return "Cannot read \(name)"
        case .failed(let reason): return reason
        case .unsupported: return "Not supported on this file"
        case .noSubject: return L10n.tr("Görselde belirgin bir konu bulunamadı")
        case .invalidRange: return L10n.tr("Geçersiz zaman aralığı")
        case .targetNotReached: return L10n.tr("Hedef boyuta ulaşılamadı")
        }
    }
}

enum FileShelfImageFormat: String, Sendable {
    case jpeg, png, heic, tiff, webp

    var pathExtension: String {
        switch self {
        case .jpeg: return "jpg"
        case .png: return "png"
        case .heic: return "heic"
        case .tiff: return "tiff"
        case .webp: return "webp"
        }
    }

    var type: UTType {
        switch self {
        case .jpeg: return .jpeg
        case .png: return .png
        case .heic: return .heic
        case .tiff: return .tiff
        case .webp: return .webP
        }
    }

    /// ImageIO can write this format on the current system (HEIC depends on the OS/hardware).
    var isWritable: Bool {
        let identifiers = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        return identifiers.contains(type.identifier)
    }
}

/// Longest-edge targets of the resize action.
enum FileShelfResizeTarget: Int, CaseIterable, Sendable {
    case large = 2048, medium = 1280, small = 640
}

enum FileShelfTransformService {
    /// 0...1, called from any thread.
    typealias Progress = @Sendable (Double) -> Void

    static let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "heif", "gif", "webp", "tif", "tiff", "bmp"]
    static let videoExtensions: Set<String> = ["mov", "mp4", "m4v"]

    static func isImage(_ url: URL) -> Bool { imageExtensions.contains(url.pathExtension.lowercased()) }
    static func isVideo(_ url: URL) -> Bool { videoExtensions.contains(url.pathExtension.lowercased()) }
    static func isPDF(_ url: URL) -> Bool { url.pathExtension.lowercased() == "pdf" }

    // MARK: Naming

    /// `directory/base.ext`, or `directory/base 2.ext`, `base 3.ext`… when taken.
    static func uniqueURL(in directory: URL, base: String, pathExtension: String) -> URL {
        let fileManager = FileManager.default
        func candidate(_ suffix: Int?) -> URL {
            let name = suffix.map { "\(base) \($0)" } ?? base
            return pathExtension.isEmpty ? directory.appendingPathComponent(name)
                : directory.appendingPathComponent(name).appendingPathExtension(pathExtension)
        }
        var url = candidate(nil)
        var counter = 2
        while fileManager.fileExists(atPath: url.path) {
            url = candidate(counter)
            counter += 1
        }
        return url
    }

    /// Where the output of an operation on `source` goes: its own folder, or Downloads when that
    /// folder is not writable.
    static func outputDirectory(for source: URL) -> URL {
        let directory = source.deletingLastPathComponent()
        if FileManager.default.isWritableFile(atPath: directory.path) { return directory }
        return FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask).first ?? directory
    }

    // MARK: Zip

    /// One source → `<name>.zip`; several → `<archiveName>.zip` (the sources are copied into a
    /// folder of that name first). `ditto -c -k --sequesterRsrc --keepParent`.
    static func zip(_ sources: [URL], archiveName: String, progress: Progress? = nil) async throws -> URL {
        guard let first = sources.first else { throw FileShelfTransformError.nothingToDo }
        for source in sources where !FileManager.default.fileExists(atPath: source.path) {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        let directory = outputDirectory(for: first)
        let base = sources.count == 1 ? first.deletingPathExtension().lastPathComponent : archiveName
        let output = uniqueURL(in: directory, base: base.isEmpty ? archiveName : base, pathExtension: "zip")
        progress?(0.05)

        var staging: URL?
        defer { if let staging { try? FileManager.default.removeItem(at: staging.deletingLastPathComponent()) } }
        let input: URL
        if sources.count == 1 {
            input = first
        } else {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent("macmaxxing-zip-\(UUID().uuidString)")
            let folder = root.appendingPathComponent(output.deletingPathExtension().lastPathComponent)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            staging = folder
            for source in sources {
                try Task.checkCancellation()
                let target = uniqueURL(in: folder, base: source.deletingPathExtension().lastPathComponent,
                                       pathExtension: source.pathExtension)
                try FileManager.default.copyItem(at: source, to: target)
            }
            input = folder
        }
        try Task.checkCancellation()
        do {
            try await runDitto(input: input, output: output)
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw error
        }
        progress?(1)
        return output
    }

    /// Cancelling an export session that has not started raises an Objective-C exception when its
    /// output is set afterwards, so a cancel before the start only records the request.
    final class SessionBox: @unchecked Sendable {
        let session: AVAssetExportSession
        private let lock = NSLock()
        private var started = false
        private var cancelRequested = false
        init(_ session: AVAssetExportSession) { self.session = session }

        /// False when a cancel already arrived: the export must not start.
        func begin() -> Bool {
            lock.withLock {
                if cancelRequested { return false }
                started = true
                return true
            }
        }

        func cancel() {
            let shouldCancel = lock.withLock { () -> Bool in
                cancelRequested = true
                return started
            }
            if shouldCancel { session.cancelExport() }
        }
    }

    final class ProcessBox: @unchecked Sendable {
        let process = Process()
    }

    private static func runDitto(input: URL, output: URL) async throws {
        let box = ProcessBox()
        box.process.executableURL = URL(fileURLWithPath: "/usr/bin/ditto")
        box.process.arguments = ["-c", "-k", "--sequesterRsrc", "--keepParent", input.path, output.path]
        let errors = Pipe()
        box.process.standardError = errors
        box.process.standardOutput = FileHandle.nullDevice
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                box.process.terminationHandler = { process in
                    if process.terminationStatus == 0 {
                        continuation.resume()
                    } else if process.terminationReason == .uncaughtSignal {
                        continuation.resume(throwing: CancellationError())
                    } else {
                        let data = errors.fileHandleForReading.readDataToEndOfFile()
                        let message = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        continuation.resume(throwing: FileShelfTransformError.failed(message.isEmpty ? "ditto failed" : message))
                    }
                }
                do { try box.process.run() } catch { continuation.resume(throwing: error) }
            }
        } onCancel: {
            if box.process.isRunning { box.process.terminate() }
        }
    }

    // MARK: Images

    static func convertImage(_ source: URL, to format: FileShelfImageFormat, quality: Double = 0.85) throws -> URL {
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              CGImageSourceGetCount(imageSource) > 0,
              var image = CGImageSourceCreateImageAtIndex(imageSource, 0, nil) else {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        try Task.checkCancellation()
        guard format.isWritable else { throw FileShelfTransformError.unsupported }
        var properties = (CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]) ?? [:]
        // JPEG has no alpha: flatten on white instead of letting the encoder pick black.
        if format == .jpeg, hasAlpha(image) {
            guard let flattened = flatten(image) else { throw FileShelfTransformError.failed("Cannot flatten the image") }
            image = flattened
            properties[kCGImagePropertyHasAlpha] = false
        }
        properties[kCGImageDestinationLossyCompressionQuality] = quality
        let output = uniqueURL(in: outputDirectory(for: source), base: source.deletingPathExtension().lastPathComponent,
                               pathExtension: format.pathExtension)
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, format.type.identifier as CFString, 1, nil) else {
            throw FileShelfTransformError.failed("Cannot create the output file")
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: output)
            throw FileShelfTransformError.failed("Cannot write the image")
        }
        return output
    }

    // MARK: Resize

    /// Longest edge → `maxEdge` px, never upscaling. Orientation is applied to the pixels (the
    /// output is upright and its orientation tag reset) and the colour profile is kept. The format
    /// is the source's when ImageIO can write it (GIF falls back to PNG: only one frame is kept),
    /// otherwise PNG. Output: `<name>-<maxEdge>px.<ext>` next to the source.
    static func resizeImage(_ source: URL, maxEdge: Int) throws -> URL {
        guard maxEdge > 0, let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil),
              CGImageSourceGetCount(imageSource) > 0 else {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        var properties = (CGImageSourceCopyPropertiesAtIndex(imageSource, 0, nil) as? [CFString: Any]) ?? [:]
        let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
        let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
        guard width > 0, height > 0 else { throw FileShelfTransformError.unreadable(source.lastPathComponent) }
        // Never upscale: a smaller image keeps its own size.
        let target = min(maxEdge, max(width, height))
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: target
        ]
        guard let image = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        try Task.checkCancellation()

        let sourceType = CGImageSourceGetType(imageSource).flatMap { UTType($0 as String) } ?? .png
        let writable = CGImageDestinationCopyTypeIdentifiers() as? [String] ?? []
        let type: UTType = (sourceType == .gif || !writable.contains(sourceType.identifier)) ? .png : sourceType
        // The transform is baked into the pixels: reset the tag so viewers do not rotate twice.
        properties[kCGImagePropertyOrientation] = 1
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = 1
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        properties[kCGImagePropertyPixelWidth] = nil
        properties[kCGImagePropertyPixelHeight] = nil
        if type == .jpeg || type == .heic { properties[kCGImageDestinationLossyCompressionQuality] = 0.85 }
        let sourceExtension = source.pathExtension
        let ext = (!sourceExtension.isEmpty && UTType(filenameExtension: sourceExtension) == type)
            ? sourceExtension : (type.preferredFilenameExtension ?? "png")
        let output = uniqueURL(in: outputDirectory(for: source),
                               base: source.deletingPathExtension().lastPathComponent + "-\(maxEdge)px", pathExtension: ext)
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type.identifier as CFString, 1, nil) else {
            throw FileShelfTransformError.failed("Cannot create the output file")
        }
        CGImageDestinationAddImage(destination, image, properties as CFDictionary)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: output)
            throw FileShelfTransformError.failed("Cannot write the image")
        }
        return output
    }

    // MARK: Background removal

    /// Cuts the foreground subject out with Vision's on-device instance mask → a PNG with alpha,
    /// `<name>-arka-plansiz.png`. Throws `.noSubject` when Vision finds nothing.
    static func removeBackground(_ source: URL) throws -> URL {
        guard let imageSource = CGImageSourceCreateWithURL(source as CFURL, nil), CGImageSourceGetCount(imageSource) > 0 else {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        // Upright pixels, capped to keep memory bounded on very large photos.
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: 4096
        ]
        guard let input = CGImageSourceCreateThumbnailAtIndex(imageSource, 0, options as CFDictionary) else {
            throw FileShelfTransformError.unreadable(source.lastPathComponent)
        }
        try Task.checkCancellation()
        let handler = VNImageRequestHandler(cgImage: input, options: [:])
        let request = VNGenerateForegroundInstanceMaskRequest()
        do {
            try handler.perform([request])
        } catch {
            throw FileShelfTransformError.failed(error.localizedDescription)
        }
        try Task.checkCancellation()
        guard let observation = request.results?.first, !observation.allInstances.isEmpty else {
            throw FileShelfTransformError.noSubject
        }
        let buffer: CVPixelBuffer
        do {
            buffer = try observation.generateMaskedImage(
                ofInstances: observation.allInstances, from: handler, croppedToInstancesExtent: false
            )
        } catch {
            throw FileShelfTransformError.failed(error.localizedDescription)
        }
        let ciImage = CIImage(cvPixelBuffer: buffer)
        guard let cut = CIContext(options: nil).createCGImage(ciImage, from: ciImage.extent) else {
            throw FileShelfTransformError.failed("Cannot render the image")
        }
        let output = uniqueURL(in: outputDirectory(for: source),
                               base: source.deletingPathExtension().lastPathComponent + "-arka-plansiz", pathExtension: "png")
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else {
            throw FileShelfTransformError.failed("Cannot create the output file")
        }
        CGImageDestinationAddImage(destination, cut, nil)
        guard CGImageDestinationFinalize(destination) else {
            try? FileManager.default.removeItem(at: output)
            throw FileShelfTransformError.failed("Cannot write the image")
        }
        return output
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        switch image.alphaInfo {
        case .none, .noneSkipFirst, .noneSkipLast: return false
        default: return true
        }
    }

    private static func flatten(_ image: CGImage) -> CGImage? {
        guard let context = CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
        ) else { return nil }
        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    // MARK: PDF

    /// Images and PDFs (in the given order) → one PDF next to the first source.
    static func mergePDF(_ sources: [URL], name: String) throws -> URL {
        guard let first = sources.first else { throw FileShelfTransformError.nothingToDo }
        let document = PDFDocument()
        for source in sources {
            try Task.checkCancellation()
            if isPDF(source) {
                guard let pdf = PDFDocument(url: source) else { throw FileShelfTransformError.unreadable(source.lastPathComponent) }
                for index in 0..<pdf.pageCount {
                    if let page = pdf.page(at: index)?.copy() as? PDFPage { document.insert(page, at: document.pageCount) }
                }
            } else if isImage(source) {
                guard let image = NSImage(contentsOf: source), let page = PDFPage(image: image) else {
                    throw FileShelfTransformError.unreadable(source.lastPathComponent)
                }
                document.insert(page, at: document.pageCount)
            } else {
                throw FileShelfTransformError.unsupported
            }
        }
        guard document.pageCount > 0 else { throw FileShelfTransformError.nothingToDo }
        let base = sources.count == 1 ? first.deletingPathExtension().lastPathComponent : name
        let output = uniqueURL(in: outputDirectory(for: first), base: base, pathExtension: "pdf")
        guard document.write(to: output) else { throw FileShelfTransformError.failed("Cannot write the PDF") }
        return output
    }

    // MARK: Video

    static func compressVideo(_ source: URL, nameSuffix: String = "compressed", progress: Progress? = nil) async throws -> URL {
        let asset = AVURLAsset(url: source)
        let presets = [AVAssetExportPresetHEVC1920x1080, AVAssetExportPreset1920x1080, AVAssetExportPresetMediumQuality]
        var chosen: String?
        for preset in presets where await AVAssetExportSession.compatibility(ofExportPreset: preset, with: asset, outputFileType: nil) {
            chosen = preset
            break
        }
        guard let preset = chosen, let session = AVAssetExportSession(asset: asset, presetName: preset) else {
            throw FileShelfTransformError.unsupported
        }
        let box = SessionBox(session)
        let fileType: AVFileType = session.supportedFileTypes.contains(.mp4) ? .mp4 : .mov
        let output = uniqueURL(in: outputDirectory(for: source),
                               base: source.deletingPathExtension().lastPathComponent + " (\(nameSuffix))",
                               pathExtension: fileType == .mp4 ? "mp4" : "mov")
        session.shouldOptimizeForNetworkUse = true
        do {
            if #available(macOS 15, *) {
                try await withTaskCancellationHandler {
                    try await exportModern(box, to: output, as: fileType, progress: progress)
                } onCancel: {
                    box.cancel()
                }
            } else {
                try await exportLegacy(box, to: output, as: fileType, progress: progress)
            }
        } catch {
            try? FileManager.default.removeItem(at: output)
            throw Task.isCancelled ? CancellationError() : error
        }
        progress?(1)
        return output
    }

    @available(macOS 15, *)
    static func exportModern(_ box: SessionBox, to url: URL, as type: AVFileType, progress: Progress?) async throws {
        guard box.begin() else { throw CancellationError() }
        let monitor = Task {
            for await state in box.session.states(updateInterval: 0.25) {
                if case .exporting(let value) = state { progress?(value.fractionCompleted) }
            }
        }
        defer { monitor.cancel() }
        try await box.session.export(to: url, as: type)
    }

    static func exportLegacy(_ box: SessionBox, to url: URL, as type: AVFileType, progress: Progress?) async throws {
        guard box.begin() else { throw CancellationError() }
        box.session.outputURL = url
        box.session.outputFileType = type
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                box.session.exportAsynchronously {
                    switch box.session.status {
                    case .completed: continuation.resume()
                    case .cancelled: continuation.resume(throwing: CancellationError())
                    default: continuation.resume(throwing: box.session.error ?? FileShelfTransformError.failed("Export failed"))
                    }
                }
                Task {
                    while box.session.status == .waiting || box.session.status == .exporting {
                        progress?(Double(box.session.progress))
                        try? await Task.sleep(for: .milliseconds(250))
                    }
                }
            }
        } onCancel: {
            box.cancel()
        }
    }
}
