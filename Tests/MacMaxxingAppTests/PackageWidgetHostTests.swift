import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

/// Counts start/stop so tests can see the registry releasing a capability.
private final class CountingCapability: WidgetCapability, @unchecked Sendable {
    static let name = "test.counter"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil

    private let lock = NSLock()
    private var _starts = 0
    private var _stops = 0
    var starts: Int { lock.withLock { _starts } }
    var stops: Int { lock.withLock { _stops } }

    func start() async { lock.withLock { _starts += 1 } }
    func stop() async { lock.withLock { _stops += 1 } }
    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue { .object(["ok": .bool(true)]) }
}

private struct RecordingNetwork: PackageWidgetNetwork {
    final class Log: @unchecked Sendable {
        private let lock = NSLock()
        private var _allowedHosts: [[String]] = []
        var allowedHosts: [[String]] { lock.withLock { _allowedHosts } }
        func record(_ hosts: [String]) { lock.withLock { _allowedHosts.append(hosts) } }
    }

    let body: String
    var log = Log()
    func fetch(_ request: WidgetFetchRequest, allowedHosts: [String]) async throws -> WidgetFetchResponse {
        log.record(allowedHosts)
        return WidgetFetchResponse(status: 200, body: body)
    }
}

@MainActor
final class PackageWidgetHostTests: LocalizedTestCase {
    nonisolated(unsafe) private var storageDirectory: URL!
    nonisolated(unsafe) private var defaults: InMemoryTestDefaults!

    override func setUp() {
        super.setUp()
        storageDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PackageWidgetHostTests-\(UUID().uuidString)", isDirectory: true)
        defaults = InMemoryTestDefaults()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: storageDirectory)
        defaults = nil
        super.tearDown()
    }

    private func makeHost(
        registry: WidgetCapabilityRegistry = WidgetCapabilityRegistry(),
        network: any PackageWidgetNetwork = RecordingNetwork(body: "{}"),
        memoryWatchdog: WidgetMemoryWatchdog? = nil
    ) -> PackageWidgetHost {
        PackageWidgetHost(
            registry: registry,
            permissions: WidgetPermissionStore(defaults: defaults),
            network: network,
            storage: PackageWidgetStorage(directory: storageDirectory),
            memoryWatchdog: memoryWatchdog ?? WidgetMemoryWatchdog(sampler: TaskInfoFootprintSampler()),
            languages: { ["tr"] }
        )
    }

    private struct GrowingSampler: WidgetFootprintSampling {
        let counter = Counter()
        final class Counter: @unchecked Sendable {
            private let lock = NSLock()
            private var value: UInt64 = 0
            func next() -> UInt64 { lock.withLock { value += 200 * 1_048_576; return value } }
        }
        func footprintBytes() -> UInt64 { counter.next() }
    }

    func testHostRuntimeReceivesWatchdogAndSuspendsForMemory() async {
        let watchdog = WidgetMemoryWatchdog(sampler: GrowingSampler(), strikesToBlame: 1, interval: .seconds(3600))
        let host = makeHost(memoryWatchdog: watchdog)
        let envelope = PackageWidgetTestFixture.envelope(script: "widget.setState({ step: \"started\" });")
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let id = WidgetInstanceID(pageID: page.id, widget: instanceWidget)

        host.sync(pages: [page], records: [PackageWidgetTestFixture.record(envelope)], settings: [:])

        await waitUntil("instance suspended for memory") {
            if case .suspended(_, .memory)? = host.tiles[id]?.status { return true }
            return false
        }
    }

    private func waitUntil(
        timeout: TimeInterval = 5,
        _ message: String,
        _ condition: () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > deadline { return XCTFail("Timed out: \(message)") }
            try? await Task.sleep(nanoseconds: 20_000_000)
        }
    }

    private let instanceWidget = DashboardWidgetID.package(PackageWidgetTestFixture.packageID)

    // MARK: Brief tests

    func testSyncStopsRuntimeWhenWidgetRemovedFromAllPages() async {
        let registry = WidgetCapabilityRegistry()
        let capability = CountingCapability()
        await registry.register(capability)
        let script = """
        widget.setState({ step: "started" });
        host.call("test.counter", "ping").then(function () { widget.setState({ step: "called" }); });
        """
        let envelope = PackageWidgetTestFixture.envelope(
            script: script,
            capabilities: [WidgetCapabilityRequirement(name: CountingCapability.name, version: 1)]
        )
        let host = makeHost(registry: registry)
        let firstPage = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let secondPage = PackageWidgetTestFixture.page(widgets: [instanceWidget, .legacy("calendar")])
        let first = WidgetInstanceID(pageID: firstPage.id, widget: instanceWidget)
        let second = WidgetInstanceID(pageID: secondPage.id, widget: instanceWidget)

        host.sync(pages: [firstPage, secondPage], records: [PackageWidgetTestFixture.record(envelope)], settings: [:])
        XCTAssertEqual(host.activeInstances, [first, second], "Each placement gets its own runtime")
        await waitUntil("both instances called the capability") {
            host.tiles[first]?.state["step"] == .string("called") && host.tiles[second]?.state["step"] == .string("called")
        }
        XCTAssertEqual(capability.starts, 1, "Two consumers share one started capability")

        // Removed from the first page only: one runtime stops, the capability keeps running.
        let firstWithout = PackageWidgetTestFixture.page(id: firstPage.id, widgets: [])
        host.sync(pages: [firstWithout, secondPage], records: [PackageWidgetTestFixture.record(envelope)], settings: [:])
        await host.waitForLifecycle()
        XCTAssertEqual(host.activeInstances, [second])
        XCTAssertNil(host.tiles[first])
        XCTAssertEqual(capability.stops, 0)

        // Removed from all pages: the last runtime stops and the registry releases the capability.
        let secondWithout = PackageWidgetTestFixture.page(id: secondPage.id, widgets: [.legacy("calendar")])
        host.sync(pages: [firstWithout, secondWithout], records: [PackageWidgetTestFixture.record(envelope)], settings: [:])
        await host.waitForLifecycle()
        XCTAssertTrue(host.activeInstances.isEmpty)
        XCTAssertTrue(host.tiles.isEmpty)
        await waitUntil("capability stopped") { capability.stops == 1 }
        do {
            _ = try await registry.invoke(CountingCapability.name, method: "ping", arguments: .null, from: second)
            XCTFail("An unbound instance must not reach the capability")
        } catch {
            XCTAssertEqual(error as? WidgetCapabilityError, .notDeclared(CountingCapability.name))
        }
    }

    func testSettingChangeReachesRuntime() async {
        let host = makeHost()
        var saved: [String: [String: JSONValue]]?
        host.onSettingsChange = { saved = $0 }
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let instance = WidgetInstanceID(pageID: page.id, widget: instanceWidget)
        host.sync(pages: [page], records: [PackageWidgetTestFixture.record()], settings: [:])
        await waitUntil("script rendered with the default") { host.tiles[instance]?.state["mode"] == .string("a") }
        XCTAssertEqual(host.tiles[instance]?.status, .running)

        host.updateSetting("mode", value: .string("b"), for: instance)

        XCTAssertEqual(saved?[instance.storageKey]?["mode"], .string("b"), "The change is handed to AppSettings")
        XCTAssertEqual(host.tiles[instance]?.settings["mode"], .string("b"), "Settings are mirrored into state right away")
        await waitUntil("the script's onSettings fired") { host.tiles[instance]?.state["mode"] == .string("b") }

        // The toggle part's action takes the same path.
        host.send("setting:compact", payload: .bool(true), to: instance)
        XCTAssertEqual(saved?[instance.storageKey]?["compact"], .bool(true))
        XCTAssertEqual(host.tiles[instance]?.settings["compact"], .bool(true))

        // Undeclared keys are refused.
        host.updateSetting("unknown", value: .bool(true), for: instance)
        XCTAssertNil(saved?[instance.storageKey]?["unknown"])

        // Settings edited elsewhere (Settings window) arrive through sync.
        host.sync(
            pages: [page],
            records: [PackageWidgetTestFixture.record()],
            settings: [instance.storageKey: ["mode": .string("c")]]
        )
        await waitUntil("sync delivered settings to the script") { host.tiles[instance]?.state["mode"] == .string("c") }
        host.stopAll()
    }

    func testResetRestoresManifestDefaults() async {
        let host = makeHost()
        var saved: [String: [String: JSONValue]]?
        host.onSettingsChange = { saved = $0 }
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let instance = WidgetInstanceID(pageID: page.id, widget: instanceWidget)
        let otherKey = "other|instance"
        host.sync(
            pages: [page],
            records: [PackageWidgetTestFixture.record()],
            settings: [instance.storageKey: ["mode": .string("b"), "compact": .bool(true)], otherKey: ["x": .bool(true)]]
        )
        await waitUntil("script saw the stored value") { host.tiles[instance]?.state["mode"] == .string("b") }

        host.resetSettings(for: instance)

        XCTAssertNil(saved?[instance.storageKey], "Reset drops the stored values")
        XCTAssertEqual(saved?[otherKey], ["x": .bool(true)], "Other instances keep their settings")
        XCTAssertEqual(host.tiles[instance]?.settings, ["mode": .string("a"), "compact": .bool(false)])
        await waitUntil("script got the manifest defaults") { host.tiles[instance]?.state["mode"] == .string("a") }
        host.stopAll()
    }

    // MARK: Platform rules

    func testScriptlessStaticSnapshotFeedsState() {
        let v1 = WidgetPackageManifest(
            id: PackageWidgetTestFixture.packageID,
            version: "1.0.0",
            author: WidgetPackageAuthor(name: "Örnek"),
            presentation: WidgetPackagePresentation(
                title: "Eski Paket", summary: "v1", category: "Araçlar", systemImageName: "star",
                defaultSize: .twoByTwo, allowedSizes: [.twoByTwo, .twoByThree, .twoByFour]
            ),
            source: .staticSnapshot(WidgetSnapshotPayload(primaryText: "Merhaba", rows: [WidgetSnapshotRowPayload(title: "A", value: "1")]))
        )
        let envelope = WidgetPackageDocument.v1(v1).upgradedEnvelope()
        let host = makeHost()
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let instance = WidgetInstanceID(pageID: page.id, widget: instanceWidget)
        host.sync(pages: [page], records: [PackageWidgetTestFixture.record(envelope)], settings: [:])
        XCTAssertEqual(host.tiles[instance]?.status, .running)
        XCTAssertEqual(host.tiles[instance]?.state["primaryText"], .string("Merhaba"))
    }

    func testUnsupportedLegacySourceShowsLocalizedFailure() {
        let envelope = PackageWidgetTestFixture.envelope(script: nil, legacySource: .hostCapability(name: "battery"))
        let host = makeHost()
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        host.sync(pages: [page], records: [PackageWidgetTestFixture.record(envelope)], settings: [:])
        XCTAssertEqual(
            host.tiles[WidgetInstanceID(pageID: page.id, widget: instanceWidget)]?.status,
            .failed("Bu widget türü henüz desteklenmiyor")
        )
    }

    func testLegacyHTTPSourcePollsOnlyDeclaredHosts() async {
        let url = URL(string: "https://data.example.com/widget.json")!
        let allowed = PackageWidgetTestFixture.envelope(script: nil, legacySource: .httpJSON(url: url), allowedNetworkHosts: ["data.example.com"])
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let instance = WidgetInstanceID(pageID: page.id, widget: instanceWidget)

        // Declared but never granted (e.g. a package placed without consent): a permission tile, never a fetch.
        let ungrantedNetwork = RecordingNetwork(body: #"{"primaryText":"Canlı"}"#)
        let ungranted = makeHost(network: ungrantedNetwork)
        ungranted.sync(pages: [page], records: [PackageWidgetTestFixture.record(allowed)], settings: [:])
        XCTAssertEqual(ungranted.tiles[instance]?.unavailable, .needsPermission(capabilities: [], hosts: ["data.example.com"]))
        XCTAssertNil(ungranted.tiles[instance]?.state["primaryText"])
        XCTAssertTrue(ungrantedNetwork.log.allowedHosts.isEmpty)
        ungranted.stopAll()

        WidgetPermissionStore(defaults: defaults).save(WidgetPackageGrant(
            packageID: allowed.manifest.id, version: "1.0.0", capabilities: [],
            networkHosts: ["data.example.com"], grantedAt: Date()
        ))
        let network = RecordingNetwork(body: #"{"primaryText":"Canlı"}"#)
        let host = makeHost(network: network)
        host.sync(pages: [page], records: [PackageWidgetTestFixture.record(allowed)], settings: [:])
        await waitUntil("polled state arrived") { host.tiles[instance]?.state["primaryText"] == .string("Canlı") }
        XCTAssertEqual(host.tiles[instance]?.status, .running)
        XCTAssertEqual(network.log.allowedHosts.first, ["data.example.com"],
                       "The network gets the approved hosts so redirects cannot leave them")
        host.stopAll()

        XCTAssertThrowsError(try PackageWidgetHost.checkRequest(url, allowedHosts: ["other.example.com"]))
        XCTAssertThrowsError(try PackageWidgetHost.checkRequest(URL(string: "http://data.example.com/a")!, allowedHosts: ["data.example.com"]))
        XCTAssertThrowsError(try PackageWidgetHost.checkRequest(URL(string: "https://data.example.com:8443/a")!, allowedHosts: ["data.example.com"]))
        XCTAssertNoThrow(try PackageWidgetHost.checkRequest(url, allowedHosts: ["DATA.example.com"]))
    }

    func testScriptFetchNeedsGrantedHost() async throws {
        let manifest = PackageWidgetTestFixture.envelope(allowedNetworkHosts: ["api.example.com", "cdn.example.com"]).manifest
        XCTAssertEqual(PackageWidgetHost.approvedHosts(manifest, grant: nil), [], "No grant → no host")
        let grant = WidgetPackageGrant(packageID: manifest.id, version: "1.0.0", capabilities: [],
                                       networkHosts: ["API.example.com", "evil.example.com"], grantedAt: Date())
        XCTAssertEqual(PackageWidgetHost.approvedHosts(manifest, grant: grant), ["api.example.com"],
                       "Declared ∩ granted: an undeclared granted host never counts")

        let bridge = PackageWidgetBridge(
            instance: WidgetInstanceID(pageID: UUID(), widget: instanceWidget),
            registry: WidgetCapabilityRegistry(),
            network: RecordingNetwork(body: "{}"),
            storage: PackageWidgetStorage(directory: storageDirectory),
            approvedHosts: { [] }
        )
        do {
            _ = try await bridge.fetch(WidgetFetchRequest(url: URL(string: "https://api.example.com/a")!))
            XCTFail("An ungranted host must be rejected")
        } catch {
            XCTAssertEqual(error as? PackageWidgetHostError, .requestNotAllowed("host not allowed"))
        }
    }

    func testAccountBoundFetchIsRejected() async throws {
        let network = RecordingNetwork(body: "{}")
        let bridge = PackageWidgetBridge(
            instance: WidgetInstanceID(pageID: UUID(), widget: instanceWidget),
            registry: WidgetCapabilityRegistry(),
            network: network,
            storage: PackageWidgetStorage(directory: storageDirectory),
            approvedHosts: { ["api.example.com"] }
        )
        do {
            _ = try await bridge.fetch(WidgetFetchRequest(url: URL(string: "https://api.example.com")!, account: "github"))
            XCTFail("Account-bound fetch must be rejected in phase 1")
        } catch {
            XCTAssertEqual(error as? PackageWidgetHostError, .accountFetchUnsupported)
        }
        let response = try await bridge.fetch(WidgetFetchRequest(url: URL(string: "https://api.example.com")!))
        XCTAssertEqual(response.status, 200)
        XCTAssertEqual(network.log.allowedHosts, [["api.example.com"]],
                       "Script fetches pass the approved hosts on, so a redirect cannot leave them")
    }

    func testStorageIsPerInstanceAndPersists() throws {
        let storage = PackageWidgetStorage(directory: storageDirectory)
        let first = WidgetInstanceID(pageID: UUID(), widget: instanceWidget)
        let second = WidgetInstanceID(pageID: UUID(), widget: instanceWidget)
        XCTAssertEqual(storage.load(for: first), .null)
        try storage.save(.object(["count": .number(3)]), for: first)
        XCTAssertEqual(PackageWidgetStorage(directory: storageDirectory).load(for: first), .object(["count": .number(3)]))
        XCTAssertEqual(storage.load(for: second), .null)
        try storage.save(.null, for: first)
        XCTAssertEqual(storage.load(for: first), .null)
    }

    func testRuntimeFailureShowsCardTextAndLogsScriptError() async {
        let lines = LockedLines()
        let host = PackageWidgetHost(
            registry: WidgetCapabilityRegistry(),
            permissions: WidgetPermissionStore(defaults: defaults),
            network: RecordingNetwork(body: "{}"),
            storage: PackageWidgetStorage(directory: storageDirectory),
            languages: { ["tr"] },
            log: { lines.append($0) }
        )
        let envelope = PackageWidgetTestFixture.envelope(script: "throw new Error('kaboom secret detail');")
        let page = PackageWidgetTestFixture.page(widgets: [instanceWidget])
        let instance = WidgetInstanceID(pageID: page.id, widget: instanceWidget)
        host.sync(pages: [page], records: [PackageWidgetTestFixture.record(envelope)], settings: [:])
        await waitUntil("failure published") {
            if case .failed = host.tiles[instance]?.status { return true }
            return false
        }
        XCTAssertEqual(host.tiles[instance]?.status, .failed("Widget bir hata verdi"))
        XCTAssertTrue(lines.values.contains { $0.contains("kaboom secret detail") }, "Script error text goes to the log only")
        XCTAssertEqual(PackageWidgetStatusText.cardText(forRuntimeFailure: "time limit exceeded"), "Widget zamanında yanıt vermedi")
        host.stopAll()
    }

    func testLocaleUsesCurrentLanguageThenEnglish() {
        let locales: [String: [String: String]] = ["tr": ["a": "tr"], "en": ["a": "en"], "zh-Hans": ["a": "zh"]]
        XCTAssertEqual(PackageWidgetLocale.select(from: locales, languages: ["tr-TR"]), ["a": "tr"])
        XCTAssertEqual(PackageWidgetLocale.select(from: locales, languages: ["zh-Hans-CN"]), ["a": "zh"])
        XCTAssertEqual(PackageWidgetLocale.select(from: locales, languages: ["de"]), ["a": "en"])
        XCTAssertEqual(PackageWidgetLocale.select(from: ["tr": ["a": "tr"]], languages: ["de"]), [:])
    }

    func testSettingsRulesAreSharedBetweenSurfaces() {
        let manifest = PackageWidgetTestFixture.envelope().manifest
        XCTAssertEqual(
            PackageWidgetSettings.resolved(manifest: manifest, stored: ["mode": .string("b")]),
            ["mode": .string("b"), "compact": .bool(false)]
        )
        XCTAssertEqual(
            PackageWidgetSettings.applying(action: "setting:compact", payload: .bool(true), to: nil, manifest: manifest),
            ["compact": .bool(true)]
        )
        XCTAssertNil(PackageWidgetSettings.applying(action: "setting:unknown", payload: .bool(true), to: nil, manifest: manifest))
        XCTAssertNil(PackageWidgetSettings.applying(action: "refresh", payload: .null, to: nil, manifest: manifest))
        XCTAssertEqual(
            PackageWidgetSettings.mirroring(["mode": .string("a")], into: .object(["summary": .string("x")])),
            .object(["summary": .string("x"), "settings": .object(["mode": .string("a")])])
        )
    }

    func testRemovingBundledPackageFromAllPagesRecordsRemoval() {
        let bundled = PackageWidgetTestFixture.packageID
        let community = WidgetPackageID(rawValue: "com.example.other")
        let pageA = PackageWidgetTestFixture.page(widgets: [.package(bundled), .package(community)])
        let pageB = PackageWidgetTestFixture.page(widgets: [.package(bundled)])
        let origins: [WidgetPackageID: WidgetInstallationOrigin] = [bundled: .bundled, community: .community]

        let stillOnB = PackageWidgetHost.removedBundledPackages(
            previous: [pageA, pageB],
            next: [PackageWidgetTestFixture.page(id: pageA.id, widgets: []), pageB],
            removed: [],
            origin: { origins[$0] }
        )
        XCTAssertEqual(stillOnB, [], "Still placed on another page")

        let gone = PackageWidgetHost.removedBundledPackages(
            previous: [pageA, pageB],
            next: [PackageWidgetTestFixture.page(id: pageA.id, widgets: []), PackageWidgetTestFixture.page(id: pageB.id, widgets: [])],
            removed: [],
            origin: { origins[$0] }
        )
        XCTAssertEqual(gone, [bundled], "Only bundled packages are recorded")

        // Placed again (e.g. from the settings window): the earlier removal no longer applies.
        let readded = PackageWidgetHost.removedBundledPackages(
            previous: [PackageWidgetTestFixture.page(id: pageA.id, widgets: [])],
            next: [PackageWidgetTestFixture.page(id: pageA.id, widgets: [.package(bundled)])],
            removed: [bundled],
            origin: { origins[$0] }
        )
        XCTAssertEqual(readded, [], "A placed package is never recorded as removed")
    }
}

private final class LockedLines: @unchecked Sendable {
    private let lock = NSLock()
    private var lines: [String] = []
    func append(_ line: String) { lock.withLock { lines.append(line) } }
    var values: [String] { lock.withLock { lines } }
}
