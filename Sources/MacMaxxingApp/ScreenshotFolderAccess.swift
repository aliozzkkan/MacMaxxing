import AppKit
import Foundation
import MacMaxxingCore

/// An operation keeps the selected folder open until its final read/write.
/// Injectable access functions let tests check that lifetime without TCC prompts.
struct ScreenshotFileAccess: Sendable {
    let begin: @Sendable (URL) -> URL?
    let end: @Sendable (URL) -> Void

    static let live = ScreenshotFileAccess(
        begin: { ScreenshotFolderAccess.beginAccess(to: $0) },
        end: { $0.stopAccessingSecurityScopedResource() }
    )

    func withAccess<Value>(to file: URL, operation: () throws -> Value) rethrows -> Value {
        let folder = begin(file.deletingLastPathComponent())
        defer { if let folder { end(folder) } }
        return try operation()
    }
}

/// Access is granted by the system picker for the screenshot's actual folder,
/// rather than inferred from a privacy toggle or a hard-coded Desktop path.
enum ScreenshotFolderAccess {
    static let bookmarksKey = "screenshotFolderAccessBookmarks"

    static func isPermissionError(_ error: Error) -> Bool {
        var current: NSError? = error as NSError
        for _ in 0..<8 {
            guard let value = current else { return false }
            if value.domain == NSCocoaErrorDomain,
               [NSFileReadNoPermissionError, NSFileWriteNoPermissionError].contains(value.code) {
                return true
            }
            if value.domain == NSPOSIXErrorDomain, [Int(EACCES), Int(EPERM)].contains(value.code) {
                return true
            }
            current = value.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        return false
    }

    private static func normalized(_ folder: URL) -> URL {
        folder.standardizedFileURL.resolvingSymlinksInPath()
    }

    static func remember(_ folder: URL, defaults: UserDefaults = .standard) throws {
        let scoped = folder.startAccessingSecurityScopedResource()
        defer { if scoped { folder.stopAccessingSecurityScopedResource() } }
        // Non-sandboxed builds can receive implicit scope from the picker.
        let bookmark: Data
        do {
            bookmark = try folder.bookmarkData(options: .withSecurityScope)
        } catch {
            bookmark = try folder.bookmarkData(options: .minimalBookmark)
        }
        var bookmarks = defaults.dictionary(forKey: bookmarksKey) as? [String: Data] ?? [:]
        bookmarks[normalized(folder).path] = bookmark
        defaults.set(bookmarks, forKey: bookmarksKey)
    }

    /// Caller balances the returned URL with stopAccessingSecurityScopedResource.
    static func beginAccess(to folder: URL, defaults: UserDefaults = .standard) -> URL? {
        let bookmarks = defaults.dictionary(forKey: bookmarksKey) as? [String: Data] ?? [:]
        guard let data = bookmarks[normalized(folder).path] else { return nil }
        var stale = false
        let resolved: URL
        do {
            resolved = try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI],
                               bookmarkDataIsStale: &stale)
        } catch {
            guard let url = try? URL(resolvingBookmarkData: data, options: .withoutUI,
                                    bookmarkDataIsStale: &stale) else { return nil }
            resolved = url
        }
        guard normalized(resolved) == normalized(folder) else { return nil }
        let scoped = resolved.startAccessingSecurityScopedResource()
        if stale { try? remember(resolved, defaults: defaults) }
        return scoped ? resolved : nil
    }

    @MainActor
    static func requestAccess(to folder: URL) throws -> Bool {
        let picker = NSOpenPanel()
        picker.title = L10n.tr("Ekran Görüntüsü Klasörüne Erişim")
        picker.message = L10n.tr("Ekran görüntülerini okuyup yönetebilmek için aşağıdaki klasörü seçin.")
            + "\n" + folder.path
        picker.prompt = L10n.tr("Erişim Ver")
        picker.canChooseFiles = false
        picker.canChooseDirectories = true
        picker.canCreateDirectories = false
        picker.allowsMultipleSelection = false
        picker.directoryURL = folder
        guard AppWindowChrome.runModal(for: picker, operation: { picker.runModal() }) == .OK, let selected = picker.url else { return false }
        guard normalized(selected) == normalized(folder) else {
            throw CocoaError(.fileReadNoPermission, userInfo: [
                NSLocalizedDescriptionKey: L10n.tr("Ekran görüntüsünün bulunduğu klasör seçilmedi. Dosya yerinde bırakıldı.")
            ])
        }
        try remember(selected)
        return true
    }
}
