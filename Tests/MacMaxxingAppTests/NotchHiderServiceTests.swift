import AppKit
import CoreGraphics
@testable import MacMaxxingApp
import XCTest

final class NotchHiderServiceTests: LocalizedTestCase {
    private static let missingStore = FileManager.default.temporaryDirectory
        .appendingPathComponent("missing-wallpaper-store-\(UUID().uuidString).plist")
    private static func temporaryRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    @MainActor
    func testCopyIsMadeOncePerSelectionEvenWithWhiteMenuText() async throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        var current = URL(fileURLWithPath: "/tmp/first.png")
        var writes = 0
        // The store keeps naming the old selection (it lags behind per-Space changes).
        let service = NotchHiderService(screenProvider: { screen }, readWallpaper: { _ in current },
            writeWallpaper: { _, _ in writes += 1 }, captureWallpaper: { _ in Self.solidImage(gray: 0.2) },
            menuBarUsesLightText: { true }, wallpaperStoreURL: Self.missingStore,
            restartWallpaperAgent: { _ in XCTFail("Must not restart WallpaperAgent") },
            requestScreenCaptureAccess: { XCTFail("Capture worked") }, legacyCacheRoot: root,
            menuBarBackgroundVisible: { false }, patchCooldown: 0, monitorsChanges: false)
        defer { service.stripWindow?.orderOut(nil) }
        await service.setHidden(true)
        XCTAssertEqual(service.state, .hidden)
        XCTAssertEqual(writes, 1, "A dark wallpaper still gets the copy, so the text never flips")
        let strip = try XCTUnwrap(service.stripWindow)
        for _ in 0..<5 { await service.reconcileWallpaper() }
        XCTAssertEqual(writes, 1, "Same selection is never copied twice")
        current = URL(fileURLWithPath: "/tmp/new.png")
        await service.reconcileWallpaper()
        XCTAssertEqual(writes, 2, "A newly selected wallpaper gets its own copy")
        XCTAssertTrue(service.stripWindow === strip)
        XCTAssertTrue(strip.isVisible)
        await service.setHidden(false)
        XCTAssertFalse(strip.isVisible)
        XCTAssertTrue(strip.ignoresMouseEvents)
        XCTAssertFalse(strip.canBecomeKey)
        XCTAssertFalse(strip.canBecomeMain)
        XCTAssertLessThan(strip.level.rawValue, Int(CGWindowLevelForKey(.mainMenuWindow)))
        XCTAssertEqual(strip.frame.maxY, screen.frame.maxY)
        XCTAssertEqual(strip.constrainFrameRect(strip.frame, to: screen), strip.frame)
    }

    @MainActor
    func testRestoreRetriesWithForcedAgentRestartThenReportsFailure() async throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = root.appendingPathComponent("Index.plist")
        let patched = root.appendingPathComponent("wallpaper/copy.png")
        let patchedStore = try Self.storeData(provider: "com.apple.wallpaper.choice.image", imageURL: patched)
        try patchedStore.write(to: store)
        try Self.storeData(provider: "com.apple.NeptuneOneExtension")
            .write(to: root.appendingPathComponent("wallpaper-store-backup.plist"))
        var restarts: [Bool] = []
        let service = NotchHiderService(screenProvider: { screen }, readWallpaper: { _ in nil },
            writeWallpaper: { _, _ in XCTFail("Must not change wallpaper") },
            wallpaperStoreURL: store,
            restartWallpaperAgent: { force in
                restarts.append(force)
                try? patchedStore.write(to: store) // A stuck agent writes its old selection back.
            },
            requestScreenCaptureAccess: {}, legacyCacheRoot: root,
            menuBarBackgroundVisible: { false }, restoreRetryInterval: 0, monitorsChanges: false)
        for _ in 0..<6 { await service.reconcileWallpaper() }
        XCTAssertEqual(restarts, [false, true, true], "Gives up after three attempts instead of looping")
        guard case .failed = service.state else { return XCTFail("Expected failure, got \(service.state)") }
    }

    @MainActor
    func testLegacyProcessedImageIsRestoredOnlyOnce() async throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root.appendingPathComponent("original"), withIntermediateDirectories: true)
        let original = root.appendingPathComponent("original/legacy.png")
        try Data([1, 2, 3]).write(to: original)
        var current = root.appendingPathComponent("processed/legacy.png")
        var writes = 0
        let service = NotchHiderService(screenProvider: { screen }, readWallpaper: { _ in current },
            writeWallpaper: { url, _ in current = url; writes += 1 }, captureWallpaper: { _ in nil },
            wallpaperStoreURL: Self.missingStore, restartWallpaperAgent: { _ in XCTFail("Must not restart WallpaperAgent") },
            requestScreenCaptureAccess: {}, legacyCacheRoot: root, menuBarBackgroundVisible: { false }, monitorsChanges: false)
        defer { service.stripWindow?.orderOut(nil) }
        await service.setHidden(true)
        XCTAssertEqual(current.resolvingSymlinksInPath(), original.resolvingSymlinksInPath())
        XCTAssertEqual(writes, 1)
        current = URL(fileURLWithPath: "/tmp/new.png")
        await service.setHidden(false)
        await service.setHidden(true)
        await service.reconcileWallpaper()
        XCTAssertEqual(current.path, "/tmp/new.png")
        XCTAssertEqual(writes, 1)
    }

    @MainActor
    func testScreenDisconnectionHidesStripAndReconnectionRestoresIt() async throws {
        let screen = try XCTUnwrap(NSScreen.main)
        var connected = true
        let root = try Self.temporaryRoot()
        defer { try? FileManager.default.removeItem(at: root) }
        let service = NotchHiderService(screenProvider: { connected ? screen : nil },
            readWallpaper: { _ in nil }, writeWallpaper: { _, _ in }, captureWallpaper: { _ in Self.solidImage(gray: 1) },
            wallpaperStoreURL: Self.missingStore, restartWallpaperAgent: { _ in XCTFail("Must not restart WallpaperAgent") },
            requestScreenCaptureAccess: {}, legacyCacheRoot: root, menuBarBackgroundVisible: { false }, monitorsChanges: false)
        defer { service.stripWindow?.orderOut(nil) }
        await service.setHidden(true)
        connected = false
        service.refreshState()
        XCTAssertEqual(service.state, .unsupported)
        XCTAssertFalse(try XCTUnwrap(service.stripWindow).isVisible)
        connected = true
        service.refreshState()
        XCTAssertEqual(service.state, .hidden)
        XCTAssertTrue(try XCTUnwrap(service.stripWindow).isVisible)
    }

    func testStripUsesActualTopEdgeForDifferentScreenOrigins() {
        for frame in [NSRect(x: 0, y: 0, width: 1512, height: 982),
                      NSRect(x: -1512, y: 200, width: 1512, height: 982)] {
            let strip = NotchHiderService.stripFrame(screenFrame: frame, notchHeight: 32, menuBarHeight: 33)
            XCTAssertEqual(strip.minX, frame.minX)
            XCTAssertEqual(strip.maxY, frame.maxY)
            XCTAssertEqual(strip.width, frame.width)
            XCTAssertEqual(strip.height, 33)
        }
    }

    func testModernWallpaperStoreUsesSelectedImageAndRejectsDynamicFallback() throws {
        let selected = URL(fileURLWithPath: "/tmp/new wallpaper.png")
        let configuration = try PropertyListSerialization.data(fromPropertyList: [
            "type": "imageFile", "url": ["relative": selected.absoluteString]
        ], format: .binary, options: 0)
        func store(provider: String, configuration: Data) throws -> Data {
            try PropertyListSerialization.data(fromPropertyList: ["Displays": ["display": [
                "Desktop": ["Content": ["Choices": [["Provider": provider, "Configuration": configuration]]]]
            ]]], format: .binary, options: 0)
        }
        XCTAssertEqual(NotchHiderService.selectedImageURL(in: try store(
            provider: "com.apple.wallpaper.choice.image", configuration: configuration), displayID: "display"), selected)
        XCTAssertNil(NotchHiderService.selectedImageURL(in: try store(
            provider: "com.apple.wallpaper.choice.sequoia", configuration: Data()), displayID: "display"))
        XCTAssertNil(NotchHiderService.selectedImageURL(in: try store(
            provider: "com.apple.wallpaper.choice.image", configuration: configuration), displayID: "other-display"))
        XCTAssertNil(NotchHiderService.selectedImageURL(in: Data("invalid".utf8), displayID: "display"))
    }


    @MainActor
    func testVisibleSystemMenuBarBackgroundIsReportedInsteadOfClaimingHidden() async throws {
        let screen = try XCTUnwrap(NSScreen.main)
        var backgroundVisible = true
        let service = NotchHiderService(screenProvider: { screen }, readWallpaper: { _ in nil },
            writeWallpaper: { _, _ in XCTFail("Must not change wallpaper") },
            menuBarUsesLightText: { false }, wallpaperStoreURL: Self.missingStore,
            restartWallpaperAgent: { _ in XCTFail("Must not restart WallpaperAgent") }, requestScreenCaptureAccess: {},
            legacyCacheRoot: FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString),
            menuBarBackgroundVisible: { backgroundVisible }, monitorsChanges: false)
        defer { service.stripWindow?.orderOut(nil) }
        await service.setHidden(true)
        XCTAssertEqual(service.state, .blockedByMenuBarBackground)
        XCTAssertFalse(service.state.isHidden)
        XCTAssertTrue(try XCTUnwrap(service.stripWindow).isVisible, "Strip stays ready for when the background is turned off")
        backgroundVisible = false
        service.refreshState()
        XCTAssertEqual(service.state, .hidden)
        await service.setHidden(false)
        XCTAssertEqual(service.state, .visible)
        XCTAssertNotNil(NotchHiderService.menuBarSettingsURL)
    }

    private static func storeData(provider: String, imageURL: URL? = nil) throws -> Data {
        var choice: [String: Any] = ["Provider": provider, "Files": [Any]()]
        if let imageURL {
            choice["Configuration"] = try PropertyListSerialization.data(fromPropertyList: [
                "type": "imageFile", "url": ["relative": imageURL.absoluteString]], format: .binary, options: 0)
        } else {
            choice["Configuration"] = Data()
        }
        let desktop: [String: Any] = ["Content": ["Choices": [choice]], "LastSet": Date(timeIntervalSince1970: 0)]
        return try PropertyListSerialization.data(fromPropertyList: [
            "Displays": ["display": ["Desktop": desktop, "Type": "individual"]],
            "Spaces": ["space": ["Displays": ["display": ["Desktop": desktop]]]],
        ], format: .binary, options: 0)
    }

    private static func solidImage(gray: CGFloat) -> CGImage {
        let context = CGContext(data: nil, width: 40, height: 20, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.setFillColor(CGColor(gray: gray, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 40, height: 20))
        return context.makeImage()!
    }

    @MainActor
    func testDarkMenuTextPatchesCapturedWallpaperAndDisablingRestoresOriginalStore() async throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let store = root.appendingPathComponent("Index.plist")
        let original = try Self.storeData(provider: "com.apple.NeptuneOneExtension")
        try original.write(to: store)
        var lightText = false
        var restarts = 0
        var written: URL?
        let service = NotchHiderService(screenProvider: { screen }, readWallpaper: { _ in written },
            writeWallpaper: { url, _ in
                written = url
                try Self.storeData(provider: "com.apple.wallpaper.choice.image", imageURL: url).write(to: store)
                lightText = true
            },
            captureWallpaper: { _ in Self.solidImage(gray: 1) },
            menuBarUsesLightText: { lightText }, wallpaperStoreURL: store,
            restartWallpaperAgent: { _ in restarts += 1 }, requestScreenCaptureAccess: { XCTFail("Capture worked") },
            legacyCacheRoot: root,
            menuBarBackgroundVisible: { false }, monitorsChanges: false)
        defer { service.stripWindow?.orderOut(nil) }

        await service.setHidden(true)
        XCTAssertEqual(service.state, .hidden)
        let patched = try XCTUnwrap(written)
        XCTAssertEqual(patched.deletingLastPathComponent().lastPathComponent, "wallpaper")
        let source = try XCTUnwrap(CGImageSourceCreateWithURL(patched as CFURL, nil))
        let image = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(CGFloat(image.width), screen.frame.width * screen.backingScaleFactor)
        let rep = NSBitmapImageRep(cgImage: image)
        XCTAssertEqual(rep.colorAt(x: 5, y: 1)?.brightnessComponent ?? 1, 0, accuracy: 0.01, "Top band is black")
        XCTAssertEqual(rep.colorAt(x: 5, y: image.height - 2)?.brightnessComponent ?? 0, 1, accuracy: 0.01, "Wallpaper kept below")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("wallpaper-store-backup.plist").path))

        // Once the menu text is white, nothing is rewritten again.
        let firstPatch = patched
        await service.reconcileWallpaper()
        XCTAssertEqual(written, firstPatch)
        XCTAssertEqual(restarts, 0)

        await service.setHidden(false)
        XCTAssertEqual(restarts, 1)
        XCTAssertEqual(service.state, .visible)
        let restored = try XCTUnwrap(try PropertyListSerialization.propertyList(from: Data(contentsOf: store), format: nil) as? NSDictionary)
        let expected = try XCTUnwrap(try PropertyListSerialization.propertyList(from: original, format: nil) as? NSDictionary)
        XCTAssertEqual(restored, expected, "Every patched entry, including per-Space ones, gets its original back")
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("wallpaper-store-backup.plist").path),
            "Backup is kept until the restored store is verified")
        await service.reconcileWallpaper()
        XCTAssertEqual(restarts, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("wallpaper").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("wallpaper-store-backup.plist").path))
    }

    @MainActor
    func testMissingCaptureReportsPermissionAndKeepsWallpaper() async throws {
        let screen = try XCTUnwrap(NSScreen.main)
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        var permissionRequests = 0
        let service = NotchHiderService(screenProvider: { screen }, readWallpaper: { _ in nil },
            writeWallpaper: { _, _ in XCTFail("Must not change wallpaper") }, captureWallpaper: { _ in nil },
            menuBarUsesLightText: { false }, wallpaperStoreURL: Self.missingStore,
            restartWallpaperAgent: { _ in XCTFail("Must not restart WallpaperAgent") },
            requestScreenCaptureAccess: { permissionRequests += 1 }, legacyCacheRoot: root,
            menuBarBackgroundVisible: { false }, monitorsChanges: false)
        defer { service.stripWindow?.orderOut(nil) }
        await service.setHidden(true)
        await service.setHidden(false)
        await service.setHidden(true)
        XCTAssertEqual(permissionRequests, 1, "Screen Recording is requested at most once per run")
        guard case .failed(let message) = service.state else { return XCTFail("Expected failure, got \(service.state)") }
        XCTAssertFalse(message.isEmpty)
        XCTAssertTrue(try XCTUnwrap(service.stripWindow).isVisible, "The strip still covers the notch")
    }

    func testBackupMergeKeepsFirstSeenOriginalForEachPatchedEntry() throws {
        let marker = "/tmp/notch/wallpaper"
        func desktop(_ provider: String, _ url: String? = nil) throws -> [String: Any] {
            let data = try PropertyListSerialization.propertyList(from: Self.storeData(provider: provider,
                imageURL: url.map { URL(fileURLWithPath: $0) }), format: nil) as! [String: Any]
            return ((data["Displays"] as! [String: Any])["display"] as! [String: Any])["Desktop"] as! [String: Any]
        }
        let ours = try desktop("com.apple.wallpaper.choice.image", marker + "/a.png")
        let aerial = try desktop("com.apple.NeptuneOneExtension")
        let sequoia = try desktop("com.apple.wallpaper.choice.sequoia")
        let backup: [String: Any] = ["Spaces": ["one": ["Desktop": aerial], "two": ["Desktop": sequoia]]]
        let current: [String: Any] = ["Spaces": ["one": ["Desktop": ours], "two": ["Desktop": sequoia], "three": ["Desktop": ours]]]
        XCTAssertTrue(NotchHiderService.containsPatchedEntry(current, marker: marker))
        let result = NotchHiderService.replacingPatchedEntries(in: current, from: backup, marker: marker)
        XCTAssertEqual(result.replaced, 2)
        XCTAssertFalse(NotchHiderService.containsPatchedEntry(result.plist, marker: marker))
        let spaces = (result.plist as! [String: Any])["Spaces"] as! [String: Any]
        XCTAssertEqual((spaces["one"] as! NSDictionary), ["Desktop": aerial] as NSDictionary)
        XCTAssertNil(spaces["three"], "A Space created while the copy was set falls back to the restored default")
        XCTAssertFalse(NotchHiderService.containsPatchedEntry(backup, marker: marker))
    }
}
