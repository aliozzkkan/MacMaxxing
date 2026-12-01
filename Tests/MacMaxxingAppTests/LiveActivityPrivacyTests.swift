import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

@MainActor
final class LiveActivityPrivacyTests: LocalizedTestCase {
    typealias Source = LiveActivityPrivacySource

    private func proc(_ pid: pid_t, _ id: String?, input: Bool = true) -> Source.AudioProcess {
        Source.AudioProcess(pid: pid, bundleID: id, isRunningInput: input)
    }

    func testOwnProcessAndIdleProcessesAreExcluded() {
        let usage = Source.microphoneUsage(
            processes: [proc(1, "com.me.app"), proc(2, "com.me.app.helper"), proc(3, "us.zoom.xos", input: false), proc(4, "com.me.other")],
            deviceRunning: true, ownPID: 99, ownBundleID: "com.me.app")
        XCTAssertEqual(usage, .clients([proc(4, "com.me.other")]))
    }

    func testOwnPIDExcluded() {
        XCTAssertNil(Source.microphoneUsage(processes: [proc(99, nil)], deviceRunning: true, ownPID: 99, ownBundleID: nil))
    }

    func testFallbackToDeviceOnlyWhenProcessListUnavailable() {
        XCTAssertEqual(Source.microphoneUsage(processes: nil, deviceRunning: true, ownPID: 1, ownBundleID: nil), .unnamed)
        XCTAssertNil(Source.microphoneUsage(processes: nil, deviceRunning: false, ownPID: 1, ownBundleID: nil))
        XCTAssertNil(Source.microphoneUsage(processes: [], deviceRunning: true, ownPID: 1, ownBundleID: nil))
    }

    func testCandidateBundleIDs() {
        XCTAssertEqual(Source.candidateBundleIDs("com.google.Chrome.helper.renderer"),
                       ["com.google.Chrome.helper.renderer", "com.google.Chrome.helper", "com.google.Chrome", "com.google"])
        XCTAssertEqual(Source.candidateBundleIDs("single"), ["single"])
    }

    func testMicrophoneActivityIsPersistentOrange() {
        let named = Source.microphoneActivity(apps: [Source.App(name: "Zoom", icon: nil)], unnamed: false)
        XCTAssertNil(named.expiresAt)
        XCTAssertEqual(named.tint, .orange)
        XCTAssertTrue(named.accessibilityLabel.contains("Zoom"))
        let unnamed = Source.microphoneActivity(apps: [], unnamed: true)
        XCTAssertEqual(unnamed.leading, .symbol("mic.fill"))
        let many = Source.microphoneActivity(apps: [Source.App(name: "A", icon: nil), Source.App(name: "B", icon: nil)], unnamed: false)
        XCTAssertEqual(many.detailLines, ["A", "B"])
    }

    func testCameraActivityIsPersistentGreen() {
        let activity = Source.cameraActivity()
        XCTAssertNil(activity.expiresAt)
        XCTAssertEqual(activity.tint, .green)
        XCTAssertEqual(activity.kind, .privacy)
    }

    func testStopLeavesNoActivities() {
        let center = LiveActivityCenter()
        let source = Source(center: center)
        source.start()
        source.stop()
        XCTAssertNil(center.activities[Source.microphoneID])
        XCTAssertNil(center.activities[Source.cameraID])
    }

    func testAlwaysListeningSystemServicesDoNotLightTheIndicator() {
        let siri = LiveActivityPrivacySource.AudioProcess(pid: 200, bundleID: "com.apple.corespeechd", isRunningInput: true)
        let facetime = LiveActivityPrivacySource.AudioProcess(pid: 201, bundleID: "com.apple.FaceTime", isRunningInput: true)
        XCTAssertNil(LiveActivityPrivacySource.microphoneUsage(processes: [siri], deviceRunning: true, ownPID: 1, ownBundleID: nil))
        XCTAssertEqual(LiveActivityPrivacySource.microphoneUsage(processes: [siri, facetime], deviceRunning: true, ownPID: 1, ownBundleID: nil),
                       .clients([facetime]))
    }
}
