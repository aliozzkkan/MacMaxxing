import Foundation
import MacMaxxingCore
import UniformTypeIdentifiers

enum ScreenshotHistoryReader {
    /// Denied or temporarily unavailable files must keep their recovery actions.
    /// Only confirmed absence hides the actions; fileExists cannot distinguish it.
    static func actionablePath(
        for path: String?,
        availability: (String) -> HistoryFileAvailability = { ScreenshotHistoryReader.availability(of: $0) }
    ) -> String? {
        guard let path, !path.isEmpty, availability(path) != .missing else { return nil }
        return path
    }

    static func availability(
        of path: String,
        inspect: (URL) throws -> Void = { _ = try $0.resourceValues(forKeys: [.isRegularFileKey]) },
        directoryNames: (URL) throws -> [String] = { try FileManager.default.contentsOfDirectory(atPath: $0.path) }
    ) -> HistoryFileAvailability {
        let url = URL(fileURLWithPath: path)
        let parent = url.deletingLastPathComponent()
        let scopedFolder = ScreenshotFolderAccess.beginAccess(to: parent)
        defer { scopedFolder?.stopAccessingSecurityScopedResource() }
        do {
            try inspect(url)
            return .present
        } catch {
            let failure = error as NSError
            guard (failure.domain == NSCocoaErrorDomain && failure.code == NSFileReadNoSuchFileError)
                || (failure.domain == NSPOSIXErrorDomain && failure.code == Int(ENOENT)) else { return .unavailable }
            // An offline volume or inaccessible parent is not evidence of deletion.
            guard let names = try? directoryNames(parent), !names.contains(url.lastPathComponent) else { return .unavailable }
            return .missing
        }
    }

    static func read(
        fileManager: FileManager = .default,
        defaults: UserDefaults? = UserDefaults(suiteName: "com.apple.screencapture")
    ) -> ScreenshotHistorySnapshot {
        let started = ProcessInfo.processInfo.systemUptime
        let directory = screenshotDirectory(fileManager: fileManager, defaults: defaults)
        let scopedFolder = ScreenshotFolderAccess.beginAccess(to: directory)
        defer { scopedFolder?.stopAccessingSecurityScopedResource() }
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey, .typeIdentifierKey]
        let urls: [URL]
        do {
            urls = try fileManager.contentsOfDirectory(
                at: directory, includingPropertiesForKeys: Array(keys), options: [.skipsHiddenFiles])
        } catch {
            let failure = error as NSError
            let reason: ScreenshotFolderFailure = ScreenshotFolderAccess.isPermissionError(error) ? .permissionDenied
                : ((failure.domain == NSCocoaErrorDomain && failure.code == NSFileReadNoSuchFileError)
                   || (failure.domain == NSPOSIXErrorDomain && failure.code == Int(ENOENT))) ? .missing : .readFailed
            return ScreenshotHistorySnapshot(items: [], scanStatus: .unavailable(directoryPath: directory.path, reason: reason),
                                             scanStartedAtUptime: started)
        }

        let items = urls.compactMap { url -> ScreenshotHistoryItem? in
            guard isLikelyScreenshot(url: url, keys: keys) else {
                return nil
            }

            let values = try? url.resourceValues(forKeys: [.contentModificationDateKey])
            let modifiedAt = values?.contentModificationDate ?? Date.distantPast
            return ScreenshotHistoryItem(
                id: url.path,
                name: url.lastPathComponent,
                path: url.path,
                modifiedAt: modifiedAt
            )
        }
        .sorted { lhs, rhs in
            lhs.modifiedAt > rhs.modifiedAt
        }

        return ScreenshotHistorySnapshot(items: Array(items.prefix(20)), scanStartedAtUptime: started)
    }

    static func screenshotDirectory(
        fileManager: FileManager = .default,
        defaults: UserDefaults? = UserDefaults(suiteName: "com.apple.screencapture")
    ) -> URL {
        if let rawLocation = defaults?.string(forKey: "location"), !rawLocation.isEmpty {
            let expanded = NSString(string: rawLocation).expandingTildeInPath
            return URL(fileURLWithPath: expanded, isDirectory: true)
        }

        return fileManager.homeDirectoryForCurrentUser.appendingPathComponent("Desktop", isDirectory: true)
    }

    private static func isLikelyScreenshot(url: URL, keys: Set<URLResourceKey>) -> Bool {
        guard let values = try? url.resourceValues(forKeys: keys),
              values.isRegularFile == true else {
            return false
        }

        guard values.isSymbolicLink != true else { return false }
        let isImage: Bool
        if let typeIdentifier = values.typeIdentifier,
           let type = UTType(typeIdentifier) {
            isImage = type.conforms(to: .image)
        } else {
            let imageExtensions: Set<String> = ["png", "jpg", "jpeg", "heic", "tiff"]
            isImage = imageExtensions.contains(url.pathExtension.lowercased())
        }
        guard isImage else { return false }
        if let marker = ScreenshotIdentity.marker(for: url) { return marker }
        return ScreenshotIdentity.hasScreenshotName(url.lastPathComponent)
    }
}
