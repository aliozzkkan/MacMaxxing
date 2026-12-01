import AppKit
import Foundation
import MacMaxxingCore

@MainActor
enum ScreenshotHistoryActionService {
    private static var copyTickets: [NSPasteboard.Name: UUID] = [:]
    static func previewFirstItem(in snapshot: ScreenshotHistorySnapshot) {
        guard let path = firstPath(in: snapshot) else {
            return
        }

        preview(path: path)
    }

    static func revealFirstItem(in snapshot: ScreenshotHistorySnapshot) {
        guard let path = firstPath(in: snapshot) else {
            return
        }

        reveal(path: path)
    }

    static func open(path: String) {
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    static func reveal(path: String) {
        NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
    }

    static func preview(path: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/open")
        process.arguments = ["-b", "com.apple.Preview", path]
        process.standardOutput = Pipe()
        process.standardError = Pipe()
        try? process.run()
    }

    // Finder and FileManager can have different access to Trash. Keep the folder
    // scope alive for both attempts; neither method permanently deletes the file.
    // Do not preflight with fileExists: it also returns false for denied access.
    static func moveToTrash(
        path: String,
        trash: (URL) throws -> URL? = { url in
            var destination: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &destination)
            return destination as URL?
        },
        finderRecycle: (URL) throws -> Bool = { url in
            // The legacy workspace operation delegates to Finder, which can
            // move a Desktop file even when this process cannot access Trash.
            return try recycleThroughFinder(url)
        },
        report: (String) -> Void = { _ in },
        recycle: (URL) async throws -> [URL: URL] = { url in
            try await NSWorkspace.shared.recycle([url])
        }
    ) async throws {
        let url = URL(fileURLWithPath: path).standardizedFileURL
        report("Screenshot deletion started: \(url.lastPathComponent)")
        let scopedFolder = ScreenshotFolderAccess.beginAccess(to: url.deletingLastPathComponent())
        defer { scopedFolder?.stopAccessingSecurityScopedResource() }
        do {
            let movedURLs = try await recycle(url)
            guard movedURLs[url] != nil else {
                throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: path])
            }
            report("Screenshot workspace recycle confirmed")
        } catch {
            report("Screenshot workspace recycle failed: \(failureDetails(error)); source: \(ScreenshotHistoryReader.availability(of: path))")
            guard ScreenshotFolderAccess.isPermissionError(error) else { throw error }
            do {
                guard try trash(url) != nil else {
                    throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: path])
                }
                report("Screenshot FileManager trash confirmed")
            } catch {
                report("Screenshot FileManager trash failed: \(failureDetails(error)); source: \(ScreenshotHistoryReader.availability(of: path))")
                guard ScreenshotFolderAccess.isPermissionError(error) else { throw error }
                do {
                    guard try finderRecycle(url) else { throw error }
                    report("Screenshot Finder recycle confirmed")
                } catch {
                    report("Screenshot Finder recycle failed: \(failureDetails(error)); source: \(ScreenshotHistoryReader.availability(of: path))")
                    throw error
                }
            }
        }
    }

    private static func failureDetails(_ error: Error) -> String {
        var current: NSError? = error as NSError
        var details: [String] = []
        for _ in 0..<8 {
            guard let failure = current else { break }
            details.append("\(failure.domain) \(failure.code): \(failure.localizedDescription)")
            current = failure.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return details.joined(separator: " <- ")
    }

    // Finder may have access to Trash that this process lacks. Keep the original
    // path and filename: staging the screenshot cannot grant missing folder access.
    static func recycleThroughFinder(
        _ url: URL,
        operation: (URL) -> Bool = { item in
            var tag = 0
            return NSWorkspace.shared.performFileOperation(
                .recycleOperation, source: item.deletingLastPathComponent().path,
                destination: "", files: [item.lastPathComponent], tag: &tag
            )
        }
    ) throws -> Bool {
        operation(url)
    }

    @discardableResult
    static func copyImage(path: String, pasteboard: NSPasteboard = .general,
                          load: @Sendable (URL) async throws -> LoadedScreenshotImage = { url in
                              try await ScreenshotImageLoader.shared.load(url, thumbnail: false)
                          },
                          encode: @Sendable (LoadedScreenshotImage) async throws -> Data = { image in
                              try await ScreenshotImageLoader.shared.clipboardData(for: image)
                          }) async -> Bool {
        let revision = pasteboard.changeCount
        let ticket = UUID()
        copyTickets[pasteboard.name] = ticket
        defer { if copyTickets[pasteboard.name] == ticket { copyTickets.removeValue(forKey: pasteboard.name) } }
        do {
            let image = try await load(URL(fileURLWithPath: path))
            // A later copy takes precedence over an older, slow image read.
            guard !Task.isCancelled, pasteboard.changeCount == revision,
                  copyTickets[pasteboard.name] == ticket else { return false }
            let data = try await encode(image)
            guard !Task.isCancelled, pasteboard.changeCount == revision,
                  copyTickets[pasteboard.name] == ticket, !data.isEmpty,
                  data.count <= ScreenshotImageLoader.maximumClipboardBytes else { return false }
            pasteboard.clearContents()
            return pasteboard.setData(data, forType: .tiff)
        } catch {
            return false
        }
    }

    @discardableResult
    static func copyPath(path: String) -> Bool {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        return pasteboard.setString(path, forType: .string)
    }

    private static func firstPath(in snapshot: ScreenshotHistorySnapshot) -> String? {
        snapshot.firstExistingItem(fileExists: FileManager.default.fileExists(atPath:))?.path
    }
}
