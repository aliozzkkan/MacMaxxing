import Foundation
@testable import MacMaxxingApp
import XCTest

final class ScreenshotFolderAccessTests: XCTestCase {
    func testRecognizesNestedPermissionErrorsWithoutAssumingDesktop() {
        let permission = NSError(domain: NSPOSIXErrorDomain, code: Int(EACCES))
        let wrapper = NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError,
                              userInfo: [NSUnderlyingErrorKey: permission])
        XCTAssertTrue(ScreenshotFolderAccess.isPermissionError(wrapper))
        XCTAssertTrue(ScreenshotFolderAccess.isPermissionError(CocoaError(.fileWriteNoPermission)))
        XCTAssertFalse(ScreenshotFolderAccess.isPermissionError(CocoaError(.fileNoSuchFile)))
        XCTAssertFalse(ScreenshotFolderAccess.isPermissionError(NSError(domain: NSPOSIXErrorDomain, code: Int(EROFS))))
    }

    func testFolderBookmarkSurvivesPreferenceReload() throws {
        let suite = "MacMaxxingFolderAccessTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try ScreenshotFolderAccess.remember(folder, defaults: defaults)
        let reloaded = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        let bookmarks = try XCTUnwrap(reloaded.dictionary(forKey: ScreenshotFolderAccess.bookmarksKey) as? [String: Data])
        let data = try XCTUnwrap(bookmarks[folder.standardizedFileURL.resolvingSymlinksInPath().path])
        var stale = false
        let resolved = try URL(resolvingBookmarkData: data, options: .withoutUI, bookmarkDataIsStale: &stale)
        XCTAssertEqual(resolved.resolvingSymlinksInPath().path, folder.resolvingSymlinksInPath().path)
    }

    func testCorruptBookmarkDoesNotPreventRecovery() throws {
        let suite = "MacMaxxingFolderAccessTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let folder = FileManager.default.temporaryDirectory.resolvingSymlinksInPath()
        defaults.set([folder.path: Data("invalid".utf8)], forKey: ScreenshotFolderAccess.bookmarksKey)
        XCTAssertNil(ScreenshotFolderAccess.beginAccess(to: folder, defaults: defaults))
    }
}
