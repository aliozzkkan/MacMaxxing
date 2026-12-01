import AppKit
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import SwiftUI

struct WidgetDetailMediaActions {
    var playPause: () -> Void = {}
    var next: () -> Void = {}
    var previous: () -> Void = {}
    var skipBackward: () -> Void = {}
    var skipForward: () -> Void = {}
    var openSource: () -> Void = {}
}

/// Şimdi Çalıyor detayı: kapak, parça kimliği, ölçülen çalma konumu ve
/// oynatma kontrolleri tek ekranda.
struct NowPlayingDetailView: View {
    /// Paketin başlığı ve simgesi (ana makine paket sunumundan verir).
    var title = L10n.tr("Medya")
    var symbol = "music.note"
    /// `media.nowPlaying` yeteneğinin son okuması; `nil` ya da kullanılamaz durum "Çalan medya yok" gösterir.
    let snapshot: NowPlayingSnapshot?
    let actions: WidgetDetailMediaActions
    let onClose: () -> Void

    private let accent = Color.pink

    private var media: NowPlayingSnapshot? {
        guard let snapshot, snapshot.state != .unavailable else { return nil }
        return snapshot
    }
    private var isPlaying: Bool { media?.state == .playing }
    private var trackTitle: String { media?.title ?? L10n.tr("Parça yok") }
    private var artistText: String { media?.artist ?? L10n.tr("Bilinmiyor") }
    private var playPauseSystemImageName: String { isPlaying ? "pause.fill" : "play.fill" }

    private var progress: Double? {
        guard let elapsed = media?.elapsedTime, let duration = media?.duration, duration > 0 else { return nil }
        return min(max(elapsed / duration, 0), 1)
    }

    private var remainingText: String? {
        guard let elapsed = media?.elapsedTime, let duration = media?.duration, duration > 0 else { return nil }
        return Self.clock(max(duration - elapsed, 0))
    }

    private var appName: String { media?.appName ?? L10n.tr("Medya") }

    private var statusTitle: String {
        switch media?.state {
        case .playing: return L10n.tr("Çalıyor")
        case .paused: return L10n.tr("Duraklatıldı")
        default: return L10n.tr("Bekleniyor")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WidgetDetailHeader(
                icon: symbol,
                title: title,
                subtitle: media == nil ? L10n.tr("Sistem medya oturumu") : L10n.tr("\(appName) üzerinden"),
                statusTitle: statusTitle,
                statusIcon: isPlaying ? "waveform" : "pause.fill",
                tint: accent,
                onClose: onClose
            )

            if let media {
                WidgetDetailInsight(
                    icon: isPlaying ? "play.circle.fill" : "pause.circle.fill",
                    title: isPlaying ? L10n.tr("\(appName) şu anda çalıyor") : L10n.tr("\(appName) duraklatıldı"),
                    detail: [artistText, media.albumTitle].compactMap { $0?.isEmpty == false ? $0 : nil }.joined(separator: " · "),
                    tint: accent,
                    metricLabel: remainingText == nil ? nil : L10n.tr("Kalan"),
                    metricValue: remainingText
                )

                WidgetDetailTwoColumn(leadingWidth: 196) {
                    artwork(media)
                } trailing: {
                    playbackPanel(media)
                }
            } else {
                WidgetDetailStatePanel(
                    icon: "music.note.list",
                    title: L10n.tr("Çalan medya yok"),
                    detail: L10n.tr("Müzik, podcast veya tarayıcıda video başlattığınızda parça bilgisi ve kontroller burada görünür."),
                    tint: accent
                )
            }
        }
    }

    private func artwork(_ media: NowPlayingSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Group {
                if let data = media.artworkData, let image = NSImage(data: data) {
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fill)
                } else {
                    ZStack {
                        LinearGradient(colors: [accent.opacity(0.32), accent.opacity(0.08)], startPoint: .topLeading, endPoint: .bottomTrailing)
                        Image(systemName: "music.note")
                            .font(.system(size: 46, weight: .semibold))
                            .foregroundStyle(WidgetInk.fg(0.7))
                    }
                }
            }
            .frame(width: 196, height: 196)
            .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(WidgetInk.fg(0.1), lineWidth: 1))
            .allowsHitTesting(false)
            .accessibilityLabel(L10n.tr("Albüm kapağı"))

            WidgetDetailFootnote(text: L10n.tr("Konum, son okunan anlık değerdir"), icon: "clock")
        }
    }

    private func playbackPanel(_ media: NowPlayingSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: trackTitle)
                    .detailFont(size: 20, weight: .bold)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                    .foregroundStyle(WidgetInk.fg(0.95))
                Text(verbatim: artistText)
                    .detailFont(size: 12, weight: .semibold)
                    .lineLimit(1)
                    .foregroundStyle(WidgetInk.fg(0.55))
            }
            .allowsHitTesting(false)

            progressBar(media)

            HStack(spacing: 8) {
                transportButton("backward.end.fill", L10n.tr("Önceki parça"), action: actions.previous)
                transportButton("gobackward.15", L10n.tr("15 saniye geri"), action: actions.skipBackward)
                transportButton(playPauseSystemImageName, isPlaying ? L10n.tr("Duraklat") : L10n.tr("Oynat"), isPrimary: true, action: actions.playPause)
                transportButton("goforward.15", L10n.tr("15 saniye ileri"), action: actions.skipForward)
                transportButton("forward.end.fill", L10n.tr("Sonraki parça"), action: actions.next)
            }
            .frame(maxWidth: .infinity)

            WidgetDetailMeasurementList(items: measurements(media))

            if media.sourceURL != nil {
                WidgetDetailActionButton(title: L10n.tr("Kaynağı aç"), icon: "safari", tint: accent, height: 30, action: actions.openSource)
            }
        }
    }

    private func progressBar(_ media: NowPlayingSnapshot) -> some View {
        VStack(spacing: 5) {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(WidgetInk.fg(0.08))
                    Capsule().fill(accent.gradient)
                        .frame(width: proxy.size.width * (progress ?? 0))
                }
            }
            .frame(height: 6)

            HStack {
                Text(verbatim: media.elapsedTime.map(Self.clock) ?? "—")
                Spacer()
                Text(verbatim: media.duration.map(Self.clock) ?? L10n.tr("Süre bilinmiyor"))
            }
            .detailFont(size: WidgetDetailStyle.microSize, weight: .bold)
            .monospacedDigit()
            .foregroundStyle(WidgetInk.fg(0.4))
        }
        .allowsHitTesting(false)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("Çalma konumu"))
        .accessibilityValue(progress.map { L10n.tr("%\(Int(($0 * 100).rounded()))") } ?? L10n.tr("Bilinmiyor"))
    }

    private func transportButton(_ icon: String, _ label: String, isPrimary: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: isPrimary ? 15 : 12, weight: .bold))
                .frame(width: isPrimary ? 44 : 34, height: isPrimary ? 44 : 34)
                .overlay(Circle().stroke(isPrimary ? AnyShapeStyle(accent.opacity(0.5)) : AnyShapeStyle(WidgetInk.fg(0.16)), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(isPrimary ? AnyShapeStyle(accent.opacity(0.9)) : AnyShapeStyle(WidgetInk.fg(0.9)))
        .appInteractiveHover(cornerRadius: 999)
        .accessibilityLabel(label)
        .help(label)
    }

    private func measurements(_ media: NowPlayingSnapshot) -> [WidgetDetailMeasurement] {
        var items = [WidgetDetailMeasurement(id: "app", title: L10n.tr("Uygulama"), value: appName)]
        if let album = media.albumTitle, !album.isEmpty {
            items.append(WidgetDetailMeasurement(id: "album", title: L10n.tr("Albüm"), value: album))
        }
        items.append(WidgetDetailMeasurement(id: "state", title: L10n.tr("Durum"), value: statusTitle, tint: isPlaying ? accent : nil))
        if let host = media.sourceURL?.host {
            items.append(WidgetDetailMeasurement(id: "source", title: L10n.tr("Kaynak"), value: host))
        }
        return items
    }

    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded()))
        let hours = total / 3_600
        let minutes = (total % 3_600) / 60
        let secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%d:%02d", minutes, secs)
    }
}
