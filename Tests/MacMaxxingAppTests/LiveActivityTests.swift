import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Canlı aktivite merkezi, kaynakların saf karar mantığı ve hap görünümünün çizimi.
@MainActor
final class LiveActivityTests: LocalizedTestCase {
    private func activity(
        _ id: String,
        kind: LiveActivityKind = .media,
        priority: Int = 10,
        expiresAt: Date? = nil
    ) -> LiveActivity {
        LiveActivity(
            id: id, kind: kind, priority: priority, leading: .symbol("music.note"),
            trailing: .text("1"), tint: nil, accessibilityLabel: id, expiresAt: expiresAt
        )
    }

    private func enabled(_ kinds: Set<LiveActivityKind> = Set(LiveActivityKind.allCases)) -> NotchExtrasPreferences {
        NotchExtrasPreferences(liveActivitiesEnabled: true, enabledLiveActivities: kinds)
    }

    // MARK: Merkez

    func testCenterShowsHighestPriority() {
        let center = LiveActivityCenter()
        center.update(preferences: enabled())
        center.post(activity("low", priority: 10))
        center.post(activity("high", kind: .charging, priority: 50))
        center.post(activity("mid", kind: .meetings, priority: 30))
        XCTAssertEqual(center.visible?.id, "high")
        center.end(id: "high")
        XCTAssertEqual(center.visible?.id, "mid")
    }

    func testCenterIgnoresExpiredActivities() {
        let center = LiveActivityCenter()
        center.update(preferences: enabled())
        center.post(activity("old", priority: 90, expiresAt: Date().addingTimeInterval(-1)))
        center.post(activity("fresh", priority: 5, expiresAt: Date().addingTimeInterval(60)))
        XCTAssertEqual(center.visible?.id, "fresh")
    }

    func testCenterRemovesExpiredActivityAutomatically() async {
        let center = LiveActivityCenter()
        center.update(preferences: enabled())
        center.post(activity("short", expiresAt: Date().addingTimeInterval(0.15)))
        XCTAssertNotNil(center.visible)
        try? await Task.sleep(for: .milliseconds(500))
        XCTAssertNil(center.visible)
        XCTAssertTrue(center.activities.isEmpty)
    }

    func testCenterFiltersByPreferences() {
        let center = LiveActivityCenter()
        center.post(activity("media", kind: .media))
        // Ayarlar uygulanana kadar merkez hiçbir şey göstermez.
        XCTAssertNil(center.visible)
        XCTAssertFalse(center.isActive(.media))

        center.update(preferences: enabled([.charging]))
        XCTAssertNil(center.visible)
        center.post(activity("charge", kind: .charging, priority: 1))
        XCTAssertEqual(center.visible?.id, "charge")

        center.update(preferences: NotchExtrasPreferences(liveActivitiesEnabled: false, enabledLiveActivities: Set(LiveActivityKind.allCases)))
        XCTAssertNil(center.visible)
    }

    func testCenterEndAllRemovesOnlyThatKind() {
        let center = LiveActivityCenter()
        center.update(preferences: enabled())
        center.post(activity("a", kind: .devices))
        center.post(activity("b", kind: .devices))
        center.post(activity("c", kind: .timers))
        center.endAll(kind: .devices)
        XCTAssertEqual(Set(center.activities.keys), ["c"])
    }

    // MARK: Koordinatör

    private final class StubSource: LiveActivitySource {
        var starts = 0
        var stops = 0
        func start() { starts += 1 }
        func stop() { stops += 1 }
    }

    func testCoordinatorStartsOnlyEnabledSourcesAndStopsThemWhenDisabled() {
        let center = LiveActivityCenter()
        var stubs: [LiveActivityKind: StubSource] = [:]
        var factories: [LiveActivityKind: @MainActor (LiveActivitySources) -> any LiveActivitySource] = [:]
        for kind in LiveActivityKind.allCases {
            let stub = StubSource()
            stubs[kind] = stub
            factories[kind] = { _ in stub }
        }
        let sources = LiveActivitySources(center: center, factories: factories)

        sources.apply(preferences: NotchExtrasPreferences(liveActivitiesEnabled: false))
        XCTAssertTrue(sources.runningKinds.isEmpty, "Kapalıyken hiçbir kaynak çalışmamalı")

        sources.apply(preferences: enabled([.media, .charging]))
        XCTAssertEqual(sources.runningKinds, [.media, .charging])
        sources.apply(preferences: enabled([.media, .charging]))
        XCTAssertEqual(stubs[.media]?.starts, 1, "Aynı ayar kaynağı yeniden başlatmamalı")

        sources.apply(preferences: enabled([.media]))
        XCTAssertEqual(stubs[.charging]?.stops, 1)
        sources.apply(preferences: NotchExtrasPreferences(liveActivitiesEnabled: false))
        XCTAssertTrue(sources.runningKinds.isEmpty)
        XCTAssertEqual(stubs[.media]?.stops, 1)
    }

    // MARK: Kaynak mantığı

    func testChargingEvents() {
        typealias S = LiveActivityChargingSource
        let battery = S.PowerState(percent: 50, onAC: false)
        let plugged = S.PowerState(percent: 50, onAC: true)
        XCTAssertNil(S.event(previous: nil, current: battery, lowWarned: false).event, "Açılış durumu bildirim değildir")
        XCTAssertEqual(S.event(previous: battery, current: plugged, lowWarned: false).event, .pluggedIn)
        XCTAssertEqual(S.event(previous: plugged, current: battery, lowWarned: false).event, .unplugged)

        let low = S.PowerState(percent: 19, onAC: false)
        let first = S.event(previous: battery, current: low, lowWarned: false)
        XCTAssertEqual(first.event, .lowBattery)
        XCTAssertNil(S.event(previous: low, current: S.PowerState(percent: 18, onAC: false), lowWarned: first.lowWarned).event,
                     "Düşük pil uyarısı bir kez verilir")
        XCTAssertFalse(S.event(previous: low, current: S.PowerState(percent: 40, onAC: false), lowWarned: true).lowWarned)

        let activity = S.activity(for: .pluggedIn, state: plugged, now: Date(timeIntervalSince1970: 100))
        XCTAssertEqual(activity.priority, 50)
        XCTAssertEqual(activity.expiresAt, Date(timeIntervalSince1970: 104))
    }

    func testChargingSourcePostsOnPlugAndDoesNotPostBaseline() {
        let center = LiveActivityCenter()
        center.update(preferences: enabled())
        var state = LiveActivityChargingSource.PowerState(percent: 60, onAC: false)
        let source = LiveActivityChargingSource(center: center, readState: { state })
        source.handleChange()
        XCTAssertNil(center.visible)
        state = .init(percent: 60, onAC: true)
        source.handleChange()
        XCTAssertEqual(center.visible?.kind, .charging)
        XCTAssertEqual(center.visible?.trailing, .text("%60"))
    }

    func testDevicesOnlyReportNewConnections() {
        typealias S = LiveActivityDevicesSource
        let pods = S.Device(name: "AirPods", percent: 80)
        let mouse = S.Device(name: "Magic Mouse", percent: 15)
        XCTAssertTrue(S.newlyConnected(previous: nil, current: [pods]).isEmpty)
        XCTAssertEqual(S.newlyConnected(previous: ["AirPods"], current: [pods, mouse]), [mouse])
        XCTAssertEqual(S.symbol(forName: "AirPods Pro"), "headphones")

        let activity = S.activity(for: mouse, now: Date())
        XCTAssertEqual(activity.priority, 40)
        XCTAssertEqual(activity.trailing, .ring(progress: 0.15, label: "%15"))
    }

    func testMeetingWindow() {
        typealias S = LiveActivityMeetingsSource
        let now = Date(timeIntervalSince1970: 10_000)
        func event(_ offset: TimeInterval) -> CalendarEvent {
            CalendarEvent(title: "E\(Int(offset))", timeRange: "", startDate: now.addingTimeInterval(offset), endDate: now.addingTimeInterval(offset + 1800))
        }
        XCTAssertNil(S.upcoming(in: [event(11 * 60)], now: now), "10 dakikadan uzaktaki toplantı gösterilmez")
        XCTAssertEqual(S.upcoming(in: [event(9 * 60)], now: now)?.title, "E540")
        XCTAssertEqual(S.upcoming(in: [event(-4 * 60)], now: now)?.title, "E-240")
        XCTAssertNil(S.upcoming(in: [event(-6 * 60)], now: now), "Başladıktan 5 dk sonra biter")

        let soon = S.activity(for: event(300), now: now)
        XCTAssertEqual(soon?.trailing, .countdown(to: now.addingTimeInterval(300)))
        XCTAssertEqual(soon?.priority, 30)
        XCTAssertEqual(soon?.expiresAt, now.addingTimeInterval(600))
        XCTAssertEqual(S.activity(for: event(-30), now: now)?.trailing, .text(L10n.tr("Başladı")))
    }

    @MainActor
    func testMeetingJoinActionOnlyWithURL() throws {
        typealias S = LiveActivityMeetingsSource
        let now = Date(timeIntervalSince1970: 10_000)
        let url = try XCTUnwrap(URL(string: "https://meet.google.com/abc-defg-hij"))
        let withURL = CalendarEvent(title: "A", timeRange: "", startDate: now.addingTimeInterval(60), endDate: nil, meetingURL: url)
        let without = CalendarEvent(title: "B", timeRange: "", startDate: now.addingTimeInterval(60), endDate: nil)
        var opened: [URL] = []
        let join = try XCTUnwrap(S.activity(for: withURL, now: now, open: { opened.append($0) })?.tapAction)
        join()
        XCTAssertEqual(opened, [url])
        XCTAssertNil(S.activity(for: without, now: now)?.tapAction)
        XCTAssertNil(S.joinAction(for: without))
    }

    func testMeetingURLHostDetection() {
        func host(_ text: String) -> String? { MeetingURLDetector.firstURL(in: [text])?.host }
        XCTAssertEqual(host("https://us02web.zoom.us/j/123456789?pwd=x"), "us02web.zoom.us")
        XCTAssertEqual(host("https://zoom.us/j/123"), "zoom.us")
        XCTAssertEqual(host("https://meet.google.com/abc-defg-hij"), "meet.google.com")
        XCTAssertEqual(host("https://teams.microsoft.com/l/meetup-join/19%3ameeting"), "teams.microsoft.com")
        XCTAssertEqual(host("https://acme.webex.com/meet/room"), "acme.webex.com")
        XCTAssertEqual(host("https://facetime.apple.com/join#v=1&p=abc"), "facetime.apple.com")
        XCTAssertNil(host("https://example.com/j/1"))
    }

    func testMeetingSourceIgnoresMissingPermission() {
        let center = LiveActivityCenter()
        center.update(preferences: enabled())
        let source = LiveActivityMeetingsSource(center: center, read: { _ in CalendarSnapshot(status: .needsPermission, events: []) })
        source.ingest(CalendarSnapshot(status: .needsPermission, events: [
            CalendarEvent(title: "X", timeRange: "", startDate: Date().addingTimeInterval(60), endDate: nil)
        ]), now: Date())
        XCTAssertNil(center.visible)
    }

    func testAIUsageOnlyWarnsOnCrossing() {
        typealias S = LiveActivityAIUsageSource
        func reading(_ value: Double) -> S.Reading { .init(key: "claude.5h", provider: "Claude", title: "5h", utilization: value) }
        var result = S.crossings(readings: [reading(80)], warned: [])
        XCTAssertTrue(result.new.isEmpty)
        result = S.crossings(readings: [reading(91)], warned: result.warned)
        XCTAssertEqual(result.new.count, 1)
        result = S.crossings(readings: [reading(95)], warned: result.warned)
        XCTAssertTrue(result.new.isEmpty, "Aynı limit tekrar uyarmaz")
        result = S.crossings(readings: [reading(10)], warned: result.warned)
        XCTAssertTrue(result.warned.isEmpty)
        result = S.crossings(readings: [reading(92)], warned: result.warned)
        XCTAssertEqual(result.new.count, 1, "Sıfırlanıp tekrar aşınca yeniden uyarır")

        let activity = S.activity(for: reading(92), now: Date())
        XCTAssertEqual(activity.priority, 35)
        XCTAssertEqual(activity.trailing, .ring(progress: 0.92, label: "%92"))
    }

    func testAwakeTimerActivity() {
        typealias S = LiveActivityTimersSource
        let now = Date(timeIntervalSince1970: 500)
        XCTAssertNil(S.activity(for: .init(isActive: false, endsAt: nil), now: now))
        XCTAssertNil(S.activity(for: .init(isActive: true, endsAt: now.addingTimeInterval(-1)), now: now))
        let timed = S.activity(for: .init(isActive: true, endsAt: now.addingTimeInterval(90)), now: now)
        XCTAssertEqual(timed?.trailing, .countdown(to: now.addingTimeInterval(90)))
        XCTAssertEqual(timed?.priority, 10)
        XCTAssertEqual(S.activity(for: .init(isActive: true, endsAt: nil), now: now)?.trailing, .symbol("infinity"))
    }

    func testMediaPollingBacksOffWhenIdle() {
        let source = LiveActivityMediaSource(
            center: LiveActivityCenter(),
            pollInterval: .seconds(4),
            idlePollInterval: .seconds(15),
            read: { nil }
        )
        let now = Date()
        let playing = NowPlayingSnapshot(state: .playing, title: "Şarkı", artist: "Sanatçı", appName: "Music")
        XCTAssertEqual(source.nextInterval(after: nil, now: now), .seconds(15))
        XCTAssertEqual(source.nextInterval(after: playing, now: now), .seconds(4))
        XCTAssertEqual(source.nextInterval(after: nil, now: now.addingTimeInterval(30)), .seconds(4))
        XCTAssertEqual(source.nextInterval(after: nil, now: now.addingTimeInterval(61)), .seconds(15))
    }

    func testMediaKeepsLingeringAfterPauseThenEnds() {
        let center = LiveActivityCenter()
        center.update(preferences: enabled())
        let source = LiveActivityMediaSource(center: center, read: { nil })
        let now = Date()
        func snapshot(_ state: NowPlayingState) -> NowPlayingSnapshot {
            NowPlayingSnapshot(state: state, title: "Şarkı", artist: "Sanatçı", appName: "Music")
        }
        source.ingest(snapshot(.playing), now: now)
        XCTAssertEqual(center.visible?.trailing, .waveform(isPlaying: true))
        XCTAssertEqual(center.visible?.priority, 20)
        source.ingest(snapshot(.paused), now: now.addingTimeInterval(1))
        XCTAssertEqual(center.visible?.trailing, .waveform(isPlaying: false))
        XCTAssertNotNil(center.visible?.expiresAt)
        source.ingest(snapshot(.paused), now: now.addingTimeInterval(7))
        XCTAssertNil(center.activities[LiveActivityMediaSource.activityID])
        source.ingest(nil, now: now.addingTimeInterval(8))
        XCTAssertNil(center.visible)
    }

    // MARK: Yerleşim

    func testLayoutNotchAndNotchless() {
        let notch = LiveActivityLayout.metrics(safeAreaTop: 32, screenWidth: 1512, leftAreaWidth: 660, rightAreaWidth: 660)
        XCTAssertTrue(notch.hasNotch)
        XCTAssertEqual(notch.notchWidth, 192)
        XCTAssertEqual(notch.height, 40, "Hap çentikten (32) 8 pt uzun")
        XCTAssertEqual(notch.notchHeight, 32)
        let frame = LiveActivityLayout.frame(
            on: NSRect(x: 0, y: 0, width: 1512, height: 982),
            visibleFrame: NSRect(x: 0, y: 0, width: 1512, height: 950),
            metrics: notch
        )
        XCTAssertEqual(frame.maxY, 982, "Çentikli ekranda ekranın en üstüne yapışık")
        XCTAssertEqual(frame.midX, 756)
        XCTAssertEqual(frame.width, notch.expandedWidth + LiveActivityLayout.hoverInsetX * 2)
        XCTAssertEqual(frame.height, 40 + LiveActivityLayout.hoverInsetY)
        XCTAssertLessThanOrEqual(frame.height - 32, 8 + LiveActivityLayout.hoverInsetY, "Menü çubuğunun altına gereğinden fazla inmemeli")
        XCTAssertEqual(LiveActivityGlyphView.side(forHeight: notch.height), 26)

        let flat = LiveActivityLayout.metrics(safeAreaTop: 0, screenWidth: 1440, leftAreaWidth: nil, rightAreaWidth: nil)
        XCTAssertFalse(flat.hasNotch)
        let flatFrame = LiveActivityLayout.frame(
            on: NSRect(x: 0, y: 0, width: 1440, height: 900),
            visibleFrame: NSRect(x: 0, y: 0, width: 1440, height: 875),
            metrics: flat
        )
        XCTAssertLessThan(flatFrame.maxY, 875, "Çentiksiz ekranda menü çubuğunun altında")
    }

    func testCountdownFormat() {
        XCTAssertEqual(LiveActivityFormat.countdown(65), "1:05")
        XCTAssertEqual(LiveActivityFormat.countdown(3723), "1:02:03")
        XCTAssertEqual(LiveActivityFormat.countdown(-5), "0:00")
    }

    // MARK: Çizim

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

    func testPillRendersEveryTrailingKindInsideEars() throws {
        let image = NSImage(systemSymbolName: "music.note", accessibilityDescription: nil) ?? NSImage()
        let trailings: [LiveActivityTrailing] = [
            .text("%100"),
            .ring(progress: 0.92, label: "%92"),
            .countdown(to: Date().addingTimeInterval(3_725)),
            .waveform(isPlaying: true),
            .symbol("infinity"),
            .twoLine("Edit", "CartStore.swift"),
            .twoLine("Bash", nil)
        ]
        let size = NSSize(width: notchMetrics.windowSize.width, height: notchMetrics.windowSize.height)
        let inset = Int(LiveActivityLayout.hoverInsetX)
        let ear = Int(notchMetrics.earWidth) + inset
        let notchStart = ear
        let notchEnd = ear + Int(notchMetrics.notchWidth)
        for trailing in trailings {
            let activity = LiveActivity(
                id: "r", kind: .media, priority: 1, leading: .image(image), trailing: trailing,
                tint: .white, accessibilityLabel: "r", expiresAt: nil
            )
            let rep = try renderTestBitmap(
                AnyView(LiveActivityPill(activity: activity, expanded: true, metrics: notchMetrics).background(Color.gray.opacity(0.2))),
                size: size, scale: 1, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2
            )
            XCTAssertGreaterThan(brightPixels(rep, columns: inset..<ear), 0, "Sol kulakçık boş: \(trailing)")
            XCTAssertGreaterThan(brightPixels(rep, columns: (notchEnd + 1)..<rep.pixelsWide), 0, "Sağ kulakçık boş: \(trailing)")
            XCTAssertEqual(brightPixels(rep, columns: (notchStart + 8)..<(notchEnd - 8)), 0, "İçerik çentik bölgesine taştı: \(trailing)")
            XCTAssertEqual(brightPixels(rep, columns: inset..<(inset + 6)), 0, "Sol kenarda kırpılma: \(trailing)")
            XCTAssertEqual(brightPixels(rep, columns: (rep.pixelsWide - inset - 6)..<(rep.pixelsWide - inset)), 0, "Sağ kenarda kırpılma: \(trailing)")
            try save(rep, name: "pill-\(String(describing: trailing).prefix(14))")
        }
    }

    func testCollapsedPillShowsNoEarContent() throws {
        let activity = LiveActivity(
            id: "c", kind: .charging, priority: 1, leading: .symbol("bolt.fill"), trailing: .text("%80"),
            tint: .white, accessibilityLabel: "c", expiresAt: nil
        )
        let rep = try renderTestBitmap(
            AnyView(LiveActivityPill(activity: activity, expanded: false, metrics: notchMetrics)),
            size: NSSize(width: notchMetrics.windowSize.width, height: notchMetrics.windowSize.height), scale: 1,
            appearance: NSAppearance(named: .darkAqua)
        )
        XCTAssertEqual(brightPixels(rep, columns: 0..<rep.pixelsWide), 0)
    }

    private func save(_ rep: NSBitmapImageRep, name: String) throws {
        guard let dir = ProcessInfo.processInfo.environment["LIVE_PREVIEW_DIR"],
              let data = rep.representation(using: .png, properties: [:]) else { return }
        let safe = name.replacingOccurrences(of: "[^A-Za-z0-9-]", with: "_", options: .regularExpression)
        try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
        try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(safe).png"))
    }

    func testHoveredPillGrowsAndStaysInsideWindow() throws {
        let activity = LiveActivity(
            id: "h", kind: .agents, priority: 18, leading: .symbol("sparkles"), trailing: .twoLine("Edit", "CartStore.swift"),
            tint: .orange, accessibilityLabel: "h", expiresAt: nil
        )
        let size = NSSize(width: notchMetrics.windowSize.width, height: notchMetrics.windowSize.height)
        func blackColumns(hovered: Bool) throws -> (width: Int, height: Int) {
            let rep = try renderTestBitmap(
                AnyView(LiveActivityPill(activity: activity, expanded: true, metrics: notchMetrics, hovered: hovered)),
                size: size, scale: 1, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.6
            )
            var minX = rep.pixelsWide, maxX = 0, maxY = 0
            for x in 0..<rep.pixelsWide {
                for y in 0..<rep.pixelsHigh {
                    guard let c = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), c.alphaComponent > 0.5 else { continue }
                    minX = min(minX, x); maxX = max(maxX, x); maxY = max(maxY, y)
                }
            }
            try save(rep, name: hovered ? "pill-hovered" : "pill-rest")
            return (maxX - minX + 1, maxY + 1)
        }
        let rest = try blackColumns(hovered: false)
        let hovered = try blackColumns(hovered: true)
        XCTAssertEqual(rest.height, Int(notchMetrics.height), accuracy: 1)
        XCTAssertGreaterThan(hovered.width, rest.width)
        XCTAssertGreaterThan(hovered.height, rest.height)
        XCTAssertLessThanOrEqual(hovered.width, Int(size.width))
        XCTAssertLessThanOrEqual(hovered.height, Int(size.height))
    }

    func testCardRendersLines() throws {
        let model = LiveActivityPresentationModel()
        model.activity = LiveActivity(
            id: "c", kind: .agents, priority: 18, leading: .symbol("sparkles"), trailing: .twoLine("Edit", "A.swift"),
            tint: .orange, accessibilityLabel: "c", expiresAt: nil,
            detailLines: ["Edit CartStore.swift", "Read Package.swift", "Bash"]
        )
        let size = NSSize(width: LiveActivityAgentCard.width, height: LiveActivityAgentCard.height(lineCount: 3))
        let rep = try renderTestBitmap(
            AnyView(LiveActivityAgentCard(model: model)), size: size, scale: 1,
            appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2
        )
        XCTAssertGreaterThan(brightPixels(rep, columns: 0..<rep.pixelsWide), 0)
        try save(rep, name: "card")
    }

    // MARK: Ajanlar

    func testTapTargets() {
        XCTAssertEqual(LiveActivityTapTarget.tab(for: .media), .media)
        XCTAssertEqual(LiveActivityTapTarget.tab(for: .meetings), .home)
        XCTAssertEqual(LiveActivityTapTarget.tab(for: .agents), .home)
        XCTAssertNil(LiveActivityTapTarget.tab(for: .charging))
    }

    func testAgentsKindEnabledByDefault() {
        XCTAssertTrue(NotchExtrasPreferences.default.enabledLiveActivities.contains(.agents))
        XCTAssertTrue(NotchExtrasPreferences(liveActivitiesEnabled: true).isActive(.agents))
        XCTAssertFalse(NotchExtrasPreferences(liveActivitiesEnabled: true, enabledLiveActivities: [.media]).isActive(.agents))
    }

    private func jsonl(_ lines: [String]) -> Data { Data(lines.joined(separator: "\n").utf8) }

    func testParsesClaudeToolUseWithoutMessageContent() {
        let data = jsonl([
            #"{"partial": tru"#,
            #"{"type":"user","message":{"role":"user","content":"SECRET PROMPT"}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"text","text":"SECRET REPLY"},{"type":"tool_use","id":"1","name":"Read","input":{"file_path":"/Users/x/App/Package.swift"}}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"2","name":"Edit","input":{"file_path":"/Users/x/App/Sources/CartStore.swift","old_string":"SECRET","new_string":"X"}}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"3","name":"Bash","input":{"command":"rm -rf SECRET"}}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"4","name":"Grep","input":{"pattern":"SECRET","path":"/Users/x/App"}}]}}"#,
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","na"#
        ])
        let steps = AgentLogParser.steps(fromTail: data, provider: .claude)
        XCTAssertEqual(steps.map(\.text), ["Read Package.swift", "Edit CartStore.swift", "Bash", "Grep"])
        XCTAssertFalse(steps.map(\.text).joined().contains("SECRET"))
    }

    func testParsesCodexShapes() {
        let patch = "*** Begin Patch\\n*** Update File: Sources/Foo/CartStore.swift\\n@@\\n-a\\n+SECRET\\n*** End Patch"
        let data = jsonl([
            #"{"type":"session_meta","payload":{"id":"x"}}"#,
            #"{"type":"response_item","payload":{"type":"message","role":"assistant","content":[{"type":"output_text","text":"SECRET"}]}}"#,
            #"{"type":"response_item","payload":{"type":"function_call","name":"shell","arguments":"{\"command\":[\"bash\",\"-lc\",\"ls SECRET\"]}","call_id":"1"}}"#,
            #"{"type":"response_item","payload":{"type":"custom_tool_call","name":"apply_patch","input":"\#(patch)","call_id":"2"}}"#,
            #"{"type":"response_item","payload":{"type":"function_call","name":"update_plan","arguments":"{}","call_id":"3"}}"#,
            #"{"type":"response_item","payload":{"type":"local_shell_call","action":{"command":["ls"]}}}"#
        ])
        let steps = AgentLogParser.steps(fromTail: data, provider: .codex)
        XCTAssertEqual(steps.map(\.text), ["Bash", "Edit CartStore.swift", "update_plan", "Bash"])
        XCTAssertFalse(steps.map(\.text).joined().contains("SECRET"))
    }

    func testBasenameSanitizes() {
        XCTAssertEqual(AgentLogParser.basename("/a/b/c.swift"), "c.swift")
        XCTAssertEqual(AgentLogParser.basename("c.swift"), "c.swift")
        XCTAssertNil(AgentLogParser.basename("/"))
        XCTAssertNil(AgentLogParser.basename(nil))
        XCTAssertEqual(AgentLogParser.basename("/a/b\u{07}c.swift"), "bc.swift")
    }

    func testAgentStaleness() {
        let now = Date(timeIntervalSince1970: 10_000)
        XCTAssertTrue(AgentActivityPolicy.isActive(modified: now.addingTimeInterval(-19), now: now))
        XCTAssertFalse(AgentActivityPolicy.isActive(modified: now.addingTimeInterval(-21), now: now))
        XCTAssertTrue(AgentActivityPolicy.isCandidate(modified: now.addingTimeInterval(-89), now: now))
        XCTAssertFalse(AgentActivityPolicy.isCandidate(modified: now.addingTimeInterval(-91), now: now))
        XCTAssertEqual(AgentActivityPolicy.pollInterval(hasCandidate: true), .seconds(3))
        XCTAssertEqual(AgentActivityPolicy.pollInterval(hasCandidate: false), .seconds(20))
    }

    func testAgentsSourcePostsThenEndsWhenIdle() {
        let center = LiveActivityCenter()
        center.update(preferences: enabled())
        let source = LiveActivityAgentsSource(center: center, sample: { _ in nil })
        let now = Date()
        let steps = (1...5).map { AgentStep(provider: .claude, tool: "Edit", target: "F\($0).swift") }
        let sample = AgentSample(provider: .claude, modified: now.addingTimeInterval(-2), steps: steps)

        XCTAssertEqual(source.ingest(sample, now: now), .seconds(3))
        let visible = center.visible
        XCTAssertEqual(visible?.kind, .agents)
        XCTAssertEqual(visible?.priority, 18)
        XCTAssertEqual(visible?.trailing, .twoLine("Düzenliyor", "F5.swift"))
        XCTAssertEqual(visible?.detailLines, ["F5.swift düzenleniyor", "F4.swift düzenleniyor", "F3.swift düzenleniyor"])
        XCTAssertEqual(visible?.expiresAt, now.addingTimeInterval(18))

        // Boşta: günlük 30 sn önce yazılmış ama hâlâ izleme penceresinde.
        let idle = AgentSample(provider: .claude, modified: now.addingTimeInterval(-30), steps: steps)
        XCTAssertEqual(source.ingest(idle, now: now), .seconds(3))
        XCTAssertNil(center.visible)
        // Günlük kalmadı: seyrek yoklama.
        XCTAssertEqual(source.ingest(nil, now: now), .seconds(20))
        // Adımsız örnek aktivite oluşturmaz.
        _ = source.ingest(AgentSample(provider: .codex, modified: now, steps: []), now: now)
        XCTAssertNil(center.visible)
    }

    func testAgentPriorityBelowMediaAboveTimers() {
        XCTAssertLessThan(LiveActivityAgentsSource.priority, 20)
        XCTAssertGreaterThan(LiveActivityAgentsSource.priority, 10)
        XCTAssertLessThan(LiveActivityAgentsSource.priority, 30, "Toplantı ve uyarılar önde")
    }

    func testLocatorFindsNewestAndReadsBoundedTail() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("agent-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: home) }
        let fm = FileManager.default
        let project = home.appendingPathComponent(".claude/projects/-proj", isDirectory: true)
        let nested = project.appendingPathComponent("sub/agent", isDirectory: true)
        let codexDay = home.appendingPathComponent(".codex/sessions/2026/11/03", isDirectory: true)
        try [project, nested, codexDay].forEach { try fm.createDirectory(at: $0, withIntermediateDirectories: true) }
        let now = Date()
        let big = String(repeating: #"{"type":"user","message":{"content":"padding padding padding"}}"# + "\n", count: 3_000)
        let claudeLine = #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"1","name":"Write","input":{"file_path":"/x/Final.swift"}}]}}"#
        let claudeFile = project.appendingPathComponent("a.jsonl")
        try (big + claudeLine + "\n").write(to: claudeFile, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-5)], ofItemAtPath: claudeFile.path)
        let deep = nested.appendingPathComponent("deep.jsonl")
        try "{}".write(to: deep, atomically: true, encoding: .utf8)
        let codexFile = codexDay.appendingPathComponent("rollout.jsonl")
        try "{}".write(to: codexFile, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-60)], ofItemAtPath: codexFile.path)

        let sample = try XCTUnwrap(AgentLogLocator.sample(home: home, now: now))
        XCTAssertEqual(sample.provider, .claude, "Alt ajan klasörü sayılmaz, en yeni dosya seçilir")
        XCTAssertEqual(sample.steps.map(\.text), ["Write Final.swift"])
        let tail = try XCTUnwrap(AgentLogLocator.readTail(claudeFile, maximumBytes: 1_024))
        XCTAssertLessThanOrEqual(tail.count, 1_024)

        try fm.setAttributes([.modificationDate: now.addingTimeInterval(-500)], ofItemAtPath: claudeFile.path)
        let codex = try XCTUnwrap(AgentLogLocator.newest(home: home, now: now.addingTimeInterval(-440)))
        XCTAssertEqual(codex.provider, .codex)
        XCTAssertNil(AgentLogLocator.newest(home: home, now: now.addingTimeInterval(100)), "90 sn'den eski günlükler aday değil")
        XCTAssertNil(AgentLogLocator.readTail(home, maximumBytes: 100), "Klasör okunmaz")
    }
}
