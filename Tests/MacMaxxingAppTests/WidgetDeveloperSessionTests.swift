import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

@MainActor
final class WidgetDeveloperSessionTests: LocalizedTestCase {
    nonisolated(unsafe) private var root: URL!
    nonisolated(unsafe) private var defaults: InMemoryTestDefaults!

    override func setUp() {
        super.setUp()
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("WidgetDeveloperSession-\(UUID().uuidString)", isDirectory: true)
        defaults = InMemoryTestDefaults()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: root)
        super.tearDown()
    }

    // MARK: Helpers

    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func bump() { lock.lock(); count += 1; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    }

    private struct Rig {
        let session: WidgetDeveloperSession
        let store: WidgetPackageStore
        let host: PackageWidgetHost
        let logs: WidgetLogStore
        let watcherStarts: Counter
    }

    private func makeFolder(id: String = "community.example.clock", version: String = "1.0.0") throws -> URL {
        let source = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("MacMaxxingCoreTests/Fixtures/CatalogChecks/valid")
        let folder = root.appendingPathComponent("pkg-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: source, to: folder)
        try rewrite(folder, id: id, version: version)
        return folder
    }

    /// No capabilities and a script that needs none, so the instance starts without a registry.
    private func rewrite(_ folder: URL, id: String, version: String) throws {
        let manifestURL = folder.appendingPathComponent("manifest.json")
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any])
        object["id"] = id
        object["version"] = version
        object["capabilities"] = [Any]()
        try JSONSerialization.data(withJSONObject: object).write(to: manifestURL)
        try "widget.setState({ primaryText: \"v\(version)\" });".write(
            to: folder.appendingPathComponent("script.js"), atomically: true, encoding: .utf8
        )
    }

    private func makeRig(
        enabled: Bool = true,
        pipeline: @escaping WidgetDeveloperSession.Pipeline = { _ in WidgetCheckReport() }
    ) -> Rig {
        let store = WidgetPackageStore(
            rootURL: root.appendingPathComponent("Widgets", isDirectory: true),
            supportsCapability: { _ in true },
            hostVersion: "1.2.0",
            log: { _ in }
        )
        let host = PackageWidgetHost(
            registry: WidgetCapabilityRegistry(),
            permissions: WidgetPermissionStore(defaults: defaults),
            storage: PackageWidgetStorage(directory: root.appendingPathComponent("Storage", isDirectory: true)),
            languages: { ["tr"] },
            scriptLog: { _, _ in }
        )
        let logs = WidgetLogStore()
        let starts = Counter()
        let session = WidgetDeveloperSession(
            store: store, host: host, logs: logs,
            isEnabled: { enabled },
            makeWatcher: { url, onChange in
                starts.bump()
                return WidgetFolderWatcher(url: url, debounce: .milliseconds(50), onChange: onChange)
            },
            pipeline: pipeline
        )
        return Rig(session: session, store: store, host: host, logs: logs, watcherStarts: starts)
    }

    private func waitUntil(_ message: String, timeout: TimeInterval = 5, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return XCTFail("Timed out: \(message)") }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    // MARK: Tests

    func testFailingCheckKeepsPreviousVersionRunningAndLogsFindings() async throws {
        let folder = try makeFolder(version: "1.0.0")
        let failing = WidgetCheckReport(findings: [WidgetCheckFinding(code: "script.syntax", message: "Beklenmeyen simge", path: "script.js")])
        let mode = ModeBox()
        let rig = makeRig(pipeline: { _ in mode.passing ? WidgetCheckReport() : failing })
        defer { rig.session.detach() }

        await rig.session.attach(folder: folder)
        let installed = try await rig.store.installedEnvelopes()
        XCTAssertEqual(installed.first?.envelope.manifest.version, "1.0.0")

        mode.passing = false
        try rewrite(folder, id: "community.example.clock", version: "1.1.0")
        await rig.session.reload()

        let after = try await rig.store.installedEnvelopes()
        XCTAssertEqual(after.first?.envelope.manifest.version, "1.0.0", "A failing check installs nothing")
        XCTAssertEqual(rig.session.lastReport, failing)
        let checkLines = rig.logs.all.filter { $0.level == .check }
        XCTAssertEqual(checkLines.count, 1)
        XCTAssertTrue(checkLines[0].text.contains("script.syntax"))
        XCTAssertEqual(checkLines[0].packageID.rawValue, "community.example.clock")
    }

    func testPassingCheckInstallsAndReloadsInstance() async throws {
        let folder = try makeFolder(version: "1.0.0")
        let rig = makeRig()
        defer { rig.session.detach(); rig.host.stopAll() }
        let widget = DashboardWidgetID.package(WidgetPackageID(rawValue: "community.example.clock"))
        let page = PackageWidgetTestFixture.page(widgets: [widget])
        let instance = WidgetInstanceID(pageID: page.id, widget: widget)

        await rig.session.attach(folder: folder)
        var records = try await rig.store.installedEnvelopes()
        XCTAssertEqual(records.first?.origin, .developer)
        rig.host.sync(pages: [page], records: records, settings: [:])
        await waitUntil("v1 rendered") { rig.host.tiles[instance]?.state["primaryText"] == .string("v1.0.0") }

        try rewrite(folder, id: "community.example.clock", version: "1.1.0")
        await rig.session.reload()

        records = try await rig.store.installedEnvelopes()
        XCTAssertEqual(records.first?.envelope.manifest.version, "1.1.0")
        XCTAssertEqual(records.first?.previousVersion, "1.0.0")
        await waitUntil("instance restarted on v1.1.0") { rig.host.tiles[instance]?.state["primaryText"] == .string("v1.1.0") }
    }

    func testReloadKeepsInstanceSettings() async throws {
        let folder = try makeFolder(version: "1.0.0")
        let rig = makeRig()
        defer { rig.session.detach(); rig.host.stopAll() }
        let widget = DashboardWidgetID.package(WidgetPackageID(rawValue: "community.example.clock"))
        let page = PackageWidgetTestFixture.page(widgets: [widget])
        let instance = WidgetInstanceID(pageID: page.id, widget: widget)

        await rig.session.attach(folder: folder)
        let records = try await rig.store.installedEnvelopes()
        rig.host.sync(pages: [page], records: records, settings: [instance.storageKey: ["showSeconds": .bool(true)]])
        await waitUntil("v1 rendered") { rig.host.tiles[instance]?.state["primaryText"] == .string("v1.0.0") }

        try rewrite(folder, id: "community.example.clock", version: "1.0.1")
        await rig.session.reload()

        await waitUntil("restarted") { rig.host.tiles[instance]?.state["primaryText"] == .string("v1.0.1") }
        XCTAssertEqual(rig.host.tiles[instance]?.settings["showSeconds"], .bool(true))
    }

    func testDetachStopsWatching() async throws {
        let folder = try makeFolder()
        let counter = Counter()
        let rig = makeRig(pipeline: { _ in
            counter.bump()
            return WidgetCheckReport()
        })
        await rig.session.attach(folder: folder)
        XCTAssertTrue(rig.session.isWatching)
        XCTAssertEqual(rig.session.attachedFolder, folder)
        try await Task.sleep(nanoseconds: 300_000_000)
        let afterAttach = counter.value

        rig.session.detach()
        XCTAssertFalse(rig.session.isWatching)
        XCTAssertNil(rig.session.attachedFolder)
        try "// changed".write(to: folder.appendingPathComponent("script.js"), atomically: true, encoding: .utf8)
        try await Task.sleep(nanoseconds: 700_000_000)

        XCTAssertEqual(counter.value, afterAttach, "No check runs after detach")
    }

    func testSessionRefusesWhenDeveloperModeOff() async throws {
        let folder = try makeFolder()
        let rig = makeRig(enabled: false)

        await rig.session.attach(folder: folder)

        XCTAssertNil(rig.session.attachedFolder)
        XCTAssertFalse(rig.session.isWatching)
        XCTAssertEqual(rig.watcherStarts.value, 0)
        let installed = try await rig.store.installedEnvelopes()
        XCTAssertTrue(installed.isEmpty)
        XCTAssertEqual(rig.logs.all.filter { $0.level == .error }.count, 1)
    }

    /// Release builds never take an official id from a folder; debug builds do, with developer trust only.
    func testDeveloperPackageWithOfficialPrefixFollowsTheBuildConfiguration() async throws {
        let folder = try makeFolder(id: "app.macmaxxing.fake")
        let rig = makeRig()
        defer { rig.session.detach() }

        await rig.session.attach(folder: folder)

        let installed = try await rig.store.installedEnvelopes()
        #if DEBUG
        XCTAssertEqual(installed.map(\.origin), [.developer])
        XCTAssertFalse(installed.contains(where: \.isTrustedOfficial), "A folder install never earns the Resmi trust")
        #else
        XCTAssertTrue(installed.isEmpty, "Official ids are never installable from a developer folder")
        XCTAssertTrue(rig.logs.all.contains { $0.level == .error && $0.packageID.rawValue == "app.macmaxxing.fake" })
        #endif
    }

    private final class ModeBox: @unchecked Sendable {
        var passing = true
    }
}
