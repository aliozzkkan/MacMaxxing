import MacMaxxingCore
import AppKit
import ImageIO
import UniformTypeIdentifiers
import Darwin

enum ScreenshotAnnotationColor: String, CaseIterable, Identifiable, Sendable, Codable {
    case red
    case yellow
    case green
    case blue
    case white

    var id: String { rawValue }

    var color: NSColor {
        switch self {
        case .red: return .systemRed
        case .yellow: return .systemYellow
        case .green: return .systemGreen
        case .blue: return .systemBlue
        case .white: return .white
        }
    }
}

struct ScreenshotAnnotationStroke: Equatable, Identifiable, Sendable, Codable {
    let id: UUID
    var points: [CGPoint]
    let color: ScreenshotAnnotationColor
    let widthFraction: CGFloat

    init(
        id: UUID = UUID(),
        points: [CGPoint],
        color: ScreenshotAnnotationColor,
        widthFraction: CGFloat
    ) {
        self.id = id
        self.points = points
        self.color = color
        self.widthFraction = widthFraction
    }
}

enum ScreenshotAnnotationService {
    struct Request: Sendable {
        let image: LoadedScreenshotImage
        let sourceURL: URL
        let annotations: [ScreenshotAnnotation]
        let overwrite: Bool

        init(image: LoadedScreenshotImage, sourceURL: URL, annotations: [ScreenshotAnnotation], overwrite: Bool) {
            self.image = image
            self.sourceURL = sourceURL
            self.annotations = annotations
            self.overwrite = overwrite
        }

        /// Freehand-only requests, as sent before the editor learned more tools.
        init(image: LoadedScreenshotImage, sourceURL: URL, strokes: [ScreenshotAnnotationStroke], overwrite: Bool) {
            self.init(image: image, sourceURL: sourceURL,
                      annotations: strokes.map(ScreenshotAnnotation.init(stroke:)), overwrite: overwrite)
        }

        var strokes: [ScreenshotAnnotationStroke] { annotations.compactMap(\.asStroke) }
    }
    struct Saved: Sendable {
        let url: URL
        let image: LoadedScreenshotImage
    }

    @MainActor
    static func reportSaveError(_ error: Error) {
        let alert = AppThemedAlert()
        alert.messageText = L10n.tr("Dosya kaydedilemedi")
        alert.informativeText = error.localizedDescription
        alert.runModal()
    }

    @MainActor static func saveOverSource(
        image: NSImage,
        sourceURL: URL,
        strokes: [ScreenshotAnnotationStroke]
    ) throws -> URL {
        try perform(request(image: image, sourceURL: sourceURL, strokes: strokes, overwrite: true)).url
    }

    @MainActor static func saveAnnotatedCopy(
        image: NSImage,
        sourceURL: URL,
        strokes: [ScreenshotAnnotationStroke],
        fileManager: FileManager = .default
    ) throws -> URL {
        try perform(request(image: image, sourceURL: sourceURL, strokes: strokes, overwrite: false),
                    fileManager: fileManager).url
    }

    @MainActor static func saveOverSource(image: NSImage, sourceURL: URL,
                                          annotations: [ScreenshotAnnotation]) throws -> URL {
        try perform(request(image: image, sourceURL: sourceURL, annotations: annotations, overwrite: true)).url
    }

    @MainActor static func request(image: NSImage, sourceURL: URL,
                                   strokes: [ScreenshotAnnotationStroke], overwrite: Bool) throws -> Request {
        var rect = NSRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return Request(image: LoadedScreenshotImage(image: cgImage), sourceURL: sourceURL,
                       strokes: strokes, overwrite: overwrite)
    }

    @MainActor static func request(image: NSImage, sourceURL: URL,
                                   annotations: [ScreenshotAnnotation], overwrite: Bool) throws -> Request {
        var rect = NSRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &rect, context: nil, hints: nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return Request(image: LoadedScreenshotImage(image: cgImage), sourceURL: sourceURL,
                       annotations: annotations, overwrite: overwrite)
    }

    /// The production caller runs this on the serial annotation worker. No
    /// AppKit view, drawing focus, or post-save disk read is needed.
    static func perform(_ request: Request, access: ScreenshotFileAccess = .live,
                        maximumBytes: Int = ScreenshotImageLoader.maximumFileBytes,
                        maximumPixels: Int = ScreenshotImageLoader.maximumDecodedPixels,
                        fileManager: FileManager = .default,
                        write: ((Data, URL, Bool) throws -> Void)? = nil) throws -> Saved {
        try access.withAccess(to: request.sourceURL) {
            try Task.checkCancellation()
            let sourceMarker = ScreenshotIdentity.marker(for: request.sourceURL)
            let commit: (Data, URL, Bool) throws -> Void = write ?? { data, url, overwrite in
                try writeAtomically(data, to: url, overwrite: overwrite, marker: sourceMarker)
            }
            if request.overwrite {
                // An unreadable or oversized original is never replaced.
                _ = try ScreenshotImageLoader.withSource(request.sourceURL, maximumBytes: maximumBytes) { _ in () }
            }
            let rendered = try renderCGImage(request.image.image, annotations: request.annotations, maximumPixels: maximumPixels)
            let type = request.overwrite ? UTType(filenameExtension: request.sourceURL.pathExtension) : .png
            guard let type, type.conforms(to: .image),
                  ((CGImageDestinationCopyTypeIdentifiers() as? [String]) ?? []).contains(type.identifier) else {
                throw CocoaError(.fileWriteUnsupportedScheme)
            }
            let bytes = NSMutableData()
            guard let destination = CGImageDestinationCreateWithData(bytes, type.identifier as CFString, 1, nil) else {
                throw CocoaError(.fileWriteUnknown)
            }
            let properties: [CFString: Any] = type.conforms(to: .jpeg)
                ? [kCGImageDestinationLossyCompressionQuality: 0.94] : [:]
            CGImageDestinationAddImage(destination, rendered, properties as CFDictionary)
            guard CGImageDestinationFinalize(destination) else { throw CocoaError(.fileWriteUnknown) }
            guard bytes.length <= maximumBytes else { throw CocoaError(.fileWriteOutOfSpace) }
            let data = bytes as Data
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw CocoaError(.fileReadCorruptFile) }
            // Prepare the preview from the exact encoded bytes before committing.
            // A successful write cannot be reported as failed by a later re-read.
            let preview = try ScreenshotImageLoader.decode(source, maximumPixels: maximumPixels)
            try Task.checkCancellation()
            if request.overwrite {
                try commit(data, request.sourceURL, true)
                return Saved(url: request.sourceURL, image: preview)
            }
            while true {
                let url = availableDestinationURL(for: request.sourceURL, fileManager: fileManager)
                try Task.checkCancellation()
                do {
                    try commit(data, url, false)
                    return Saved(url: url, image: preview)
                } catch let error as POSIXError where error.code == .EEXIST {
                    continue
                }
            }
        }
    }

    @MainActor static func render(
        image: NSImage,
        strokes: [ScreenshotAnnotationStroke]
    ) throws -> NSBitmapImageRep {
        try render(image: image, annotations: strokes.map(ScreenshotAnnotation.init(stroke:)))
    }

    @MainActor static func render(
        image: NSImage,
        annotations: [ScreenshotAnnotation]
    ) throws -> NSBitmapImageRep {
        var proposedRect = NSRect(origin: .zero, size: image.size)
        guard let cgImage = image.cgImage(forProposedRect: &proposedRect, context: nil, hints: nil) else {
            throw CocoaError(.fileWriteUnknown)
        }
        return NSBitmapImageRep(cgImage: try renderCGImage(cgImage, annotations: annotations,
                                                         maximumPixels: ScreenshotImageLoader.maximumDecodedPixels))
    }

    private static func renderCGImage(_ image: CGImage, annotations: [ScreenshotAnnotation],
                                      maximumPixels: Int) throws -> CGImage {
        guard !annotations.isEmpty else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: L10n.tr("Kaydedilecek işaretleme yok.")])
        }
        return try ScreenshotAnnotationRenderer.render(base: image, annotations: annotations, maximumPixels: maximumPixels)
    }

    private static func availableDestinationURL(
        for sourceURL: URL,
        fileManager: FileManager
    ) -> URL {
        let directory = sourceURL.deletingLastPathComponent()
        let baseName = sourceURL.deletingPathExtension().lastPathComponent + L10n.tr("-İşaretli")
        var candidate = directory.appendingPathComponent(baseName).appendingPathExtension("png")
        var index = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = directory
                .appendingPathComponent("\(baseName)-\(index)")
                .appendingPathExtension("png")
            index += 1
        }
        return candidate
    }

    static func writeAtomically(_ data: Data, to url: URL, overwrite: Bool, marker: Bool? = nil,
                                mark: (Bool, URL) throws -> Void = ScreenshotIdentity.setMarker) throws {
        try Task.checkCancellation()
        if overwrite, marker == nil { try data.write(to: url, options: .atomic); return }
        // Exclusive rename commits a complete PNG without overwriting another
        // app's file if it appeared after choosing the available name.
        let staged = url.deletingLastPathComponent().appendingPathComponent(".MacMaxxing-annotation-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: staged) }
        try data.write(to: staged, options: .atomic)
        // Attach the origin flag before committing. A metadata failure must
        // leave the original intact, not report failure after replacing it.
        if let marker { try mark(marker, staged) }
        if overwrite {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            if let permissions = attributes[.posixPermissions] {
                try FileManager.default.setAttributes([.posixPermissions: permissions], ofItemAtPath: staged.path)
            }
        }
        try Task.checkCancellation()
        let result = staged.path.withCString { source in
            url.path.withCString { target in
                renameatx_np(AT_FDCWD, source, AT_FDCWD, target, overwrite ? 0 : UInt32(RENAME_EXCL))
            }
        }
        guard result == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}

actor ScreenshotAnnotationWorker {
    static let shared = ScreenshotAnnotationWorker()
    private let operation: @Sendable (ScreenshotAnnotationService.Request) throws -> ScreenshotAnnotationService.Saved
    init(operation: @escaping @Sendable (ScreenshotAnnotationService.Request) throws -> ScreenshotAnnotationService.Saved = {
        try ScreenshotAnnotationService.perform($0)
    }) { self.operation = operation }
    func save(_ request: ScreenshotAnnotationService.Request) async throws -> ScreenshotAnnotationService.Saved {
        try operation(request)
    }
}
