import MacMaxxingWidgetFoundation
import AppKit
import MacMaxxingCore
import SwiftUI

extension Color {
    /// "RRGGBB" biçimli takvim rengi.
    init?(islandHex hex: String?) {
        guard let hex, hex.count == 6, let value = UInt32(hex, radix: 16) else { return nil }
        self.init(
            red: Double((value >> 16) & 0xFF) / 255,
            green: Double((value >> 8) & 0xFF) / 255,
            blue: Double(value & 0xFF) / 255
        )
    }
}

/// Ana sekmenin sağ tarafı: gün başlığı, bugünün (ya da seçili günün) etkinlikleri ve ay görünümü.
/// Dar genişlikte liste ile ay aynı yerde durur; başlıktaki düğme ikisi arasında geçiş yapar.
struct IslandCalendarView: View {
    @ObservedObject var model: IslandModel
    var now: Date = Date()
    @StateObject private var quickAdd: QuickAddModel

    init(model: IslandModel, now: Date = Date(), quickAdd: QuickAddModel? = nil) {
        self.model = model
        self.now = now
        _quickAdd = StateObject(wrappedValue: quickAdd ?? QuickAddModel())
    }

    private static let dayRed = Color(red: 1.0, green: 0.27, blue: 0.23)

    private var isMonth: Bool { model.calendarMode == .month && model.calendar.status == .available }

    var body: some View {
        let preview = quickAdd.isExpanded ? quickAdd.entry(now: now, calendar: model.calendarGrid) : nil
        let showsChip = quickAdd.feedback != nil || preview != nil
        VStack(alignment: .leading, spacing: IslandLayoutMetrics.calendarHeaderGap) {
            if quickAdd.isExpanded {
                IslandQuickAddField(quickAdd: quickAdd)
            } else {
                header
            }
            content
                .opacity(showsChip ? 0.05 : 1)
                .overlay(alignment: .top) {
                    if showsChip {
                        GeometryReader { proxy in
                            IslandQuickAddChip(
                                entry: preview, feedback: quickAdd.feedback, now: now,
                                calendar: model.calendarGrid, locale: L10n.currentLocale,
                                available: proxy.size.height
                            )
                        }
                    }
                }
        }
        .onAppear { quickAdd.onSaved = { [weak model] in Task { @MainActor in await model?.refreshCalendarAfterEdit() } } }
    }

    // MARK: Başlık

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            headerRow(compact: false)
            headerRow(compact: true)
        }
        .frame(height: IslandLayoutMetrics.calendarHeaderHeight)
    }

    private func headerRow(compact: Bool) -> some View {
        HStack(spacing: 4) {
            if isMonth { monthTitle(compact: compact) } else { dayTitle }
            Spacer(minLength: 0)
            if isMonth {
                iconButton("chevron.left", label: L10n.tr("Önceki ay")) { model.shiftVisibleMonth(by: -1) }
                iconButton("chevron.right", label: L10n.tr("Sonraki ay")) { model.shiftVisibleMonth(by: 1) }
            } else if model.selectedDay != nil, compact {
                iconButton("arrow.uturn.backward", label: L10n.tr("Bugün")) { model.showCalendarToday() }
            } else if model.selectedDay != nil {
                Button(action: { model.showCalendarToday() }) {
                    Text(verbatim: L10n.tr("Bugün"))
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(IslandTheme.Text.secondary)
                        .padding(.horizontal, 7)
                        .frame(height: 18)
                        .overlay(IslandCapsuleOutline(color: IslandTheme.Surface.outline))
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandPressStyle())
            }
            if model.calendar.status == .available {
                iconButton(
                    isMonth ? "list.bullet" : "calendar",
                    label: isMonth ? L10n.tr("Liste görünümü") : L10n.tr("Ay görünümü")
                ) { model.toggleCalendarMode() }
            }
            iconButton("plus", label: L10n.tr("Hızlı ekle")) { quickAdd.expand() }
        }
    }

    private var dayTitle: some View {
        let locale = L10n.currentLocale
        let day = model.selectedDay ?? now
        let weekday = day.formatted(.dateTime.weekday(.abbreviated).locale(locale)).uppercased(with: locale)
            .trimmingCharacters(in: CharacterSet(charactersIn: "."))
        let number = day.formatted(.dateTime.day().locale(locale))
        return HStack(spacing: 6) {
            Text(verbatim: weekday).foregroundStyle(Self.dayRed)
            Text(verbatim: number).foregroundStyle(IslandTheme.Text.primary)
        }
        .font(.system(size: 14, weight: .bold, design: .rounded))
        .accessibilityElement(children: .combine)
    }

    private func monthTitle(compact: Bool) -> some View {
        let locale = L10n.currentLocale
        let text = compact
            ? model.visibleMonth.formatted(.dateTime.month(.abbreviated).year(.twoDigits).locale(locale))
            : model.visibleMonth.formatted(.dateTime.month(.wide).year().locale(locale))
        return Text(verbatim: text)
            .font(.system(size: 13, weight: .bold, design: .rounded))
            .foregroundStyle(IslandTheme.Text.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.8)
    }

    private func iconButton(_ symbol: String, label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(IslandTheme.Text.secondary)
                .frame(width: 20, height: 20)
                .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
        .accessibilityLabel(Text(verbatim: label))
    }

    // MARK: İçerik

    @ViewBuilder
    private var content: some View {
        let state = model.calendar
        switch state.status {
        case .needsPermission:
            permissionRow
        case .unavailable:
            quietRow(symbol: "calendar.badge.exclamationmark", text: L10n.tr("Takvim kullanılamıyor"))
        case .available:
            if isMonth {
                monthGrid
            } else {
                list(model.displayedCalendarEntries, isLoading: state.isLoading)
            }
        }
    }

    private var monthGrid: some View {
        let cal = model.calendarGrid
        return IslandMonthGridView(
            weeks: IslandMonthGrid.weeks(
                month: model.visibleMonth, today: now, selected: model.selectedDay,
                events: model.monthEvents, calendar: cal
            ),
            weekdayLetters: IslandMonthGrid.weekdayLetters(calendar: cal),
            onSelect: { model.selectCalendarDay($0) }
        )
        .background(IslandScrollMonthChanger { model.shiftVisibleMonth(by: $0) })
    }

    @ViewBuilder
    private func list(_ entries: [IslandCalendarEntry], isLoading: Bool) -> some View {
        if entries.isEmpty {
            if !isLoading {
                quietRow(
                    symbol: "calendar",
                    text: model.selectedDay == nil ? L10n.tr("Bugün etkinlik yok") : L10n.tr("Etkinlik yok")
                )
            }
        } else if entries.count > 3 {
            ScrollView(.vertical, showsIndicators: false) { rows(entries) }
                .frame(height: IslandLayoutMetrics.calendarHeight(.list(rows: 3))
                    - IslandLayoutMetrics.calendarHeaderHeight - IslandLayoutMetrics.calendarHeaderGap)
        } else {
            rows(entries)
        }
    }

    private func rows(_ entries: [IslandCalendarEntry]) -> some View {
        VStack(spacing: IslandLayoutMetrics.calendarRowGap) {
            ForEach(entries) { entryRow($0) }
        }
    }

    private func entryRow(_ entry: IslandCalendarEntry) -> some View {
        let color = Color(islandHex: entry.colorHex) ?? Self.dayRed
        let joinURL = entry.joinURL(now: now)
        return HStack(spacing: 9) {
            Capsule()
                .fill(color)
                .frame(width: 3.5, height: 22)
            VStack(alignment: .leading, spacing: 1) {
                Text(verbatim: entry.title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(IslandTheme.Text.primary)
                    .lineLimit(1)
                Text(verbatim: entry.timeText)
                    .font(.system(size: 10, weight: .medium, design: .rounded).monospacedDigit())
                    .foregroundStyle(entry.isOngoing ? WidgetInk.fg(0.78) : IslandTheme.Text.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            if let joinURL { joinButton(joinURL, title: entry.title) }
        }
        .padding(.leading, 9)
        .padding(.trailing, joinURL == nil ? 10 : 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: IslandLayoutMetrics.calendarRowHeight)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(WidgetInk.fg(entry.isOngoing ? 0.10 : 0.06))
        )
        .accessibilityElement(children: .contain)
    }

    private func joinButton(_ url: URL, title: String) -> some View {
        Button(action: { NSWorkspace.shared.open(url) }) {
            Text(verbatim: L10n.tr("Katıl"))
                .font(.system(size: 10.5, weight: .bold))
                .foregroundStyle(.white)
                .padding(.horizontal, 9)
                .frame(height: 20)
                .background(Capsule().fill(Color(red: 0.19, green: 0.62, blue: 0.36)))
                .contentShape(Capsule())
        }
        .buttonStyle(IslandPressStyle())
        .accessibilityLabel(Text(verbatim: L10n.tr("\(title) toplantısına katıl")))
    }

    private func quietRow(symbol: String, text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .medium))
            Text(verbatim: text)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .lineLimit(2)
        }
        .foregroundStyle(IslandTheme.Text.tertiary)
        .frame(height: IslandLayoutMetrics.calendarQuietHeight, alignment: .leading)
    }

    private var permissionRow: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Image(systemName: "calendar")
                    .font(.system(size: 13, weight: .medium))
                Text(verbatim: L10n.tr("Takvim erişimi kapalı"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .lineLimit(2)
            }
            .foregroundStyle(IslandTheme.Text.tertiary)

            Button(action: { model.requestCalendarAccess() }) {
                Text(verbatim: L10n.tr("Takvime erişim ver"))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(WidgetInk.fg(0.88))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 6)
                    .overlay(IslandCapsuleOutline(color: WidgetInk.fg(0.22)))
                    .contentShape(Capsule())
            }
            .buttonStyle(IslandPressStyle())
        }
        .frame(height: IslandLayoutMetrics.calendarPermissionHeight, alignment: .top)
    }
}
