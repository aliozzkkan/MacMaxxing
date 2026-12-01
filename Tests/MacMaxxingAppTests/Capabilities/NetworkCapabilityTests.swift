import Foundation
import MacMaxxingCore
import MacMaxxingNetworkGuardShared
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

private func identity(_ pid: Int32, _ name: String) -> NetworkAppIdentity {
    // Chrome and its helpers are one app; everything else is its own.
    if name.contains("Chrome") {
        return NetworkAppIdentity(id: "com.google.Chrome", name: "Google Chrome", bundleURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"))
    }
    return NetworkAppIdentity(id: name, name: name, bundleURL: nil)
}

private func feed(_ aggregator: inout NetworkTrafficAggregator, _ lines: [String], at time: TimeInterval) {
    for line in lines { aggregator.feed(line: line, at: Date(timeIntervalSince1970: time)) }
}

private let header = "time,,bytes_in,bytes_out,"

private func app(_ id: String, down: Double = 0, up: Double = 0, totalIn: UInt64 = 0, totalOut: UInt64 = 0) -> NetworkAppTraffic {
    NetworkAppTraffic(id: id, name: id, bundleURL: nil, downBps: down, upBps: up, totalIn: totalIn, totalOut: totalOut)
}

private final class FakeSampler: NetworkTrafficSampling, @unchecked Sendable {
    var apps: [NetworkAppTraffic]?
    var started = 0
    var stopped = 0
    func start() { started += 1 }
    func stop() { stopped += 1 }
    func snapshot() -> [NetworkAppTraffic]? { apps }
}

private final class FakeBundleIcons: BundleIconProviding, @unchecked Sendable {
    var revoked = 0
    @MainActor func icons(for bundleURLs: [URL]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: bundleURLs.map { ($0.path, "h_\($0.lastPathComponent)") })
    }
    @MainActor func revokeAll() { revoked += 1 }
}

final class FakeNetworkEngine: NetworkGuardEngineControlling, @unchecked Sendable {
    private let lock = NSLock()
    private var _state: NetworkGuardEngineState
    private var handler: (@Sendable (NetworkGuardEngineState) -> Void)?
    private(set) var applied: [NetworkGuardRules] = []
    private(set) var enableCalls = 0
    var stateAfterEnable: NetworkGuardEngineState = .ready

    init(state: NetworkGuardEngineState = .ready) { _state = state }

    var state: NetworkGuardEngineState { lock.withLock { _state } }
    func refresh() async -> NetworkGuardEngineState { state }
    func enable() async -> NetworkGuardEngineState {
        let next = lock.withLock { () -> NetworkGuardEngineState in
            enableCalls += 1
            _state = stateAfterEnable
            return _state
        }
        handler?(next)
        return next
    }
    func apply(_ rules: NetworkGuardRules) async { lock.withLock { applied.append(rules) } }
    func setStateHandler(_ handler: @escaping @Sendable (NetworkGuardEngineState) -> Void) { self.handler = handler }
}

private final class EventRecorder: WidgetCapabilityEventSink, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [(String, String, JSONValue)] = []
    func emit(_ capability: String, event: String, payload: JSONValue) { lock.withLock { recorded.append((capability, event, payload)) } }
    var events: [(String, String, JSONValue)] { lock.withLock { recorded } }
}

final class NetworkAppsParserTests: XCTestCase {
    func testHeaderRowAndMalformedLines() {
        XCTAssertEqual(NettopLineParser.parse("time,,bytes_in,bytes_out,"), .header)
        XCTAssertEqual(
            NettopLineParser.parse("17:06:58.147164,Google Chrome He.4123,3978,2570,"),
            .row(NettopRow(name: "Google Chrome He", pid: 4123, bytesIn: 3978, bytesOut: 2570))
        )
        for bad in ["", "   ", "17:06:58,onlyname,1,", "17:06:58,nopid,1,2,", "17:06:58,a.b,1,2,", "17:06:58,a.0,1,2,",
                    "17:06:58,a.12,x,2,", "17:06:58,a.12,1,-2,", "garbage"] {
            XCTAssertEqual(NettopLineParser.parse(bad), .ignored, bad)
        }
    }

    func testPidIsSplitOffTheLastDot() {
        XCTAssertEqual(
            NettopLineParser.parse("17:06:58.1,com.apple.Safari.Web.99,10,20,"),
            .row(NettopRow(name: "com.apple.Safari.Web", pid: 99, bytesIn: 10, bytesOut: 20))
        )
        XCTAssertEqual(
            NettopLineParser.parse("17:06:58.1,Name, With Comma.7,1,2,"),
            .row(NettopRow(name: "Name, With Comma", pid: 7, bytesIn: 1, bytesOut: 2))
        )
    }
}

final class NetworkAppsAggregatorTests: XCTestCase {
    func testFirstSampleIsCumulativeAndLaterSamplesAreDeltas() {
        var aggregator = NetworkTrafficAggregator(resolve: identity)
        XCTAssertFalse(aggregator.hasSample)
        feed(&aggregator, [header, "t,Chrome Helper.1,1000,500,", "t,Chrome.2,3000,100,", "t,curl.9,50,60,"], at: 100)
        var apps = Dictionary(uniqueKeysWithValues: aggregator.apps().map { ($0.id, $0) })
        XCTAssertEqual(apps["com.google.Chrome"]?.totalIn, 4000)
        XCTAssertEqual(apps["com.google.Chrome"]?.totalOut, 600)
        XCTAssertEqual(apps["com.google.Chrome"]?.downBps, 0, "no rate before the first delta")

        feed(&aggregator, [header, "t,Chrome Helper.1,400,0,", "t,Chrome.2,600,200,"], at: 102)
        apps = Dictionary(uniqueKeysWithValues: aggregator.apps().map { ($0.id, $0) })
        let chrome = apps["com.google.Chrome"]
        XCTAssertEqual(chrome?.totalIn, 5000)
        XCTAssertEqual(chrome?.totalOut, 800)
        XCTAssertEqual(chrome?.downBps, 500, "(400 + 600) bytes over 2 s")
        XCTAssertEqual(chrome?.upBps, 100)
        XCTAssertEqual(apps["curl"]?.downBps, 0, "a process missing from the newest sample is idle")
        XCTAssertEqual(apps["curl"]?.totalIn, 50)
    }

    func testRateUsesTheMeasuredIntervalBetweenHeaders() {
        var aggregator = NetworkTrafficAggregator(resolve: identity)
        feed(&aggregator, [header, "t,curl.9,0,0,"], at: 10)
        feed(&aggregator, [header, "t,curl.9,1000,2000,"], at: 14)
        let curl = aggregator.apps().first
        XCTAssertEqual(curl?.downBps, 250)
        XCTAssertEqual(curl?.upBps, 500)
    }

    func testResetStartsOverAndRowsBeforeAHeaderAreIgnored() {
        var aggregator = NetworkTrafficAggregator(resolve: identity)
        feed(&aggregator, ["t,curl.9,5,5,"], at: 1)
        XCTAssertTrue(aggregator.apps().isEmpty)
        feed(&aggregator, [header, "t,curl.9,100,0,"], at: 2)
        aggregator.reset()
        XCTAssertFalse(aggregator.hasSample)
        XCTAssertTrue(aggregator.apps().isEmpty)
        feed(&aggregator, [header, "t,curl.9,7,0,"], at: 3)
        XCTAssertEqual(aggregator.apps().first?.totalIn, 7, "the first sample after a restart is cumulative again")
    }

    func testVanishedProcessesAreDroppedAfterAWhile() {
        var aggregator = NetworkTrafficAggregator(resolve: identity)
        feed(&aggregator, [header, "t,gone.5,10,10,", "t,stay.6,1,1,"], at: 0)
        for index in 1...(NetworkTrafficAggregator.missingSamplesBeforeDrop + 1) {
            feed(&aggregator, [header, "t,stay.6,1,1,"], at: Double(index) * 2)
        }
        XCTAssertEqual(aggregator.apps().map(\.id), ["stay"])
    }
}

final class NetworkAppsCapabilityTests: XCTestCase {
    private func capability(_ apps: [NetworkAppTraffic]?) -> (NetworkAppsCapability, FakeSampler, FakeBundleIcons) {
        let sampler = FakeSampler()
        sampler.apps = apps
        let icons = FakeBundleIcons()
        return (NetworkAppsCapability(sampler: sampler, icons: icons), sampler, icons)
    }

    private func ids(_ value: JSONValue) -> [String] {
        guard case .array(let items)? = value["items"] else { return [] }
        return items.compactMap { $0["id"]?.stringValue }
    }

    func testMetadata() {
        XCTAssertEqual(NetworkAppsCapability.name, "network.apps")
        XCTAssertEqual(NetworkAppsCapability.version, 1)
        XCTAssertEqual(NetworkAppsCapability.permission, .processRead)
        XCTAssertTrue(NetworkAppsCapability.runsOnlyWhileDashboardVisible)
    }

    func testNoSampleYieldsEmptyItemsNotAnError() async throws {
        let (capability, _, _) = capability(nil)
        let value = try await capability.invoke(method: "top", arguments: .null)
        XCTAssertEqual(value["items"], .array([]))
        XCTAssertEqual(value["totalDownBps"], .number(0))
    }

    func testSortingTotalsAndZeroFiltering() async throws {
        let (capability, _, _) = capability([
            app("slow", down: 10, up: 0, totalIn: 5000),
            app("fast", down: 100, up: 50, totalIn: 10),
            app("uploader", down: 0, up: 500, totalOut: 1),
            app("idleBig", totalIn: 9_000_000),
            app("silent")
        ])
        var value = try await capability.invoke(method: "top", arguments: .null)
        XCTAssertEqual(ids(value), ["uploader", "fast", "slow", "idleBig"], "total sorts by rate, then by totals; zero apps are left out")
        XCTAssertEqual(value["totalDownBps"], .number(110))
        XCTAssertEqual(value["totalUpBps"], .number(550))
        value = try await capability.invoke(method: "top", arguments: .object(["sort": .string("down")]))
        XCTAssertEqual(ids(value).first, "fast")
        value = try await capability.invoke(method: "top", arguments: .object(["sort": .string("up")]))
        XCTAssertEqual(ids(value).first, "uploader")
    }

    func testLimitDefaultsAndClamps() async throws {
        let many = (0..<30).map { app("app\($0)", down: Double($0 + 1)) }
        let (capability, _, _) = capability(many)
        var value = try await capability.invoke(method: "top", arguments: .null)
        XCTAssertEqual(ids(value).count, 6)
        value = try await capability.invoke(method: "top", arguments: .object(["limit": .number(100)]))
        XCTAssertEqual(ids(value).count, 20)
        value = try await capability.invoke(method: "top", arguments: .object(["limit": .number(0)]))
        XCTAssertEqual(ids(value).count, 1)
        // The totals cover every app, not just the page.
        XCTAssertEqual(value["totalDownBps"], .number(Double((1...30).reduce(0, +))))
    }

    func testArgumentErrors() async {
        let (capability, _, _) = capability([])
        for arguments in [
            JSONValue.object(["limit": .number(2.5)]), .object(["limit": .string("3")]),
            .object(["sort": .string("sideways")]), .object(["sort": .number(1)])
        ] {
            do {
                _ = try await capability.invoke(method: "top", arguments: arguments)
                XCTFail("rejects \(arguments)")
            } catch let error as NetworkAppsCapabilityError {
                XCTAssertEqual(error, .invalidArguments)
            } catch {
                XCTFail("\(error)")
            }
        }
        do {
            _ = try await capability.invoke(method: "nope", arguments: .null)
            XCTFail("unknown method")
        } catch let error as WidgetCapabilityError {
            XCTAssertEqual(error, .unknownMethod("nope"))
        } catch {
            XCTFail("\(error)")
        }
    }

    func testIconsAreHandlesAndStopRevokesAndStopsSampler() async throws {
        let chrome = NetworkAppTraffic(
            id: "com.google.Chrome", name: "Google Chrome", bundleURL: URL(fileURLWithPath: "/Applications/Google Chrome.app"),
            downBps: 5, upBps: 0, totalIn: 1, totalOut: 0
        )
        let (capability, sampler, icons) = capability([chrome, app("curl", down: 1)])
        await capability.start()
        XCTAssertEqual(sampler.started, 1)
        let value = try await capability.invoke(method: "top", arguments: .null)
        guard case .array(let items)? = value["items"] else { return XCTFail("items") }
        XCTAssertEqual(items[0]["icon"], .string("h_Google Chrome.app"))
        XCTAssertEqual(items[0]["bundleID"], .string("com.google.Chrome"))
        XCTAssertNil(items[1]["icon"], "a process without a bundle has no icon")
        XCTAssertNil(items[1]["bundleID"])
        await capability.stop()
        XCTAssertEqual(sampler.stopped, 1)
        XCTAssertEqual(icons.revoked, 1)
    }
}

final class NetworkControlCapabilityTests: XCTestCase {
    private var directory: URL!

    override func setUpWithError() throws {
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("netctl-\(UUID().uuidString)")
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    private var storage: URL { directory.appendingPathComponent("rules.json") }

    private func make(_ engine: FakeNetworkEngine = FakeNetworkEngine()) -> (NetworkControlCapability, FakeNetworkEngine) {
        (NetworkControlCapability(engine: engine, storageURL: storage), engine)
    }

    func testMetadata() {
        XCTAssertEqual(NetworkControlCapability.name, "network.control")
        XCTAssertEqual(NetworkControlCapability.permission, .networkControl)
        XCTAssertEqual(NetworkControlCapability.userActionMethods, ["setBlocked", "setLimit", "enableEngine"])
        XCTAssertFalse(NetworkControlCapability.runsOnlyWhileDashboardVisible)
    }

    func testStatusShapeAndRuleSetClear() async throws {
        let (capability, engine) = make()
        var status = try await capability.invoke(method: "status", arguments: .null)
        XCTAssertEqual(status["engine"], .string("ready"))
        XCTAssertEqual(status["rules"], .object([:]))
        XCTAssertEqual(status["blockCount"], .number(0))

        _ = try await capability.invoke(method: "setBlocked", arguments: .object(["id": .string("com.x.App"), "blocked": .bool(true)]))
        _ = try await capability.invoke(method: "setLimit", arguments: .object(["id": .string("com.y.App"), "kbps": .number(256)]))
        _ = try await capability.invoke(method: "setLimit", arguments: .object(["id": .string("com.x.App"), "kbps": .number(1024)]))
        status = try await capability.invoke(method: "status", arguments: .null)
        XCTAssertEqual(status["rules"]?["com.x.App"], .object(["blocked": .bool(true), "limitKBps": .number(1024)]))
        XCTAssertEqual(status["rules"]?["com.y.App"], .object(["blocked": .bool(false), "limitKBps": .number(256)]))
        XCTAssertEqual(status["blockCount"], .number(1))
        XCTAssertEqual(status["limitCount"], .number(2))
        XCTAssertEqual(engine.applied.last?.apps.count, 2, "every change is pushed to the engine")

        _ = try await capability.invoke(method: "setBlocked", arguments: .object(["id": .string("com.x.App"), "blocked": .bool(false)]))
        _ = try await capability.invoke(method: "setLimit", arguments: .object(["id": .string("com.x.App"), "kbps": .null]))
        _ = try await capability.invoke(method: "setLimit", arguments: .object(["id": .string("com.y.App")]))
        status = try await capability.invoke(method: "status", arguments: .null)
        XCTAssertEqual(status["rules"], .object([:]), "empty rules are dropped")
        XCTAssertEqual(engine.applied.last?.apps.count, 0)
    }

    func testLimitIsClamped() async throws {
        let (capability, _) = make()
        _ = try await capability.invoke(method: "setLimit", arguments: .object(["id": .string("a"), "kbps": .number(1)]))
        _ = try await capability.invoke(method: "setLimit", arguments: .object(["id": .string("b"), "kbps": .number(9_999_999)]))
        XCTAssertEqual(capability.currentRules.rule(for: "a").limitKBps, NetworkGuardRules.limitRange.lowerBound)
        XCTAssertEqual(capability.currentRules.rule(for: "b").limitKBps, NetworkGuardRules.limitRange.upperBound)
    }

    func testValidation() async {
        let (capability, _) = make()
        let bad: [(String, JSONValue)] = [
            ("setBlocked", .object(["id": .string(""), "blocked": .bool(true)])),
            ("setBlocked", .object(["id": .string("   "), "blocked": .bool(true)])),
            ("setBlocked", .object(["id": .string(String(repeating: "a", count: 256)), "blocked": .bool(true)])),
            ("setBlocked", .object(["id": .number(3), "blocked": .bool(true)])),
            ("setBlocked", .object(["id": .string("a"), "blocked": .string("yes")])),
            ("setBlocked", .object(["id": .string("a")])),
            ("setLimit", .object(["id": .string("a"), "kbps": .number(12.5)])),
            ("setLimit", .object(["id": .string("a"), "kbps": .string("5")])),
            ("setLimit", .object(["kbps": .number(100)]))
        ]
        for (method, arguments) in bad {
            do {
                _ = try await capability.invoke(method: method, arguments: arguments)
                XCTFail("\(method) \(arguments) should fail")
            } catch let error as NetworkControlCapabilityError {
                if case .invalidArguments = error {} else { XCTFail("\(error)") }
            } catch {
                XCTFail("\(error)")
            }
        }
        do {
            _ = try await capability.invoke(method: "setBlocked", arguments: .object(["id": .string("com.local.MacMaxxing"), "blocked": .bool(true)]))
            XCTFail("MacMaxxing itself is protected")
        } catch let error as NetworkControlCapabilityError {
            XCTAssertEqual(error, .protectedApp)
        } catch {
            XCTFail("\(error)")
        }
        XCTAssertTrue(capability.currentRules.apps.isEmpty)
        XCTAssertNil(try? Data(contentsOf: storage), "nothing was stored")
    }

    func testRulesPersistAndReloadEvenWhenEngineIsUnavailable() async throws {
        let (first, engine) = make(FakeNetworkEngine(state: .unavailable))
        _ = try await first.invoke(method: "setBlocked", arguments: .object(["id": .string("com.x.App"), "blocked": .bool(true)]))
        _ = try await first.invoke(method: "setLimit", arguments: .object(["id": .string("com.y.App"), "kbps": .number(512)]))
        let status = try await first.invoke(method: "status", arguments: .null)
        XCTAssertEqual(status["engine"], .string("unavailable"))
        XCTAssertEqual(status["blockCount"], .number(1))
        XCTAssertFalse(engine.applied.isEmpty)

        let (second, _) = make()
        XCTAssertEqual(second.currentRules.rule(for: "com.x.App"), NetworkGuardRule(blocked: true))
        XCTAssertEqual(second.currentRules.rule(for: "com.y.App"), NetworkGuardRule(limitKBps: 512))
    }

    func testStartPushesStoredRules() async throws {
        let (first, _) = make()
        _ = try await first.invoke(method: "setBlocked", arguments: .object(["id": .string("com.x.App"), "blocked": .bool(true)]))
        let fresh = FakeNetworkEngine()
        let second = NetworkControlCapability(engine: fresh, storageURL: storage)
        await second.start()
        XCTAssertEqual(fresh.applied.last?.blockedCount, 1)
    }

    func testEnableEngineAndChangedEvents() async throws {
        let engine = FakeNetworkEngine(state: .disabled)
        let (capability, _) = make(engine)
        let recorder = EventRecorder()
        capability.attach(events: recorder)

        let result = try await capability.invoke(method: "enableEngine", arguments: .null)
        XCTAssertEqual(result, .object(["ok": .bool(true), "engine": .string("ready")]))
        XCTAssertEqual(engine.enableCalls, 1)

        _ = try await capability.invoke(method: "setBlocked", arguments: .object(["id": .string("a"), "blocked": .bool(true)]))
        XCTAssertTrue(recorder.events.allSatisfy { $0.0 == "network.control" && $0.1 == "changed" })
        XCTAssertGreaterThanOrEqual(recorder.events.count, 2)
        XCTAssertEqual(recorder.events.last?.2["blockCount"], .number(1))

        let unavailable = FakeNetworkEngine(state: .unavailable)
        unavailable.stateAfterEnable = .unavailable
        let other = NetworkControlCapability(engine: unavailable, storageURL: nil)
        let denied = try await other.invoke(method: "enableEngine", arguments: .null)
        XCTAssertEqual(denied, .object(["ok": .bool(false), "engine": .string("unavailable")]))
    }

    func testPermissionCategoryIsSensitive() {
        XCTAssertTrue(WidgetPackageCapability.networkControl.isSensitive)
    }
}

/// Runs the real `nettop` (opt-in: `MACMAXXING_LIVE_NETTOP=1`), so it proves samples arrive while the
/// process keeps running, which a pipe-buffered reader would miss.
final class NettopTrafficSamplerLiveTests: XCTestCase {
    func testLiveSamplesArriveWhileRunning() throws {
        guard ProcessInfo.processInfo.environment["MACMAXXING_LIVE_NETTOP"] == "1" else {
            throw XCTSkip("Set MACMAXXING_LIVE_NETTOP=1 to run nettop.")
        }
        let sampler = NettopTrafficSampler()
        sampler.start()
        defer { sampler.stop() }
        let deadline = Date().addingTimeInterval(8)
        var apps: [NetworkAppTraffic]?
        while Date() < deadline {
            apps = sampler.snapshot()
            if apps?.isEmpty == false { break }
            RunLoop.current.run(until: Date().addingTimeInterval(0.25))
        }
        let found = try XCTUnwrap(apps, "no nettop sample within 8 s")
        XCTAssertFalse(found.isEmpty)
    }

    func testOrphanScanFindsOnlyParentlessNettopWithOurArguments() {
        let output = """
          501   1 /usr/bin/nettop -P -x -d -t external -J bytes_in bytes_out -L 0 -s 2
          502 900 /usr/bin/nettop -P -x -d -t external -J bytes_in bytes_out -L 0 -s 2
          503   1 /usr/bin/nettop -m route
          504   1 /usr/bin/python3 nettop.py
        """
        XCTAssertEqual(NettopTrafficSampler.orphanProcessIDs(psOutput: output), [501])
    }
}
