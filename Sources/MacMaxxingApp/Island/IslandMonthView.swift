import MacMaxxingWidgetFoundation
import AppKit
import MacMaxxingCore
import SwiftUI

enum IslandCalendarMode: Equatable, Sendable {
    case list
    case month
}

struct IslandMonthCell: Equatable, Identifiable {
    let date: Date
    let day: Int
    let isInMonth: Bool
    let isToday: Bool
    let isSelected: Bool
    let hasEvents: Bool

    var id: Date { date }
}

/// Ay ızgarasının saf mantığı: hafta başlangıcı uygulama dilinin yerel ayarından gelir.
enum IslandMonthGrid {
    /// Uygulama dilinin yerel ayarını ve o yerelin hafta başlangıcını kullanan takvim.
    static func calendar(locale: Locale = L10n.currentLocale, base: Calendar = .current) -> Calendar {
        var calendar = base
        calendar.locale = locale
        calendar.firstWeekday = locale.calendar.firstWeekday
        return calendar
    }

    /// Hafta başlangıcından başlayan tek harfli gün adları.
    static func weekdayLetters(calendar: Calendar) -> [String] {
        let symbols = calendar.veryShortStandaloneWeekdaySymbols
        guard symbols.count == 7 else { return [] }
        let shift = calendar.firstWeekday - 1
        return (0..<7).map { symbols[($0 + shift) % 7] }
    }

    static func monthStart(_ date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .month, for: date)?.start ?? calendar.startOfDay(for: date)
    }

    static func shift(month: Date, by months: Int, calendar: Calendar) -> Date {
        calendar.date(byAdding: .month, value: months, to: monthStart(month, calendar: calendar)) ?? month
    }

    /// Izgaranın ilk günü ve (hariç) son günü; her zaman 6 hafta.
    static func gridRange(month: Date, calendar: Calendar) -> (start: Date, end: Date) {
        let first = monthStart(month, calendar: calendar)
        let weekday = calendar.component(.weekday, from: first)
        let lead = (weekday - calendar.firstWeekday + 7) % 7
        let start = calendar.date(byAdding: .day, value: -lead, to: first) ?? first
        let end = calendar.date(byAdding: .day, value: 7 * IslandLayoutMetrics.calendarMonthRows, to: start) ?? start
        return (start, end)
    }

    static func overlaps(_ event: CalendarEvent, dayStart: Date, dayEnd: Date) -> Bool {
        guard let start = event.startDate else { return false }
        let end = max(event.endDate ?? start, start.addingTimeInterval(1))
        return start < dayEnd && end > dayStart
    }

    static func weeks(
        month: Date, today: Date, selected: Date?, events: [CalendarEvent], calendar: Calendar
    ) -> [[IslandMonthCell]] {
        let range = gridRange(month: month, calendar: calendar)
        let monthID = calendar.dateComponents([.year, .month], from: month)
        var weeks: [[IslandMonthCell]] = []
        var day = range.start
        for _ in 0..<IslandLayoutMetrics.calendarMonthRows {
            var row: [IslandMonthCell] = []
            for _ in 0..<7 {
                let next = calendar.date(byAdding: .day, value: 1, to: day) ?? day
                row.append(IslandMonthCell(
                    date: day,
                    day: calendar.component(.day, from: day),
                    isInMonth: calendar.dateComponents([.year, .month], from: day) == monthID,
                    isToday: calendar.isDate(day, inSameDayAs: today),
                    isSelected: selected.map { calendar.isDate(day, inSameDayAs: $0) } ?? false,
                    hasEvents: events.contains { overlaps($0, dayStart: day, dayEnd: next) }
                ))
                day = next
            }
            weeks.append(row)
        }
        return weeks
    }

    /// Seçilen günün etkinlikleri (başlangıca göre sıralı).
    static func entries(
        on day: Date, events: [CalendarEvent], now: Date, calendar: Calendar
    ) -> [IslandCalendarEntry] {
        let start = calendar.startOfDay(for: day)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        let formatter = DateFormatter()
        formatter.locale = calendar.locale ?? L10n.currentLocale
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return events
            .filter { overlaps($0, dayStart: start, dayEnd: end) }
            .sorted { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }
            .prefix(8).enumerated()
            .map { IslandCalendarEntry(event: $1, index: $0, now: now, formatter: formatter) }
    }
}

extension IslandCalendarEntry {
    init(event: CalendarEvent, index: Int, now: Date, formatter: DateFormatter) {
        let text: String
        if let start = event.startDate, let end = event.endDate {
            text = "\(formatter.string(from: start)) – \(formatter.string(from: end))"
        } else {
            text = event.timeRange
        }
        self.init(
            id: index, title: event.title, timeText: text, colorHex: event.calendarColorHex,
            isOngoing: (event.startDate ?? .distantFuture) <= now && (event.endDate ?? .distantPast) > now,
            startDate: event.startDate, endDate: event.endDate, meetingURL: event.meetingURL
        )
    }

    /// Şimdi katılınabilir toplantı bağlantısı (başlamasına ≤ 10 dk veya sürüyor).
    func joinURL(now: Date) -> URL? {
        MeetingURLDetector.joinURL(meetingURL: meetingURL, start: startDate, end: endDate, now: now)
    }
}

// MARK: Model: gezinti

@MainActor
extension IslandModel {
    var calendarGrid: Calendar { IslandMonthGrid.calendar() }

    /// Listede gösterilen satırlar: bugün ya da seçili günün etkinlikleri.
    var displayedCalendarEntries: [IslandCalendarEntry] {
        guard let day = selectedDay else { return calendar.entries }
        return IslandMonthGrid.entries(on: day, events: monthEvents, now: Date(), calendar: calendarGrid)
    }

    func resetCalendarBrowsing() {
        calendarMode = .list
        selectedDay = nil
        visibleMonth = Date()
        monthReadKey = nil
        monthEvents = []
    }

    func toggleCalendarMode() {
        let next: IslandCalendarMode = calendarMode == .list ? .month : .list
        if next == .month { visibleMonth = selectedDay ?? Date() }
        withAnimation(IslandMotion.tabSpring) { calendarMode = next }
        Task { await refreshCalendarMonth(force: true) }
    }

    func shiftVisibleMonth(by months: Int) {
        visibleMonth = IslandMonthGrid.shift(month: visibleMonth, by: months, calendar: calendarGrid)
        Task { await refreshCalendarMonth(force: true) }
    }

    func selectCalendarDay(_ day: Date) {
        let cal = calendarGrid
        withAnimation(IslandMotion.tabSpring) {
            selectedDay = cal.isDateInToday(day) ? nil : day
            calendarMode = .list
        }
        Task { await refreshCalendarMonth(force: true) }
    }

    func showCalendarToday() {
        withAnimation(IslandMotion.tabSpring) { selectedDay = nil }
        visibleMonth = Date()
    }

    /// Ay (veya seçili gün) görünürken aralığı okur. Panel gizliyken çağrılmaz; izin istemez.
    func refreshCalendarMonth(now: Date = Date(), force: Bool = false) async {
        guard calendarMode == .month || selectedDay != nil, calendar.status == .available else { return }
        let cal = calendarGrid
        let anchor = calendarMode == .month ? visibleMonth : (selectedDay ?? visibleMonth)
        let key = IslandMonthGrid.monthStart(anchor, calendar: cal)
        if !force, key == monthReadKey, now.timeIntervalSince(lastMonthRead) < Self.calendarPollInterval { return }
        let range = IslandMonthGrid.gridRange(month: key, calendar: cal)
        lastMonthRead = now
        monthReadKey = key
        let source = dataSource
        let snapshot = await Task.detached(priority: .utility) {
            source.readCalendarRange(range.start, range.end)
        }.value
        guard !Task.isCancelled, snapshot.status == .available, monthReadKey == key else { return }
        monthEvents = snapshot.meetingEvents
    }
}

// MARK: Görünüm

struct IslandMonthGridView: View {
    let weeks: [[IslandMonthCell]]
    let weekdayLetters: [String]
    var onSelect: (Date) -> Void = { _ in }

    private static let red = Color(red: 1.0, green: 0.27, blue: 0.23)

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                ForEach(Array(weekdayLetters.enumerated()), id: \.offset) { _, letter in
                    Text(verbatim: letter)
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(IslandTheme.Text.tertiary)
                        .frame(maxWidth: .infinity)
                }
            }
            .frame(height: IslandLayoutMetrics.calendarMonthWeekdayHeight)
            .accessibilityHidden(true)

            ForEach(Array(weeks.enumerated()), id: \.offset) { _, week in
                HStack(spacing: 0) {
                    ForEach(week) { cell in dayCell(cell) }
                }
                .frame(height: IslandLayoutMetrics.calendarMonthRowHeight)
            }
        }
    }

    private func dayCell(_ cell: IslandMonthCell) -> some View {
        Button(action: { onSelect(cell.date) }) {
            ZStack {
                if cell.isToday {
                    Circle().fill(Self.red).frame(width: 14, height: 14)
                } else if cell.isSelected {
                    Circle().strokeBorder(IslandTheme.Surface.outline, lineWidth: 1).frame(width: 14, height: 14)
                }
                Text(verbatim: "\(cell.day)")
                    .font(.system(size: 9.5, weight: cell.isToday ? .bold : .medium).monospacedDigit())
                    .foregroundStyle(cell.isToday ? AnyShapeStyle(Color.white) : (cell.isInMonth ? AnyShapeStyle(IslandTheme.Text.primary) : AnyShapeStyle(WidgetInk.fg(0.22))))
                if cell.hasEvents {
                    Circle()
                        .fill(cell.isToday ? Color.white : Self.red)
                        .frame(width: 2.5, height: 2.5)
                        .opacity(cell.isInMonth ? 1 : 0.4)
                        .offset(y: 6.5)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
        .accessibilityLabel(Text(cell.date, format: .dateTime.day().month(.wide).locale(L10n.currentLocale)))
        .accessibilityValue(Text(verbatim: cell.hasEvents ? L10n.tr("Etkinlik var") : ""))
    }
}

/// Fare tekerleği / iki parmak kaydırma ile ay değiştirir. Tıklamaları engellemez:
/// olayı yerel izleyiciyle yakalar.
struct IslandScrollMonthChanger: NSViewRepresentable {
    var onStep: (Int) -> Void

    func makeNSView(context: Context) -> NSView {
        let view = ProbeView()
        context.coordinator.attach(to: view)
        return view
    }

    func updateNSView(_ nsView: NSView, context: Context) { context.coordinator.onStep = onStep }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) { coordinator.detach() }

    func makeCoordinator() -> Coordinator { Coordinator(onStep: onStep) }

    private final class ProbeView: NSView {
        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }

    @MainActor
    final class Coordinator {
        var onStep: (Int) -> Void
        private var monitor: Any?
        private weak var view: NSView?
        private var accumulated: CGFloat = 0
        private var lastStep = Date.distantPast

        init(onStep: @escaping (Int) -> Void) { self.onStep = onStep }

        func attach(to view: NSView) {
            self.view = view
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                self?.handle(event)
                return event
            }
        }

        func detach() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }

        private func handle(_ event: NSEvent) {
            guard let view, let window = view.window, event.window === window else { return }
            let point = view.convert(event.locationInWindow, from: nil)
            guard view.bounds.contains(point) else { return }
            let delta = abs(event.scrollingDeltaY) >= abs(event.scrollingDeltaX) ? event.scrollingDeltaY : -event.scrollingDeltaX
            accumulated += delta
            guard abs(accumulated) > 14, Date().timeIntervalSince(lastStep) > 0.3 else { return }
            lastStep = Date()
            // Aşağı kaydır: sonraki ay.
            onStep(accumulated < 0 ? 1 : -1)
            accumulated = 0
        }
    }
}
