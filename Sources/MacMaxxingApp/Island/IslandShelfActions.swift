import Foundation
import MacMaxxingCore

/// Pure logic behind the island shelf's tray actions: running one on several files and picking the
/// few most relevant actions for files that were just dropped.
/// Extra inputs of actions that need them (currently only the trim range).
struct FileShelfActionOptions: Sendable {
    var trimStart: Double = 0
    var trimEnd: Double = 0
}

extension FileShelfTrayAction {
    /// The strip never offers more than this many actions.
    static let maximumSuggestions = 4

    /// Short capsule label for the "Az önce eklendi" strip.
    var stripTitle: String {
        switch self {
        case .toJPEG: return "JPG"
        case .toPNG: return "PNG"
        case .toHEIC: return "HEIC"
        case .toTIFF: return "TIFF"
        case .resizeLarge, .resizeMedium, .resizeSmall: return L10n.tr("Küçült")
        case .removeBackground: return L10n.tr("Arka planı sil")
        case .compressVideo: return L10n.tr("Sıkıştır")
        default: return title
        }
    }

    /// Runs the action on `urls` (call it off the main actor) and returns the new files. Files an
    /// action cannot handle are skipped; throws `.nothingToDo` when none fit.
    func perform(on urls: [URL], archiveName: String, compressedSuffix: String, mergedName: String,
                 options: FileShelfActionOptions = FileShelfActionOptions()) async throws -> [URL] {
        let images = urls.filter(FileShelfTransformService.isImage)
        func each(_ files: [URL], _ transform: (URL) throws -> URL) throws -> [URL] {
            guard !files.isEmpty else { throw FileShelfTransformError.nothingToDo }
            return try files.map { url in
                try Task.checkCancellation()
                return try transform(url)
            }
        }
        switch self {
        case .zip:
            guard !urls.isEmpty else { throw FileShelfTransformError.nothingToDo }
            return [try await FileShelfTransformService.zip(urls, archiveName: archiveName)]
        case .toJPEG: return try each(images) { try FileShelfTransformService.convertImage($0, to: .jpeg) }
        case .toPNG: return try each(images) { try FileShelfTransformService.convertImage($0, to: .png) }
        case .toHEIC: return try each(images) { try FileShelfTransformService.convertImage($0, to: .heic) }
        case .toTIFF: return try each(images) { try FileShelfTransformService.convertImage($0, to: .tiff) }
        case .resizeLarge, .resizeMedium, .resizeSmall:
            let edge = resizeTarget?.rawValue ?? FileShelfResizeTarget.medium.rawValue
            return try each(images) { try FileShelfTransformService.resizeImage($0, maxEdge: edge) }
        case .removeBackground: return try each(images) { try FileShelfTransformService.removeBackground($0) }
        case .compressVideo:
            let videos = urls.filter(FileShelfTransformService.isVideo)
            guard !videos.isEmpty else { throw FileShelfTransformError.nothingToDo }
            var results: [URL] = []
            for video in videos {
                try Task.checkCancellation()
                results.append(try await FileShelfTransformService.compressVideo(video, nameSuffix: compressedSuffix))
            }
            return results
        case .mergePDF:
            let mergeable = urls.filter { FileShelfTransformService.isImage($0) || FileShelfTransformService.isPDF($0) }
            guard !mergeable.isEmpty else { throw FileShelfTransformError.nothingToDo }
            return [try FileShelfTransformService.mergePDF(mergeable, name: mergedName)]
        case .toWebP: return try each(images) { try FileShelfTransformService.convertImage($0, to: .webp) }
        case .extractAudio:
            return try await eachAsync(urls.filter { FileShelfTransformService.isVideo($0) || FileShelfTransformService.isAudio($0) }) {
                try await FileShelfTransformService.extractAudio($0)
            }
        case .toWAV:
            return try await eachAsync(urls.filter(FileShelfTransformService.isAudio)) { try await FileShelfTransformService.convertToWAV($0) }
        case .makeGIF:
            return try await eachAsync(urls.filter(FileShelfTransformService.isVideo)) { try await FileShelfTransformService.makeGIF($0) }
        case .trim:
            return try await eachAsync(urls.filter { FileShelfTransformService.isVideo($0) || FileShelfTransformService.isAudio($0) }) {
                try await FileShelfTransformService.trim($0, start: options.trimStart, end: options.trimEnd)
            }
        case .convertMP4:
            return try await eachAsync(urls.filter(FileShelfTransformService.isMP4Convertible)) { try await FileShelfTransformService.convertToMP4($0) }
        case .compressTo8, .compressTo25, .compressTo50, .compressTo100:
            let megabytes = targetSizeMB ?? 25
            return try await eachAsync(urls.filter(FileShelfTransformService.isVideo)) {
                try await FileShelfTransformService.compressToTargetSize($0, megabytes: megabytes).url
            }
        case .stripMetadata:
            let files = urls.filter { FileShelfTransformService.isImage($0) || FileShelfTransformService.isVideo($0) }
            return try await eachAsync(files) {
                FileShelfTransformService.isImage($0)
                    ? try FileShelfTransformService.stripImageMetadata($0)
                    : try await FileShelfTransformService.stripVideoMetadata($0)
            }
        case .splitPDF:
            let pdfs = urls.filter(FileShelfTransformService.isPDF)
            guard !pdfs.isEmpty else { throw FileShelfTransformError.nothingToDo }
            // The folder is what lands on the shelf, not every page.
            return try pdfs.compactMap { try FileShelfTransformService.splitPDF($0).first?.deletingLastPathComponent() }
        case .extractText:
            // Writes the .txt files, records the history and fills the clipboard.
            return try await ShelfOCRService.extractText(from: urls.filter {
                FileShelfTransformService.isImage($0) || FileShelfTransformService.isPDF($0)
            })
        case .airDrop: return []
        }
    }

    private func eachAsync(_ files: [URL], _ transform: (URL) async throws -> URL) async throws -> [URL] {
        guard !files.isEmpty else { throw FileShelfTransformError.nothingToDo }
        var results: [URL] = []
        for file in files {
            try Task.checkCancellation()
            results.append(try await transform(file))
        }
        return results
    }

    /// Up to four of the most useful applicable actions for freshly dropped items, in priority order:
    /// image edits first, then video compression, merging, zipping and AirDrop.
    static func suggestions(for items: [FileShelfItem], limit: Int = FileShelfTrayAction.maximumSuggestions) -> [FileShelfTrayAction] {
        let urls = items.filter { $0.kind == .file }.map { URL(fileURLWithPath: $0.path) }
        guard !urls.isEmpty else { return [] }
        let images = urls.filter(FileShelfTransformService.isImage)
        var ordered: [FileShelfTrayAction] = []
        if !images.isEmpty {
            ordered.append(.removeBackground)
            ordered.append(.resizeMedium)
            // Offer a format only when some image is not in it already.
            let extensions = Set(images.map { $0.pathExtension.lowercased() })
            if extensions != ["jpg"] && extensions != ["jpeg"] { ordered.append(.toJPEG) }
            if extensions != ["png"] { ordered.append(.toPNG) }
            if FileShelfImageFormat.heic.isWritable, extensions != ["heic"] { ordered.append(.toHEIC) }
        }
        if urls.contains(where: FileShelfTransformService.isVideo) { ordered.append(.compressVideo) }
        let mergeable = urls.filter { FileShelfTransformService.isImage($0) || FileShelfTransformService.isPDF($0) }
        if mergeable.count > 1 { ordered.append(.mergePDF) }
        ordered.append(.zip)
        ordered.append(.airDrop)
        // Single images: background removal and resize lead; keep the order stable and capped.
        return Array(ordered.filter { $0.isApplicable(to: items) }.prefix(max(0, limit)))
    }
}
