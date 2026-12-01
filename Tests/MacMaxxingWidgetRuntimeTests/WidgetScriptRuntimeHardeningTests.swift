import Foundation
import MacMaxxingCore
@testable import MacMaxxingWidgetRuntime
import XCTest

/// Allocation guards, CPU budget, fetch rate limit and suspension escalation for community scripts.
final class WidgetScriptRuntimeHardeningTests: XCTestCase {
    private static let probe = """
    function t(f) {
        try { f(); return "allowed"; } catch (e) { return e instanceof RangeError ? "refused" : "other"; }
    }
    var blocked = [
        t(function() { new Uint8Array(1 << 30); }),
        t(function() { new Float64Array(4194304); }),
        t(function() { new Uint8Array({ length: 1 << 30 }); }),
        t(function() { new ArrayBuffer(1 << 30); }),
        t(function() { new ArrayBuffer(8, { maxByteLength: 1 << 30 }); }),
        t(function() { "x".repeat(1 << 28); }),
        t(function() { "x".padStart(1 << 30); }),
        t(function() { "x".padEnd(1 << 30); }),
        t(function() { Array(1 << 30); }),
        t(function() { new Array(4194305); }),
        t(function() { var a = []; a.length = 1 << 30; a.fill(0); }),
        t(function() { var a = []; a.length = 1 << 29; a.join("xx"); })
    ];
    class Sub extends Array {}
    var fine = [
        new Uint8Array(1024).length === 1024,
        new Uint8Array(4) instanceof Uint8Array,
        new Uint8Array(4).constructor === Uint8Array,
        new ArrayBuffer(16).byteLength === 16,
        new Uint8Array(new ArrayBuffer(8)).length === 8,
        Uint8Array.from([1, 2, 3]).length === 3,
        [] instanceof Array,
        Array.isArray(new Array(3)),
        new Array(3).length === 3,
        Array(3).length === 3,
        new Sub(3).length === 3 && new Sub() instanceof Sub,
        "ab".repeat(3) === "ababab",
        "5".padStart(3, "0") === "005",
        "5".padEnd(3, "0") === "500",
        [1, 2, 3].fill(0).join() === "0,0,0",
        [1, 2, 3, 4].fill(9, 1, 3).join() === "1,9,9,4",
        [1, 2, 3].join("-") === "1-2-3",
        [1, 2].toString() === "1,2"
    ];
    widget.setState({
        blocked: blocked.join(","),
        fine: fine.every(function(x) { return x === true; }),
        fineDetail: fine.join(",")
    });
    """

    func testCommunityScriptCannotAllocateHugeBuffersOrStrings() async {
        let harness = makeHarness(script: Self.probe)
        await harness.runtime.start()

        let update = await harness.recorder.waitFor { $0.state["blocked"] != nil }
        let expected = Array(repeating: "refused", count: 12).joined(separator: ",")
        XCTAssertEqual(update?.state["blocked"], .string(expected))
        XCTAssertEqual(update?.state["fine"], true, "\(String(describing: update?.state["fineDetail"]))")
        XCTAssertEqual(update?.status, .running)
    }

    func testOfficialScriptIsNotGuarded() async {
        let harness = makeHarness(script: """
        widget.setState({length: "x".repeat(5000000).length, same: Array === Array});
        """, trust: .official)
        await harness.runtime.start()

        let update = await harness.recorder.waitFor { $0.state["length"] != nil }
        XCTAssertEqual(update?.state["length"], 5_000_000)
    }

    func testFetchRateLimitRejectsExcessRequests() async {
        let harness = makeHarness(script: """
        var ok = 0, rejected = 0;
        for (var i = 0; i < 5; i++) {
            host.fetch("https://api.github.com/" + i).then(
                function() { ok += 1; widget.setState({ok: ok, rejected: rejected}) },
                function() { rejected += 1; widget.setState({ok: ok, rejected: rejected}) }
            );
        }
        """, hosts: ["api.github.com"], limits: WidgetRuntimeLimits(fetchRequestsPerMinute: 3))
        await harness.runtime.start()

        let update = await harness.recorder.waitFor { $0.state == ["ok": 3, "rejected": 2] }
        XCTAssertNotNil(update)
        XCTAssertEqual(harness.bridge.fetchRequests.count, 3)
    }

    func testOfficialFetchIsNotRateLimited() async {
        let harness = makeHarness(script: """
        var ok = 0;
        for (var i = 0; i < 5; i++) {
            host.fetch("https://api.github.com/" + i).then(function() { ok += 1; widget.setState({ok: ok}) });
        }
        """, hosts: ["api.github.com"], trust: .official, limits: WidgetRuntimeLimits(fetchRequestsPerMinute: 3))
        await harness.runtime.start()

        let update = await harness.recorder.waitFor { $0.state == ["ok": 5] }
        XCTAssertNotNil(update)
    }

    func testCPUBudgetOverrunCountsAsFailure() async {
        let harness = makeHarness(script: """
        widget.onAction(function() { var t = Date.now(); while (Date.now() - t < 40) {} });
        """, limits: WidgetRuntimeLimits(cpuBudgetMilliseconds: 30))
        await harness.runtime.start()
        await harness.runtime.send(action: "burn", payload: .null)

        let update = await harness.recorder.waitFor { $0.status == .failed(WidgetScriptEngine.cpuBudgetFailure) }
        XCTAssertNotNil(update)
    }

    func testCPUBudgetDoesNotApplyToOfficialScripts() async {
        let harness = makeHarness(script: """
        widget.onAction(function() { var t = Date.now(); while (Date.now() - t < 40) {}; widget.setState({done: true}) });
        """, trust: .official, limits: WidgetRuntimeLimits(cpuBudgetMilliseconds: 30))
        await harness.runtime.start()
        await harness.runtime.send(action: "burn", payload: .null)

        let update = await harness.recorder.waitFor { $0.state["done"] == true }
        XCTAssertEqual(update?.status, .running)
    }

    func testRepeatedSuspensionsKeepTheInstanceFailed() async {
        let clock = FakeClock(Date(timeIntervalSince1970: 1_000_000))
        let harness = makeHarness(
            script: "widget.onAction(function() { throw new Error('boom') })",
            clock: { clock.now },
            limits: WidgetRuntimeLimits(failureLimit: 1, suspensionEscalationCount: 2)
        )
        await harness.runtime.start()

        await harness.runtime.send(action: "a", payload: .null)
        let first = await harness.recorder.waitFor {
            if case .suspended = $0.status { return true }
            return false
        }
        XCTAssertNotNil(first)

        clock.advance(601)
        await harness.runtime.send(action: "b", payload: .null)
        let locked = await harness.recorder.waitFor { $0.status == .failed("boom") }
        XCTAssertNotNil(locked)

        // Well past the suspension window: the instance must not resume.
        clock.advance(10_000)
        let before = harness.recorder.updates.count
        await harness.runtime.send(action: "c", payload: .null)
        await harness.recorder.settle()
        XCTAssertEqual(harness.recorder.updates.count, before)
        XCTAssertEqual(harness.recorder.updates.last?.status, .failed("boom"))
    }

    func testSuspensionsOutsideTheEscalationWindowDoNotLock() async {
        let clock = FakeClock(Date(timeIntervalSince1970: 1_000_000))
        let harness = makeHarness(
            script: "widget.onAction(function() { throw new Error('boom') })",
            clock: { clock.now },
            limits: WidgetRuntimeLimits(failureLimit: 1, suspensionEscalationCount: 2, suspensionEscalationWindow: 1_000)
        )
        await harness.runtime.start()
        await harness.runtime.send(action: "a", payload: .null)
        clock.advance(2_000)
        await harness.runtime.send(action: "b", payload: .null)
        await harness.recorder.settle()

        guard case .suspended = harness.recorder.updates.last?.status else {
            return XCTFail("expected a plain suspension, got \(String(describing: harness.recorder.updates.last?.status))")
        }
    }

    // MARK: Harness

    private struct Harness {
        let runtime: WidgetScriptRuntime
        let bridge: FakeBridge
        let recorder: UpdateRecorder
    }

    private func makeHarness(
        script: String,
        hosts: [String] = [],
        clock: @escaping @Sendable () -> Date = Date.init,
        trust: WidgetScriptTrust = .community,
        limits: WidgetRuntimeLimits = .default
    ) -> Harness {
        let id = WidgetPackageID(rawValue: "community.example.hardening-test")
        let sizes: [AppWidgetSize] = [.twoByThree, .twoByFour]
        let node = WidgetViewNode.vstack(spacing: nil, children: [.text("{{state.a}}", style: .value)])
        let envelope = WidgetPackageEnvelope(
            manifest: WidgetPackageV2Manifest(
                id: id,
                version: "1.0.0",
                author: WidgetPackageAuthor(name: "Example"),
                presentation: WidgetPackagePresentation(
                    title: "Deneme",
                    summary: "Betik ortamı denemesi.",
                    category: "Sistem",
                    systemImageName: "heart",
                    defaultSize: sizes[0],
                    allowedSizes: sizes
                ),
                capabilities: [],
                allowedNetworkHosts: hosts,
                refreshIntervalSeconds: 60,
                defaultSettings: [:]
            ),
            views: Dictionary(uniqueKeysWithValues: sizes.map { ($0.rawValue, node) }),
            script: script
        )
        let bridge = FakeBridge()
        let runtime = WidgetScriptRuntime(
            envelope: envelope,
            instance: WidgetInstanceID(pageID: UUID(), widget: .package(id)),
            settings: [:],
            bridge: bridge,
            trust: trust,
            limits: limits,
            clock: clock
        )
        let recorder = UpdateRecorder(stream: runtime.updates)
        addTeardownBlock { await runtime.stop() }
        return Harness(runtime: runtime, bridge: bridge, recorder: recorder)
    }
}
