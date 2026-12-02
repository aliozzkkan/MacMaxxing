import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Medya sekmesinin üstündeki cam anahtar: "Oynatıcı / Uygulama sesleri".
struct IslandMediaPageSwitch: View {
    @ObservedObject var model: IslandModel
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static let segmentWidth: CGFloat = 132

    var body: some View {
        HStack(spacing: 2) {
            ForEach(IslandMediaPage.allCases) { page in
                segment(page)
            }
        }
        .padding(2)
        .background(Capsule().fill(IslandTheme.Surface.fill))
        .overlay(IslandCapsuleOutline(color: IslandTheme.Surface.hairline))
        .frame(height: IslandLayoutMetrics.mediaSwitchHeight)
        .accessibilityElement(children: .contain)
    }

    private func segment(_ page: IslandMediaPage) -> some View {
        let selected = model.mediaPage == page
        return Button {
            model.setMediaPage(page, reduceMotion: reduceMotion)
        } label: {
            Text(verbatim: page.title)
                .islandFont(IslandTheme.Typography.button)
                .foregroundStyle(selected ? IslandTheme.Text.primary : IslandTheme.Text.secondary)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
                .frame(width: Self.segmentWidth, height: IslandLayoutMetrics.mediaSwitchHeight - 4)
                .background {
                    if selected {
                        Capsule()
                            .fill(IslandTheme.Surface.fillStrong)
                            .matchedGeometryEffect(id: "island-media-page-highlight", in: highlight)
                    }
                }
                .islandStateCue(selected, cornerRadius: (IslandLayoutMetrics.mediaSwitchHeight - 4) / 2)
                .contentShape(Capsule())
        }
        .buttonStyle(IslandButtonStyle())
        .accessibilityLabel(page.title)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// Uygulama başına ses: ada içinde kompakt liste. Model `ApplicationAudioMixer` ile paylaşılır;
/// yoklama yalnızca bu sayfa görünürken çalışır (`IslandModel.mixerPollingHook`).
struct IslandMixerPageView: View {
    @ObservedObject var mixer: ApplicationAudioMixer

    private var hasAdjustedApp: Bool { mixer.apps.contains { $0.volume != 1 || !$0.output.isEmpty } }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            noteRow
                .frame(height: IslandLayoutMetrics.mixerNoteHeight)
            if mixer.apps.isEmpty {
                emptyState
                    .frame(maxWidth: .infinity)
                    .frame(height: IslandLayoutMetrics.mixerListHeight)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(spacing: IslandLayoutMetrics.mixerRowGap) {
                        ForEach(mixer.apps) { app in
                            IslandMixerRow(app: app, mixer: mixer)
                                .frame(height: IslandLayoutMetrics.mixerRowHeight)
                        }
                    }
                }
                .frame(height: IslandLayoutMetrics.mixerListHeight)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private var noteRow: some View {
        HStack(spacing: IslandTheme.Spacing.s) {
            if mixer.message.isEmpty {
                Text(verbatim: L10n.tr("Ses ayarlamak sistem ses kaydı izni gerektirir. Ses kaydedilmez. Ayarlar hatırlanır."))
                    .islandFont(IslandTheme.Typography.caption)
                    .foregroundStyle(IslandTheme.Text.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            } else {
                Text(verbatim: mixer.message)
                    .islandFont(IslandTheme.Typography.caption)
                    .foregroundStyle(IslandTheme.Accent.warning)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            Spacer(minLength: 0)
            if mixer.hasRememberedLevels {
                Button { mixer.resetRememberedLevels() } label: {
                    Text(verbatim: L10n.tr("Hatırlanan seviyeleri sıfırla"))
                        .islandFont(IslandTheme.Typography.caption)
                        .foregroundStyle(IslandTheme.Text.secondary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .frame(height: 16)
                        .overlay(IslandCapsuleOutline(color: IslandTheme.Surface.hairline))
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandButtonStyle())
            }
            if hasAdjustedApp {
                Button { mixer.stopAll() } label: {
                    Text(verbatim: L10n.tr("Tümünü normale döndür"))
                        .islandFont(IslandTheme.Typography.caption)
                        .foregroundStyle(IslandTheme.Text.primary)
                        .lineLimit(1)
                        .fixedSize()
                        .padding(.horizontal, 8)
                        .frame(height: 16)
                        .overlay(IslandCapsuleOutline(color: IslandTheme.Surface.outline))
                        .contentShape(Capsule())
                }
                .buttonStyle(IslandButtonStyle())
            }
        }
    }

    private var emptyState: some View {
        IslandEmptyState(
            symbol: "speaker.slash",
            title: L10n.tr("Ses bağlantısı olan uygulama bulunamadı. Bir uygulamada ses oynatın.")
        )
    }
}

private struct IslandMixerRow: View {
    let app: MixerApplication
    @ObservedObject var mixer: ApplicationAudioMixer
    @Environment(\.widgetPanelIsLight) private var panelIsLight

    var body: some View {
        HStack(spacing: IslandTheme.Spacing.m) {
            icon
            VStack(alignment: .leading, spacing: 0) {
                Text(verbatim: app.name)
                    .islandFont(IslandTheme.Typography.bodyStrong)
                    .foregroundStyle(IslandTheme.Text.primary)
                    .lineLimit(1)
                if MixerGain.isBoosted(app.volume) {
                    Text(verbatim: L10n.tr("yükseltildi"))
                        .islandFont(IslandTheme.Typography.caption)
                        .foregroundStyle(IslandTheme.Accent.warning)
                        .lineLimit(1)
                }
            }
            .frame(width: 140, alignment: .leading)
            Button { mixer.set(app.id, volume: app.volume == 0 ? 1 : 0) } label: {
                Image(systemName: app.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .islandFont(IslandTheme.Typography.bodyStrong)
                    .foregroundStyle(app.volume == 0 ? IslandTheme.Text.tertiary : IslandTheme.Text.primary)
                    .frame(width: 26, height: 26)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IslandButtonStyle())
            .accessibilityLabel(L10n.tr("Sesi aç / kapat"))
            .help(L10n.tr("Sesi aç / kapat"))
            IslandProgressBar(fraction: app.volume / MixerGain.maximum,
                              tint: MixerGain.isBoosted(app.volume) ? IslandTheme.Accent.warning : WidgetInk.color(0.95, isLight: panelIsLight),
                              valueText: "\(Int((app.volume * 100).rounded())) %") { value in
                mixer.set(app.id, volume: MixerGain.snap(value * MixerGain.maximum))
            } onCommit: { value in
                mixer.set(app.id, volume: MixerGain.snap(value * MixerGain.maximum))
            }
            .overlay {
                // 100 % işareti: çubuğun tam ortası.
                Rectangle()
                    .fill(IslandTheme.Text.tertiary)
                    .frame(width: 1, height: 10)
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
            }
            .accessibilityLabel(app.name + L10n.tr(" ses seviyesi"))
            .accessibilitySortPriority(1)
            Text(verbatim: "\(Int((app.volume * 100).rounded())) %")
                .islandFont(IslandTheme.Typography.time)
                .foregroundStyle(IslandTheme.Text.secondary)
                .frame(width: 42, alignment: .trailing)
        }
        .padding(.horizontal, IslandTheme.Spacing.m)
        .background(RoundedRectangle(cornerRadius: IslandTheme.Radius.control, style: .continuous).fill(IslandTheme.Surface.fill))
    }

    @ViewBuilder
    private var icon: some View {
        if let image = IslandMixerIcons.icon(forBundleIdentifier: app.id) {
            Image(nsImage: image)
                .resizable()
                .interpolation(.high)
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
        } else {
            Image(systemName: "app.dashed")
                .islandFont(IslandTheme.Typography.symbolSmall)
                .foregroundStyle(IslandTheme.Text.tertiary)
                .frame(width: 26, height: 26)
                .accessibilityHidden(true)
        }
    }
}

/// Uygulama simgeleri; her çizimde disk aramasını önlemek için önbelleğe alınır.
@MainActor
enum IslandMixerIcons {
    private static let cache: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        return cache
    }()

    static func icon(forBundleIdentifier identifier: String) -> NSImage? {
        if let cached = cache.object(forKey: identifier as NSString) { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: identifier) else { return nil }
        let image = NSWorkspace.shared.icon(forFile: url.path)
        cache.setObject(image, forKey: identifier as NSString)
        return image
    }
}
