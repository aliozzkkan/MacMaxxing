import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Renders the restored AI usage, calendar, reminders, next meeting and GitHub details at the real
/// `NotchPanelLayout.dashboardPopupHeight` and the popup's fixed 600 pt width, in filled, loading,
/// unavailable and long-text states, inside the old popup chrome.
@MainActor
final class AIUsageScheduleDetailRenderingTests: LocalizedTestCase {
    static let size = NSSize(width: 600, height: CGFloat(NotchPanelLayout.dashboardPopupHeight))
    private let entry = OfficialDetailEntry(make: { _ in AnyView(EmptyView()) })

    // MARK: AI usage (carried over from the old AIUsageDetailViewTests)

    func testCrowdedTimelineLabelsStayInsideChartAndNeverOverlap() {
        for width: CGFloat in [240, 542, 900] {
            for positions in [[0.08, 0.08, 0.14, 0.15, 0.16, 0.17], [0.8, 0.85, 0.9, 0.92, 0.94, 0.94]] {
                let labels = AIUsageTimelineLayout.labels(positions: positions, width: width)
                XCTAssertEqual(labels.count, positions.count)
                for (index, label) in labels.enumerated() {
                    XCTAssertGreaterThanOrEqual(label.x, 0)
                    XCTAssertLessThanOrEqual(label.x + label.width, width)
                    if index > 0 { XCTAssertGreaterThanOrEqual(label.x, labels[index - 1].x + labels[index - 1].width + 3.9) }
                }
            }
        }
    }

    func testProviderIdentifiersLoadAtRuntime() {
        for provider in ["Codex", "Claude", "Windsurf", "Cursor", "GitHub Copilot", "Gemini Code Assist"] {
            XCTAssertNotNil(AIUsageProviderIconAsset.image(for: provider), "\(provider) ikonu yüklenemedi")
        }
        XCTAssertNil(AIUsageProviderIconAsset.image(for: "Gelecekteki AI"))
    }

    func testResetTextParsingSupportsMinuteHourAndDayWindows() {
        XCTAssertEqual(aiUsageResetText(from: "Sıfırlanma: 2 sa 14 dk sonra"), "2 sa 14 dk sonra")
        XCTAssertEqual(aiUsageResetDays(from: "2 sa 24 dk sonra") ?? -1, 0.1, accuracy: 0.0001)
        XCTAssertEqual(aiUsageResetDays(from: "6 gün sonra") ?? -1, 6, accuracy: 0.0001)
        XCTAssertEqual(aiUsageDisplayMetric("Oturum"), "5 saatlik")
    }

    func testQuotaExtractionUsesMetadataRegardlessOfDisplayLanguage() throws {
        let group = AIUsageProviderGroup(name: "Codex", subtitle: nil, rows: [
            OfficialWidgetRow(
                id: "quota", title: "利用状況", value: "残りは別表示", detail: "demain",
                remainingPercent: 34, resetAfterSeconds: 7_200,
                aiUsageProviderID: AIUsageProviderID.codex.rawValue, metricTitle: "セッション"
            ),
            OfficialWidgetRow(id: "supplementary", title: "Bilgi", value: "%99 kaldı", detail: "Sıfırlanma: 6 gün sonra")
        ])

        let quota = try XCTUnwrap(group.quotaRows.first)
        XCTAssertEqual(group.quotaRows.count, 1)
        XCTAssertEqual(quota.id, "quota")
        XCTAssertEqual(quota.title, "セッション")
        XCTAssertEqual(quota.remainingPercent, 34)
        XCTAssertEqual(quota.resetAfterSeconds, 7_200)
        XCTAssertEqual(quota.resetText, L10n.tr("\(count: 2) saat \(0) dk"))
        XCTAssertEqual(group.supplementaryRows.map(\.id), ["supplementary"])
    }

    func testGroupsComeFromSnapshotRowsAndPlanText() {
        let snapshot = OfficialWidgetSnapshot(
            primaryText: "En az %23 kaldı",
            secondaryText: "Codex Pro 5x · Claude Pro · 2 AI hesabı",
            rows: [
                OfficialWidgetRow(id: "c1", title: "Codex · Oturum", value: "%67 kaldı", remainingPercent: 67, resetAfterSeconds: 3_600, aiUsageProviderID: "codex", metricTitle: "Oturum"),
                OfficialWidgetRow(id: "c2", title: "Codex · Krediler", value: "$1.00", aiUsageProviderID: "codex", metricTitle: "Krediler"),
                OfficialWidgetRow(id: "a1", title: "Claude · Oturum", value: "%23 kaldı", remainingPercent: 23, aiUsageProviderID: "claude", metricTitle: "Oturum")
            ]
        )
        let groups = AIUsageProviderGroup.groups(from: snapshot)
        XCTAssertEqual(groups.map(\.name), [AIUsageProviderID.codex.title, AIUsageProviderID.claude.title])
        XCTAssertEqual(groups.map(\.subtitle), ["Pro 5x", "Pro"])
        XCTAssertEqual(groups[0].quotaRows.map(\.id), ["c1"])
        XCTAssertEqual(groups[0].supplementaryRows.map(\.id), ["c2"])
    }

    private func provider(
        _ name: String, subtitle: String, quotas: [(String, Int, String, Double)], supplementary: (String, String)
    ) -> AIUsageProviderGroup {
        let quotaRows = quotas.enumerated().map { index, quota in
            OfficialWidgetRow(
                id: "\(name)-\(index)", title: quota.0, value: "%\(quota.1) kaldı", detail: "Sıfırlanma: \(quota.2)",
                remainingPercent: quota.1, resetAfterSeconds: quota.3,
                aiUsageProviderID: AIUsageProviderID.provider(for: name)?.rawValue, metricTitle: quota.0
            )
        }
        return AIUsageProviderGroup(
            name: name, subtitle: subtitle,
            rows: quotaRows + [OfficialWidgetRow(id: "\(name)-supplementary", title: supplementary.0, value: supplementary.1)]
        )
    }

    func testAIUsageDetailRendersEveryState() throws {
        let filled = [
            provider("Codex", subtitle: "Pro 5x",
                     quotas: [("Oturum", 67, "6 gün sonra", 6 * 86_400), ("Haftalık", 97, "6 gün sonra", 6 * 86_400), ("Spark · Haftalık", 97, "6 gün sonra", 6 * 86_400)],
                     supplementary: ("Limit sıfırlama hakkı", "0 adet")),
            provider("Claude", subtitle: "Pro", quotas: [("Oturum", 23, "2 sa 14 dk sonra", 2 * 3_600 + 14 * 60)], supplementary: ("Krediler", "$12.40 · 1.240 kredi")),
            provider("Windsurf", subtitle: "Pro", quotas: [("Günlük", 84, "yarın", 86_400)], supplementary: ("Krediler", "2.600 kredi")),
            provider("Cursor", subtitle: "Pro", quotas: [("Aylık", 56, "3 gün sonra", 3 * 86_400)], supplementary: ("Bakiye", "$8.75"))
        ]
        let crowded = ["Codex", "Claude", "Windsurf", "Cursor", "GitHub Copilot", "Gemini Code Assist"].map { name in
            provider(name, subtitle: "Very long account and subscription name",
                     quotas: [("Very long quota metric and usage window", 56, "reset", 3600)],
                     supplementary: ("Very long supplementary metric", "$12.40 · 1,240 credits remaining"))
        }
        let states: [(String, [AIUsageProviderGroup], String, Color)] = [
            ("filled", filled, "Canlı", .green),
            ("loading", [], "Boş", .blue),
            ("unavailable", [], "Kapalı", .red),
            ("long", crowded, String(repeating: "Long provider status message ", count: 8), .green)
        ]
        for (name, groups, status, accent) in states {
            let selection = AIUsageProviderSelection(settings: [:], size: .twoByTwo, onChange: { _ in })
            try assertRenders("ai-usage-\(name)", AIUsageCenterDetailView(
                groups: groups, statusText: status, accent: accent, providerSelection: selection, onClose: {}
            ))
        }
    }

    func testWidgetProviderListRendersForEveryLimit() throws {
        for size in [AppWidgetSize.oneByOne, .twoByTwo, .threeByThree, .fourByFour] {
            let selection = AIUsageProviderSelection(settings: [:], size: size, onChange: { _ in })
            let image = try renderTestBitmap(
                AnyView(AIUsageWidgetProviderList(selection: selection, accent: .green)), size: NSSize(width: 250, height: 280)
            )
            XCTAssertEqual(image.pixelsWide, 500, size.rawValue)
        }
    }

    func testProviderSelectionWritesThroughOnChange() {
        var written: [AIUsageProviderID]?
        let only: [String: JSONValue] = [AIUsageWidgetPreferences.packageSettingKey: .array([.string("codex")])]
        let selection = AIUsageProviderSelection(settings: only, size: .threeByThree, onChange: { written = $0 })
        selection.binding(.claude).wrappedValue = true
        XCTAssertEqual(written, [.codex, .claude])
        written = nil
        // 2x2 with the default selection is full and refuses one more.
        let full = AIUsageProviderSelection(settings: [:], size: .twoByTwo, onChange: { written = $0 })
        full.binding(.claude).wrappedValue = true
        XCTAssertNil(written)
    }

    // MARK: Calendar

    func testCalendarMinuteOfDayAndDurationFormatting() {
        XCTAssertEqual(CalendarDetailView.minuteOfDay("09:30"), 570)
        XCTAssertNil(CalendarDetailView.minuteOfDay("Tüm gün"))
        XCTAssertEqual(CalendarDetailView.durationText(75), L10n.tr("\(1) sa \(15) dk"))
    }

    func testCalendarModelKeepsTodaysTimedEventsAsStartTimes() {
        let calendar = Calendar.current
        let now = calendar.date(bySettingHour: 10, minute: 0, second: 0, of: Date())!
        func record(_ id: String, hour: Int, allDay: Bool = false) -> CalendarEventRecord {
            let start = calendar.date(bySettingHour: hour, minute: 30, second: 0, of: now)!
            return CalendarEventRecord(id: id, title: "Etkinlik \(id)", start: start, end: start.addingTimeInterval(3_600), isAllDay: allDay, colorHex: nil, meetingURL: nil)
        }
        let events = OfficialDetailModels.calendarEvents([record("b", hour: 12), record("a", hour: 8), record("x", hour: 9, allDay: true), record("c", hour: 14), record("d", hour: 16)], now: now)
        XCTAssertEqual(events.map(\.id), ["a", "b", "c"])
        XCTAssertEqual(events.map(\.timeText), ["08:30", "12:30", "14:30"])
        XCTAssertEqual(OfficialDetailModels.calendarState(status: .needsAccess, events: []), .needsPermission)
        XCTAssertEqual(OfficialDetailModels.calendarState(status: .ok, events: []), .empty)
        XCTAssertEqual(OfficialDetailModels.calendarState(status: .ok, events: events), .available)
    }

    func testCalendarDetailRendersEveryState() throws {
        let now = Calendar.current.date(bySettingHour: 10, minute: 15, second: 0, of: Date())!
        let long = String(repeating: " çok uzun etkinlik adı", count: 6)
        let filled: [CalendarDetailView.Event] = [
            .init(id: "1", title: "Günlük toplantı", timeText: "09:30"),
            .init(id: "2", title: "Tasarım incelemesi", timeText: "13:00"),
            .init(id: "3", title: "Plan", timeText: "17:45")
        ]
        let states: [(String, PackageDetailAvailability, [CalendarDetailView.Event])] = [
            ("filled", .available, filled),
            ("loading", .empty, []),
            ("unavailable", .needsPermission, []),
            ("long", .available, filled.map { .init(id: $0.id, title: $0.title + long, timeText: $0.timeText) })
        ]
        for (name, state, events) in states {
            try assertRenders("calendar-\(name)", CalendarDetailView(state: state, rows: events, now: now, onRequestPermission: {}, onClose: {}))
        }
    }

    // MARK: Reminders

    func testRemindersUrgencyAndModel() {
        XCTAssertEqual(RemindersDetailView.urgency(for: L10n.tr("Bugün")), .today)
        XCTAssertEqual(RemindersDetailView.urgency(for: L10n.tr("Tarihsiz")), .undated)
        XCTAssertEqual(RemindersDetailView.urgency(for: "12.03.2025"), .overdue)
        let now = Date()
        let items = OfficialDetailModels.reminderItems([
            ReminderRecord(id: "a", title: "Bugün işi", dueDate: now, priority: 0),
            ReminderRecord(id: "b", title: "Tarihsiz iş", dueDate: nil, priority: 0)
        ], now: now)
        XCTAssertEqual(items.map(\.dueText), [L10n.tr("Bugün"), L10n.tr("Tarihsiz")])
        XCTAssertEqual(OfficialDetailModels.reminderState(status: .denied, items: []), .needsPermission)
        XCTAssertEqual(OfficialDetailModels.reminderState(status: .unavailable, items: []), .empty)
    }

    func testRemindersDetailRendersEveryState() throws {
        let long = String(repeating: " çok uzun görev adı", count: 6)
        let filled: [RemindersDetailView.Item] = [
            .init(id: "1", title: "Faturayı öde", dueText: "12.03.25"),
            .init(id: "2", title: "Raporu gönder", dueText: L10n.tr("Bugün")),
            .init(id: "3", title: "Not al", dueText: L10n.tr("Tarihsiz"))
        ]
        let states: [(String, PackageDetailAvailability, [RemindersDetailView.Item])] = [
            ("filled", .available, filled),
            ("loading", .empty, []),
            ("unavailable", .needsPermission, []),
            ("long", .available, filled.map { .init(id: $0.id, title: $0.title + long, dueText: $0.dueText) })
        ]
        for (name, state, items) in states {
            try assertRenders("reminders-\(name)", RemindersDetailView(state: state, items: items, onRequestPermission: {}, onClose: {}))
        }
    }

    // MARK: Next meeting

    func testNextMeetingModelReproducesTheOldTimingTexts() {
        let now = Date()
        func event(_ id: String, start: TimeInterval, length: TimeInterval = 1_800, url: String? = "https://meet.google.com/abc-defg-hij") -> CalendarEventRecord {
            CalendarEventRecord(id: id, title: "Toplantı \(id)", start: now.addingTimeInterval(start), end: now.addingTimeInterval(start + length), isAllDay: false, colorHex: nil, meetingURL: url.flatMap(URL.init(string:)))
        }
        let upcoming = OfficialDetailModels.nextMeeting(status: .ok, events: [event("b", start: 7_500), event("a", start: 720)], now: now)
        XCTAssertEqual(upcoming.state, .available)
        XCTAssertEqual(upcoming.primaryText, L10n.tr("\(12) dk sonra"))
        XCTAssertEqual(upcoming.rows.map(\.value), [L10n.tr("\(12) dk"), L10n.tr("\(2) sa \(5) dk")])
        XCTAssertEqual(upcoming.rows.first?.detail, "meet.google.com")
        XCTAssertNil(upcoming.joinableID)

        let live = OfficialDetailModels.nextMeeting(status: .ok, events: [event("a", start: -60)], now: now)
        XCTAssertEqual(live.primaryText, L10n.tr("Şimdi devam ediyor"))
        XCTAssertEqual(live.rows.first?.value, L10n.tr("Şimdi"))
        XCTAssertEqual(live.joinableID, "a")

        XCTAssertNil(OfficialDetailModels.nextMeeting(status: .ok, events: [event("n", start: 60, url: nil)], now: now).joinableID)
        XCTAssertEqual(OfficialDetailModels.nextMeeting(status: .ok, events: [], now: now).state, .empty)
        XCTAssertEqual(OfficialDetailModels.nextMeeting(status: .denied, events: [], now: now).state, .unavailable)
    }

    func testNextMeetingDetailRendersEveryState() throws {
        let long = String(repeating: " çok uzun toplantı adı", count: 6)
        let filled: [NextMeetingDetailView.Row] = [
            .init(id: "1", title: "Haftalık senkron", value: L10n.tr("\(12) dk"), detail: "meet.google.com"),
            .init(id: "2", title: "Müşteri görüşmesi", value: L10n.tr("\(1) sa \(5) dk"), detail: "zoom.us"),
            .init(id: "3", title: "Retro", value: L10n.tr("\(3) sa \(0) dk"), detail: nil)
        ]
        let live: [NextMeetingDetailView.Row] = [.init(id: "1", title: "Devam eden", value: L10n.tr("Şimdi"), detail: "teams.microsoft.com")] + filled.dropFirst()
        let states: [(String, PackageDetailAvailability, String, String?, [NextMeetingDetailView.Row], Bool)] = [
            ("filled", .available, L10n.tr("\(12) dk sonra"), "Haftalık senkron", filled, false),
            ("live", .available, L10n.tr("Şimdi devam ediyor"), "Devam eden", live, true),
            ("loading", .empty, L10n.tr("Toplantı yok"), L10n.tr("Bugün için çevrim içi toplantı bulunamadı"), [], false),
            ("unavailable", .unavailable, L10n.tr("Takvim izni gerekiyor"), L10n.tr("Toplantıları görmek için takvim erişimi verin"), [], false),
            ("long", .available, L10n.tr("\(12) dk sonra"), "x", filled.map { .init(id: $0.id, title: $0.title + long, value: $0.value, detail: ($0.detail ?? "") + long) }, true)
        ]
        for (name, state, primary, secondary, rows, join) in states {
            try assertRenders("next-meeting-\(name)", NextMeetingDetailView(
                state: state, primaryText: primary, secondaryText: secondary, rows: rows, onJoin: join ? {} : nil, onClose: {}
            ))
        }
    }

    // MARK: GitHub

    func testGitHubModelMapsNotificationGroupsToTheFourCounters() {
        func item(_ id: String, _ reason: String) -> GitHubNotificationsCapability.Notification {
            .init(id: id, title: id, repo: "o/r", reason: reason, url: URL(string: "https://github.com/o/r"))
        }
        let ok = GitHubNotificationsCapability.Snapshot(status: "ok", notifications: [
            item("1", "review_requested"), item("2", "mention"), item("3", "assign"), item("4", "ci_activity"), item("5", "subscribed")
        ])
        let center = OfficialDetailModels.githubCenter(ok)
        XCTAssertEqual(center.state, .available)
        XCTAssertEqual(center.rows.map(\.value), ["1", "2", "1", "1"])
        XCTAssertEqual(center.failingNotificationID, "4")
        XCTAssertEqual(OfficialDetailModels.githubCenter(.init(status: "ghMissing", notifications: [])).state, .unavailable)
        XCTAssertEqual(OfficialDetailModels.githubCenter(nil).state, .empty)
    }

    func testGitHubCenterDetailRendersEveryState() throws {
        let long = String(repeating: " çok uzun durum mesajı", count: 6)
        func rows(_ values: [Int]) -> [GitHubCenterDetailView.Row] {
            zip(["İnceleme", "Mention/Atama", "Başarısız CI", "Diğer"], values).enumerated().map {
                .init(id: "\($0.offset)", title: $0.element.0, value: "\($0.element.1)")
            }
        }
        let states: [(String, PackageDetailAvailability, String, String?, [GitHubCenterDetailView.Row], Bool)] = [
            ("filled", .available, "GitHub sakin", nil, rows([3, 5, 0, 2]), false),
            ("failing", .available, "1 kontrol başarısız", nil, rows([3, 5, 1, 2]), true),
            ("loading", .empty, L10n.tr("Yükleniyor"), nil, [], false),
            ("unavailable", .unavailable, L10n.tr("GitHub CLI bulunamadı"), L10n.tr("Homebrew ile gh kurulabilir"), [], false),
            ("long", .available, "x", nil, rows([123_456, 98_765, 4_321, 0]), true),
            ("long-message", .unavailable, "GitHub" + long, long, [], false)
        ]
        for (name, state, primary, secondary, rows, failing) in states {
            try assertRenders("github-\(name)", GitHubCenterDetailView(
                state: state, primaryText: primary, secondaryText: secondary, rows: rows, onOpenFailingRun: failing ? {} : nil, onClose: {}
            ))
        }
    }

    // MARK: Support

    private func assertRenders<Content: View>(_ name: String, _ content: Content, file: StaticString = #filePath, line: UInt = #line) throws {
        let surface = OfficialDetailSurface(entry: entry, content: AnyView(content))
        let framed = surface.frame(width: Self.size.width, height: Self.size.height)
        let image = try renderTestBitmap(AnyView(framed), size: Self.size)
        XCTAssertEqual(image.pixelsWide, 1_200, file: file, line: line)
        XCTAssertEqual(image.pixelsHigh, Int(Self.size.height * 2), file: file, line: line)
        XCTAssertGreaterThan(Self.visiblePixelCount(in: image), 1_000, name, file: file, line: line)
        XCTAssertEqual(Self.brightPixelsInEdgeBand(image, points: 6), 0, "\(name) draws content against the popup edge", file: file, line: line)

        if let path = ProcessInfo.processInfo.environment["MACMAXXING_OFFICIAL_DETAIL_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("\(name).png"), options: .atomic)
        }
    }

    private static func visiblePixelCount(in image: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: image.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: image.pixelsWide, by: 4) where (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2 {
                count += 1
            }
        }
        return count
    }

    /// Bright opaque pixels (text, icons, bars) within `points` of the edge, outside the 28 pt corners
    /// and the 2 pt border stroke.
    private static func brightPixelsInEdgeBand(_ image: NSBitmapImageRep, points: CGFloat) -> Int {
        let scale = CGFloat(image.pixelsWide) / size.width
        let band = Int((points * scale).rounded())
        let border = Int((2 * scale).rounded(.up))
        let corner = Int((28 * scale).rounded())
        var count = 0
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide {
                let inBand = x < band || y < band || x >= image.pixelsWide - band || y >= image.pixelsHigh - band
                let onBorder = x < border || y < border || x >= image.pixelsWide - border || y >= image.pixelsHigh - border
                let inCorner = (x < corner || x >= image.pixelsWide - corner) && (y < corner || y >= image.pixelsHigh - corner)
                guard inBand, !onBorder, !inCorner, let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.alphaComponent > 0.5, max(color.redComponent, color.greenComponent, color.blueComponent) > 0.36 { count += 1 }
            }
        }
        return count
    }
}
