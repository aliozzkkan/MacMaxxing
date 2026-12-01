import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers

/// The document is created off the main actor, then exclusively handed to its
/// main-actor PDFView. The CGImage is immutable and capped to the popup display.
enum SecureShelfLoadedPreview: @unchecked Sendable {
    case image(CGImage)
    case pdf(PDFDocument)
    case unsupported
}

enum SecureShelfPreviewLoader {
    static let maximumImagePixels = 100_000_000
    static let maximumPreviewDimension = 1_200

    static func load(_ data: Data, name: String) throws -> SecureShelfLoadedPreview {
        try Task.checkCancellation()
        let ext = URL(fileURLWithPath: name).pathExtension
        if UTType(filenameExtension: ext)?.conforms(to: .pdf) == true || data.prefix(5) == Data("%PDF-".utf8) {
            guard let document = PDFDocument(data: data) else { throw CocoaError(.fileReadCorruptFile) }
            try Task.checkCancellation()
            return .pdf(document)
        }
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return .unsupported }
        guard CGImageSourceGetType(source) != nil else { return .unsupported }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [String: Any],
              let width = (properties[kCGImagePropertyPixelWidth as String] as? NSNumber)?.intValue,
              let height = (properties[kCGImagePropertyPixelHeight as String] as? NSNumber)?.intValue,
              width > 0, height > 0, width <= maximumImagePixels / height else { throw CocoaError(.fileReadTooLarge) }
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPreviewDimension,
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { throw CocoaError(.fileReadCorruptFile) }
        try Task.checkCancellation()
        return .image(image)
    }
}
