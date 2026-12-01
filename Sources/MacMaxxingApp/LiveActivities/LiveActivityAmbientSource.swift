import AppKit
import Foundation
import IOKit.ps
import MacMaxxingCore
import SwiftUI

/// Yan bilgilerde bir kulakçığın göstereceği içerik.
enum IslandAmbientSlot: String, CaseIterable, Sendable {
    case none
    case clock
    case date
    case nextEvent
    case battery

    var title: String {
        switch self {
        case .none: return L10n.tr("Yok")
        case .clock: return L10n.tr("Saat")
        case .date: return L10n.tr("Tarih")
        case .nextEvent: return L10n.tr("Sonraki etkinlik")
        case .battery: return L10n.tr("Pil")
        }
    }

    /// Dakika başında yenilenmesi gereken içerik (pil olay güdümlüdür).
    var needsMinuteTick: Bool {
        switch self {
        case .clock, .date, .nextEvent: return true
        case .none, .battery: return false
        }
    }
}

/// `island.ambient.*` tercihleri. Varsayılan kapalıdır: kalıcı bir hap üst tutamacı bastırdığı için
/// kullanıcı bilerek açar.
struct IslandAmbientPreferences: @unchecked Sendable {
    static let enabledKey = "island.ambient.enabled"
    static let leftKey = "island.ambient.left"
    static let rightKey = "island.ambient.right"
    static let notchlessOnlyKey = "island.ambient.notchlessOnly"
    static let didChange = Notification.Name("com.macmaxxing.island.ambient.preferencesDidChange")
    static var shared: IslandAmbientPreferences { IslandAmbientPreferences(defaults: .standard) }

    let defaults: UserDefaults
    var notifies = true

    init(defaults: UserDefaults, notifies: Bool = true) {
        self.defaults = defaults
        self.notifies = notifies
    }

    var isEnabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) as? Bool ?? false }
        nonmutating set { defaults.set(newValue, forKey: Self.enabledKey); changed() }
    }

    var left: IslandAmbientSlot {
        get { slot(Self.leftKey) ?? .nextEvent }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.leftKey); changed() }
    }

    var right: IslandAmbientSlot {
        get { slot(Self.rightKey) ?? .clock }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.rightKey); changed() }
    }

    /// Yalnızca fiziksel çentiği olmayan ekranlarda göster (varsayılan açık).
    var notchlessOnly: Bool {
        get { defaults.object(forKey: Self.notchlessOnlyKey) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.notchlessOnlyKey); changed() }
    }

    private func slot(_ key: String) -> IslandAmbientSlot? {
        defaults.string(forKey: key).flatMap(IslandAmbientSlot.init(rawValue:))
    }

    private func changed() {
        guard notifies else { return }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}

/// Canlı aktivite yokken kulakçıklarda duran düşük öncelikli yan bilgiler: sol kulakta A, sağda B.
/// Gerçek bir aktivite gelince onların yerini alır. Zamanlayıcı yalnızca açıkken ve yalnızca saat/tarih/etkinlik
/// içeriği varken çalışır ve dakika sınırlarına hizalanır; pil güç kaynağı bildirimlerini kullanır.
@MainActor
final class LiveActivityAmbientSource: LiveActivitySource {
    static let leftID = "ambient.left"
    static let rightID = "ambient.right"
    static let leftPriority = 2
    static let rightPriority = 1
    static let lookAhead: TimeInterval = 12 * 3600
    static let calendarRefreshInterval: TimeInterval = 300

    struct Inputs: Equatable {
        var now: Date
        var events: [CalendarEvent] = []
        var battery: LiveActivityChargingSource.PowerState?
    }

    // MARK: Saf mantık

    /// Bir sonraki dakika başlangıcı; saat yoklaması yerine uykuyu bu sınıra hizalar.
    static func nextMinuteBoundary(after date: Date, calendar: Calendar = .current) -> Date {
        calendar.nextDate(after: date, matching: DateComponents(second: 0), matchingPolicy: .nextTime)
            ?? date.addingTimeInterval(60)
    }

    /// Önümüzdeki 12 saatteki ilk etkinlik; yoksa `nil`.
    static func nextEvent(in events: [CalendarEvent], now: Date) -> CalendarEvent? {
        events
            .filter { event in
                guard let start = event.startDate else { return false }
                let delta = start.timeIntervalSince(now)
                return delta > 0 && delta <= lookAhead
            }
            .min { ($0.startDate ?? .distantFuture) < ($1.startDate ?? .distantFuture) }
    }

    /// "25 dk", "1sa 20dk": çentik kulağına sığacak kısa süre.
    static func countdownText(from now: Date, to start: Date) -> String {
        let minutes = max(1, Int((start.timeIntervalSince(now) / 60).rounded(.up)))
        guard minutes >= 60 else { return L10n.tr("\(minutes) dk") }
        let hours = minutes / 60, rest = minutes % 60
        return rest == 0 ? L10n.tr("\(hours) sa") : L10n.tr("\(hours)sa \(rest)dk")
    }

    static func batterySymbol(_ state: LiveActivityChargingSource.PowerState) -> String {
        if state.onAC { return "battery.100percent.bolt" }
        switch state.percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }

    /// Bir kulakçığın içeriği; gösterilecek veri yoksa `nil` (ör. etkinlik yok, pilsiz masaüstü).
    static func activity(
        for slot: IslandAmbientSlot, left: Bool, inputs: Inputs,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> LiveActivity? {
        let id = left ? leftID : rightID
        let priority = left ? leftPriority : rightPriority
        let tint = Color.white.opacity(0.92)
        switch slot {
        case .none:
            return nil
        case .clock:
            let text = inputs.now.formatted(Date.FormatStyle(
                date: .omitted, time: .shortened, locale: locale, calendar: calendar, timeZone: calendar.timeZone
            ))
            return LiveActivity(
                id: id, kind: .ambient, priority: priority, leading: .symbol("clock"), trailing: .text(text),
                tint: tint, accessibilityLabel: L10n.tr("Saat \(text)")
            )
        case .date:
            let text = inputs.now.formatted(Date.FormatStyle(
                locale: locale, calendar: calendar, timeZone: calendar.timeZone
            ).day().month(.abbreviated))
            return LiveActivity(
                id: id, kind: .ambient, priority: priority, leading: .symbol("calendar"), trailing: .text(text),
                tint: tint, accessibilityLabel: L10n.tr("Tarih \(text)")
            )
        case .nextEvent:
            guard let event = nextEvent(in: inputs.events, now: inputs.now), let start = event.startDate else { return nil }
            let countdown = countdownText(from: inputs.now, to: start)
            return LiveActivity(
                id: id, kind: .ambient, priority: priority, leading: .symbol("calendar.badge.clock"),
                trailing: .twoLine(event.title, countdown), tint: tint,
                accessibilityLabel: L10n.tr("\(event.title), \(countdown) sonra")
            )
        case .battery:
            guard let battery = inputs.battery else { return nil }
            let color: Color = battery.onAC ? .green : (battery.percent <= LiveActivityChargingSource.lowBatteryThreshold ? .orange : tint)
            return LiveActivity(
                id: id, kind: .ambient, priority: priority, leading: .symbol(batterySymbol(battery)),
                trailing: .text("%\(battery.percent)"), tint: color,
                accessibilityLabel: L10n.tr("Pil yüzde \(battery.percent)")
            )
        }
    }

    /// İki kulakçığın içeriği; sol A (öncelik 2), sağ B (öncelik 1).
    static func activities(
        left: IslandAmbientSlot, right: IslandAmbientSlot, inputs: Inputs,
        calendar: Calendar = .current, locale: Locale = .current
    ) -> [LiveActivity] {
        [
            activity(for: left, left: true, inputs: inputs, calendar: calendar, locale: locale),
            activity(for: right, left: false, inputs: inputs, calendar: calendar, locale: locale)
        ].compactMap { $0 }
    }

    /// Yan bilgiler bu ekranda gösterilir mi: açık mı ve kapsam anahtarı izin veriyor mu.
    static func isInScope(preferences: IslandAmbientPreferences, targetHasNotch: Bool) -> Bool {
        preferences.isEnabled && !(preferences.notchlessOnly && targetHasNotch)
    }

    // MARK: Durum

    private let center: LiveActivityCenter
    private let preferences: IslandAmbientPreferences
    private let readCalendar: @Sendable (Date) -> CalendarSnapshot
    private let readBattery: () -> LiveActivityChargingSource.PowerState?
    private let targetHasNotch: @MainActor () -> Bool
    private let now: () -> Date
    private let calendar: Calendar
    private let locale: Locale

    private var events: [CalendarEvent] = []
    private var lastCalendarRead: Date?
    private var battery: LiveActivityChargingSource.PowerState?
    private var tickTask: Task<Void, Never>?
    private var calendarTask: Task<Void, Never>?
    private var powerSource: CFRunLoopSource?
    private var observers: [NSObjectProtocol] = []
    private var workspaceObservers: [NSObjectProtocol] = []
    private var started = false

    init(
        center: LiveActivityCenter,
        preferences: IslandAmbientPreferences = .shared,
        readCalendar: @escaping @Sendable (Date) -> CalendarSnapshot = { now in
            SystemCalendarReader.read(requestPermission: false, lookAheadHours: 12, now: now)
        },
        readBattery: @escaping () -> LiveActivityChargingSource.PowerState? = LiveActivityChargingSource.readSystemState,
        targetHasNotch: @escaping @MainActor () -> Bool = {
            IslandScreenResolver.currentTarget().map { $0.safeAreaInsets.top > 0 } ?? false
        },
        now: @escaping () -> Date = Date.init,
        calendar: Calendar = .current,
        locale: Locale = .current
    ) {
        self.center = center
        self.preferences = preferences
        self.readCalendar = readCalendar
        self.readBattery = readBattery
        self.targetHasNotch = targetHasNotch
        self.now = now
        self.calendar = calendar
        self.locale = locale
    }

    var isActive: Bool { Self.isInScope(preferences: preferences, targetHasNotch: targetHasNotch()) }

    func start() {
        guard !started else { return }
        started = true
        let center = NotificationCenter.default
        let names: [Notification.Name] = [
            IslandAmbientPreferences.didChange, IslandScreenPreferences.didChange,
            NSApplication.didChangeScreenParametersNotification,
            .NSSystemClockDidChange, .NSCalendarDayChanged
        ]
        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        workspaceObservers = [NSWorkspace.didWakeNotification].map { name in
            NSWorkspace.shared.notificationCenter.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.refresh(forceCalendar: true) }
            }
        }
        refresh()
    }

    func stop() {
        started = false
        observers.forEach(NotificationCenter.default.removeObserver)
        workspaceObservers.forEach(NSWorkspace.shared.notificationCenter.removeObserver)
        observers = []
        workspaceObservers = []
        teardown()
    }

    /// Tercihler, ekran ya da saat değişince çağrılır: gerekeni kurar, gerekmeyeni bırakır.
    func refresh(forceCalendar: Bool = false) {
        guard started else { return }
        guard isActive else { teardown(); return }
        let slots = [preferences.left, preferences.right]
        if slots.contains(where: \.needsMinuteTick) { startTicking() } else { stopTicking() }
        if slots.contains(.battery) { startPowerSource() } else { stopPowerSource() }
        if slots.contains(.nextEvent) {
            refreshCalendarIfNeeded(force: forceCalendar)
        } else {
            events = []
            lastCalendarRead = nil
        }
        publish()
    }

    /// Önbellekteki verilerle iki kulakçığı yayımlar; artık gösterilmeyeni bitirir.
    func publish() {
        let inputs = Inputs(now: now(), events: events, battery: battery)
        let next = Self.activities(
            left: preferences.left, right: preferences.right, inputs: inputs, calendar: calendar, locale: locale
        )
        let ids = Set(next.map(\.id))
        for id in [Self.leftID, Self.rightID] where !ids.contains(id) { center.end(id: id) }
        next.forEach(center.post)
    }

    func ingest(_ snapshot: CalendarSnapshot, at date: Date) {
        events = snapshot.status == .available ? snapshot.events : []
        lastCalendarRead = date
        publish()
    }

    // MARK: Zamanlayıcı, takvim, pil

    private func startTicking() {
        guard tickTask == nil else { return }
        tickTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let boundary = Self.nextMinuteBoundary(after: self.now(), calendar: self.calendar)
                try? await Task.sleep(for: .seconds(max(0.05, boundary.timeIntervalSince(self.now())) + 0.05))
                guard !Task.isCancelled else { return }
                self.refresh()
            }
        }
    }

    private func stopTicking() {
        tickTask?.cancel()
        tickTask = nil
    }

    private func refreshCalendarIfNeeded(force: Bool) {
        let current = now()
        if !force, let last = lastCalendarRead, current.timeIntervalSince(last) < Self.calendarRefreshInterval { return }
        guard calendarTask == nil else { return }
        let reader = readCalendar
        calendarTask = Task { @MainActor [weak self] in
            let snapshot = await Task.detached(priority: .utility) { reader(current) }.value
            guard let self else { return }
            self.calendarTask = nil
            guard !Task.isCancelled, self.started else { return }
            self.ingest(snapshot, at: self.now())
        }
    }

    private func startPowerSource() {
        battery = readBattery()
        guard powerSource == nil else { return }
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let owner = Unmanaged<LiveActivityAmbientSource>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated {
                owner.battery = owner.readBattery()
                owner.publish()
            }
        }, context)?.takeRetainedValue() else { return }
        powerSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    }

    private func stopPowerSource() {
        if let powerSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .defaultMode)
            CFRunLoopSourceInvalidate(powerSource)
        }
        powerSource = nil
        battery = nil
    }

    private func teardown() {
        stopTicking()
        stopPowerSource()
        calendarTask?.cancel()
        calendarTask = nil
        events = []
        lastCalendarRead = nil
        center.end(id: Self.leftID)
        center.end(id: Self.rightID)
    }
}
