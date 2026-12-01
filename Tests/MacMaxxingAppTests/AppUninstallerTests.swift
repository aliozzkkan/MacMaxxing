import AppKit
import MacMaxxingCore
import SwiftUI
import XCTest
@testable import MacMaxxingApp

// MARK: - Test doubles

private final class FakeRecycler: TrashRecycler, @unchecked Sendable {
    private let lock = NSLock()
    private var _calls: [String] = []
    var failing: [String: Error] = [:]
    var calls: [String] { lock.lock(); defer { lock.unlock() }; return _calls }

    private func record(_ path: String) { lock.withLock { _calls.append(path) } }

    func recycle(_ path: String) async throws {
        record(path)
        if let error = failing[path] { throw error }
    }
}

/// A file system that exists only in memory: every `.app` path is a folder, nothing else exists.
private struct FakeAppFileSystem: LeftoverFileSystem {
    var links: [String: String] = [:]
    func contents(of directory: String) -> [String] { [] }
    func exists(_ path: String) -> Bool { path.hasSuffix(".app") }
    func isSymlink(_ path: String) -> Bool { links[path] != nil }
    func isDirectory(_ path: String) -> Bool { path.hasSuffix(".app") }
    func resolved(_ path: String) -> String { links[path] ?? path }
    func size(of path: String, isCancelled: () -> Bool) -> Int64? { 0 }
}

final class AppUninstallerTests: LocalizedTestCase {
    private var temporaryRoots: [URL] = []

    override func tearDown() {
        // Only ever removes directories this test created itself under the temporary folder.
        for url in temporaryRoots where url.path.contains("/appuninstaller-test-") {
            try? FileManager.default.removeItem(at: url)
        }
        temporaryRoots = []
        super.tearDown()
    }

    // MARK: Fixtures

    private let app = UninstallableApp(path: "/Applications/Bar App.app", bundleID: "com.foo.bar", name: "Bar App", teamID: nil)

    private func makeBase() throws -> URL {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent("appuninstaller-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        temporaryRoots.append(base)
        return base
    }

    private func makeHome() throws -> String {
        let home = try makeBase().appendingPathComponent("Home", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        return home.path
    }

    @discardableResult
    private func make(_ home: String, _ relative: String, folder: Bool = false, bytes: Int = 10) throws -> String {
        let path = home + "/" + relative
        let url = URL(fileURLWithPath: path)
        if folder {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            try Data(count: bytes).write(to: url.appendingPathComponent("data.bin"))
        } else {
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(count: bytes).write(to: url)
        }
        return path
    }

    private func policy(_ home: String, running: [RunningAppInfo] = []) -> AppUninstallPolicy {
        var policy = AppUninstallPolicy(home: home, fileSystem: RealLeftoverFileSystem())
        policy.runningApps = { running }
        return policy
    }

    private func names(_ items: [LeftoverItem]) -> [String] { items.map { ($0.path as NSString).lastPathComponent } }

    private func populate(_ home: String) throws {
        for (root, name) in [("Caches", "com.foo.bar"), ("Caches", "com.foo.barista"), ("Caches", "COM.FOO.BAR"),
                             ("Application Support", "com.foo.bar"), ("Application Support", "Bar App"),
                             ("Application Support", "Bar Application"), ("Application Support", "bar app"),
                             ("Logs", "Bar App"), ("Logs", "com.foo.barista"),
                             ("Containers", "com.foo.bar"), ("Containers", "com.foo.bar.helper"),
                             ("Application Scripts", "com.foo.bar"), ("WebKit", "com.foo.bar"),
                             ("HTTPStorages", "com.foo.bar"), ("HTTPStorages", "com.foo.barista")] {
            try make(home, "Library/\(root)/\(name)", folder: true)
        }
        for (root, name) in [("Preferences", "com.foo.bar.plist"), ("Preferences", "com.foo.barista.plist"),
                             ("Preferences/ByHost", "com.foo.bar.ABC-123.plist"),
                             ("Preferences/ByHost", "com.foo.bar.x.y.plist"),
                             ("Preferences/ByHost", "com.foo.barista.ABC-123.plist"),
                             ("LaunchAgents", "com.foo.bar.plist"), ("LaunchAgents", "com.foo.bar.helper.plist"),
                             ("LaunchAgents", "com.foo.barista.plist"), ("LaunchAgents", "com.foo.bar"),
                             ("Saved Application State", "com.foo.bar.savedState"),
                             ("Saved Application State", "com.foo.barista.savedState"),
                             ("HTTPStorages", "com.foo.bar.binarycookies"),
                             ("Cookies", "com.foo.bar.binarycookies"), ("Cookies", "com.foo.barista.binarycookies")] {
            try make(home, "Library/\(root)/\(name)")
        }
        for name in ["ABCDE12345.com.foo.bar", "group.com.foo.bar", "ABCDE12345.com.foo.barista", "group.com.foo.bar.extra"] {
            try make(home, "Library/Group Containers/\(name)", folder: true)
        }
    }

    // MARK: Scanner

    func testScannerFindsExactMatchesAndRejectsLookAlikes() throws {
        let home = try makeHome()
        try populate(home)
        let items = AppLeftoverScanner(policy: policy(home)).scan(app)
        let found = Set(items.map { $0.path.replacingOccurrences(of: home + "/Library/", with: "") })
        XCTAssertEqual(found, [
            "Caches/com.foo.bar",
            "Application Support/com.foo.bar", "Application Support/Bar App",
            "Logs/Bar App",
            "Containers/com.foo.bar", "Application Scripts/com.foo.bar", "WebKit/com.foo.bar",
            "HTTPStorages/com.foo.bar", "HTTPStorages/com.foo.bar.binarycookies",
            "Preferences/com.foo.bar.plist", "Preferences/ByHost/com.foo.bar.ABC-123.plist",
            "LaunchAgents/com.foo.bar.plist", "LaunchAgents/com.foo.bar.helper.plist",
            "Saved Application State/com.foo.bar.savedState",
            "Cookies/com.foo.bar.binarycookies",
            "Group Containers/ABCDE12345.com.foo.bar", "Group Containers/group.com.foo.bar"
        ])
    }

    func testGroupContainersAreUncheckedWithNoteOthersChecked() throws {
        let home = try makeHome()
        try populate(home)
        let items = AppLeftoverScanner(policy: policy(home)).scan(app)
        let groups = items.filter { $0.category == .groupContainers }
        XCTAssertEqual(groups.count, 2)
        XCTAssertTrue(groups.allSatisfy { !$0.isSelectedByDefault && $0.note != nil })
        let others = items.filter { $0.category != .groupContainers }
        XCTAssertTrue(others.filter { !$0.path.hasSuffix("/Bar App") }.allSatisfy(\.isSelectedByDefault))
    }

    func testFoldersMatchedOnlyByDisplayNameAreNotSelectedByDefault() throws {
        let home = try makeHome()
        try populate(home)
        let items = AppLeftoverScanner(policy: policy(home)).scan(app)
        let byName = items.filter { $0.path.hasSuffix("/Bar App") }
        XCTAssertEqual(byName.count, 2)
        XCTAssertTrue(byName.allSatisfy { !$0.isSelectedByDefault && $0.note == nil })
        let byID = try XCTUnwrap(items.first { $0.path.hasSuffix("Application Support/com.foo.bar") })
        XCTAssertTrue(byID.isSelectedByDefault)
    }

    func testMatchesOnlyByNameDistinguishesIdentifierFromName() {
        let a = UninstallableApp(path: "/Applications/X.app", bundleID: "com.foo.bar", name: "Bar", teamID: nil)
        XCTAssertTrue(LeftoverMatcher.matchesOnlyByName(category: .applicationSupport, name: "Bar", app: a))
        XCTAssertTrue(LeftoverMatcher.matchesOnlyByName(category: .logs, name: "Bar", app: a))
        XCTAssertFalse(LeftoverMatcher.matchesOnlyByName(category: .applicationSupport, name: "com.foo.bar", app: a))
        XCTAssertFalse(LeftoverMatcher.matchesOnlyByName(category: .applicationSupport, name: "Barista", app: a))
        XCTAssertFalse(LeftoverMatcher.matchesOnlyByName(category: .caches, name: "com.foo.bar", app: a))
    }

    func testByHostRequiresSingleTokenBetweenIDAndExtension() throws {
        let home = try makeHome()
        try populate(home)
        let items = AppLeftoverScanner(policy: policy(home)).scan(app)
        let prefs = names(items.filter { $0.category == .preferences })
        XCTAssertEqual(Set(prefs), ["com.foo.bar.plist", "com.foo.bar.ABC-123.plist"])
    }

    func testSymlinkEscapingTheRootIsRejected() throws {
        let home = try makeHome()
        let outside = try makeBase().appendingPathComponent("elsewhere", isDirectory: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try Data(count: 4).write(to: outside.appendingPathComponent("precious.txt"))
        try FileManager.default.createDirectory(atPath: home + "/Library/Caches", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: home + "/Library/Caches/com.foo.bar", withDestinationPath: outside.path)
        try make(home, "Library/Application Support/other", folder: true)
        try FileManager.default.createSymbolicLink(atPath: home + "/Library/Application Support/Bar App",
                                                   withDestinationPath: home + "/Library/Application Support/other")
        let items = AppLeftoverScanner(policy: policy(home)).scan(app)
        XCTAssertFalse(items.contains { $0.category == .caches }, "a link out of the root must never be listed")
        // A link that stays inside its own root is still a valid leftover.
        XCTAssertTrue(items.contains { $0.path.hasSuffix("Application Support/Bar App") })
    }

    func testSymlinkedRootFolderIsRejected() throws {
        let home = try makeHome()
        let outside = try makeBase().appendingPathComponent("moved-caches", isDirectory: true)
        try FileManager.default.createDirectory(at: outside.appendingPathComponent("com.foo.bar"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(atPath: home + "/Library", withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: home + "/Library/Caches", withDestinationPath: outside.path)
        let p = policy(home)
        XCTAssertNil(p.validatedCategory(for: home + "/Library/Caches/com.foo.bar", app: app))
        XCTAssertTrue(AppLeftoverScanner(policy: p).scan(app).isEmpty)
        XCTAssertNil(CacheFolderScanner(policy: p).validate(path: home + "/Library/Caches/com.foo.bar"))
    }

    func testMissingFoldersYieldNothing() throws {
        let home = try makeHome()
        XCTAssertTrue(AppLeftoverScanner(policy: policy(home)).scan(app).isEmpty)
        XCTAssertTrue(AppLeftoverScanner(policy: policy(home)).scan(UninstallableApp(path: "/Applications/X.app", bundleID: "", name: "X", teamID: nil)).isEmpty)
    }

    func testMeasureFillsSizesAndStopsWhenCancelled() throws {
        let home = try makeHome()
        try make(home, "Library/Caches/com.foo.bar", folder: true, bytes: 20_000)
        let p = policy(home)
        let items = AppLeftoverScanner(policy: p).scan(app)
        let measured = AppLeftoverScanner.measure(items, fileSystem: p.fileSystem, isCancelled: { false })
        XCTAssertGreaterThanOrEqual(measured[0].size ?? 0, 20_000)
        let cancelled = AppLeftoverScanner.measure(items, fileSystem: p.fileSystem, isCancelled: { true })
        XCTAssertNil(cancelled[0].size)
    }

    // MARK: Protection policy

    private func appPolicy(running: [RunningAppInfo] = [], appleSigned: Bool = false, links: [String: String] = [:]) -> AppUninstallPolicy {
        var p = AppUninstallPolicy(home: "/Users/test", fileSystem: FakeAppFileSystem(links: links))
        p.selfBundleID = "com.local.MacMaxxing"
        p.selfBundlePath = "/Applications/MacMaxxing.app"
        p.runningApps = { running }
        p.isAppleSigned = { _ in appleSigned }
        return p
    }

    func testAppProtectionTable() {
        func app(_ path: String, _ id: String) -> UninstallableApp { UninstallableApp(path: path, bundleID: id, name: "X", teamID: nil) }
        let running = [RunningAppInfo(bundleID: "com.run.me", path: "/Applications/Run.app"),
                       RunningAppInfo(bundleID: nil, path: "/Applications/ByPath.app")]
        let p = appPolicy(running: running)
        XCTAssertNil(p.protectionReason(for: app("/Applications/Bar.app", "com.foo.bar")))
        XCTAssertEqual(p.protectionReason(for: app("/System/Applications/Mail.app", "com.foo.mail")), .systemLocation)
        XCTAssertEqual(p.protectionReason(for: app("/System/Library/CoreServices/Finder.app", "com.foo.f")), .systemLocation)
        XCTAssertEqual(p.protectionReason(for: app("/Applications/Safari.app", "com.apple.Safari")), .appleApp)
        XCTAssertEqual(p.protectionReason(for: app("/Applications/Weird.app", "COM.APPLE.weird")), .appleApp)
        XCTAssertEqual(p.protectionReason(for: app("/Applications/MacMaxxing.app", "com.foo.other")), .thisApp)
        XCTAssertEqual(p.protectionReason(for: app("/Applications/Copy.app", "com.local.MacMaxxing")), .thisApp)
        XCTAssertEqual(p.protectionReason(for: app("/Applications/Copy2.app", "com.local.MacMaxxingMediaQA")), .thisApp)
        XCTAssertEqual(p.protectionReason(for: app("/Applications/Run.app", "com.other.id")), .running)
        XCTAssertEqual(p.protectionReason(for: app("/Applications/Other.app", "com.run.me")), .running)
        XCTAssertEqual(p.protectionReason(for: app("/Applications/ByPath.app", "com.x.y")), .running)
        XCTAssertEqual(p.protectionReason(for: app("/Applications/NotAnApp", "com.x.y")), .notAnApp)
        XCTAssertEqual(p.protectionReason(for: app("/Applications/../System/Applications/A.app", "com.x.y")), .notAnApp)
        XCTAssertEqual(p.protectionReason(for: app("/Applications/NoID.app", "")), .notAnApp)
        XCTAssertEqual(appPolicy(appleSigned: true).protectionReason(for: app("/Applications/Signed.app", "com.x.y")), .appleApp)
        // A link that resolves into /System is a system app too.
        let linked = appPolicy(links: ["/Applications/Sneaky.app": "/System/Cryptexes/App/Sneaky.app"])
        XCTAssertEqual(linked.protectionReason(for: app("/Applications/Sneaky.app", "com.x.y")), .systemLocation)
    }

    func testLeftoverPathTable() throws {
        let home = try makeHome()
        try populate(home)
        try make(home, "Documents/com.foo.bar", folder: true)
        let p = policy(home)
        let lib = home + "/Library"
        XCTAssertEqual(p.validatedCategory(for: lib + "/Caches/com.foo.bar", app: app), .caches)
        // The root itself and its parents.
        XCTAssertNil(p.validatedCategory(for: lib + "/Caches", app: app))
        XCTAssertNil(p.validatedCategory(for: lib, app: app))
        XCTAssertNil(p.validatedCategory(for: home, app: app))
        XCTAssertNil(p.validatedCategory(for: "/", app: app))
        // Outside the allow-listed roots.
        XCTAssertNil(p.validatedCategory(for: home + "/Documents/com.foo.bar", app: app))
        XCTAssertNil(p.validatedCategory(for: "/Library/Caches/com.foo.bar", app: app))
        XCTAssertNil(p.validatedCategory(for: "/System/Library/Caches/com.foo.bar", app: app))
        // Dot-dot tricks, even when they would resolve to a valid leftover.
        XCTAssertNil(p.validatedCategory(for: lib + "/Caches/../Caches/com.foo.bar", app: app))
        XCTAssertNil(p.validatedCategory(for: lib + "/Caches/com.foo.bar/..", app: app))
        XCTAssertNil(p.validatedCategory(for: lib + "/Logs/../Caches/com.foo.bar", app: app))
        XCTAssertNil(p.validatedCategory(for: lib + "/Caches/./com.foo.bar", app: app))
        // Case differences and look-alikes.
        XCTAssertNil(p.validatedCategory(for: lib + "/Caches/COM.FOO.BAR", app: app))
        XCTAssertNil(p.validatedCategory(for: home + "/library/Caches/com.foo.bar", app: app))
        XCTAssertNil(p.validatedCategory(for: lib + "/Caches/com.foo.barista", app: app))
        XCTAssertNil(p.validatedCategory(for: lib + "/Application Support/bar app", app: app))
        // Deeper than the direct child of a root.
        XCTAssertNil(p.validatedCategory(for: lib + "/Caches/com.foo.bar/data.bin", app: app))
        XCTAssertNil(p.validatedCategory(for: lib + "/Preferences/ByHost", app: app))
        // Missing path and relative path.
        XCTAssertNil(p.validatedCategory(for: lib + "/Caches/com.foo.gone", app: UninstallableApp(path: "/A/B.app", bundleID: "com.foo.gone", name: "B", teamID: nil)))
        XCTAssertNil(p.validatedCategory(for: "Library/Caches/com.foo.bar", app: app))
    }

    func testNameMatchingIsExactNotSubstring() {
        let a = UninstallableApp(path: "/Applications/X.app", bundleID: "com.foo.bar", name: "Bar", teamID: nil)
        XCTAssertTrue(LeftoverMatcher.matches(category: .caches, name: "com.foo.bar", app: a))
        XCTAssertFalse(LeftoverMatcher.matches(category: .caches, name: "com.foo.barista", app: a))
        XCTAssertFalse(LeftoverMatcher.matches(category: .caches, name: "xcom.foo.bar", app: a))
        XCTAssertFalse(LeftoverMatcher.matches(category: .applicationSupport, name: "Barista", app: a))
        XCTAssertTrue(LeftoverMatcher.matches(category: .applicationSupport, name: "Bar", app: a))
        XCTAssertFalse(LeftoverMatcher.matches(category: .launchAgents, name: "com.foo.barista.plist", app: a))
        XCTAssertTrue(LeftoverMatcher.matches(category: .launchAgents, name: "com.foo.bar.agent.plist", app: a))
        XCTAssertFalse(LeftoverMatcher.matches(category: .groupContainers, name: "xcom.foo.bar", app: a))
        XCTAssertTrue(LeftoverMatcher.matches(category: .groupContainers, name: "TEAM.com.foo.bar", app: a))
        let slashName = UninstallableApp(path: "/A.app", bundleID: "com.x", name: "../etc", teamID: nil)
        XCTAssertFalse(LeftoverMatcher.matches(category: .logs, name: "../etc", app: slashName))
    }

    // MARK: Removal

    private func service(_ p: AppUninstallPolicy, _ recycler: FakeRecycler, app: UninstallableApp? = nil) -> AppRemovalService {
        var service = AppRemovalService(policy: p, recycler: recycler)
        let target: UninstallableApp = app ?? self.app
        service.readApp = { path in path == target.path ? target : nil }
        return service
    }

    private func realApp(_ home: String) throws -> UninstallableApp {
        let path = try make(home, "Applications/Bar App.app", folder: true)
        return UninstallableApp(path: path, bundleID: "com.foo.bar", name: "Bar App", teamID: nil)
    }

    func testOnlySelectedValidatedItemsAreRecycled() async throws {
        let home = try makeHome()
        try populate(home)
        let realApp = try realApp(home)
        let p = policy(home)
        let items = AppLeftoverScanner(policy: p).scan(realApp)
        let chosen = items.filter { $0.category == .caches || $0.category == .preferences }
        let recycler = FakeRecycler()
        let outcome = await service(p, recycler, app: realApp).removeApp(realApp, includeApp: false, items: chosen)
        XCTAssertEqual(Set(recycler.calls), Set(chosen.map(\.path)))
        XCTAssertEqual(outcome.moved.count, chosen.count)
        XCTAssertTrue(outcome.failed.isEmpty && outcome.skipped.isEmpty)
        XCTAssertFalse(recycler.calls.contains(realApp.path))
        // Nothing was deleted by the service itself: the fake recycler does not touch the disk.
        XCTAssertTrue(FileManager.default.fileExists(atPath: chosen[0].path))
    }

    func testIncludeAppMovesTheBundleToo() async throws {
        let home = try makeHome()
        try populate(home)
        let realApp = try realApp(home)
        let p = policy(home)
        let recycler = FakeRecycler()
        let outcome = await service(p, recycler, app: realApp).removeApp(realApp, includeApp: true, items: [], appSize: 5)
        XCTAssertEqual(recycler.calls, [realApp.path])
        XCTAssertEqual(outcome.moved.first?.size, 5)
    }

    func testPathChangedSinceScanIsRevalidatedAndSkipped() async throws {
        let home = try makeHome()
        try populate(home)
        let realApp = try realApp(home)
        let p = policy(home)
        let items = AppLeftoverScanner(policy: p).scan(realApp)
        let cache = try XCTUnwrap(items.first { $0.category == .caches })
        let logs = try XCTUnwrap(items.first { $0.category == .logs })
        let support = try XCTUnwrap(items.first { $0.path.hasSuffix("Application Support/com.foo.bar") })
        // 1. deleted, 2. replaced by a link out of the root, 3. a forged item pointing at a look-alike.
        try FileManager.default.removeItem(atPath: cache.path)
        let outside = try makeBase().appendingPathComponent("outside")
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        try FileManager.default.removeItem(atPath: logs.path)
        try FileManager.default.createSymbolicLink(atPath: logs.path, withDestinationPath: outside.path)
        let forged = LeftoverItem(path: home + "/Library/Caches/com.foo.barista", category: .caches, isSelectedByDefault: true)
        let recycler = FakeRecycler()
        let outcome = await service(p, recycler, app: realApp)
            .removeApp(realApp, includeApp: false, items: [cache, logs, support, forged])
        XCTAssertEqual(recycler.calls, [support.path])
        XCTAssertEqual(Set(outcome.skipped.map(\.path)), [cache.path, logs.path, forged.path])
    }

    func testPartialFailureIsReportedAndRemainingItemsStillMove() async throws {
        let home = try makeHome()
        try populate(home)
        let realApp = try realApp(home)
        let p = policy(home)
        let items = AppLeftoverScanner(policy: p).scan(realApp).filter { $0.category == .caches || $0.category == .logs || $0.category == .containers }
        XCTAssertEqual(items.count, 3)
        let recycler = FakeRecycler()
        recycler.failing[items[1].path] = CocoaError(.fileWriteNoPermission)
        let outcome = await service(p, recycler, app: realApp).removeApp(realApp, includeApp: false, items: items)
        XCTAssertEqual(recycler.calls.count, 3)
        XCTAssertEqual(outcome.moved.count, 2)
        XCTAssertEqual(outcome.failed.count, 1)
        XCTAssertTrue(outcome.failed[0].reason?.contains("Yönetici") ?? false, "admin rights are reported, never escalated")
    }

    func testRunningAppBlocksEverything() async throws {
        let home = try makeHome()
        try populate(home)
        let realApp = try realApp(home)
        let p = policy(home, running: [RunningAppInfo(bundleID: "com.foo.bar", path: nil)])
        let items = AppLeftoverScanner(policy: p).scan(realApp)
        let recycler = FakeRecycler()
        let outcome = await service(p, recycler, app: realApp).removeApp(realApp, includeApp: true, items: items)
        XCTAssertTrue(recycler.calls.isEmpty)
        XCTAssertEqual(outcome.skipped.count, items.count + 1)
        XCTAssertTrue(outcome.moved.isEmpty)
    }

    func testFailedAppMoveSkipsItsLeftovers() async throws {
        let home = try makeHome()
        try populate(home)
        let realApp = try realApp(home)
        let p = policy(home)
        let items = AppLeftoverScanner(policy: p).scan(realApp).filter { $0.category == .caches }
        let recycler = FakeRecycler()
        recycler.failing[realApp.path] = CocoaError(.fileWriteNoPermission)
        let outcome = await service(p, recycler, app: realApp).removeApp(realApp, includeApp: true, items: items)
        XCTAssertEqual(recycler.calls, [realApp.path])
        XCTAssertEqual(outcome.failed.count, 1)
        XCTAssertEqual(outcome.skipped.count, items.count)
    }

    func testReplacedBundleWithDifferentIDIsRefused() async throws {
        let home = try makeHome()
        let realApp = try realApp(home)
        let p = policy(home)
        var service = AppRemovalService(policy: p, recycler: FakeRecycler())
        service.readApp = { _ in UninstallableApp(path: realApp.path, bundleID: "com.other.app", name: "Other", teamID: nil) }
        let outcome = await service.removeApp(realApp, includeApp: true, items: [])
        XCTAssertEqual(outcome.skipped.count, 1)
        XCTAssertTrue(outcome.moved.isEmpty)
    }

    // MARK: Cache and log tab

    func testCacheScannerListsOnlyTopLevelFoldersOfTheTwoRoots() throws {
        let home = try makeHome()
        try make(home, "Library/Caches/com.foo.bar", folder: true)
        try make(home, "Library/Caches/com.apple.Safari", folder: true)
        try make(home, "Library/Caches/CloudKit", folder: true)
        try make(home, "Library/Caches/.hidden", folder: true)
        try make(home, "Library/Caches/Some Tool", folder: true)
        try make(home, "Library/Caches/loose.file")
        try make(home, "Library/Logs/Bar App", folder: true)
        try make(home, "Library/Logs/DiagnosticReports", folder: true)
        try make(home, "Library/Application Support/com.foo.bar", folder: true)
        let scanner = CacheFolderScanner(policy: policy(home))
        let entries = scanner.scan(apps: [app])
        XCTAssertEqual(Set(entries.map(\.name)), ["com.foo.bar", "Some Tool", "Bar App"])
        XCTAssertEqual(entries.first { $0.name == "com.foo.bar" }?.ownerName, "Bar App")
        XCTAssertEqual(entries.first { $0.name == "Bar App" }?.ownerName, "Bar App")
        XCTAssertNil(entries.first { $0.name == "Some Tool" }?.ownerName)
        // Roots and everything else are refused.
        XCTAssertNil(scanner.validate(path: home + "/Library/Caches"))
        XCTAssertNil(scanner.validate(path: home + "/Library/Application Support/com.foo.bar"))
        XCTAssertNil(scanner.validate(path: home + "/Library/Caches/com.foo.bar/data.bin"))
        XCTAssertNil(scanner.validate(path: home + "/Library/Caches/../Logs/Bar App"))
        XCTAssertNil(scanner.validate(path: home + "/Library/Caches/com.apple.Safari"))
        XCTAssertNil(scanner.validate(path: "/Library/Caches/com.foo.bar"))
    }

    func testCacheRemovalRevalidatesAndSkipsRunningOwners() async throws {
        let home = try makeHome()
        try make(home, "Library/Caches/com.foo.bar", folder: true)
        try make(home, "Library/Caches/com.run.me", folder: true)
        try make(home, "Library/Caches/Gone", folder: true)
        let p = policy(home, running: [RunningAppInfo(bundleID: "com.run.me", path: nil)])
        let scanner = CacheFolderScanner(policy: p)
        let entries = scanner.scan(apps: [])
        try FileManager.default.removeItem(atPath: home + "/Library/Caches/Gone")
        let recycler = FakeRecycler()
        let outcome = await AppRemovalService(policy: p, recycler: recycler).removeCaches(entries, scanner: scanner)
        XCTAssertEqual(recycler.calls, [home + "/Library/Caches/com.foo.bar"])
        XCTAssertEqual(Set(outcome.skipped.map { ($0.path as NSString).lastPathComponent }), ["com.run.me", "Gone"])
    }

    // MARK: Formatting and summaries

    func testSizeFormatting() {
        XCTAssertEqual(AppUninstallerFormat.size(nil), "…")
        XCTAssertTrue(AppUninstallerFormat.size(0).contains("0"))
        XCTAssertTrue(AppUninstallerFormat.size(5_000_000).contains("MB"))
        XCTAssertTrue(AppUninstallerFormat.size(3_000_000_000).contains("GB"))
        XCTAssertEqual(AppUninstallerFormat.size(-5), AppUninstallerFormat.size(0))
        let items = [LeftoverItem(path: "/a", category: .caches, isSelectedByDefault: true, size: 10),
                     LeftoverItem(path: "/b", category: .caches, isSelectedByDefault: true, size: nil)]
        XCTAssertEqual(AppUninstallerFormat.total(items, extra: 5), 15)
    }

    func testSummaryWithPartialFailures() {
        let outcome = RemovalOutcome(
            moved: [RemovalEntry(path: "/h/Library/Caches/com.foo.bar", size: 4_000_000)],
            failed: [RemovalEntry(path: "/h/Library/Containers/com.foo.bar", size: 10, reason: "Yönetici izni")],
            skipped: [RemovalEntry(path: "/h/Library/Logs/Bar App", size: nil, reason: "Değişmiş")])
        let summary = RemovalSummary.make(from: outcome)
        XCTAssertTrue(summary.hasProblems)
        XCTAssertEqual(summary.movedLines.count, 1)
        XCTAssertEqual(summary.problemLines.count, 2)
        XCTAssertTrue(summary.problemLines[0].contains("com.foo.bar") && summary.problemLines[0].contains("Yönetici izni"))
        XCTAssertTrue(summary.headline.contains("1") && summary.headline.contains("2"))
        XCTAssertFalse(summary.hint.isEmpty)
        let clean = RemovalSummary.make(from: RemovalOutcome(moved: outcome.moved))
        XCTAssertFalse(clean.hasProblems)
        let none = RemovalSummary.make(from: RemovalOutcome(failed: outcome.failed))
        XCTAssertTrue(none.movedLines.isEmpty)
    }

    func testConfirmationTextListsItemsAndTruncatesLongLists() {
        let paths = (1...30).map { "/Users/x/Library/Caches/item\($0)" }
        let text = RemovalConfirmationText.message(paths: paths, totalBytes: 2_000_000, maxLines: 5)
        XCTAssertEqual(text.components(separatedBy: "\n").filter { $0.hasPrefix("• ") }.count, 5)
        XCTAssertTrue(text.contains("25"))
        XCTAssertTrue(text.contains("MB"))
    }

    // MARK: Model

    @MainActor
    func testModelSelectionTotalsAndConfirmationGate() async throws {
        let home = try makeHome()
        try populate(home)
        let realApp = try realApp(home)
        let recycler = FakeRecycler()
        let p = policy(home)
        let model = AppUninstallerModel(makePolicy: { p }, recycler: recycler, loadApps: { [realApp] in [realApp] },
                                        readApp: { [realApp] in $0 == realApp.path ? realApp : nil })
        var asked = 0
        model.confirm = { _, _ in asked += 1; return false }
        let items = AppLeftoverScanner(policy: p).scan(realApp)
        model.seed(rows: [InstalledAppRow(app: realApp, protection: nil, size: 100)], selectedID: realApp.path,
                   leftovers: items.map { var i = $0; i.size = 10; return i }, appSize: 100)
        XCTAssertTrue(model.canRemove)
        XCTAssertEqual(model.totalSelectedBytes, 100 + Int64(10 * items.filter(\.isSelectedByDefault).count))
        await model.confirmAndRemoveApp()
        XCTAssertEqual(asked, 1)
        XCTAssertTrue(recycler.calls.isEmpty, "declining the confirmation must move nothing")
        model.confirm = { _, _ in true }
        model.includeApp = false
        await model.confirmAndRemoveApp()
        XCTAssertEqual(Set(recycler.calls), Set(items.filter(\.isSelectedByDefault).map(\.path)))
        XCTAssertNotNil(model.summary)
    }

    @MainActor
    func testProtectedAppCannotBeRemoved() {
        let model = AppUninstallerModel(makePolicy: { self.appPolicy() }, recycler: FakeRecycler(), loadApps: { [] }, readApp: { _ in nil })
        let safari = UninstallableApp(path: "/Applications/Safari.app", bundleID: "com.apple.Safari", name: "Safari", teamID: nil)
        model.seed(rows: [InstalledAppRow(app: safari, protection: .appleApp)], selectedID: safari.path)
        XCTAssertFalse(model.canRemove)
    }

    // MARK: Rendering

    private let margin: CGFloat = 24

    @MainActor
    private func paintedMargin(_ model: AppUninstallerModel, size: NSSize, name: String) throws -> (margin: Int, content: Int) {
        let canvas = NSSize(width: size.width + margin * 2, height: size.height + margin * 2)
        let background = Color(white: 0.12)
        let view = AppUninstallerView(model: model)
            .buttonStyle(AppWindowButtonStyle())
            .textFieldStyle(.plain)
            .font(.system(size: 13, design: .rounded))
            .foregroundStyle(.white)
            .frame(width: size.width, height: size.height)
            .background(background)
            .padding(margin)
            .environment(\.colorScheme, .dark)
        let bitmap = try renderTestBitmap(AnyView(view), size: canvas, scale: 2, settleSeconds: 0.2)
        if let dir = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"],
           let png = bitmap.representation(using: .png, properties: [:]) {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
        let scale = CGFloat(bitmap.pixelsWide) / canvas.width
        let inner = CGRect(x: margin * scale, y: margin * scale, width: size.width * scale, height: size.height * scale)
        var outside = 0, bright = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let color = bitmap.colorAt(x: x, y: y)
                if inner.contains(CGPoint(x: x, y: y)) {
                    if (color?.usingColorSpace(.deviceRGB)?.brightnessComponent ?? 0) > 0.6 { bright += 1 }
                } else if (color?.alphaComponent ?? 0) > 0.01 {
                    outside += 1
                }
            }
        }
        return (outside, bright)
    }

    @MainActor
    private func filledModel(longNames: Bool) -> AppUninstallerModel {
        let model = AppUninstallerModel(makePolicy: { self.appPolicy() }, recycler: FakeRecycler(), loadApps: { [] }, readApp: { _ in nil })
        let long = String(repeating: "Çok uzun bir uygulama adı ", count: 4)
        let apps = (1...12).map { index in
            UninstallableApp(path: "/Applications/App \(index).app", bundleID: "com.example.app\(index)",
                             name: longNames && index == 1 ? long : "App \(index)", teamID: nil)
        }
        let rows = apps.enumerated().map { index, app in
            InstalledAppRow(app: app, protection: index == 2 ? .running : nil, size: Int64(index + 1) * 40_000_000,
                            lastUsed: Date().addingTimeInterval(-86_400 * Double(index)))
        }
        var items: [LeftoverItem] = []
        let shareNote = L10n.tr("Aynı geliştiricinin diğer uygulamaları bu klasörü paylaşıyor olabilir.")
        for category in LeftoverCategory.allCases {
            for n in 1...(longNames ? 3 : 1) {
                let name: String = longNames ? long + "\(n)" : "com.example.app1"
                let shared = category == .groupContainers
                items.append(LeftoverItem(path: "/Users/x/Library/\(category.rootComponents[1])/" + name,
                                          category: category, isSelectedByDefault: !shared,
                                          size: 2_000_000 * Int64(n), note: shared ? shareNote : nil))
            }
        }
        var entries: [CacheFolderEntry] = []
        for index in 1...14 {
            let name: String = longNames ? long : "com.example.app\(index)"
            let owner: String? = index % 2 == 0 ? (longNames ? long : "App \(index)") : nil
            let root: CacheFolderEntry.Root = index % 3 == 0 ? .logs : .caches
            entries.append(CacheFolderEntry(path: "/Users/x/Library/Caches/" + name, root: root, name: name,
                                            size: Int64(index) * 9_000_000, ownerName: owner, ownerBundleID: nil))
        }
        model.seed(rows: rows, selectedID: rows[0].id, leftovers: items, appSize: 250_000_000, cacheEntries: entries)
        return model
    }

    @MainActor
    func testBothTabsStayInsideTheWindowAtMinimumAndDefaultSizes() throws {
        // Window content area = window size minus the shell header (about 77 pt).
        let sizes = [("min", NSSize(width: 720, height: 403)), ("default", NSSize(width: 900, height: 563))]
        for (label, size) in sizes {
            for tab in [AppUninstallerModel.Tab.apps, .caches] {
                let states: [(String, AppUninstallerModel)] = {
                    let empty = AppUninstallerModel(makePolicy: { self.appPolicy() }, recycler: FakeRecycler(), loadApps: { [] }, readApp: { _ in nil })
                    let loading = AppUninstallerModel(makePolicy: { self.appPolicy() }, recycler: FakeRecycler(), loadApps: { [] }, readApp: { _ in nil })
                    loading.seed(listLoading: true, cachesLoading: true)
                    let scanning = filledModel(longNames: false)
                    scanning.seed(rows: scanning.rows, selectedID: scanning.rows[0].id, scanning: true)
                    return [("empty", empty), ("loading", loading), ("scanning", scanning),
                            ("filled", filledModel(longNames: false)), ("long", filledModel(longNames: true))]
                }()
                for (state, model) in states {
                    model.tab = tab
                    let name = "uygulama-kaldirici-\(tab == .apps ? "uygulamalar" : "onbellek")-\(label)-\(state)"
                    let result = try paintedMargin(model, size: size, name: name)
                    XCTAssertEqual(result.margin, 0, "\(name) paints outside the window content")
                    XCTAssertGreaterThan(result.content, 50, "\(name) rendered no visible content")
                }
            }
        }
    }

    @MainActor
    func testSummaryAndProtectedStatesRender() throws {
        let model = filledModel(longNames: true)
        model.summary = RemovalSummary.make(from: RemovalOutcome(
            moved: [RemovalEntry(path: "/Users/x/Library/Caches/com.example.app1", size: 4_000_000)],
            failed: [RemovalEntry(path: "/Users/x/Library/Containers/" + String(repeating: "uzun-ad-", count: 12), size: 10,
                                  reason: String(repeating: "Yönetici izni gerekiyor. ", count: 6))]))
        let summary = try paintedMargin(model, size: NSSize(width: 720, height: 403), name: "uygulama-kaldirici-ozet")
        XCTAssertEqual(summary.margin, 0)
        let protected = filledModel(longNames: false)
        let running = try XCTUnwrap(protected.rows.first { $0.protection != nil })
        protected.select(running.id)
        let result = try paintedMargin(protected, size: NSSize(width: 720, height: 403), name: "uygulama-kaldirici-korunan")
        XCTAssertEqual(result.margin, 0)
    }

    func testFeatureMetadata() async {
        await MainActor.run {
            let feature = AppUninstallerFeature()
            XCTAssertEqual(feature.id, "app-uninstaller")
            XCTAssertEqual(feature.category, .files)
            XCTAssertTrue(feature.defaultEnabled)
            XCTAssertEqual(feature.paletteCommands().count, 1)
            XCTAssertNotNil(feature.settingsContent())
        }
    }
}
