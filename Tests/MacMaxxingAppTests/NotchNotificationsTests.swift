import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

// MARK: - Fixtures

private enum Fixture {
    static func text(_ value: String, id: String? = nil) -> AXNodeSnapshot {
        AXNodeSnapshot(role: "AXStaticText", identifier: id, value: value)
    }

    static func banner(app: String = "Mesajlar", texts: [AXNodeSnapshot], actions: [String] = ["AXPress", "Name:Close\nTarget:0x0\nSelector:(null)"],
                       buttons: [AXNodeSnapshot] = []) -> AXNodeSnapshot {
        AXNodeSnapshot(role: "AXGroup", subrole: "AXNotificationCenterBanner", title: app, actions: actions, children: texts + buttons)
    }

    static func window(_ children: [AXNodeSnapshot], title: String = "Notification Center") -> AXNodeSnapshot {
        AXNodeSnapshot(role: "AXWindow", title: title, children: [AXNodeSnapshot(role: "AXGroup", children: children)])
    }

    static var simple: AXNodeSnapshot { window([banner(texts: [text("Ayşe"), text("Akşam görüşelim mi?")])]) }
}

// MARK: - Fakes

@MainActor
private final class FakeSource: NotificationBannerSource {
    var onWindows: (([AXNodeSnapshot]) -> Void)?
    var trusted = true
    private(set) var startCount = 0
    private(set) var stopCount = 0
    var performResult = true
    private(set) var performed: [(BannerAction, String)] = []

    func start() -> Bool { startCount += 1; return trusted }
    func stop() { stopCount += 1 }
    func perform(_ action: BannerAction, onBannerWithSignature signature: String) -> Bool {
        performed.append((action, signature))
        return performResult
    }
    func emit(_ windows: [AXNodeSnapshot]) { onWindows?(windows) }
}

@MainActor
private final class FakeApps: NotificationAppResolving {
    var icons: [String: NSImage] = [:]
    private(set) var activated: [String] = []
    func icon(forAppNamed name: String) -> NSImage? { icons[name] }
    func activate(appNamed name: String) -> Bool { activated.append(name); return true }
}

// MARK: - Parser

final class NotificationBannerParserTests: LocalizedTestCase {
    func testSimpleBannerWithoutSubtitle() throws {
        let banner = try XCTUnwrap(NotificationBannerParser.parse(Fixture.simple))
        XCTAssertEqual(banner.appName, "Mesajlar")
        XCTAssertEqual(banner.title, "Ayşe")
        XCTAssertNil(banner.subtitle)
        XCTAssertEqual(banner.body, "Akşam görüşelim mi?")
        XCTAssertFalse(banner.isStack)
        XCTAssertEqual(banner.action(.open)?.axName, "AXPress")
        XCTAssertEqual(banner.action(.close)?.axName, "Name:Close\nTarget:0x0\nSelector:(null)")
        XCTAssertNil(banner.action(.reply))
    }

    func testSubtitleAndBody() throws {
        let window = Fixture.window([Fixture.banner(texts: [Fixture.text("Başlık"), Fixture.text("Alt"), Fixture.text("Gövde")])])
        let banner = try XCTUnwrap(NotificationBannerParser.parse(window))
        XCTAssertEqual([banner.title, banner.subtitle, banner.body], ["Başlık", "Alt", "Gövde"])
    }

    func testNoBody() throws {
        let window = Fixture.window([Fixture.banner(texts: [Fixture.text("Sadece başlık")])])
        let banner = try XCTUnwrap(NotificationBannerParser.parse(window))
        XCTAssertEqual(banner.title, "Sadece başlık")
        XCTAssertNil(banner.body)
    }

    func testIdentifiersWinOverPosition() throws {
        let window = Fixture.window([Fixture.banner(texts: [Fixture.text("gövde", id: "body"), Fixture.text("başlık", id: "title")])])
        let banner = try XCTUnwrap(NotificationBannerParser.parse(window))
        XCTAssertEqual(banner.title, "başlık")
        XCTAssertEqual(banner.body, "gövde")
    }

    func testReplyLikeAndCloseButtonActions() throws {
        let close = AXNodeSnapshot(role: "AXButton", title: "Kapat", actions: ["AXPress"])
        let reply = AXNodeSnapshot(role: "AXButton", title: "Reply", actions: ["AXPress"])
        let window = Fixture.window([Fixture.banner(texts: [Fixture.text("A"), Fixture.text("B")], actions: [], buttons: [close, reply])])
        let banner = try XCTUnwrap(NotificationBannerParser.parse(window))
        XCTAssertEqual(banner.action(.close)?.axName, "AXPress")
        XCTAssertTrue(banner.hasReplyLikeAction)
    }

    func testGroupedStack() throws {
        let one = Fixture.banner(app: "Mail", texts: [Fixture.text("Bir"), Fixture.text("Gövde 1")])
        let two = Fixture.banner(app: "Mail", texts: [Fixture.text("İki"), Fixture.text("Gövde 2")])
        let stack = AXNodeSnapshot(role: "AXGroup", subrole: "AXNotificationCenterBannerStack", children: [one, two])
        let banner = try XCTUnwrap(NotificationBannerParser.parse(Fixture.window([stack])))
        XCTAssertTrue(banner.isStack)
        XCTAssertEqual(banner.stackCount, 2)
        XCTAssertEqual(banner.title, "Bir")
        XCTAssertEqual(banner.appName, "Mail")
    }

    func testUnknownStructureIsUnrecognizedNotGuessed() {
        // Text and a button but no banner subrole: macOS changed, fail closed.
        let window = Fixture.window([AXNodeSnapshot(role: "AXGroup", children: [
            Fixture.text("Gizli"), AXNodeSnapshot(role: "AXButton", title: "X", actions: ["AXPress"])])])
        XCTAssertNil(NotificationBannerParser.parse(window))
        XCTAssertEqual(NotificationBannerParser.classify(window), .unrecognized)
    }

    func testBannerWithoutTextOrAppIsUnrecognized() {
        let empty = Fixture.window([AXNodeSnapshot(role: "AXGroup", subrole: "AXNotificationCenterBanner", title: "App")])
        XCTAssertEqual(NotificationBannerParser.classify(empty), .unrecognized)
        let noApp = Fixture.window([AXNodeSnapshot(role: "AXGroup", subrole: "AXNotificationCenterBanner", children: [Fixture.text("t")])])
        XCTAssertEqual(NotificationBannerParser.classify(noApp), .unrecognized)
    }

    func testTooManyTextsIsUnrecognized() {
        let texts = (0..<6).map { Fixture.text("t\($0)") }
        XCTAssertEqual(NotificationBannerParser.classify(Fixture.window([Fixture.banner(texts: texts)])), .unrecognized)
    }

    func testWidgetsPanelAndEmptyWindowsAreIgnored() {
        let widgets = AXNodeSnapshot(role: "AXWindow", title: "Notification Center", children: [
            AXNodeSnapshot(role: "AXGroup", identifier: "widget-weather", children: [
                Fixture.text("Cupertino"), AXNodeSnapshot(role: "AXButton", title: "Düzenle", actions: ["AXPress"])])])
        XCTAssertEqual(NotificationBannerParser.classify(widgets), .ignored)
        XCTAssertEqual(NotificationBannerParser.classify(AXNodeSnapshot(role: "AXWindow")), .ignored)
    }

    func testExtremelyDeepTreeIsCutOffSafely() {
        var node = Fixture.banner(texts: [Fixture.text("t"), Fixture.text("b")])
        for _ in 0..<500 { node = AXNodeSnapshot(role: "AXGroup", children: [node]) }
        // The banner sits far below the depth limit: never reached, never crashes.
        XCTAssertEqual(NotificationBannerParser.classify(node), .ignored)
        XCTAssertNil(NotificationBannerParser.parse(node))
    }

    func testExtremelyLargeTreeIsCutOffAndFailsClosed() {
        let many = (0..<1000).map { Fixture.text("satır \($0)") }
        let big = Fixture.window([Fixture.banner(texts: many)])
        XCTAssertNil(NotificationBannerParser.parse(big))
    }

    func testLongTextIsClamped() throws {
        let long = String(repeating: "a", count: 5_000)
        let banner = try XCTUnwrap(NotificationBannerParser.parse(Fixture.window([Fixture.banner(texts: [Fixture.text("t"), Fixture.text(long)])])))
        XCTAssertEqual(banner.body?.count, NotificationSnapshotLimits.maxTextLength)
    }

    func testActionLabelExtraction() {
        XCTAssertEqual(NotificationBannerParser.actionLabel("Name:Close\nTarget:0x0\nSelector:(null)"), "Close")
        XCTAssertEqual(NotificationBannerParser.actionLabel("AXPress"), "AXPress")
    }

    func testSignatureIsStableAndContentSensitive() throws {
        let a = try XCTUnwrap(NotificationBannerParser.parse(Fixture.simple))
        let b = try XCTUnwrap(NotificationBannerParser.parse(Fixture.simple))
        XCTAssertEqual(a.signature, b.signature)
        let other = try XCTUnwrap(NotificationBannerParser.parse(Fixture.window([Fixture.banner(texts: [Fixture.text("Ayşe"), Fixture.text("Başka")])])))
        XCTAssertNotEqual(a.signature, other.signature)
        XCTAssertFalse(a.signature.contains("Ayşe"))
    }
}

// MARK: - Model, controller, rendering

@MainActor
final class NotchNotificationsTests: LocalizedTestCase {
    private var defaults: InMemoryTestDefaults!
    private var settings: NotchNotificationsSettings!
    private var center: LiveActivityCenter!
    private var source: FakeSource!
    private var apps: FakeApps!
    private var clock = Date(timeIntervalSince1970: 1_000_000)
    private var focus: FocusStatus?
    private var controller: NotchNotificationsController!

    override func setUp() async throws {
        try await super.setUp()
        defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "notch-notifications-\(UUID().uuidString)"))
        settings = NotchNotificationsSettings(store: FeatureDefaults(featureID: "notch-notifications", defaults: defaults))
        center = LiveActivityCenter()
        source = FakeSource()
        apps = FakeApps()
        focus = nil
        controller = NotchNotificationsController(settings: settings, center: center, source: source, apps: apps,
                                                  focus: { [unowned self] in self.focus }, now: { [unowned self] in self.clock })
        XCTAssertTrue(controller.start())
    }

    private func banner(_ title: String, body: String = "gövde", app: String = "Mesajlar") -> AXNodeSnapshot {
        Fixture.window([Fixture.banner(app: app, texts: [Fixture.text(title), Fixture.text(body)])])
    }

    private var posted: LiveActivity? { center.activities[NotchNotificationsController.activityID] }

    // MARK: Settings

    func testDefaultsAndPersistence() {
        XCTAssertFalse(settings.hidePreview)
        XCTAssertFalse(settings.suppressDuringFocus)
        XCTAssertEqual(settings.duration, 6)
        XCTAssertTrue(settings.excludedApps.isEmpty)
        let feature = NotchNotificationsFeature()
        XCTAssertFalse(feature.defaultEnabled)
        XCTAssertEqual(feature.id, "notch-notifications")
        XCTAssertEqual(feature.category, .island)
        XCTAssertEqual(feature.requirements, [.accessibility])
        settings.hidePreview = true
        settings.duration = 10
        settings.toggleExclusion("Slack")
        let reloaded = NotchNotificationsSettings(store: FeatureDefaults(featureID: "notch-notifications", defaults: defaults))
        XCTAssertTrue(reloaded.hidePreview)
        XCTAssertEqual(reloaded.duration, 10)
        XCTAssertEqual(reloaded.excludedApps, ["Slack"])
    }

    func testInvalidStoredDurationFallsBack() {
        FeatureDefaults(featureID: "notch-notifications", defaults: defaults).set(7, for: "duration")
        XCTAssertEqual(NotchNotificationsSettings(store: FeatureDefaults(featureID: "notch-notifications", defaults: defaults)).duration, 6)
    }

    // MARK: Posting

    func testBannerPostsLiveActivity() throws {
        source.emit([banner("Ayşe", body: "Merhaba")])
        let activity = try XCTUnwrap(posted)
        XCTAssertEqual(activity.kind, .notifications)
        XCTAssertEqual(activity.priority, 38)
        XCTAssertEqual(activity.leading, .symbol("bell.fill"))
        XCTAssertEqual(activity.trailing, .twoLine("Ayşe", "Merhaba"))
        XCTAssertEqual(activity.expiresAt, clock.addingTimeInterval(6))
        XCTAssertNotNil(activity.tapAction)
    }

    func testAppIconIsUsedWhenResolved() throws {
        let icon = NSImage(size: NSSize(width: 8, height: 8))
        apps.icons["Mesajlar"] = icon
        source.emit([banner("A")])
        XCTAssertEqual(try XCTUnwrap(posted).leading, .image(icon))
    }

    func testConfigurableDuration() throws {
        settings.duration = 10
        source.emit([banner("A")])
        XCTAssertEqual(try XCTUnwrap(posted).expiresAt, clock.addingTimeInterval(10))
    }

    func testTapOpensCard() throws {
        var opened = 0
        controller.onOpenCard = { opened += 1 }
        source.emit([banner("A")])
        try XCTUnwrap(posted).tapAction?()
        XCTAssertEqual(opened, 1)
        XCTAssertEqual(controller.currentEntry?.title, "A")
    }

    func testActivityExpiresThroughCenter() async throws {
        center.update(preferences: NotchExtrasPreferences(liveActivitiesEnabled: true))
        clock = Date()
        source.emit([banner("A")])
        var activity = try XCTUnwrap(posted)
        activity.expiresAt = Date().addingTimeInterval(0.1)
        center.post(activity)
        XCTAssertNotNil(center.visible)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertNil(center.visible)
        XCTAssertNil(posted)
    }

    func testRescanOfSameBannerDoesNotRepost() {
        source.emit([banner("A")])
        source.emit([banner("A")])
        XCTAssertEqual(controller.recent.count, 1)
        source.emit([])
        clock = clock.addingTimeInterval(1)
        source.emit([banner("A")])
        XCTAssertEqual(controller.recent.count, 1, "within the duplicate window")
        source.emit([])
        clock = clock.addingTimeInterval(30)
        source.emit([banner("A")])
        XCTAssertEqual(controller.recent.count, 2)
    }

    func testIgnoredWindowsPostNothing() {
        source.emit([AXNodeSnapshot(role: "AXWindow", children: [AXNodeSnapshot(role: "AXGroup", identifier: "widgets")])])
        XCTAssertNil(posted)
        XCTAssertEqual(controller.watchdog.consecutiveFailures, 0)
    }

    // MARK: Privacy

    func testPrivacyModeShowsOnlyAppNameAndGenericText() throws {
        settings.hidePreview = true
        source.emit([banner("Gizli başlık", body: "Gizli gövde")])
        let entry = try XCTUnwrap(controller.currentEntry)
        XCTAssertEqual(entry.title, "Mesajlar")
        XCTAssertNil(entry.subtitle)
        XCTAssertEqual(entry.body, "Yeni bildirim")
        XCTAssertTrue(entry.previewHidden)
        XCTAssertEqual(try XCTUnwrap(posted).trailing, .twoLine("Mesajlar", "Yeni bildirim"))
        let remembered = controller.recent.map { [$0.title, $0.subtitle ?? "", $0.body ?? ""].joined() }.joined()
        XCTAssertFalse(remembered.contains("Gizli"), "hidden text must not even be kept in memory")
        XCTAssertFalse(try XCTUnwrap(posted).accessibilityLabel.contains("Gizli"))
    }

    func testPresentationPure() throws {
        let parsed = try XCTUnwrap(NotificationBannerParser.parse(Fixture.simple))
        XCTAssertEqual(NotificationPresentation.text(for: parsed, hidePreview: false).title, "Ayşe")
        XCTAssertEqual(NotificationPresentation.text(for: parsed, hidePreview: true).body, "Yeni bildirim")
    }

    // MARK: Exclusion and Focus

    func testExcludedAppIsSkipped() {
        settings.toggleExclusion("mesajlar")
        source.emit([banner("A")])
        XCTAssertNil(posted)
        XCTAssertTrue(controller.recent.isEmpty)
        source.emit([banner("B", app: "Mail")])
        XCTAssertNotNil(posted)
    }

    func testFocusGating() {
        settings.suppressDuringFocus = true
        focus = FocusStatus(isActive: true, name: "Çalışma")
        source.emit([banner("A")])
        XCTAssertNil(posted)
        focus = nil
        source.emit([])
        source.emit([banner("A")])
        XCTAssertNotNil(posted, "an unreadable Focus state must not hide notifications")
        settings.suppressDuringFocus = false
        focus = FocusStatus(isActive: true)
        source.emit([])
        clock = clock.addingTimeInterval(60)
        source.emit([banner("Z")])
        XCTAssertEqual(controller.currentEntry?.title, "Z")
    }

    // MARK: Ring buffer and burst

    func testRingBufferLimit() {
        var ring = NotificationRingBuffer()
        for index in 0..<25 {
            ring.append(NotificationEntry(id: UUID(), appName: "A", title: "\(index)", subtitle: nil, body: nil,
                                          receivedAt: Date(), previewHidden: false, isStack: false, signature: "\(index)", actions: []))
        }
        XCTAssertEqual(ring.entries.count, 10)
        XCTAssertEqual(ring.entries.first?.title, "24")
        XCTAssertEqual(ring.entries.last?.title, "15")
    }

    func testBurstStepsThroughOlderEntries() {
        source.emit([banner("Bir")])
        source.emit([banner("İki")])
        XCTAssertEqual(controller.currentEntry?.title, "İki")
        XCTAssertEqual(controller.olderCount, 1)
        controller.showOlder()
        XCTAssertEqual(controller.currentEntry?.title, "Bir")
        XCTAssertEqual(controller.olderCount, 0)
        controller.showOlder()
        XCTAssertEqual(controller.currentEntry?.title, "Bir")
    }

    func testBurstResetsAfterActivityWindow() {
        source.emit([banner("Bir")])
        clock = clock.addingTimeInterval(20)
        source.emit([banner("İki")])
        XCTAssertEqual(controller.olderCount, 0)
        XCTAssertEqual(controller.recent.count, 2)
    }

    // MARK: Watchdog

    func testWatchdogTripsAfterFiveUnrecognized() {
        let odd = Fixture.window([AXNodeSnapshot(role: "AXGroup", children: [
            Fixture.text("x"), AXNodeSnapshot(role: "AXButton", actions: ["AXPress"])])])
        for _ in 0..<4 { source.emit([odd]) }
        XCTAssertFalse(settings.structureUnrecognized)
        source.emit([odd])
        XCTAssertTrue(settings.structureUnrecognized)
        source.emit([banner("A")])
        XCTAssertNil(posted, "parsing stays off for the session")
    }

    func testRecognizedBannerResetsWatchdog() {
        let odd = Fixture.window([AXNodeSnapshot(role: "AXGroup", children: [
            Fixture.text("x"), AXNodeSnapshot(role: "AXButton", actions: ["AXPress"])])])
        for _ in 0..<4 { source.emit([odd]) }
        source.emit([banner("A")])
        XCTAssertEqual(controller.watchdog.consecutiveFailures, 0)
        for _ in 0..<4 { source.emit([odd]) }
        XCTAssertFalse(settings.structureUnrecognized)
    }

    // MARK: Actions

    func testOpenPressesBannerThenFallsBackToApp() throws {
        source.emit([banner("A")])
        XCTAssertTrue(controller.openCurrent())
        XCTAssertEqual(source.performed.first?.0.axName, "AXPress")
        XCTAssertTrue(apps.activated.isEmpty)
        XCTAssertNil(posted, "the pill goes away")

        clock = clock.addingTimeInterval(60)
        source.emit([])
        source.performResult = false
        source.emit([banner("B")])
        XCTAssertTrue(controller.openCurrent())
        XCTAssertEqual(apps.activated, ["Mesajlar"])
    }

    func testCloseUsesBannerCloseActionOrJustDismisses() {
        source.emit([banner("A")])
        controller.closeCurrent()
        XCTAssertEqual(source.performed.last?.0.kind, .close)
        XCTAssertNil(posted)

        clock = clock.addingTimeInterval(60)
        source.emit([])
        let noClose = Fixture.window([Fixture.banner(texts: [Fixture.text("t"), Fixture.text("b")], actions: ["AXPress"])])
        let before = source.performed.count
        source.emit([noClose])
        controller.closeCurrent()
        XCTAssertEqual(source.performed.count, before)
        XCTAssertNil(posted)
    }

    // MARK: Lifecycle

    func testStopDetachesAndForgets() {
        source.emit([banner("A")])
        controller.stop()
        XCTAssertEqual(source.stopCount, 1)
        XCTAssertNil(source.onWindows)
        XCTAssertNil(posted)
        XCTAssertTrue(controller.recent.isEmpty)
        controller.ingest(windows: [banner("B")])
        XCTAssertNil(posted)
    }

    func testStartFailsClosedWithoutAccessibility() {
        let blocked = FakeSource()
        blocked.trusted = false
        let other = NotchNotificationsController(settings: settings, center: center, source: blocked, apps: apps)
        XCTAssertFalse(other.start())
        XCTAssertFalse(other.isRunning)
        XCTAssertNil(blocked.onWindows)
    }

    // MARK: Rendering

    private func entry(title: String = "Ayşe", subtitle: String? = nil, body: String? = "Akşam görüşelim mi?",
                       hidden: Bool = false, stack: Bool = false) -> NotificationEntry {
        NotificationEntry(id: UUID(), appName: "Mesajlar", title: title, subtitle: subtitle, body: body,
                          receivedAt: Date().addingTimeInterval(-90), previewHidden: hidden, isStack: stack,
                          signature: "s", actions: [])
    }

    private func assertCardFits(_ view: NotchNotificationCardView, _ name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let host = NSHostingView(rootView: AnyView(view))
        let size = host.fittingSize
        XCTAssertEqual(size.width, NotchNotificationCardView.width, accuracy: 0.5, name, file: file, line: line)
        XCTAssertGreaterThan(size.height, 90, name, file: file, line: line)
        XCTAssertLessThan(size.height, 420, name, file: file, line: line)
        let rep = try renderTestBitmap(AnyView(view), size: size, scale: 1,
                                       appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2)
        XCTAssertEqual(rep.pixelsWide, Int(ceil(size.width)), file: file, line: line)
        // Outer 1 px ring may carry the border, but the corner pixels must be clipped (rounded), not square.
        XCTAssertEqual(rep.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, 0, accuracy: 0.05, "\(name): square corner", file: file, line: line)
    }

    func testCardRendersShortLongHiddenAndStacked() throws {
        try assertCardFits(.init(entry: entry()), "short")
        try assertCardFits(.init(entry: entry(title: String(repeating: "Çok uzun başlık ", count: 12), subtitle: "Alt başlık",
                                              body: String(repeating: "Uzun gövde metni burada. ", count: 60))), "long")
        try assertCardFits(.init(entry: entry(title: "Mesajlar", body: "Yeni bildirim", hidden: true)), "hidden")
        try assertCardFits(.init(entry: entry(stack: true), olderCount: 3), "stacked")
    }

    func testLongBodyIsLimitedToSixLines() {
        let long = NSHostingView(rootView: AnyView(NotchNotificationCardView(entry: entry(body: String(repeating: "satır ", count: 500)))))
        let short = NSHostingView(rootView: AnyView(NotchNotificationCardView(entry: entry(body: "kısa"))))
        XCTAssertLessThan(long.fittingSize.height - short.fittingSize.height, 6 * 18)
    }

    func testCardPlacementStaysOnScreenUnderPill() {
        let screen = NSRect(x: 0, y: 0, width: 1512, height: 982)
        let frame = NotchNotificationCardPlacement.frame(screenFrame: screen, pillHeight: 40, size: NSSize(width: 320, height: 150))
        XCTAssertEqual(frame.midX, screen.midX, accuracy: 0.5)
        XCTAssertEqual(frame.maxY, screen.maxY - 44, accuracy: 0.5)
        let edge = NotchNotificationCardPlacement.frame(screenFrame: NSRect(x: 0, y: 0, width: 200, height: 500), pillHeight: 40, size: NSSize(width: 320, height: 100))
        XCTAssertGreaterThanOrEqual(edge.minX, 0)
    }

    func testPillWithNotificationActivityDoesNotOverflow() throws {
        let metrics = LiveActivityMetrics(notchWidth: 192, height: 40, earWidth: LiveActivityLayout.earWidth, hasNotch: true)
        let size = NSSize(width: metrics.windowSize.width, height: metrics.windowSize.height)
        let inset = Int(LiveActivityLayout.hoverInsetX)
        let ear = Int(metrics.earWidth) + inset
        let notchEnd = ear + Int(metrics.notchWidth)
        let previews: [String?] = ["Kısa", String(repeating: "Çok uzun bir önizleme metni ", count: 8), nil]
        for preview in previews {
            let activity = LiveActivity(
                id: "n", kind: .notifications, priority: 38, leading: .symbol("bell.fill"),
                trailing: .twoLine(String(repeating: "Başlık ", count: 10), preview),
                tint: .white, accessibilityLabel: "n", expiresAt: nil)
            let rep = try renderTestBitmap(
                AnyView(LiveActivityPill(activity: activity, expanded: true, metrics: metrics).background(Color.gray.opacity(0.2))),
                size: size, scale: 1, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2)
            XCTAssertGreaterThan(bright(rep, columns: inset..<ear), 0, "left ear empty")
            XCTAssertGreaterThan(bright(rep, columns: (notchEnd + 1)..<rep.pixelsWide), 0, "right ear empty")
            XCTAssertEqual(bright(rep, columns: (ear + 8)..<(notchEnd - 8)), 0, "content leaked into the notch")
            XCTAssertEqual(bright(rep, columns: (rep.pixelsWide - inset - 6)..<(rep.pixelsWide - inset)), 0, "clipped at right edge")
        }
    }

    private func bright(_ rep: NSBitmapImageRep, columns: Range<Int>) -> Int {
        var count = 0
        for x in columns where x >= 0 && x < rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB),
                   color.alphaComponent > 0.5, color.redComponent > 0.75, color.greenComponent > 0.75, color.blueComponent > 0.75 { count += 1 }
            }
        }
        return count
    }
}
