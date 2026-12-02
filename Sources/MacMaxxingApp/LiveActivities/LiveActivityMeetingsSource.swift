import AppKit
import Foundation
import MacMaxxingCore
import SwiftUI

/// Yaklaşan toplantı: başlamasına 10 dk kala geri sayım, başladıktan 5 dk sonra biter.
/// Takvim erişimi zaten verilmişse okur; izin penceresi hiçbir zaman açılmaz.
@MainActor
final class LiveActivityMeetingsSource: LiveActivitySource {
    static let leadTime: TimeInterval = 10 * 60
    static let lingerAfterStart: TimeInterval = 5 * 60

    private let center: LiveActivityCenter
    private let read: @Sendable (Date) -> CalendarSnapshot
    private var task: Task<Void, Never>?
    private var postedID: String?
    private let nowProvider: () -> Date
    private var lastEvents: [CalendarEvent] = []
    private var deliveredAlerts: Set<String> = []
    private var alertTask: Task<Void, Never>?

    init(
        center: LiveActivityCenter,
        read: @escaping @Sendable (Date) -> CalendarSnapshot = { now in
            SystemCalendarReader.read(requestPermission: false, lookAheadHours: 1, now: now)
        },
        now: @escaping () -> Date = Date.init
    ) {
        self.center = center
        self.read = read
        self.nowProvider = now
    }

    // MARK: Ön uyarılar (10 dk / 1 dk)

    static let alertID = "meetings.alert"
    static let alertThresholds: [TimeInterval] = [10 * 60, 60]
    static let alertDuration: TimeInterval = 8
    static let alertPriority = 60
    /// Eşiği bundan fazla geçmişse (ör. uygulama geç açıldı) uyarı sessizce atlanır.
    static let alertGrace: TimeInterval = 90

    struct AlertDecision: Equatable {
        var event: CalendarEvent?
        var threshold: TimeInterval?
        /// Bu değerlendirmede tüketilen (gösterildi ya da atlandı) anahtarlar.
        var consumed: Set<String>
    }

    static func alertKey(_ event: CalendarEvent, threshold: TimeInterval) -> String {
        let start = Int(event.startDate?.timeIntervalSince1970 ?? 0)
        return "\(event.title)|\(start)|\(Int(threshold))"
    }

    /// Takvim gün boyu olaylarını tarih olarak ayırmaz; gece yarısı başlayıp ≥ 24 saat süren olay tüm gündür.
    static func isAllDay(_ event: CalendarEvent, calendar: Calendar = .current) -> Bool {
        guard let start = event.startDate, let end = event.endDate else { return false }
        return start == calendar.startOfDay(for: start) && end.timeIntervalSince(start) >= 24 * 3600 - 1
    }

    /// Henüz başlamamış, gün boyu olmayan, başlangıcı olan olaylar.
    static func alertEligible(_ events: [CalendarEvent], now: Date, calendar: Calendar = .current) -> [CalendarEvent] {
        events.filter { event in
            guard let start = event.startDate, start > now else { return false }
            return !isAllDay(event, calendar: calendar)
        }
    }

    /// Hangi uyarının gösterileceğine karar verir. Geçilmiş her eşik tüketilir; yalnızca en küçük
    /// geçilmiş eşik, henüz gösterilmediyse ve çok geç kalınmadıysa uyarı olur.
    static func alertDecision(
        events: [CalendarEvent], now: Date, delivered: Set<String>, calendar: Calendar = .current
    ) -> AlertDecision {
        var consumed: Set<String> = []
        var best: (event: CalendarEvent, threshold: TimeInterval, start: Date)?
        let sorted = alertEligible(events, now: now, calendar: calendar)
            .sorted { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
        for event in sorted {
            guard let start = event.startDate else { continue }
            let remaining = start.timeIntervalSince(now)
            let crossed = alertThresholds.filter { remaining <= $0 }.sorted()
            guard let smallest = crossed.first else { continue }
            for threshold in crossed {
                let key = alertKey(event, threshold: threshold)
                if !delivered.contains(key) { consumed.insert(key) }
            }
            let smallestKey = alertKey(event, threshold: smallest)
            let late = smallest - remaining
            if best == nil, !delivered.contains(smallestKey), late <= alertGrace {
                best = (event, smallest, start)
            }
        }
        return AlertDecision(event: best?.event, threshold: best?.threshold, consumed: consumed)
    }

    /// Bir sonraki eşik anı (henüz gösterilmemiş); yoksa nil. Tek zamanlayıcı bu ana kurulur.
    static func nextAlertTime(
        events: [CalendarEvent], now: Date, delivered: Set<String>, calendar: Calendar = .current
    ) -> Date? {
        var next: Date?
        for event in alertEligible(events, now: now, calendar: calendar) {
            guard let start = event.startDate else { continue }
            for threshold in alertThresholds {
                let fire = start.addingTimeInterval(-threshold)
                guard fire > now, !delivered.contains(alertKey(event, threshold: threshold)) else { continue }
                if next == nil || fire < next! { next = fire }
            }
        }
        return next
    }

    static func truncated(_ title: String, limit: Int = 22) -> String {
        let trimmed = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.count > limit else { return trimmed }
        return String(trimmed.prefix(limit - 1)) + "…"
    }

    static func alertActivity(
        for event: CalendarEvent, threshold: TimeInterval, now: Date,
        open: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) -> LiveActivity {
        let when = threshold >= 600 ? L10n.tr("10 dk sonra") : L10n.tr("1 dk sonra")
        return LiveActivity(
            id: alertID,
            kind: .meetings,
            priority: alertPriority,
            leading: .symbol("calendar"),
            trailing: .twoLine(when, truncated(event.title)),
            tint: .blue,
            accessibilityLabel: when + ": " + event.title,
            expiresAt: now.addingTimeInterval(alertDuration),
            tapAction: joinAction(for: event, open: open)
        )
    }

    /// Önbellekteki olaylara göre uyarıyı değerlendirir ve bir sonraki eşik için tek zamanlayıcı kurar.
    func evaluateAlerts(now at: Date? = nil) {
        alertTask?.cancel()
        alertTask = nil
        let now = at ?? nowProvider()
        let decision = Self.alertDecision(events: lastEvents, now: now, delivered: deliveredAlerts)
        deliveredAlerts.formUnion(decision.consumed)
        if let event = decision.event, let threshold = decision.threshold {
            center.post(Self.alertActivity(for: event, threshold: threshold, now: now))
        }
        guard let fire = Self.nextAlertTime(events: lastEvents, now: now, delivered: deliveredAlerts) else { return }
        let delay = max(0.1, fire.timeIntervalSince(now) + 0.2)
        alertTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            self?.evaluateAlerts()
        }
    }

    /// Yeni okunan olaylar: değişen/kalkan olayların anahtarlarını sıfırlar, sonra değerlendirir.
    private func updateAlertEvents(_ events: [CalendarEvent], now: Date) {
        lastEvents = events
        var live: Set<String> = []
        for event in events {
            for threshold in Self.alertThresholds { live.insert(Self.alertKey(event, threshold: threshold)) }
        }
        deliveredAlerts.formIntersection(live)
        evaluateAlerts(now: now)
    }

    /// Pencere içindeki ilk etkinlik: başlangıcı `now + 10 dk` içinde veya en çok 5 dk önce.
    static func upcoming(in events: [CalendarEvent], now: Date) -> CalendarEvent? {
        events
            .filter { event in
                guard let start = event.startDate else { return false }
                return start.timeIntervalSince(now) <= leadTime && now.timeIntervalSince(start) < lingerAfterStart
            }
            .min { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
    }

    /// Tek tıkla katıl: yalnızca toplantı bağlantısı varsa bir eylem döner.
    static func joinAction(
        for event: CalendarEvent, open: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) -> (@MainActor () -> Void)? {
        guard let url = event.meetingURL else { return nil }
        return { open(url) }
    }

    static func activity(
        for event: CalendarEvent, now: Date, open: @escaping @MainActor (URL) -> Void = { NSWorkspace.shared.open($0) }
    ) -> LiveActivity? {
        guard let start = event.startDate else { return nil }
        let started = start <= now
        return LiveActivity(
            id: "meetings.\(event.title).\(Int(start.timeIntervalSince1970))",
            kind: .meetings,
            priority: 30,
            leading: .symbol(event.meetingURL == nil ? "calendar" : "video.fill"),
            trailing: started ? .text(L10n.tr("Başladı")) : .countdown(to: start),
            tint: .blue,
            accessibilityLabel: event.meetingURL == nil
                ? L10n.tr("\(event.title) toplantısı")
                : L10n.tr("\(event.title) toplantısı. Katılmak için dokunun."),
            expiresAt: start.addingTimeInterval(lingerAfterStart),
            tapAction: joinAction(for: event, open: open)
        )
    }

    func start() {
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let reader = self.read
                let now = Date()
                let snapshot = await Task.detached(priority: .utility) { reader(now) }.value
                guard !Task.isCancelled else { return }
                self.ingest(snapshot, now: Date())
                // Pencere yakınken sayacın "Başladı"ya dönmesi için daha sık bak.
                let interval: Duration = self.postedID == nil ? .seconds(60) : .seconds(15)
                try? await Task.sleepWhileActive(for: interval)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        alertTask?.cancel()
        alertTask = nil
        lastEvents = []
        deliveredAlerts = []
        postedID = nil
        center.endAll(kind: .meetings)
    }

    func ingest(_ snapshot: CalendarSnapshot, now: Date) {
        updateAlertEvents(snapshot.status == .available ? snapshot.events : [], now: now)
        guard snapshot.status == .available,
              let event = Self.upcoming(in: snapshot.events, now: now),
              let activity = Self.activity(for: event, now: now) else {
            if let postedID { center.end(id: postedID) }
            postedID = nil
            return
        }
        if let postedID, postedID != activity.id { center.end(id: postedID) }
        postedID = activity.id
        center.post(activity)
    }
}
