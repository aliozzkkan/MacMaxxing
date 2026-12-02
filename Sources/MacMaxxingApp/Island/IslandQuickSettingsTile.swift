import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Yerleşik karoların ortak yüzeyi: paket karoları gibi yuvarlak, ince çerçeveli cam dolgu.
struct IslandTileSurface: ViewModifier {
    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: IslandTheme.Radius.card, style: .continuous)
        content
            .background(shape.fill(IslandTheme.Surface.fill))
            .overlay(shape.strokeBorder(IslandTheme.Surface.hairline, lineWidth: 0.75))
            .clipShape(shape)
    }
}

extension View {
    func islandTileSurface() -> some View { modifier(IslandTileSurface()) }
}

/// Hızlı ayarlar karosu: Wi-Fi, Bluetooth, Karanlık Mod, Odak. Küçükte 2x2, geniş'te tek sıra.
struct IslandQuickSettingsTile: View {
    let size: IslandHomeSize
    let width: CGFloat
    let height: CGFloat

    @StateObject private var model: QuickSettingsModel

    init(size: IslandHomeSize, width: CGFloat, height: CGFloat, service: (any QuickSettingsService)? = nil) {
        self.size = size
        self.width = width
        self.height = height
        _model = StateObject(wrappedValue: QuickSettingsModel(service: service ?? SystemQuickSettingsService()))
    }

    private let kinds = QuickSettingKind.allCases

    var body: some View {
        Group {
            if size == .wide {
                HStack(spacing: 6) { ForEach(kinds, id: \.self) { button($0, compact: false) } }
            } else {
                grid
            }
        }
        .padding(8)
        .frame(width: width, height: height)
        .islandTileSurface()
        .onAppear { model.refresh() }
        .overlay(alignment: .bottom) { noticeView }
    }

    private var grid: some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) { button(.wifi, compact: true); button(.bluetooth, compact: true) }
            HStack(spacing: 4) { button(.darkMode, compact: true); button(.focus, compact: true) }
        }
    }

    @ViewBuilder
    private var noticeView: some View {
        if let notice = model.notice {
            Text(verbatim: notice)
                .islandFont(IslandTheme.Typography.caption)
                .foregroundStyle(IslandTheme.Text.secondary)
                .lineLimit(1)
                .padding(.bottom, 2)
        }
    }

    private func button(_ kind: QuickSettingKind, compact: Bool) -> some View {
        let on = model.isOn(kind)
        let enabled = model.isEnabled(kind)
        let diameter: CGFloat = compact ? 38 : 46
        return Button(action: { model.tap(kind) }) {
            VStack(spacing: 3) {
                ZStack {
                    Circle().fill(on ? WidgetInk.fg(0.94) : IslandTheme.Surface.fillStrong)
                    Image(systemName: QuickSettingsLabels.symbol(kind, on: on))
                        .font(.system(size: compact ? 14 : 17, weight: .semibold))
                        .foregroundStyle(symbolColor(on: on))
                }
                .frame(width: diameter, height: diameter)
                .islandStateCue(on, cornerRadius: diameter / 2)
                Text(verbatim: QuickSettingsLabels.title(kind))
                    .islandFont(IslandTheme.Typography.caption)
                    .foregroundStyle(IslandTheme.Text.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                if let sub = QuickSettingsLabels.subtitle(kind, state: model.state) {
                    Text(verbatim: sub)
                        .islandFont(IslandTheme.Typography.badgeRegular)
                        .foregroundStyle(IslandTheme.Text.tertiary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(IslandPressStyle())
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.4)
        .help(QuickSettingsLabels.help(kind, state: model.state))
        .accessibilityLabel(Text(verbatim: QuickSettingsLabels.title(kind)))
        .accessibilityValue(Text(verbatim: QuickSettingsLabels.subtitle(kind, state: model.state) ?? ""))
    }

    @Environment(\.widgetPanelIsLight) private var panelIsLight

    private func symbolColor(on: Bool) -> AnyShapeStyle {
        guard on else { return AnyShapeStyle(IslandTheme.Text.primary) }
        return AnyShapeStyle(panelIsLight ? Color.white.opacity(0.96) : Color.black.opacity(0.88))
    }
}
