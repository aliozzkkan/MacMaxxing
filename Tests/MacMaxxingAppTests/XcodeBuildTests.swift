import AppKit
import MacMaxxingCore
import SwiftUI
import XCTest
@testable import MacMaxxingApp

final class XcodeBuildTests: LocalizedTestCase {
    // MARK: Fixtures (invented projects, shape taken from a real LogStoreManifest.plist)

    private func entry(id: String, title: String = "Building project Orbit with scheme Orbit",
                       scheme: String? = "Orbit", start: Double, stop: Double?, status: String? = "S",
                       errors: Int? = 0, warnings: Int? = 0) -> [String: Any] {
        var observable: [String: Any] = [:]
        if let status { observable["highLevelStatus"] = status }
        if let errors { observable["totalNumberOfErrors"] = errors }
        if let warnings { observable["totalNumberOfWarnings"] = warnings }
        var result: [String: Any] = [
            "className": "IDEActivityLogSection", "fileName": "\(id).xcactivitylog",
            "title": title, "uniqueIdentifier": id, "timeStartedRecording": start,
            "primaryObservable": observable
        ]
        if let stop { result["timeStoppedRecording"] = stop }
        if let scheme { result["schemeIdentifier-schemeName"] = scheme }
        return result
    }

    private func manifest(_ entries: [String: [String: Any]]) throws -> Data {
        try PropertyListSerialization.data(fromPropertyList: ["logFormatVersion": 13, "logs": entries], format: .xml, options: 0)
    }

    private func record(_ id: String = "A", start: Double = 100, stop: Double = 142, status: XcodeBuildRecord.Status = .success,
                        errors: Int = 0, warnings: Int = 0, title: String = "Build Orbit") -> XcodeBuildRecord {
        XcodeBuildRecord(id: id, title: title, scheme: "Orbit", started: Date(timeIntervalSinceReferenceDate: start),
                         stopped: Date(timeIntervalSinceReferenceDate: stop), status: status, errors: errors, warnings: warnings)
    }

    private func at(_ seconds: Double) -> Date { Date(timeIntervalSinceReferenceDate: seconds) }

    // MARK: Manifest

    func testParsesSuccessfulBuild() throws {
        let data = try manifest(["A": entry(id: "A", start: 811_804_000, stop: 811_804_042.5)])
        let records = XcodeBuildManifest.parse(data)
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].scheme, "Orbit")
        XCTAssertEqual(records[0].status, .success)
        XCTAssertEqual(records[0].duration, 42.5, accuracy: 0.001)
        XCTAssertFalse(records[0].isFailure)
    }

    func testParsesFailureWithCounts() throws {
        let data = try manifest(["B": entry(id: "B", start: 10, stop: 25, status: "E", errors: 3, warnings: 7)])
        let record = try XCTUnwrap(XcodeBuildManifest.parse(data).first)
        XCTAssertEqual(record.status, .failed)
        XCTAssertEqual(record.errors, 3)
        XCTAssertEqual(record.warnings, 7)
        XCTAssertTrue(record.isFailure)
    }

    func testMissingKeysFallBack() throws {
        let data = try manifest([
            "C": entry(id: "C", scheme: nil, start: 5, stop: 9, status: nil, errors: nil, warnings: nil),
            "D": entry(id: "D", start: 5, stop: nil),            // still without a stop time: skipped
            "E": entry(id: "E", start: 50, stop: 40)             // stop before start: skipped
        ])
        let records = XcodeBuildManifest.parse(data)
        XCTAssertEqual(records.map(\.id), ["C"])
        XCTAssertEqual(records[0].scheme, "Building project Orbit with scheme Orbit")
        XCTAssertEqual(records[0].status, .unknown)
        XCTAssertEqual(records[0].errors, 0)
    }

    func testStatusCodeWins_andCountsInferWhenCodeIsUnknown() throws {
        let data = try manifest(["F": entry(id: "F", start: 1, stop: 2, status: "?", errors: 0, warnings: 4)])
        XCTAssertEqual(XcodeBuildManifest.parse(data).first?.status, .warnings)
    }

    func testSeveralLogsNewestWins() throws {
        let data = try manifest([
            "old": entry(id: "old", start: 100, stop: 120),
            "new": entry(id: "new", start: 300, stop: 330, status: "E", errors: 1),
            "mid": entry(id: "mid", start: 200, stop: 210)
        ])
        let records = XcodeBuildManifest.parse(data)
        XCTAssertEqual(records.map(\.id), ["old", "mid", "new"])
        XCTAssertEqual(XcodeBuildManifest.newest(records)?.id, "new")
    }

    func testGarbageParsesToNothing() {
        XCTAssertTrue(XcodeBuildManifest.parse(Data("not a plist".utf8)).isEmpty)
        XCTAssertTrue(XcodeBuildManifest.parse(Data()).isEmpty)
    }

    func testCleanEntriesAreRecognised() {
        XCTAssertTrue(record(title: "Cleaning project Orbit with scheme Orbit").isClean)
        XCTAssertTrue(record(title: "Clean Orbit").isClean)
        XCTAssertFalse(record(title: "Build Orbit").isClean)
    }

    // MARK: Paths

    func testClassifiesPaths() {
        let root = "/Users/x/DerivedData"
        XCTAssertEqual(XcodeBuildPaths.classify(path: root + "/Orbit-abc/Logs/Build/LogStoreManifest.plist", root: root),
                       .manifest(folder: "Orbit-abc"))
        XCTAssertEqual(XcodeBuildPaths.classify(path: root + "/Orbit-abc/Build/Intermediates.noindex/XCBuildData/build.db", root: root),
                       .activity(folder: "Orbit-abc"))
        XCTAssertNil(XcodeBuildPaths.classify(path: root + "/Orbit-abc/Index.noindex/DataStore/x", root: root))
        XCTAssertNil(XcodeBuildPaths.classify(path: root + "/Orbit-abc/Logs/Build/other.xcactivitylog", root: root))
        XCTAssertNil(XcodeBuildPaths.classify(path: "/elsewhere/Orbit-abc/Logs/Build/LogStoreManifest.plist", root: root))
    }

    func testProjectNameStripsHash() {
        XCTAssertEqual(XcodeBuildPaths.projectName(fromFolder: "Orbit-hkrdudmtbbmjpabzuzafldcpxyxn"), "Orbit")
        XCTAssertEqual(XcodeBuildPaths.projectName(fromFolder: "My-App-hkrdudmtbbmjpabzuzafldcpxyxn"), "My-App")
        XCTAssertEqual(XcodeBuildPaths.projectName(fromFolder: "ModuleCache.noindex"), "ModuleCache.noindex")
    }

    func testDerivedDataRootPrecedence() {
        let home = URL(fileURLWithPath: "/Users/test")
        XCTAssertEqual(XcodeBuildPaths.root(custom: nil, xcodeDefault: nil, home: home).path, "/Users/test/Library/Developer/Xcode/DerivedData")
        XCTAssertEqual(XcodeBuildPaths.root(custom: nil, xcodeDefault: "/Volumes/X/DD/", home: home).path, "/Volumes/X/DD")
        XCTAssertEqual(XcodeBuildPaths.root(custom: "/custom", xcodeDefault: "/Volumes/X/DD", home: home).path, "/custom")
        XCTAssertEqual(XcodeBuildPaths.root(custom: "  ", xcodeDefault: nil, home: home).path, "/Users/test/Library/Developer/Xcode/DerivedData")
        XCTAssertEqual(XcodeBuildPaths.root(custom: "relative/path", xcodeDefault: nil, home: home).path, "/Users/test/Library/Developer/Xcode/DerivedData")
        XCTAssertEqual(XcodeBuildPaths.root(custom: "~/DD", xcodeDefault: nil, home: home).path, NSHomeDirectory() + "/DD")
    }

    // MARK: Reducer

    private func fold(_ events: [XcodeBuildEvent], from state: XcodeBuildState = XcodeBuildState()) -> XcodeBuildState {
        events.reduce(state) { XcodeBuildReducer.reduce($0, $1) }
    }

    func testStartThenFinish() {
        var state = fold([.xcodeLaunched, .activity(folder: "Orbit-x", at: at(100))])
        XCTAssertEqual(state.running?.since, at(100))
        state = fold([.activity(folder: "Orbit-x", at: at(110))], from: state)
        XCTAssertEqual(state.running?.since, at(100))
        XCTAssertEqual(state.running?.lastActivity, at(110))
        state = fold([.manifest(folder: "Orbit-x", records: [record("A", start: 100, stop: 142)], at: at(143))], from: state)
        XCTAssertNil(state.running)
        XCTAssertEqual(state.result?.record.id, "A")
        XCTAssertEqual(state.result?.until, at(149))
    }

    func testFinishWithoutStartStillReports() {
        let state = fold([.xcodeLaunched, .manifest(folder: "Orbit-x", records: [record("A", start: 100, stop: 142)], at: at(143))])
        XCTAssertEqual(state.result?.record.id, "A")
    }

    func testBaselineAndStaleLogsAreNotAnnounced() {
        var state = fold([.xcodeLaunched, .baseline(["A"])])
        state = fold([.manifest(folder: "f", records: [record("A")], at: at(143))], from: state)
        XCTAssertNil(state.result, "baseline log announced")
        state = fold([.manifest(folder: "f", records: [record("B", start: 1, stop: 5)], at: at(500))], from: state)
        XCTAssertNil(state.result, "stale log announced")
        state = fold([.manifest(folder: "f", records: [record("B", start: 1, stop: 5)], at: at(6))], from: state)
        XCTAssertNil(state.result, "same log announced twice")
    }

    func testCleanIsNotAnnounced() {
        let state = fold([.xcodeLaunched, .manifest(folder: "f", records: [record("A", title: "Cleaning project Orbit")], at: at(143))])
        XCTAssertNil(state.result)
    }

    func testXcodeQuittingMidBuildClearsEverything() {
        var state = fold([.xcodeLaunched, .activity(folder: "f", at: at(100))])
        XCTAssertNotNil(state.running)
        state = fold([.xcodeQuit], from: state)
        XCTAssertNil(state.running)
        XCTAssertFalse(state.xcodeRunning)
        state = fold([.activity(folder: "f", at: at(120))], from: state)
        XCTAssertNil(state.running, "activity while Xcode is not running must be ignored")
    }

    func testIdleTimeoutAndResultExpiry() {
        var state = fold([.xcodeLaunched, .activity(folder: "f", at: at(100))])
        state = fold([.tick(at: at(100 + XcodeBuildReducer.idleTimeout - 1))], from: state)
        XCTAssertNotNil(state.running)
        state = fold([.tick(at: at(100 + XcodeBuildReducer.idleTimeout + 1))], from: state)
        XCTAssertNil(state.running)

        state = fold([.manifest(folder: "f", records: [record("A", start: 100, stop: 142)], at: at(143))], from: state)
        XCTAssertNotNil(state.result)
        state = fold([.tick(at: at(143 + XcodeBuildReducer.resultLifetime + 0.1))], from: state)
        XCTAssertNil(state.result)
    }

    func testActivityRightAfterFinishDoesNotRestart() {
        var state = fold([.xcodeLaunched, .activity(folder: "f", at: at(100)),
                          .manifest(folder: "f", records: [record("A", start: 100, stop: 142)], at: at(143))])
        state = fold([.activity(folder: "f", at: at(144))], from: state)
        XCTAssertNil(state.running)
        state = fold([.activity(folder: "f", at: at(143 + XcodeBuildReducer.settleWindow + 1))], from: state)
        XCTAssertNotNil(state.running)
        XCTAssertNil(state.result, "a new build replaces the old result")
    }

    func testOtherProjectActivityDoesNotHijackRunningBuild() {
        let state = fold([.xcodeLaunched, .activity(folder: "a", at: at(100)), .activity(folder: "b", at: at(105))])
        XCTAssertEqual(state.running?.folder, "a")
        XCTAssertEqual(state.running?.lastActivity, at(100))
    }

    // MARK: Activity mapping

    private func name(_ folder: String) -> String { "Orbit" }

    func testRunningActivityRespectsMinimumDuration() throws {
        let state = fold([.xcodeLaunched, .activity(folder: "f", at: at(100))])
        let settings = XcodeBuildSettings(minimumSeconds: 5)
        XCTAssertNil(XcodeBuildActivityBuilder.activity(for: state, settings: settings, now: at(103), projectName: name))
        let activity = try XCTUnwrap(XcodeBuildActivityBuilder.activity(for: state, settings: settings, now: at(165), projectName: name))
        XCTAssertEqual(activity.kind, .builds)
        XCTAssertEqual(activity.priority, 22)
        XCTAssertEqual(activity.leading, .symbol("hammer.fill"))
        XCTAssertEqual(activity.trailing, .text("1:05"))
        XCTAssertEqual(activity.detailLines.first, "Orbit")
        XCTAssertNil(activity.expiresAt)
        // Minimum 0 shows immediately.
        XCTAssertNotNil(XcodeBuildActivityBuilder.activity(for: state, settings: XcodeBuildSettings(minimumSeconds: 0), now: at(100), projectName: name))
    }

    func testSuccessResultActivity() throws {
        let state = fold([.xcodeLaunched, .manifest(folder: "f", records: [record("A", start: 100, stop: 142, warnings: 2)], at: at(143))])
        let activity = try XCTUnwrap(XcodeBuildActivityBuilder.activity(for: state, settings: XcodeBuildSettings(), now: at(144), projectName: name))
        XCTAssertEqual(activity.leading, .symbol("checkmark.circle.fill"))
        XCTAssertEqual(activity.trailing, .twoLine("Derlendi", "0:42 · 2 uyarı"))
        XCTAssertEqual(activity.expiresAt, at(149))
        XCTAssertEqual(activity.tint, .green)
        XCTAssertTrue(activity.detailLines.contains("2 uyarı"))
    }

    func testFailureResultActivity() throws {
        let state = fold([.xcodeLaunched, .manifest(folder: "f", records: [record("A", start: 100, stop: 130, status: .failed, errors: 3, warnings: 1)], at: at(131))])
        let activity = try XCTUnwrap(XcodeBuildActivityBuilder.activity(for: state, settings: XcodeBuildSettings(), now: at(132), projectName: name))
        XCTAssertEqual(activity.leading, .symbol("xmark.octagon.fill"))
        XCTAssertEqual(activity.trailing, .twoLine("Başarısız", "0:30 · 3 hata"))
        XCTAssertEqual(activity.tint, .red)
        XCTAssertTrue(activity.detailLines.contains("3 hata, 1 uyarı"))
    }

    func testResultBelowMinimumAndDisabledOptionsShowNothing() {
        let state = fold([.xcodeLaunched, .manifest(folder: "f", records: [record("A", start: 100, stop: 102)], at: at(103))])
        XCTAssertNil(XcodeBuildActivityBuilder.activity(for: state, settings: XcodeBuildSettings(minimumSeconds: 5), now: at(104), projectName: name))
        XCTAssertNotNil(XcodeBuildActivityBuilder.activity(for: state, settings: XcodeBuildSettings(minimumSeconds: 0), now: at(104), projectName: name))
        let long = fold([.xcodeLaunched, .manifest(folder: "f", records: [record("A", start: 100, stop: 142)], at: at(143))])
        XCTAssertNil(XcodeBuildActivityBuilder.activity(for: long, settings: XcodeBuildSettings(showResults: false), now: at(144), projectName: name))
        let running = fold([.xcodeLaunched, .activity(folder: "f", at: at(100))])
        XCTAssertNil(XcodeBuildActivityBuilder.activity(for: running, settings: XcodeBuildSettings(showRunning: false, minimumSeconds: 0), now: at(120), projectName: name))
    }

    func testResultExpiresByTime() {
        let state = fold([.xcodeLaunched, .manifest(folder: "f", records: [record("A", start: 100, stop: 142)], at: at(143))])
        XCTAssertNil(XcodeBuildActivityBuilder.activity(for: state, settings: XcodeBuildSettings(), now: at(149.5), projectName: name))
    }

    func testClockFormat() {
        XCTAssertEqual(XcodeBuildFormat.clock(0), "0:00")
        XCTAssertEqual(XcodeBuildFormat.clock(65.9), "1:05")
        XCTAssertEqual(XcodeBuildFormat.clock(3_723), "1:02:03")
        XCTAssertEqual(XcodeBuildFormat.clock(-4), "0:00")
    }

    // MARK: Settings

    private func makeStore() throws -> FeatureDefaults {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "XcodeBuildTests.\(UUID().uuidString)"))
        return FeatureDefaults(featureID: XcodeBuildsFeature.featureID, defaults: defaults)
    }

    func testSettingsDefaultsAndPersistence() throws {
        let store = try makeStore()
        XCTAssertEqual(XcodeBuildSettings(store: store), XcodeBuildSettings())
        XCTAssertEqual(XcodeBuildSettings().minimumSeconds, 5)
        XcodeBuildSettings(showRunning: false, showResults: true, minimumSeconds: 15, customDerivedDataPath: " /Volumes/X/DD ").save(to: store)
        let loaded = XcodeBuildSettings(store: store)
        XCTAssertFalse(loaded.showRunning)
        XCTAssertEqual(loaded.minimumSeconds, 15)
        XCTAssertEqual(loaded.customDerivedDataPath, "/Volumes/X/DD")
        XcodeBuildSettings(customDerivedDataPath: "  ").save(to: store)
        XCTAssertNil(XcodeBuildSettings(store: store).customDerivedDataPath)
        XCTAssertEqual(XcodeBuildSettings(minimumSeconds: 7).minimumSeconds, 5)
        XCTAssertEqual(XcodeBuildSettings(minimumSeconds: 100).minimumSeconds, 15)
    }

    @MainActor
    func testFeatureMetadata() {
        let feature = XcodeBuildsFeature()
        XCTAssertEqual(feature.id, "xcode-builds")
        XCTAssertEqual(feature.category, .developer)
        XCTAssertTrue(feature.defaultEnabled)
        XCTAssertTrue(feature.requirements.isEmpty)
        XCTAssertTrue(FeatureRegistry.makeAll().contains { $0.id == "xcode-builds" })
    }

    // MARK: Monitor

    @MainActor
    func testMonitorPostsAndEndsActivityAndOwnsNoTimerWhenIdle() async throws {
        let center = LiveActivityCenter()
        center.update(preferences: NotchExtrasPreferences(liveActivitiesEnabled: true))
        var clock = at(1_000)
        let monitor = XcodeBuildMonitor(center: center, settings: XcodeBuildSettings(minimumSeconds: 0), now: { clock })
        XCTAssertFalse(monitor.hasTimer)
        monitor.handle(.xcodeLaunched)
        XCTAssertFalse(monitor.hasTimer, "Xcode open and idle must cost no timer")
        monitor.handle(.activity(folder: "Orbit-x", at: clock))
        XCTAssertTrue(monitor.hasTimer)
        XCTAssertEqual(center.activities[XcodeBuildActivityBuilder.activityID]?.kind, .builds)
        clock = at(1_042)
        monitor.handle(.manifest(folder: "Orbit-x", records: [record("Z", start: 1_000, stop: 1_042)], at: clock))
        XCTAssertEqual(center.activities[XcodeBuildActivityBuilder.activityID]?.leading, .symbol("checkmark.circle.fill"))
        monitor.handle(.xcodeQuit)
        XCTAssertNil(center.activities[XcodeBuildActivityBuilder.activityID])
        XCTAssertFalse(monitor.hasTimer)
        monitor.stop()
    }

    // MARK: Rendering

    private let notchMetrics = LiveActivityMetrics(notchWidth: 192, height: 40, earWidth: LiveActivityLayout.earWidth, hasNotch: true)

    private func brightPixels(_ rep: NSBitmapImageRep, columns: Range<Int>) -> Int {
        var count = 0
        for x in columns where x >= 0 && x < rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.5 else { continue }
                if color.redComponent + color.greenComponent + color.blueComponent > 0.9 { count += 1 }
            }
        }
        return count
    }

    @MainActor
    func testPillRendersBuildActivitiesInsideEars() throws {
        let running = fold([.xcodeLaunched, .activity(folder: "f", at: at(100))])
        let success = fold([.xcodeLaunched, .manifest(folder: "f", records: [record("A", start: 100, stop: 4_342, warnings: 12)], at: at(4_343))])
        let failure = fold([.xcodeLaunched, .manifest(folder: "f", records: [record("B", start: 100, stop: 130, status: .failed, errors: 128, warnings: 4)], at: at(131))])
        let settings = XcodeBuildSettings(minimumSeconds: 0)
        let cases: [(String, LiveActivity?)] = [
            ("running", XcodeBuildActivityBuilder.activity(for: running, settings: settings, now: at(3_822), projectName: name)),
            ("success", XcodeBuildActivityBuilder.activity(for: success, settings: settings, now: at(4_344), projectName: name)),
            ("failure", XcodeBuildActivityBuilder.activity(for: failure, settings: settings, now: at(132), projectName: name))
        ]
        let size = NSSize(width: notchMetrics.windowSize.width, height: notchMetrics.windowSize.height)
        let inset = Int(LiveActivityLayout.hoverInsetX)
        let ear = Int(notchMetrics.earWidth) + inset
        let notchEnd = ear + Int(notchMetrics.notchWidth)
        for (label, optional) in cases {
            let activity = try XCTUnwrap(optional, label)
            let rep = try renderTestBitmap(
                AnyView(LiveActivityPill(activity: activity, expanded: true, metrics: notchMetrics).background(Color.gray.opacity(0.2))),
                size: size, scale: 1, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2)
            XCTAssertGreaterThan(brightPixels(rep, columns: inset..<ear), 0, "Sol kulakçık boş: \(label)")
            XCTAssertGreaterThan(brightPixels(rep, columns: (notchEnd + 1)..<rep.pixelsWide), 0, "Sağ kulakçık boş: \(label)")
            XCTAssertEqual(brightPixels(rep, columns: (ear + 8)..<(notchEnd - 8)), 0, "İçerik çentik bölgesine taştı: \(label)")
            XCTAssertEqual(brightPixels(rep, columns: inset..<(inset + 6)), 0, "Sol kenarda kırpılma: \(label)")
            XCTAssertEqual(brightPixels(rep, columns: (rep.pixelsWide - inset - 6)..<(rep.pixelsWide - inset)), 0, "Sağ kenarda kırpılma: \(label)")
            if let dir = ProcessInfo.processInfo.environment["LIVE_PREVIEW_DIR"], let png = rep.representation(using: .png, properties: [:]) {
                try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("xcode-build-\(label).png"))
            }
        }
    }
}
