import Foundation
import ImageIO
import CoreGraphics
import UniformTypeIdentifiers

struct LoadedScreenshotImage: @unchecked Sendable {
    // CGImage is immutable; AppKit presentation is created on the main actor.
    let image: CGImage
}

actor ScreenshotImageLoader {
    static let shared = ScreenshotImageLoader()
    static let maximumFileBytes = 256 * 1_024 * 1_024
    static let maximumDecodedPixels = 100_000_000
    static let maximumClipboardBytes = 512 * 1_024 * 1_024

    func load(_ url: URL, thumbnail: Bool) async throws -> LoadedScreenshotImage {
        try Self.read(url, thumbnail: thumbnail)
    }

    func clipboardData(for image: LoadedScreenshotImage) async throws -> Data {
        try BoundedImageEncoding.tiff(image.image, maximumBytes: Self.maximumClipboardBytes)
    }

    nonisolated static func read(_ url: URL, thumbnail: Bool = false,
                                access: ScreenshotFileAccess = .live,
                                maximumBytes: Int = ScreenshotImageLoader.maximumFileBytes,
                                maximumPixels: Int = ScreenshotImageLoader.maximumDecodedPixels) throws -> LoadedScreenshotImage {
        try access.withAccess(to: url) {
            try withSource(url, maximumBytes: maximumBytes) { source in
                try decode(source, thumbnail: thumbnail, maximumPixels: maximumPixels)
            }
        }
    }

    /// Caller owns folder access throughout any further operation on this file.
    nonisolated static func withSource<Value>(_ url: URL, maximumBytes: Int = ScreenshotImageLoader.maximumFileBytes,
                                              operation: (CGImageSource) throws -> Value) throws -> Value {
        try Task.checkCancellation()
        let data = try BoundedFileReader.read(url, maximumBytes: maximumBytes)
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { throw CocoaError(.fileReadCorruptFile) }
        return try operation(source)
    }

    nonisolated static func decode(_ source: CGImageSource, thumbnail: Bool = false,
                                   maximumPixels: Int = ScreenshotImageLoader.maximumDecodedPixels) throws -> LoadedScreenshotImage {
        try Task.checkCancellation()
        let image: CGImage?
        if thumbnail {
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: 600,
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
        } else {
            guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                  let width = properties[kCGImagePropertyPixelWidth] as? Int,
                  let height = properties[kCGImagePropertyPixelHeight] as? Int,
                  width > 0, height > 0, maximumPixels > 0, width <= maximumPixels / height else {
                throw CocoaError(.fileReadTooLarge)
            }
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(width, height),
                kCGImageSourceShouldCacheImmediately: true
            ] as CFDictionary)
        }
        guard let image else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        return LoadedScreenshotImage(image: image)
    }
}
