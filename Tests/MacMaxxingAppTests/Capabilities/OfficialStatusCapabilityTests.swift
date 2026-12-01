import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

/// The six official status capabilities (Device Batteries, Time Machine, Local Servers, Internet
/// Health, GitHub) with scripted processes and fake services: no test starts a real process,
/// reads Bluetooth or touches the network.
final class OfficialStatusCapabilityTests: LocalizedTestCase {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let startTime = "Mon Oct 26 10:00:00 2026"

    // MARK: Local Servers

    private static let lsofListening = "p4242\ncnode\nn127.0.0.1:3000\np5301\ncpostgres\nn*:5432\n"
    private static let lsofDirectories = "p4242\nfcwd\nn/Users/me/MacMaxxing\n"

    private static func serverRunner(startTime: @escaping @Sendable () -> String) -> ScriptedProcessRunner {
        ScriptedProcessRunner { executable, arguments in
            switch (executable, arguments.first) {
            case ("/usr/sbin/lsof", "-nP") where arguments.contains("-iTCP:3000"):
                return "node 4242 me 12u IPv4 0x1 0t0 TCP 127.0.0.1:3000 (LISTEN)\n"
            case ("/usr/sbin/lsof", "-nP") where arguments.contains("cwd"):
                return lsofDirectories
            case ("/usr/sbin/lsof", "-nP"):
                return lsofListening
            case ("/bin/ps", "-axo"):
                return " 4242 \(Self.startTime) node /Users/me/MacMaxxing/server.js\n 5301 Mon Oct 26 09:00:00 2026 postgres -D /usr/local/var\n"
            case ("/bin/ps", "-p"):
                return arguments.contains("uid=") ? "501\n" : "\(startTime())\n"
            default:
                return nil
            }
        }
    }

    private final class Terminations: @unchecked Sendable {
        private let lock = NSLock()
        private var pids: [Int32] = []
        var all: [Int32] { lock.withLock { pids } }
        func record(_ pid: Int32) -> Bool { lock.withLock { pids.append(pid) }; return true }
    }

    func testLocalServersListUsesTheOldBuilderAndHandsOutOnlyHandles() async throws {
        let capability = LocalServersCapability(
            runner: Self.serverRunner(startTime: { Self.startTime }),
            registerHandle: { url in "h_\(url.lastPathComponent)" },
            currentUID: 501
        )

        let result = try await capability.invoke(method: "list", arguments: .object(["limit": .number(1)]))

        XCTAssertEqual(result["status"], .string("ok"))
        XCTAssertEqual(result["total"], .number(2), "limit shortens the items, not the total")
        guard case .array(let items)? = result["items"] else { return XCTFail("items") }
        XCTAssertEqual(items.count, 1)
        let node = try XCTUnwrap(items.first)
        XCTAssertEqual(node["id"], .string("4242-3000"))
        XCTAssertEqual(node["port"], .number(3000))
        XCTAssertEqual(node["pid"], .number(4242))
        XCTAssertEqual(node["url"], .string("http://localhost:3000"))
        XCTAssertEqual(node["cwd"], .string("h_MacMaxxing"), "the working directory is a handle, never a path")
        XCTAssertEqual(node["cwdName"], .string("MacMaxxing"))
        let encoded = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        XCTAssertFalse(encoded.contains("/Users/me"), "no path reaches the script")
    }

    func testStopRefusesWhenPidStartTimeChanged() async throws {
        let startTime = StatusTestLockedBox(Self.startTime)
        let terminations = Terminations()
        let capability = LocalServersCapability(
            runner: Self.serverRunner(startTime: { startTime.value }),
            terminate: { terminations.record($0) },
            currentUID: 501
        )
        _ = try await capability.invoke(method: "list", arguments: .object(["limit": .number(8)]))

        // The pid now belongs to another process started later.
        startTime.value = "Mon Oct 26 11:30:00 2026"
        let refused = try await capability.invoke(method: "stop", arguments: .object(["id": .string("4242-3000")]))
        XCTAssertEqual(refused["stopped"], .bool(false))
        XCTAssertEqual(refused["reason"], .string("changed"))
        XCTAssertTrue(terminations.all.isEmpty, "SIGTERM is never sent to a different process")

        // Same process again: it is stopped.
        startTime.value = Self.startTime
        let stopped = try await capability.invoke(method: "stop", arguments: .object(["id": .string("4242-3000")]))
        XCTAssertEqual(stopped["stopped"], .bool(true))
        XCTAssertEqual(terminations.all, [4242])

        do {
            _ = try await capability.invoke(method: "stop", arguments: .object(["id": .string("9999-1")]))
            XCTFail("an id that was never listed cannot be stopped")
        } catch let error as OfficialStatusCapabilityError {
            XCTAssertEqual(error, .unknownItem)
        }
    }

    func testStopFromTimerIsRejected() async throws {
        let terminations = Terminations()
        let opener = RecordingURLOpener()
        let capability = LocalServersCapability(
            runner: Self.serverRunner(startTime: { Self.startTime }),
            opener: opener,
            terminate: { terminations.record($0) },
            currentUID: 501
        )
        let harness = try await StatusCapabilityHarness(capability: capability, packageID: "app.macmaxxing.local-servers")
        _ = try await harness.call("system.localServers", "list")

        await harness.assertTimerCallIsRejected("system.localServers", "stop", .object(["id": .string("4242-3000")]))
        await harness.assertTimerCallIsRejected("system.localServers", "open", .object(["id": .string("4242-3000")]))
        XCTAssertTrue(terminations.all.isEmpty)
        XCTAssertTrue(opener.opened.isEmpty)

        let opened = try await harness.call("system.localServers", "open", .object(["id": .string("4242-3000")]), userInitiated: true)
        XCTAssertEqual(opened["opened"], .bool(true))
        XCTAssertEqual(opener.opened, [URL(string: "http://localhost:3000")!])
    }

    // MARK: Internet Health

    private final class FakeSpeedTester: InternetSpeedTesting, @unchecked Sendable {
        private let lock = NSLock()
        private var progress: (@Sendable (Double) -> Void)?
        private var finish: (@Sendable () -> Void)?
        private var current = SpeedTestState(latest: nil, isTesting: false, currentMbps: nil, lastError: nil, shouldRunAutomatically: true)
        private var starts = 0

        var startCount: Int { lock.withLock { starts } }

        func set(_ state: SpeedTestState) { lock.withLock { current = state } }
        func state() async -> SpeedTestState { lock.withLock { current } }
        func start() async { lock.withLock { starts += 1 } }
        func cancel() async {}

        func observe(onProgress: @escaping @Sendable (Double) -> Void, onFinish: @escaping @Sendable () -> Void) async {
            lock.withLock {
                progress = onProgress
                finish = onFinish
            }
        }

        func reportProgress(_ value: Double) { lock.withLock { progress }?(value) }
        func reportFinish() { lock.withLock { finish }?() }
    }

    private static let pingOutput = """
    3 packets transmitted, 3 packets received, 0.0% packet loss
    round-trip min/avg/max/stddev = 17.1/18.4/20.2/1.3 ms
    """

    func testSpeedTestProgressIsCoalesced() async throws {
        let tester = FakeSpeedTester()
        let sink = RecordingCapabilityEventSink()
        let capability = NetworkHealthCapability(
            runner: ScriptedProcessRunner { _, _ in Self.pingOutput },
            tester: tester,
            automaticInterval: .seconds(3_600),
            progressInterval: 0.2
        )
        capability.attach(events: sink)
        await capability.start()
        await capability.stop()
        await capability.start()

        for speed in 1...60 { tester.reportProgress(Double(speed)) }
        tester.reportFinish()
        let settled = await pollUntilTrue { sink.events.count >= 2 }
        XCTAssertTrue(settled, "a leading and a trailing event")
        try await Task.sleep(nanoseconds: 450_000_000)

        let events = sink.events
        XCTAssertLessThanOrEqual(events.count, 3, "61 reports collapse into the leading edge and one trailing event: \(events.count)")
        XCTAssertTrue(events.allSatisfy { $0.capability == "network.health" && $0.event == "progress" })
        XCTAssertEqual(events.first?.payload["progressMbps"], .number(1), "the first report goes out at once")
        XCTAssertEqual(events.last?.payload["isTesting"], .bool(false), "the newest payload wins")
        await capability.stop()
    }

    func testAutomaticSpeedTestOnlyWhileVisible() async throws {
        let tester = FakeSpeedTester()
        let capability = NetworkHealthCapability(
            runner: ScriptedProcessRunner { _, _ in Self.pingOutput },
            tester: tester,
            automaticInterval: .milliseconds(30)
        )
        let harness = try await StatusCapabilityHarness(capability: capability, packageID: "app.macmaxxing.internet-health")

        // Visible and consumed: the check runs.
        let started = await pollUntilTrue { tester.startCount >= 2 }
        XCTAssertTrue(started, "the automatic check starts a test while the dashboard shows")

        // Hidden: the registry stops the capability and with it the check.
        await harness.registry.setActive(false)
        XCTAssertFalse(capability.isCheckingAutomatically)
        try await Task.sleep(nanoseconds: 80_000_000)
        let whileHidden = tester.startCount
        try await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertEqual(tester.startCount, whileHidden, "no automatic test while the dashboard is hidden")

        // Shown again: it resumes.
        await harness.registry.setActive(true)
        let resumed = await pollUntilTrue { tester.startCount > whileHidden }
        XCTAssertTrue(resumed)
        await harness.registry.unbind(harness.instance)
        try await Task.sleep(nanoseconds: 80_000_000)

        // A test that already runs is not started twice.
        tester.set(SpeedTestState(latest: nil, isTesting: true, currentMbps: 10, lastError: nil, shouldRunAutomatically: true))
        let before = tester.startCount
        _ = try await capability.invoke(method: "startSpeedTest", arguments: .object([:]))
        XCTAssertEqual(tester.startCount, before)
    }

    func testSnapshotReportsPingLossAndTheLastMeasurement() async throws {
        let tester = FakeSpeedTester()
        tester.set(SpeedTestState(
            latest: InternetSpeedMeasurement(timestamp: Self.now.addingTimeInterval(-300), downloadMbps: 412.34, source: "Fast.com", bytesDownloaded: 10, durationSeconds: 5),
            isTesting: false, currentMbps: nil, lastError: nil, shouldRunAutomatically: false
        ))
        let capability = NetworkHealthCapability(runner: ScriptedProcessRunner { _, _ in Self.pingOutput }, tester: tester, clock: { Self.now })

        let result = try await capability.invoke(method: "snapshot", arguments: .object([:]))

        XCTAssertEqual(result["status"], .string("good"))
        XCTAssertEqual(result["pingMs"], .number(18.4))
        XCTAssertEqual(result["loss"], .number(0))
        XCTAssertEqual(result["download"], .number(412.3))
        XCTAssertEqual(result["isTesting"], .bool(false))
        XCTAssertEqual(result["measuredAt"], .number(Self.now.timeIntervalSince1970 - 300))
        XCTAssertNil(result["upload"], "the test only measures download")

        let offline = NetworkHealthCapability(runner: ScriptedProcessRunner { _, _ in nil }, tester: FakeSpeedTester(), clock: { Self.now })
        let offlineResult = try await offline.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(offlineResult["status"], .string("offline"))
        XCTAssertNil(offlineResult["pingMs"])
    }

    // MARK: GitHub

    func testGhMissingReturnsStatus() async throws {
        let runner = ScriptedProcessRunner { _, _ in nil }
        let missing = GitHubNotificationsCapability(runner: runner, executable: { nil })

        let result = try await missing.invoke(method: "snapshot", arguments: .object([:]))

        XCTAssertEqual(result["status"], .string("ghMissing"), "a missing CLI is an answer, not an error")
        XCTAssertEqual(result["unread"], .number(0))
        XCTAssertEqual(result["items"], .array([]))
        XCTAssertTrue(runner.calls.isEmpty, "no process starts without gh")

        let signedOut = GitHubNotificationsCapability(runner: ScriptedProcessRunner { _, _ in nil }, executable: { "/opt/homebrew/bin/gh" })
        let signedOutResult = try await signedOut.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(signedOutResult["status"], .string("signedOut"))

        let broken = GitHubNotificationsCapability(
            runner: ScriptedProcessRunner { _, arguments in arguments.first == "auth" ? "Logged in" : "{ not json" },
            executable: { "/opt/homebrew/bin/gh" }
        )
        let brokenResult = try await broken.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(brokenResult["status"], .string("failed"))
    }

    func testGitHubSnapshotListsNotificationsAndOpensOnlyGitHubPages() async throws {
        let json = """
        [{"id":"1","reason":"review_requested","subject":{"title":"Genişlet","url":"https://api.github.com/repos/appnor/mm/pulls/12"},"repository":{"full_name":"appnor/mm"}},
         {"id":"2","reason":"mention","subject":{"title":"Hata","url":"https://api.github.com/repos/appnor/mm/issues/7"},"repository":{"full_name":"appnor/mm"}},
         {"id":"3","reason":"subscribed","subject":{"title":"Dış","url":"https://evil.example/x"},"repository":{"full_name":"appnor/mm"}}]
        """
        let opener = RecordingURLOpener()
        let capability = GitHubNotificationsCapability(
            runner: ScriptedProcessRunner { _, arguments in arguments.first == "auth" ? "ok" : json },
            executable: { "/opt/homebrew/bin/gh" },
            opener: opener
        )
        let harness = try await StatusCapabilityHarness(capability: capability, packageID: "app.macmaxxing.github-center")

        let result = try await harness.call("github.notifications", "snapshot")

        XCTAssertEqual(result["status"], .string("ok"))
        XCTAssertEqual(result["unread"], .number(3))
        guard case .array(let items)? = result["items"] else { return XCTFail("items") }
        XCTAssertEqual(items.compactMap { $0["url"]?.stringValue }, [
            "https://github.com/appnor/mm/pull/12", "https://github.com/appnor/mm/issues/7", "https://github.com/appnor/mm"
        ])
        await harness.assertTimerCallIsRejected("github.notifications", "open", .object(["id": .string("1")]))
        let opened = try await harness.call("github.notifications", "open", .object(["id": .string("1")]), userInitiated: true)
        XCTAssertEqual(opened["opened"], .bool(true))
        XCTAssertEqual(opener.opened, [URL(string: "https://github.com/appnor/mm/pull/12")!])
        let encoded = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
        XCTAssertFalse(encoded.contains("api.github.com"), "API urls and tokens stay in the host")
    }

    // MARK: Device Batteries and Time Machine

    func testDeviceBatteriesReadsBluetoothProfilerJSON() async throws {
        let json = """
        {"SPBluetoothDataType":[{"device_connected":[
          {"AirPods Pro":{"device_batteryLevelMain":"18%","device_isconnected":"attrib_Yes"}},
          {"Magic Keyboard":{"device_batteryLevelMain":"84%"}}]}]}
        """
        let runner = ScriptedProcessRunner { executable, _ in executable == "/usr/sbin/system_profiler" ? json : nil }
        let capability = DeviceBatteriesCapability(runner: runner, clock: { Self.now })

        let result = try await capability.invoke(method: "snapshot", arguments: .object([:]))

        XCTAssertEqual(result["status"], .string("ok"))
        guard case .array(let devices)? = result["devices"] else { return XCTFail("devices") }
        XCTAssertEqual(devices.compactMap { $0["name"]?.stringValue }, ["AirPods Pro", "Magic Keyboard"])
        XCTAssertEqual(devices.first?["kind"], .string("headphones"))
        XCTAssertEqual(devices.first?["percent"], .number(18))
        XCTAssertEqual(devices.last?["kind"], .string("keyboard"))

        _ = try await capability.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(runner.calls.count, 1, "two cards share one system_profiler run")

        let broken = DeviceBatteriesCapability(runner: ScriptedProcessRunner { _, _ in nil })
        let brokenResult = try await broken.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(brokenResult["status"], .string("unavailable"))
    }

    func testTimeMachineSnapshotParsesLatestBackupAndProgress() async throws {
        let status = """
        Backup session status:
        {
            Running = 1;
            Progress = { Percent = "0.42"; };
        }
        """
        let runner = ScriptedProcessRunner { _, arguments in
            switch arguments.first {
            case "latestbackup": return "/Volumes/Yedek/Backups.backupdb/Mac/2026-10-26-091200\n"
            case "status": return status
            case "destinationinfo": return "====\nName          : Yedek Diski\nKind          : Local\n"
            default: return nil
            }
        }
        let capability = TimeMachineCapability(runner: runner, clock: { Self.now })

        let result = try await capability.invoke(method: "snapshot", arguments: .object([:]))

        XCTAssertEqual(result["status"], .string("running"))
        XCTAssertEqual(result["progress"], .number(42))
        XCTAssertEqual(result["destination"], .string("Yedek Diski"))
        XCTAssertNotNil(result["lastBackup"]?.doubleValue)
        XCTAssertEqual(result["summary"], .string(L10n.tr("Yedekleniyor")))

        let idle = TimeMachineCapability(
            runner: ScriptedProcessRunner { _, arguments in arguments.first == "latestbackup" ? "" : nil }, clock: { Self.now }
        )
        let idleResult = try await idle.invoke(method: "snapshot", arguments: .object([:]))
        XCTAssertEqual(idleResult["status"], .string("noBackup"))
        XCTAssertNil(idleResult["progress"])
    }

    // MARK: Replacement of the v1 official records

    @MainActor
    func testV1RecordsOfAllSixAreReplacedByV2() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("OfficialStatusV1-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let defaults = InMemoryTestDefaults()
        let packages = WidgetPackageStore(rootURL: root, supportsCapability: { _ in true })
        let permissions = WidgetPermissionStore(defaults: defaults)
        let legacy: [(String, String)] = [
            ("deviceBatteries", "device-batteries"), ("timeMachine", "time-machine"), ("localServers", "local-servers"),
            ("internetHealth", "internet-health"), ("githubCenter", "github-center"), ("aiUsage", "ai-usage")
        ]
        for (_, id) in legacy {
            try Self.writeV1Record(id: WidgetPackageID(rawValue: "app.macmaxxing.\(id)"), into: root)
        }
        let before = try await packages.installedEnvelopes()
        XCTAssertEqual(Set(before.map(\.envelope.manifest.version)), ["1.0.0"])

        let page = DashboardPage(
            id: UUID(), name: "Ana Sayfa", nameKind: .home, visibleWidgets: legacy.map { .legacy($0.0) },
            widgetSizes: Dictionary(uniqueKeysWithValues: legacy.map { (DashboardWidgetID.legacy($0.0), AppWidgetSize.twoByTwo) }),
            widgetPlacements: Dictionary(uniqueKeysWithValues: legacy.enumerated().map {
                (DashboardWidgetID.legacy($1.0), AppWidgetPlacement(column: $0 * 2, row: 0))
            }),
            canvasSize: WidgetCanvasSize(columns: 16, rows: 4)
        )
        let settings = AppSettings(
            refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark, visibleWidgets: page.visibleWidgets,
            widgetSizes: page.widgetSizes, widgetPlacements: page.widgetPlacements,
            canvasSize: WidgetCanvasSize(columns: 16, rows: 4), dashboardPages: [page], activeDashboardPageID: page.id
        )
        let entries = legacy.compactMap { PackageMigrationTable.entry(forLegacy: $0.0) }
        XCTAssertEqual(entries.count, 6)

        let migrated = await PackageMigrationRunner.run(
            settings: settings, store: SettingsStore(defaults: defaults), packageStore: packages, permissions: permissions,
            migrationDirectory: PackageTestSupport.repositoryRoot.appendingPathComponent("Resources/MigrationWidgets", isDirectory: true),
            capabilityConfigs: CapabilityConfigStore(defaults: defaults), entries: entries, log: { _ in }
        )

        let after = try await packages.installedEnvelopes()
        XCTAssertEqual(Set(after.map(\.envelope.manifest.id.rawValue)), Set(legacy.map { "app.macmaxxing.\($0.1)" }))
        for record in after {
            // The migrated record carries whatever version the catalog source currently declares (it is bumped per redesign).
            let manifestURL = PackageTestSupport.repositoryRoot
                .appendingPathComponent("Catalog/packages/\(record.envelope.manifest.id.rawValue)/manifest.json")
            let manifest = try JSONSerialization.jsonObject(with: Data(contentsOf: manifestURL)) as? [String: Any]
            let declared = try XCTUnwrap(manifest?["version"] as? String)
            XCTAssertNotEqual(declared, "1.0.0")
            XCTAssertEqual(record.envelope.manifest.version, declared, record.envelope.manifest.id.rawValue)
            XCTAssertNil(record.envelope.legacySource, "\(record.envelope.manifest.id.rawValue): the v2 package replaced the v1 record")
            XCTAssertEqual(record.previousVersion, "1.0.0")
        }
        for (widget, id) in legacy {
            let package = DashboardWidgetID.package(WidgetPackageID(rawValue: "app.macmaxxing.\(id)"))
            XCTAssertTrue(migrated.visibleWidgets.contains(package), "\(widget) is now its package")
            XCTAssertFalse(migrated.visibleWidgets.contains(.legacy(widget)))
        }
    }

    /// A v1 official record as phase-0 marketplace installs left it: a top-level `<id>.mxwidget`.
    private static func writeV1Record(id: WidgetPackageID, into directory: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let manifest = WidgetPackageManifest(
            id: id, version: "1.0.0", author: WidgetPackageAuthor(name: "MacMaxxing"),
            presentation: WidgetPackagePresentation(
                title: "Eski", summary: "Eski paket.", category: "Araçlar", systemImageName: "network",
                defaultSize: .twoByTwo, allowedSizes: [.twoByTwo]
            ),
            source: .staticSnapshot(WidgetSnapshotPayload(primaryText: "–", updatedAt: Date(timeIntervalSince1970: 0))),
            refreshIntervalSeconds: 60
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let package = InstalledWidgetPackage(manifest: manifest, origin: .official, installedAt: Date(), grantedCapabilities: [])
        try encoder.encode(package).write(to: directory.appendingPathComponent("\(id.rawValue).mxwidget"))
    }

    func testCapabilitiesDeclareTheirPermissionAndVisibilityRules() {
        XCTAssertEqual(DeviceBatteriesCapability.permission, .bluetooth)
        XCTAssertNil(TimeMachineCapability.permission)
        XCTAssertEqual(LocalServersCapability.permission, .localProcessControl)
        XCTAssertEqual(NetworkHealthCapability.permission, .network)
        XCTAssertEqual(GitHubNotificationsCapability.permission, .accountCredentials)
        XCTAssertEqual(AIUsageCapability.permission, .accountCredentials)
        for visibleOnly in [DeviceBatteriesCapability.runsOnlyWhileDashboardVisible, TimeMachineCapability.runsOnlyWhileDashboardVisible,
                            LocalServersCapability.runsOnlyWhileDashboardVisible, NetworkHealthCapability.runsOnlyWhileDashboardVisible,
                            GitHubNotificationsCapability.runsOnlyWhileDashboardVisible] {
            XCTAssertTrue(visibleOnly)
        }
        XCTAssertFalse(AIUsageCapability.runsOnlyWhileDashboardVisible, "AI usage refreshes on demand")
        XCTAssertEqual(LocalServersCapability.userActionMethods, ["stop", "open", "reveal"])
        XCTAssertEqual(NetworkHealthCapability.userActionMethods, ["startSpeedTest"])
        XCTAssertEqual(GitHubNotificationsCapability.userActionMethods, ["open"])
    }
}

/// A value read and written from several threads.
final class StatusTestLockedBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value

    init(_ value: Value) { stored = value }

    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

// MARK: - Render matrix (W5)

@MainActor
extension PackageRenderMatrixTests {
    func testDeviceBatteries() throws { try assertPackageRenders("app.macmaxxing.device-batteries") }
    func testTimeMachine() throws { try assertPackageRenders("app.macmaxxing.time-machine") }
    func testLocalServers() throws { try assertPackageRenders("app.macmaxxing.local-servers") }
    func testInternetHealth() throws { try assertPackageRenders("app.macmaxxing.internet-health") }
    func testGitHubCenter() throws { try assertPackageRenders("app.macmaxxing.github-center") }
    func testAIUsage() throws { try assertPackageRenders("app.macmaxxing.ai-usage") }
}
