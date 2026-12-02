import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Tek satırlık hızlı ekleme alanı. Başlık satırının yerini alır; böylece karonun yüksekliği değişmez.
struct IslandQuickAddField: View {
    @ObservedObject var quickAdd: QuickAddModel
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "plus")
                .islandFont(IslandTheme.Typography.badge)
                .foregroundStyle(IslandTheme.Text.secondary)
            TextField(
                "", text: $quickAdd.text,
                prompt: Text(verbatim: L10n.tr("Yarın 15:00 toplantı…")).foregroundStyle(IslandTheme.Text.tertiary)
            )
            .textFieldStyle(.plain)
            .font(.system(size: 11.5, weight: .medium, design: .rounded))
            .foregroundStyle(IslandTheme.Text.primary)
            .focused($focused)
            .onSubmit { quickAdd.submit() }
            .onExitCommand { quickAdd.escape() }
            .accessibilityLabel(Text(verbatim: L10n.tr("Hızlı ekle")))
            Button(action: { quickAdd.collapse() }) {
                Image(systemName: "xmark")
                    .font(.system(size: 8.5, weight: .bold))
                    .foregroundStyle(IslandTheme.Text.secondary)
                    .frame(width: 16, height: 16)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IslandPressStyle())
            .accessibilityLabel(Text(verbatim: L10n.tr("Kapat")))
        }
        .padding(.leading, 8)
        .padding(.trailing, 4)
        .frame(height: IslandLayoutMetrics.calendarHeaderHeight)
        .background(Capsule().fill(IslandTheme.Surface.fill))
        .overlay(IslandCapsuleOutline(color: focused ? IslandTheme.Text.secondary : IslandTheme.Surface.outline))
        .background(IslandKeyWindowRequester())
        .onAppear { DispatchQueue.main.async { focused = true } }
    }
}

/// Anlık önizleme çipi ya da kayıt sonucu. Altındaki içeriğin üstüne biner; yerleşimi değiştirmez.
struct IslandQuickAddChip: View {
    var entry: QuickEntry?
    var feedback: QuickAddModel.Feedback?
    var now: Date
    var calendar: Calendar
    var locale: Locale
    /// Çipin kaplayabileceği yükseklik (altındaki içerik alanı).
    var available: CGFloat

    private static let eventTint = IslandTheme.Accent.destructive
    private static let reminderTint = Color(red: 1.0, green: 0.62, blue: 0.04)
    private static let okTint = Color(red: 0.19, green: 0.62, blue: 0.36)
    private static let errorTint = Color(red: 1.0, green: 0.42, blue: 0.38)

    private var twoLines: Bool { available >= 34 }

    var body: some View {
        content
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .frame(height: min(available, twoLines ? 38 : IslandLayoutMetrics.calendarQuietHeight))
            .background(RoundedRectangle(cornerRadius: IslandTheme.Radius.control, style: .continuous).fill(WidgetInk.fg(0.12)))
            .overlay(
                RoundedRectangle(cornerRadius: IslandTheme.Radius.control, style: .continuous)
                    .strokeBorder(IslandTheme.Surface.hairline, lineWidth: 0.75)
            )
            .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private var content: some View {
        switch feedback {
        case .saved(let text):
            line(symbol: "checkmark.circle.fill", tint: Self.okTint, title: text, detail: nil)
        case .failed(let text):
            line(symbol: "exclamationmark.triangle.fill", tint: Self.errorTint, title: text, detail: nil)
        case nil:
            if let entry {
                line(
                    symbol: QuickEntryPresentation.symbol(entry.kind),
                    tint: entry.kind == .event ? Self.eventTint : Self.reminderTint,
                    title: entry.title,
                    detail: QuickEntryPresentation.detailText(entry, now: now, calendar: calendar, locale: locale)
                )
            }
        }
    }

    @ViewBuilder
    private func line(symbol: String, tint: Color, title: String, detail: String?) -> some View {
        if twoLines {
            HStack(spacing: 7) {
                Image(systemName: symbol)
                    .islandFont(IslandTheme.Typography.headline)
                    .foregroundStyle(tint)
                    .frame(width: 16)
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: title)
                        .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                        .foregroundStyle(IslandTheme.Text.primary)
                        .lineLimit(1)
                    if let detail, !detail.isEmpty {
                        Text(verbatim: detail)
                            .islandFont(IslandTheme.Typography.micro.digits)
                            .foregroundStyle(IslandTheme.Text.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
        } else {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .islandFont(IslandTheme.Typography.captionStrong)
                    .foregroundStyle(tint)
                Text(verbatim: title)
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(IslandTheme.Text.primary)
                    .lineLimit(1)
                    .layoutPriority(0)
                Spacer(minLength: 2)
                if let detail, !detail.isEmpty {
                    Text(verbatim: detail)
                        .font(.system(size: 9.5, weight: .medium, design: .rounded).monospacedDigit())
                        .foregroundStyle(IslandTheme.Text.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                        .layoutPriority(1)
                }
            }
        }
    }
}

/// Çentik paneli etkinleştirilmeden klavye odağı alabilsin diye penceresini anahtar pencere yapar
/// (panel `canBecomeKey` döndürür; `nonactivatingPanel` uygulamayı öne getirmez).
struct IslandKeyWindowRequester: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { RequesterView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class RequesterView: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            guard let window, window.canBecomeKey, !window.isKeyWindow else { return }
            DispatchQueue.main.async { [weak window] in window?.makeKey() }
        }
    }
}
