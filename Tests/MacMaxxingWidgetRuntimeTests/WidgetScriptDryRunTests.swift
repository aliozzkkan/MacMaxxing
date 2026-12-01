import Foundation
import MacMaxxingCore
@testable import MacMaxxingWidgetRuntime
import XCTest

final class WidgetScriptDryRunTests: XCTestCase {
    func testDryRunPassesWellBehavedScript() async {
        let report = await WidgetScriptDryRun.run(
            makeSource("""
            widget.setState({n: 1});
            widget.every(30, function() { widget.setState({n: 2}) });
            """),
            fixtures: nil
        )

        XCTAssertEqual(report.findings, [])
        XCTAssertGreaterThan(report.stateBytes, 0)
        XCTAssertLessThan(report.loadMilliseconds, 1_000)
    }

    func testDryRunReportsUncaughtLoadError() async {
        let report = await WidgetScriptDryRun.run(makeSource("throw new Error('bad start')"), fixtures: nil)

        XCTAssertEqual(report.findings.map(\.code), ["load-error"])
        XCTAssertTrue(report.findings.first?.message.contains("bad start") ?? false)
    }

    func testDryRunReportsInfiniteLoopWithinLimitWindow() async {
        let began = Date()
        let report = await WidgetScriptDryRun.run(makeSource("while(true){}"), fixtures: nil)

        XCTAssertEqual(report.findings.map(\.code), ["load-time"])
        XCTAssertLessThan(Date().timeIntervalSince(began), 3)
    }

    func testDryRunReportsCatastrophicRegexAsOverLimit() async {
        // JavaScriptCore cannot interrupt a running regex, so this call ends after ~2 s and is reported afterwards.
        let report = await WidgetScriptDryRun.run(
            makeSource("""
            widget.every(30, function() { /(a+)+$/.test('aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa!') });
            """),
            fixtures: nil
        )

        XCTAssertTrue(report.findings.contains { $0.code == "call-time" })
        XCTAssertGreaterThan(report.maxCallMilliseconds, 250)
    }

    func testDryRunReportsStateOver256KiB() async {
        let report = await WidgetScriptDryRun.run(
            makeSource("""
            widget.setState({ok: 1});
            widget.every(30, function() { widget.setState({big: "x".repeat(300 * 1024)}) });
            """),
            fixtures: nil
        )

        XCTAssertTrue(report.findings.contains { $0.code == "state-size" })
    }

    func testDryRunUsesFixtureForFetchAndCapability() async {
        let fixtures = DryRunFixtures(
            capabilities: ["test-cap.read": ["value": 7]],
            fetch: ["https://api.example.com/data": DryRunFetchResponse(status: 200, body: "{\"temp\":21}")]
        )
        let report = await WidgetScriptDryRun.run(
            makeSource("""
            widget.setState({});
            widget.every(30, function() {
              host.call('test-cap', 'read', null).then(function(v) {
                return host.fetch('https://api.example.com/data').then(function(r) {
                  if (v.value !== 7 || r.status !== 200) { throw new Error('fixtures not used') }
                  widget.setState({value: v.value, body: r.body});
                })
              })
            });
            """, hosts: ["api.example.com"], capabilities: ["test-cap"]),
            fixtures: fixtures
        )

        XCTAssertEqual(report.findings, [])
        XCTAssertGreaterThan(report.stateBytes, 2)
    }

    func testDryRunFetchWithoutFixtureAnswers503() async {
        let report = await WidgetScriptDryRun.run(
            makeSource("""
            widget.every(30, function() {
              host.fetch('https://api.example.com/none').then(function(r) {
                if (r.status !== 503) { throw new Error('expected 503') }
              })
            });
            """, hosts: ["api.example.com"]),
            fixtures: nil
        )

        XCTAssertEqual(report.findings, [])
    }

    func testDryRunReportsMemoryGrowth() async {
        let sampler = ScriptedSampler()
        sampler.advanceOnEachRead(by: 200 * 1_048_576)
        let report = await WidgetScriptDryRun.run(makeSource("widget.setState({a: 1})"), fixtures: nil, sampler: sampler)

        XCTAssertTrue(report.findings.contains { $0.code == "memory" })
        XCTAssertGreaterThanOrEqual(report.peakGrowthBytes, 200 * 1_048_576)
    }

    // MARK: Helpers

    private func makeSource(
        _ script: String,
        hosts: [String] = [],
        capabilities: [String] = []
    ) -> WidgetPackageDirectorySource {
        let sizes: [AppWidgetSize] = [.twoByThree, .twoByFour]
        let node = WidgetViewNode.vstack(spacing: nil, children: [.text("{{state.a}}", style: .value)])
        let envelope = WidgetPackageEnvelope(
            manifest: WidgetPackageV2Manifest(
                id: WidgetPackageID(rawValue: "community.example.dry-run"),
                version: "1.0.0",
                author: WidgetPackageAuthor(name: "Example"),
                presentation: WidgetPackagePresentation(
                    title: "Deneme",
                    summary: "Kuru koşu denemesi.",
                    category: "Sistem",
                    systemImageName: "heart",
                    defaultSize: sizes[0],
                    allowedSizes: sizes
                ),
                capabilities: capabilities.map { WidgetCapabilityRequirement(name: $0, version: 1) },
                allowedNetworkHosts: hosts,
                refreshIntervalSeconds: 60,
                defaultSettings: [:]
            ),
            views: Dictionary(uniqueKeysWithValues: sizes.map { ($0.rawValue, node) }),
            script: script
        )
        return WidgetPackageDirectorySource(envelope: envelope, script: script, releaseNotes: [:], directory: URL(fileURLWithPath: NSTemporaryDirectory()))
    }
}
