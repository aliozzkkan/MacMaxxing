import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Odak zamanlayıcısı karosunun mantığı: `FocusTimerService` komutlarını sarar, durumu yayınlar.
@MainActor
final class IslandFocusTimerTileModel: ObservableObject {
    static let presetMinutes = [15, 25, 50]

    @Published private(set) var snapshot: FocusTimerSnapshot
    private let service: FocusTimerService
    private var token: UUID?

    init(service: FocusTimerService) {
        self.service = service
        self.snapshot = service.snapshot()
    }

    /// Görünürken servis değişikliklerini dinler (yoklama yok); geri sayım karoda TimelineView ile akar.
    func attach() {
        snapshot = service.snapshot()
        guard token == nil else { return }
        token = service.addObserver { [weak self] in self?.refresh() }
    }

    func detach() {
        if let token { service.removeObserver(token) }
        token = nil
    }

    func refresh() { snapshot = service.snapshot() }

    /// Boştayken başlat, çalışırken duraklat, duraklatılmışken sürdür.
    func primary() {
        switch snapshot.runState {
        case .idle, .paused: service.resume()
        case .running: service.pause()
        }
        refresh()
    }

    func start(minutes: Int) {
        service.start(minutes: minutes)
        refresh()
    }

    func stop() {
        service.reset()
        refresh()
    }

    func skip() {
        service.skip()
        refresh()
    }

    var primarySymbol: String { snapshot.runState == .running ? "pause.fill" : "play.fill" }

    var primaryLabel: String {
        switch snapshot.runState {
        case .running: return L10n.tr("Duraklat")
        case .paused: return L10n.tr("Sürdür")
        case .idle: return L10n.tr("Başlat")
        }
    }

    /// Kalan süre "mm:ss" (1 saat ve üzeri "h:mm:ss").
    static func timeText(_ seconds: Int) -> String {
        let s = max(0, seconds)
        let h = s / 3600
        let m = (s % 3600) / 60
        let sec = s % 60
        if h > 0 { return String(format: "%d:%02d:%02d", h, m, sec) }
        return String(format: "%02d:%02d", m, sec)
    }

    static func presetLabel(_ minutes: Int) -> String {
        String(format: L10n.tr("%d dk odak"), minutes)
    }
}

struct IslandFocusTimerTile: View {
    let size: IslandHomeSize
    let width: CGFloat
    let height: CGFloat

    @StateObject private var model: IslandFocusTimerTileModel
    @Environment(\.widgetPanelIsLight) private var panelIsLight

    init(size: IslandHomeSize, width: CGFloat, height: CGFloat, service: FocusTimerService? = nil) {
        self.size = size
        self.width = width
        self.height = height
        _model = StateObject(wrappedValue: IslandFocusTimerTileModel(service: service ?? .shared))
    }

    var body: some View {
        content
            .padding(12)
            .frame(width: width, height: height, alignment: .topLeading)
            .islandTileSurface()
            .onAppear { model.attach() }
            .onDisappear { model.detach() }
    }

    @ViewBuilder
    private var content: some View {
        if size == .wide {
            HStack(alignment: .center, spacing: 14) {
                clock
                VStack(alignment: .leading, spacing: 8) {
                    controls
                    presets
                }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                clock
                Spacer(minLength: 0)
                controls
            }
        }
    }

    /// Kalan süre; yalnızca çalışırken saniyede bir güncellenir.
    private var clock: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: model.snapshot.phase.title)
                .font(IslandTheme.Typography.caption)
                .foregroundStyle(model.snapshot.phase.tint)
                .lineLimit(1)
            if model.snapshot.runState == .running {
                TimelineView(.periodic(from: .now, by: 1)) { _ in
                    timeLabel(model.currentRemaining())
                }
            } else {
                timeLabel(model.snapshot.remainingSeconds)
            }
            Text(verbatim: stateText)
                .font(IslandTheme.Typography.caption)
                .foregroundStyle(IslandTheme.Text.tertiary)
                .lineLimit(1)
        }
    }

    private var stateText: String {
        switch model.snapshot.runState {
        case .idle: return L10n.tr("Hazır")
        case .running: return L10n.tr("Çalışıyor")
        case .paused: return L10n.tr("Duraklatıldı")
        }
    }

    private func timeLabel(_ seconds: Int) -> some View {
        Text(verbatim: IslandFocusTimerTileModel.timeText(seconds))
            .font(.system(size: 28, weight: .semibold, design: .rounded).monospacedDigit())
            .foregroundStyle(IslandTheme.Text.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.7)
    }

    private var controls: some View {
        HStack(spacing: 8) {
            Button(action: { model.primary() }) {
                ZStack {
                    Circle().fill(WidgetInk.fg(0.94))
                    Image(systemName: model.primarySymbol)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(panelIsLight ? Color.white.opacity(0.96) : Color.black.opacity(0.88))
                }
                .frame(width: 32, height: 32)
            }
            .buttonStyle(IslandPressStyle())
            .accessibilityLabel(Text(verbatim: model.primaryLabel))
            .help(model.primaryLabel)
            roundButton("stop.fill", label: L10n.tr("Durdur"), enabled: model.snapshot.runState != .idle) { model.stop() }
            roundButton("forward.end.fill", label: L10n.tr("Atla"), enabled: model.snapshot.runState != .idle) { model.skip() }
        }
    }

    private func roundButton(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(enabled ? IslandTheme.Text.primary : IslandTheme.Text.tertiary)
                .frame(width: 28, height: 28)
                .background(Circle().fill(IslandTheme.Surface.fillStrong))
        }
        .buttonStyle(IslandPressStyle())
        .disabled(!enabled)
        .accessibilityLabel(Text(verbatim: label))
        .help(label)
    }

    private var presets: some View {
        HStack(spacing: 6) {
            ForEach(IslandFocusTimerTileModel.presetMinutes, id: \.self) { minutes in
                Button(action: { model.start(minutes: minutes) }) {
                    Text(verbatim: String(format: L10n.tr("%d dk"), minutes))
                        .font(IslandTheme.Typography.caption.weight(.semibold))
                        .foregroundStyle(IslandTheme.Text.primary)
                        .padding(.horizontal, 8)
                        .frame(height: 22)
                        .background(Capsule().fill(IslandTheme.Surface.fillStrong))
                }
                .buttonStyle(IslandPressStyle())
                .help(IslandFocusTimerTileModel.presetLabel(minutes))
            }
        }
    }
}

extension IslandFocusTimerTileModel {
    /// Çalışırken o anki kalan saniye (TimelineView her saniye çağırır).
    func currentRemaining() -> Int { service.snapshot().remainingSeconds }
}
