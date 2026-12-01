import AppKit
import Foundation
import ImageIO
import CoreGraphics

struct ClipboardImageCaptureRequest: Sendable {
    // Snapshot encoded bytes while the pasteboard still belongs to this copy.
    // Fetching them later can lose an observed image to a subsequent copy.
    let data: Data
}

struct CapturedClipboardImage: Sendable {
    let data: Data
    let width: Int
    let height: Int
    let deduplicationKey: String
}

/// All image objects are created and consumed on this serial worker. Only
/// immutable encoded bytes and dimensions cross back to the main actor.
actor ClipboardImageCaptureWorker {
    private let operation: @Sendable (ClipboardImageCaptureRequest) throws -> CapturedClipboardImage?
    init(operation: @escaping @Sendable (ClipboardImageCaptureRequest) throws -> CapturedClipboardImage? = {
        try ClipboardImageCaptureWorker.read($0)
    }) { self.operation = operation }

    func capture(_ request: ClipboardImageCaptureRequest) throws -> CapturedClipboardImage? {
        try Task.checkCancellation()
        return try autoreleasepool { try operation(request) }
    }

    nonisolated static func read(_ request: ClipboardImageCaptureRequest,
                                maximumSourceBytes: Int = ScreenshotImageLoader.maximumFileBytes,
                                maximumPixels: Int = ScreenshotImageLoader.maximumDecodedPixels,
                                maximumOutputBytes: Int = ScreenshotImageLoader.maximumClipboardBytes) throws -> CapturedClipboardImage? {
        let bytes = request.data
        guard maximumSourceBytes > 0, bytes.count <= maximumSourceBytes else { throw CocoaError(.fileReadTooLarge) }
        try validateSource(bytes, maximumPixels: maximumPixels)
        try Task.checkCancellation()
        guard let image = NSImage(data: bytes),
              let bitmap = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        let data = try BoundedImageEncoding.tiff(bitmap, maximumBytes: maximumOutputBytes)
        try Task.checkCancellation()
        let size = image.size
        guard size.width.isFinite, size.height.isFinite, size.width >= 0, size.height >= 0,
              size.width < CGFloat(Int.max), size.height < CGFloat(Int.max) else { throw CocoaError(.fileReadCorruptFile) }
        return CapturedClipboardImage(data: data, width: Int(size.width.rounded()), height: Int(size.height.rounded()),
                                      deduplicationKey: ClipboardImageIdentity.key(for: data))
    }

    nonisolated static func validateSource(_ bytes: Data, maximumPixels: Int) throws {
        guard maximumPixels > 0 else { throw CocoaError(.fileReadTooLarge) }
        if let source = CGImageSourceCreateWithData(bytes as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) {
            let count = CGImageSourceGetCount(source)
            guard count > 0, count <= 64 else { throw CocoaError(.fileReadTooLarge) }
            var remaining = maximumPixels
            for index in 0..<count {
                guard let properties = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
                      let width = properties[kCGImagePropertyPixelWidth] as? Int,
                      let height = properties[kCGImagePropertyPixelHeight] as? Int,
                      width > 0, height > 0, width <= remaining / height else { throw CocoaError(.fileReadTooLarge) }
                remaining -= width * height
            }
            return
        }
        // Preserve PDF image capture while checking its raster area first.
        guard let provider = CGDataProvider(data: bytes as CFData), let document = CGPDFDocument(provider),
              let page = document.page(at: 1) else { throw CocoaError(.fileReadCorruptFile) }
        let box = page.getBoxRect(.mediaBox)
        let width = ceil(box.width), height = ceil(box.height)
        guard width.isFinite, height.isFinite, width > 0, height > 0,
              width <= Double(maximumPixels) / height else { throw CocoaError(.fileReadTooLarge) }
    }
}
