import AppKit
import Carbon.HIToolbox
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

// MARK: - Fakes (never touch the real input device and never post key events)

@MainActor
private final class FakeMonitor: CallAudioMonitoring, CallVideoMonitoring, CallAppMonitoring {
    var onChange: (() -> Void)?
    var isInputInUse = false
    var isCameraInUse = false
    var snapshot = CallAppSnapshot()
    private(set) var started = false
    func start() { started = true }
    func stop() { started = false }
}

@MainActor
private final class FakeDevice: CallInputDevice {
    var supportsMute: Bool
    var muted = false
    var level: Double?
    var rejectsWrites = false
    private(set) var writes: [String] = []

    init(supportsMute: Bool, level: Double? = 0.6) {
        self.supportsMute = supportsMute
        self.level = level
    }

    func isMuted() -> Bool? { supportsMute ? muted : nil }
    func setMuted(_ muted: Bool) -> Bool {
        writes.append("mute:\(muted)")
        guard !rejectsWrites else { return false }
        self.muted = muted
        return true
    }
    func volume() -> Double? { level }
    func setVolume(_ volume: Double) -> Bool {
        writes.append("volume:\(volume)")
        guard !rejectsWrites, level != nil else { return false }
        level = volume
        return true
    }
}

@MainActor
private final class FakeController: CallAppControlling {
    private(set) var posted: [(CallShortcut, pid_t)] = []
    private(set) var fronted: [pid_t] = []
    func post(_ shortcut: CallShortcut, toPid pid: pid_t) { posted.append((shortcut, pid)) }
    func bringToFront(pid: pid_t) { fronted.append(pid) }
}

private let zoom = "us.zoom.xos"
private let safari = "com.apple.Safari"
private let teams = "com.microsoft.teams2"

private func app(_ bundleID: String, pid: pid_t = 100, activated: TimeInterval? = nil) -> CallRunningApp {
    CallRunningApp(bundleID: bundleID, pid: pid, lastActivated: activated.map { Date(timeIntervalSince1970: $0) })
}

private func environment(mic: Bool = true, own: Bool = false, running: [CallRunningApp], front: String? = nil,
                         enabled: Set<String>? = nil) -> CallEnvironment {
    var env = CallEnvironment(inputInUse: mic, ownMicrophoneInUse: own, running: running, frontmost: front)
    if let enabled { env.enabledAppIDs = enabled }
    return env
}

private func at(_ seconds: TimeInterval) -> Date { Date(timeIntervalSince1970: 1_000 + seconds) }

// MARK: - Tests

@MainActor
final class CallControlsTests: LocalizedTestCase {
    private var defaults: UserDefaults!
    private var suite = ""

    override func setUp() async throws {
        try await super.setUp()
        suite = "call-controls-" + UUID().uuidString
        defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
    }

    override func tearDown() async throws {
        defaults.removePersistentDomain(forName: suite)
        try await super.tearDown()
    }

    // MARK: Reducer

    func testCallStartsOnlyAfterDebounce() {
        var detector = CallDetector()
        let env = environment(running: [app(zoom)], front: zoom)
        XCTAssertNil(detector.update(env, now: at(0)))
        XCTAssertEqual(detector.deadline, at(1.5))
        XCTAssertNil(detector.update(env, now: at(1.0)))
        guard case .started(let session)? = detector.update(env, now: at(1.6)) else { return XCTFail("call should start") }
        XCTAssertEqual(session.appID, "zoom")
        XCTAssertEqual(session.startedAt, at(0))
        XCTAssertNil(detector.deadline)
    }

    func testBlipShorterThanDebounceStartsNothing() {
        var detector = CallDetector()
        detector.update(environment(running: [app(zoom)], front: zoom), now: at(0))
        detector.update(environment(mic: false, running: [app(zoom)], front: zoom), now: at(1.0))
        XCTAssertEqual(detector.phase, .idle)
        XCTAssertNil(detector.update(environment(mic: false, running: [app(zoom)], front: zoom), now: at(5)))
        XCTAssertNil(detector.session)
    }

    func testMicWithoutKnownAppIsNoCall() {
        var detector = CallDetector()
        detector.update(environment(running: [], front: "com.apple.Notes"), now: at(0))
        XCTAssertEqual(detector.phase, .idle)
    }

    func testCallEndsOnlyAfterEndDebounceAndSurvivesShortGap() {
        var detector = CallDetector()
        let on = environment(running: [app(zoom)], front: zoom)
        let off = environment(mic: false, running: [app(zoom)], front: zoom)
        detector.update(on, now: at(0))
        detector.update(on, now: at(2))
        detector.update(off, now: at(10))
        XCTAssertEqual(detector.deadline, at(13))
        XCTAssertNil(detector.update(off, now: at(12)))
        XCTAssertNil(detector.update(on, now: at(12.5)), "mic returning cancels the end")
        XCTAssertEqual(detector.phase, .active)
        detector.update(off, now: at(20))
        XCTAssertEqual(detector.update(off, now: at(23.1)), .ended)
        XCTAssertNil(detector.session)
    }

    func testAppQuittingMidCallEndsIt() {
        var detector = CallDetector()
        detector.update(environment(running: [app(zoom)], front: zoom), now: at(0))
        detector.update(environment(running: [app(zoom)], front: zoom), now: at(2))
        let quit = environment(running: [], front: nil)
        detector.update(quit, now: at(5))
        XCTAssertEqual(detector.update(quit, now: at(8.1)), .ended)
    }

    func testFrontmostSwitchChangesSessionKeepingStartTime() {
        var detector = CallDetector()
        let apps = [app(zoom, pid: 1, activated: 10), app(teams, pid: 2, activated: 5)]
        detector.update(environment(running: apps, front: zoom), now: at(0))
        detector.update(environment(running: apps, front: zoom), now: at(2))
        guard case .switched(let next)? = detector.update(environment(running: apps, front: teams), now: at(4)) else {
            return XCTFail("frontmost switch should switch the session")
        }
        XCTAssertEqual(next.appID, "teams")
        XCTAssertEqual(next.startedAt, at(0))
        // Neither is frontmost: the most recently activated one wins.
        let recent = [app(zoom, pid: 1, activated: 5), app(teams, pid: 2, activated: 50)]
        XCTAssertEqual(CallDetector.candidate(in: environment(running: recent, front: "com.apple.Notes"), current: nil)?.0.id, "teams")
    }

    func testBrowserCountsOnlyWhenFrontmostAtStart() {
        let browser = [app(safari, pid: 7)]
        XCTAssertNil(CallDetector.candidate(in: environment(running: browser, front: "com.apple.Notes"), current: nil))
        let hit = CallDetector.candidate(in: environment(running: browser, front: safari), current: nil)
        XCTAssertEqual(hit?.0.id, "browser")
        XCTAssertEqual(hit?.0.displayName, "Tarayıcı görüşmesi")

        var detector = CallDetector()
        let front = environment(running: browser, front: safari)
        detector.update(front, now: at(0))
        detector.update(front, now: at(2))
        // The browser goes to the background: the call stays.
        XCTAssertNil(detector.update(environment(running: browser, front: "com.apple.Notes"), now: at(4)))
        XCTAssertEqual(detector.session?.appID, "browser")
        // Zoom in front wins over a background browser.
        let both = [app(safari, pid: 7), app(zoom, pid: 9, activated: 1)]
        XCTAssertEqual(CallDetector.candidate(in: environment(running: both, front: zoom), current: detector.session)?.0.id, "zoom")
    }

    func testDisabledAppIsIgnored() {
        var detector = CallDetector()
        let env = environment(running: [app(zoom)], front: zoom, enabled: ["teams"])
        detector.update(env, now: at(0))
        XCTAssertEqual(detector.phase, .idle)
    }

    func testOwnMicrophoneUseIsIgnored() {
        var detector = CallDetector()
        detector.update(environment(own: true, running: [app(zoom)], front: zoom), now: at(0))
        XCTAssertEqual(detector.phase, .idle)
    }

    // MARK: Mute controller

    func testMutePropertyPathAndRealState() {
        let device = FakeDevice(supportsMute: true)
        let mic = MicMuteController(deviceProvider: { device })
        XCTAssertTrue(mic.canMute)
        XCTAssertFalse(mic.isMuted)
        XCTAssertTrue(mic.toggle())
        XCTAssertTrue(device.muted)
        XCTAssertTrue(mic.isMuted)
        XCTAssertEqual(device.level, 0.6, "volume untouched on the mute path")
        device.muted = false // user unmutes in System Settings
        mic.refresh()
        XCTAssertFalse(mic.isMuted)
        XCTAssertFalse(mic.mutedByUs)
    }

    func testVolumeFallbackRestoresPreviousVolume() {
        let device = FakeDevice(supportsMute: false, level: 0.42)
        let mic = MicMuteController(deviceProvider: { device })
        XCTAssertTrue(mic.mute())
        XCTAssertEqual(device.level, 0)
        XCTAssertTrue(mic.isMuted)
        XCTAssertTrue(mic.unmute())
        XCTAssertEqual(device.level, 0.42)
        XCTAssertFalse(mic.isMuted)
    }

    func testMuteFailureLeavesStateUntouched() {
        let device = FakeDevice(supportsMute: true)
        device.rejectsWrites = true
        let mic = MicMuteController(deviceProvider: { device })
        XCTAssertFalse(mic.mute())
        XCTAssertFalse(mic.mutedByUs)
        XCTAssertFalse(MicMuteController(deviceProvider: { nil }).canMute)
    }

    func testAutoUnmuteOnlyIfWeMuted() {
        let device = FakeDevice(supportsMute: true)
        device.muted = true // muted before the call, by the user
        let mic = MicMuteController(deviceProvider: { device })
        mic.unmuteIfWeMuted()
        XCTAssertTrue(device.muted, "someone else's mute must stay")
        device.muted = false
        mic.refresh()
        XCTAssertTrue(mic.mute())
        mic.unmuteIfWeMuted()
        XCTAssertFalse(device.muted)
    }

    // MARK: Shortcut table

    func testShortcutTableMatchesVerifiedVendorShortcuts() throws {
        let zoomApp = try XCTUnwrap(CallCatalog.definition(id: "zoom"))
        XCTAssertEqual(zoomApp.shortcuts.map(\.action), [.toggleVideo, .shareScreen])
        XCTAssertEqual(zoomApp.shortcuts.map(\.keyCode), [kVK_ANSI_V, kVK_ANSI_S])
        let teamsApp = try XCTUnwrap(CallCatalog.definition(id: "teams"))
        XCTAssertEqual(teamsApp.shortcuts.map(\.action), [.toggleVideo, .openShareOptions, .hangUp])
        XCTAssertEqual(teamsApp.shortcuts.map(\.keyCode), [kVK_ANSI_O, kVK_ANSI_E, kVK_ANSI_H])
        XCTAssertTrue(teamsApp.shortcuts.allSatisfy { $0.flags == CallShortcut.commandShift })
        XCTAssertEqual(teamsApp.shortcuts.filter { $0.action.needsConfirmation }.map(\.action), [.hangUp])
        XCTAssertFalse(zoomApp.shortcuts.contains { $0.action == .hangUp }, "no verified Zoom leave shortcut")
    }

    func testNewAppsAndVerifiedShortcuts() throws {
        XCTAssertEqual(CallCatalog.definition(forBundleID: "net.whatsapp.WhatsApp")?.id, "whatsapp")
        XCTAssertEqual(CallCatalog.definition(forBundleID: "com.apple.FaceTime")?.id, "facetime")
        XCTAssertTrue(try XCTUnwrap(CallCatalog.definition(id: "facetime")).shortcuts.isEmpty)
        XCTAssertTrue(try XCTUnwrap(CallCatalog.definition(id: "discord")).shortcuts.isEmpty)
        let slack = try XCTUnwrap(CallCatalog.definition(id: "slack"))
        XCTAssertEqual(slack.shortcuts.map(\.action), [.toggleMicrophone])
        XCTAssertEqual(slack.shortcuts.map(\.keyCode), [kVK_Space])
        let webex = try XCTUnwrap(CallCatalog.definition(id: "webex"))
        XCTAssertEqual(webex.shortcuts.map(\.action), [.toggleMicrophone, .toggleVideo, .shareScreen])
        XCTAssertEqual(webex.shortcuts.map(\.keyCode), [kVK_ANSI_M, kVK_ANSI_V, kVK_ANSI_D])
        XCTAssertEqual(webex.shortcuts[0].flags, CallShortcut.commandShift)
        XCTAssertEqual(webex.shortcuts[1].flags, CallShortcut.controlShift)
        XCTAssertEqual(CallBrowserService.meet.shortcuts.map(\.keyCode), [kVK_ANSI_D, kVK_ANSI_E])
        XCTAssertEqual(CallBrowserService.meet.shortcuts.map(\.action), [.toggleMicrophone, .toggleVideo])
    }

    func testBrowserMeetingTitleMatching() {
        typealias D = CallBrowserMeetingDetector
        XCTAssertEqual(D.service(forWindowTitle: "Meet - abc-defg-hij - Google Chrome"), .meet)
        XCTAssertEqual(D.service(forWindowTitle: "Meet – Haftalık"), .meet)
        XCTAssertEqual(D.service(forWindowTitle: "Sprint | Microsoft Teams"), .teamsWeb)
        XCTAssertEqual(D.service(forWindowTitle: "Meeting with Ali | Microsoft Teams"), .teamsWeb)
        XCTAssertEqual(D.service(forWindowTitle: "Launch Meeting - Zoom"), .zoomWeb)
        XCTAssertNil(D.service(forWindowTitle: "Meeting notes"))
        XCTAssertNil(D.service(forWindowTitle: "Haberler"))
        XCTAssertNil(D.service(forWindowTitle: ""))
        XCTAssertNil(D.service(forWindowTitle: nil))
    }

    func testCatalogIntegrity() {
        let ids = CallCatalog.all.map(\.id)
        XCTAssertEqual(Set(ids).count, ids.count)
        let bundles = CallCatalog.all.flatMap(\.bundleIDs)
        XCTAssertEqual(Set(bundles).count, bundles.count, "a bundle id belongs to one product")
        for definition in CallCatalog.all where !["zoom", "teams", "webex", "slack"].contains(definition.id) {
            XCTAssertTrue(definition.shortcuts.isEmpty, "\(definition.id) has no verified shortcuts")
        }
        for definition in CallCatalog.all {
            XCTAssertEqual(Set(definition.shortcuts.map(\.id)).count, definition.shortcuts.count)
        }
        XCTAssertEqual(CallCatalog.definition(forBundleID: "com.microsoft.teams")?.id, "teams")
        XCTAssertTrue(CallCatalog.all.first { $0.id == "browser" }?.isBrowser == true)
    }

    // MARK: Service

    private struct Rig {
        var service: CallControlsService
        var settings: CallControlsSettingsModel
        var audio: FakeMonitor
        var video: FakeMonitor
        var apps: FakeMonitor
        var device: FakeDevice
        var controller: FakeController
        var center: LiveActivityCenter
    }

    private func makeRig(own: @escaping () -> Bool = { false }) -> Rig {
        let settings = CallControlsSettingsModel(store: FeatureDefaults(featureID: "call-controls", defaults: defaults))
        let device = FakeDevice(supportsMute: true)
        let (audio, video, apps) = (FakeMonitor(), FakeMonitor(), FakeMonitor())
        let controller = FakeController()
        let center = LiveActivityCenter()
        let service = CallControlsService(
            settings: settings, mic: MicMuteController(deviceProvider: { device }), audio: audio, video: video, apps: apps,
            controller: controller, liveActivities: center, ownMicrophoneInUse: own, schedulesTimers: false)
        return Rig(service: service, settings: settings, audio: audio, video: video, apps: apps, device: device,
                   controller: controller, center: center)
    }

    private func beginZoomCall(_ rig: Rig) {
        rig.audio.isInputInUse = true
        rig.apps.snapshot = CallAppSnapshot(running: [app(zoom, pid: 321)], frontmost: zoom)
        rig.service.evaluate(now: at(0))
        rig.service.evaluate(now: at(2))
    }

    func testActivityPostedAndEndedWithTapAction() throws {
        let rig = makeRig()
        beginZoomCall(rig)
        var toggles = 0
        rig.service.onToggleCard = { toggles += 1 }
        rig.service.refresh()
        let activity = try XCTUnwrap(rig.center.activities[CallControlsService.liveActivityID])
        XCTAssertEqual(activity.kind, .calls)
        XCTAssertEqual(activity.priority, 45)
        XCTAssertEqual(activity.leading, .symbol("phone.fill"))
        XCTAssertEqual(activity.detailLines, ["Zoom"])
        if case .elapsed(let since) = activity.trailing { XCTAssertEqual(since, at(0)) } else { XCTFail("elapsed expected") }
        activity.tapAction?()
        XCTAssertEqual(toggles, 1)

        rig.audio.isInputInUse = false
        rig.service.evaluate(now: at(10))
        XCTAssertNotNil(rig.center.activities[CallControlsService.liveActivityID], "still up during the end debounce")
        rig.service.evaluate(now: at(13.5))
        XCTAssertNil(rig.center.activities[CallControlsService.liveActivityID])
    }

    func testCameraSwitchesGlyphAndMutedShowsSlashAndChip() throws {
        let rig = makeRig()
        beginZoomCall(rig)
        rig.video.isCameraInUse = true
        rig.service.refresh()
        XCTAssertEqual(rig.center.activities[CallControlsService.liveActivityID]?.leading, .symbol("video.fill"))

        rig.service.toggleMute()
        let muted = try XCTUnwrap(rig.center.activities[CallControlsService.liveActivityID])
        XCTAssertEqual(muted.leading, .symbol("mic.slash.fill"))
        XCTAssertEqual(muted.trailing, .text("Sessiz"))

        rig.settings.remindWhenMuted = false
        // The rig does not start the service, so the settings observer is not wired; refresh by hand.
        rig.service.refresh()
        let quiet = try XCTUnwrap(rig.center.activities[CallControlsService.liveActivityID])
        if case .elapsed = quiet.trailing {} else { XCTFail("no chip when the reminder is off") }
    }

    func testAutoUnmuteAtCallEndHonoursSetting() {
        for autoUnmute in [true, false] {
            let rig = makeRig()
            rig.settings.autoUnmute = autoUnmute
            beginZoomCall(rig)
            rig.service.toggleMute()
            XCTAssertTrue(rig.device.muted)
            rig.audio.isInputInUse = false
            rig.service.evaluate(now: at(10))
            rig.service.evaluate(now: at(14))
            XCTAssertEqual(rig.device.muted, !autoUnmute)
        }
    }

    func testShowActivityOffPostsNothing() {
        let rig = makeRig()
        rig.settings.showActivity = false
        beginZoomCall(rig)
        XCTAssertNotNil(rig.service.session)
        XCTAssertTrue(rig.center.activities.isEmpty)
    }

    func testOwnMicrophoneUseDoesNotStartCall() {
        let rig = makeRig(own: { true })
        beginZoomCall(rig)
        XCTAssertNil(rig.service.session)
    }

    func testActionsTargetTheCallProcess() throws {
        let rig = makeRig()
        beginZoomCall(rig)
        rig.service.perform(try XCTUnwrap(CallCatalog.definition(id: "zoom")?.shortcuts.first))
        rig.service.bringToFront()
        XCTAssertEqual(rig.controller.posted.count, 1)
        XCTAssertEqual(rig.controller.posted.first?.1, 321)
        XCTAssertEqual(rig.controller.fronted, [321])
    }

    func testStopRestoresOurMuteAndRemovesActivity() {
        let rig = makeRig()
        rig.service.start()
        beginZoomCall(rig)
        rig.service.toggleMute()
        rig.service.stop()
        XCTAssertFalse(rig.device.muted)
        XCTAssertTrue(rig.center.activities.isEmpty)
        XCTAssertFalse(rig.audio.started)
    }

    // MARK: Settings

    func testSettingsDefaultsAndPersistence() {
        let first = CallControlsSettingsModel(store: FeatureDefaults(featureID: "call-controls", defaults: defaults))
        XCTAssertTrue(first.showActivity && first.autoUnmute && first.remindWhenMuted)
        XCTAssertEqual(first.enabledApps, Set(CallCatalog.all.map(\.id)))
        XCTAssertNil(first.hotkey)
        first.setEnabled(false, appID: "slack")
        first.showActivity = false
        first.autoUnmute = false
        first.remindWhenMuted = false
        first.setHotkey(Hotkey(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | shiftKey)))
        let second = CallControlsSettingsModel(store: FeatureDefaults(featureID: "call-controls", defaults: defaults))
        XCTAssertFalse(second.isEnabled("slack"))
        XCTAssertTrue(second.isEnabled("zoom"))
        XCTAssertFalse(second.showActivity)
        XCTAssertFalse(second.autoUnmute)
        XCTAssertFalse(second.remindWhenMuted)
        XCTAssertEqual(second.hotkey, Hotkey(keyCode: UInt32(kVK_ANSI_M), modifiers: UInt32(cmdKey | shiftKey)))
    }

    func testFeatureMetadataAndRegistration() {
        let feature = CallControlsFeature()
        XCTAssertEqual(feature.id, "call-controls")
        XCTAssertEqual(feature.title, "Görüşme kontrolleri")
        XCTAssertEqual(feature.category, .island)
        XCTAssertTrue(feature.defaultEnabled)
        XCTAssertTrue(feature.requirements.isEmpty)
        XCTAssertNotNil(feature.settingsContent())
        XCTAssertTrue(FeatureRegistry.makeAll().contains { $0.id == "call-controls" })
    }

    // MARK: Rendering

    private func render(_ card: CallControlCardView) throws -> NSBitmapImageRep {
        let height = CallControlCardView.height(for: card.shortcuts, accessibilityGranted: card.accessibilityGranted)
        return try renderTestBitmap(AnyView(card), size: NSSize(width: CallControlCardView.width, height: height),
                                    scale: 1, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2)
    }

    private func card(name: String = "Zoom", muted: Bool = false, access: Bool, app: String = "zoom") -> CallControlCardView {
        CallControlCardView(appName: name, startedAt: Date().addingTimeInterval(-3_725), now: Date(), isMuted: muted, canMute: true,
                            accessibilityGranted: access, shortcuts: CallCatalog.definition(id: app)?.shortcuts ?? [])
    }

    private func assertFits(_ card: CallControlCardView, file: StaticString = #filePath, line: UInt = #line) throws {
        let height = CallControlCardView.height(for: card.shortcuts, accessibilityGranted: card.accessibilityGranted)
        let inner = NSHostingView(rootView: card.content.frame(width: CallControlCardView.width - 2 * CallControlCardView.padding))
        XCTAssertLessThanOrEqual(inner.fittingSize.height, height - 2 * CallControlCardView.padding + 0.5,
                                 "content taller than the card", file: file, line: line)
        let rep = try render(card)
        XCTAssertEqual(rep.pixelsWide, Int(CallControlCardView.width), file: file, line: line)
        // Offscreen renders do not draw real glass, so the surface pixels are not a stable signal
        // (see the glass notes in docs); the layout fit above is the assertion that matters.
        if let dir = ProcessInfo.processInfo.environment["MACMAXXING_CALL_CARD_PREVIEW_DIR"],
           let data = rep.representation(using: .png, properties: [:]) {
            try? data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("card-\(card.appName)-\(card.isMuted)-\(card.accessibilityGranted).png"))
        }
        XCTAssertEqual(rep.pixelsHigh, Int(height), file: file, line: line)
    }

    func testCardRendersAcrossStates() throws {
        try assertFits(card(access: true))
        try assertFits(card(muted: true, access: true))
        try assertFits(card(access: false))
        try assertFits(card(name: "Microsoft Teams", access: true, app: "teams"))
        try assertFits(card(name: "Microsoft Teams", access: false, app: "teams"))
        try assertFits(card(access: true, app: "slack"))
    }

    func testCardRendersLongAppName() throws {
        try assertFits(card(name: "Çok uzun bir görüşme uygulaması adı ve ekstra uzun bir ek açıklama", access: true, app: "teams"))
    }

    func testCardHeightsGrowWithContent() {
        let none = CallControlCardView.height(shortcutCount: 0, hasConfirmable: false, accessibilityGranted: true)
        let two = CallControlCardView.height(shortcutCount: 2, hasConfirmable: false, accessibilityGranted: true)
        let three = CallControlCardView.height(shortcutCount: 2, hasConfirmable: true, accessibilityGranted: true)
        XCTAssertLessThan(none, two)
        XCTAssertLessThan(two, three)
        XCTAssertGreaterThan(CallControlCardView.height(shortcutCount: 2, hasConfirmable: false, accessibilityGranted: false), none)
    }

    func testPillWithCallActivityHasNoOverflow() throws {
        let metrics = LiveActivityMetrics(notchWidth: 190, height: 40, earWidth: 96, hasNotch: true)
        let trailings: [LiveActivityTrailing] = [.elapsed(since: Date().addingTimeInterval(-36_000)), .text("Sessiz")]
        for (index, trailing) in trailings.enumerated() {
            let activity = LiveActivity(
                id: "call-controls", kind: .calls, priority: 45, leading: .symbol(index == 0 ? "video.fill" : "mic.slash.fill"),
                trailing: trailing, tint: .green, accessibilityLabel: "x", detailLines: ["Zoom"])
            let rep = try renderTestBitmap(
                AnyView(LiveActivityPill(activity: activity, secondary: nil, expanded: true, metrics: metrics)),
                size: metrics.windowSize, scale: 1, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2)
            for x in (rep.pixelsWide - 12)..<(rep.pixelsWide - 5) {
                for y in 0..<rep.pixelsHigh {
                    guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.5 else { continue }
                    XCTAssertLessThan(color.redComponent + color.greenComponent + color.blueComponent, 0.6, "Çentik taşıyor")
                }
            }
        }
    }
}
