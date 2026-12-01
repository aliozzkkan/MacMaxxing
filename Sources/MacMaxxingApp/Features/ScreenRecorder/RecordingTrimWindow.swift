import MacMaxxingCore
import AppKit
import AVFoundation
import AVKit
import SwiftUI

/// Exports a trimmed copy; the original recording is never modified.
enum RecordingTrimExporter {
    /// `name.mov` -> `name (kırpılmış).mov`, then `name (kırpılmış 2).mov`, ...
    static func trimmedURL(for source: URL, fileManager: FileManager = .default) -> URL {
        let directory = source.deletingLastPathComponent()
        let base = source.deletingPathExtension().lastPathComponent
        let ext = source.pathExtension
        var candidate = directory.appendingPathComponent("\(base) (\(L10n.tr("kırpılmış"))).\(ext)")
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(base) (\(L10n.tr("kırpılmış")) \(counter)).\(ext)")
            counter += 1
        }
        return candidate
    }

    static func export(source: URL, range: RecordingTrimRange, to destination: URL) async throws {
        let asset = AVURLAsset(url: source)
        let compatible = AVAssetExportSession.allExportPresets()
        var presets = [AVAssetExportPresetPassthrough, AVAssetExportPresetHighestQuality]
        presets.removeAll { !compatible.contains($0) }
        var lastError: Error = ScreenRecordingError(message: L10n.tr("Dışa aktarma başlatılamadı."))
        for preset in presets {
            try? FileManager.default.removeItem(at: destination)
            guard let session = AVAssetExportSession(asset: asset, presetName: preset) else { continue }
            session.timeRange = CMTimeRange(start: CMTime(seconds: range.start, preferredTimescale: 600),
                                            duration: CMTime(seconds: range.duration, preferredTimescale: 600))
            do {
                if #available(macOS 15.0, *) {
                    try await session.export(to: destination, as: .mov)
                } else {
                    session.outputURL = destination
                    session.outputFileType = .mov
                    nonisolated(unsafe) let box = session
                    await withCheckedContinuation { (next: CheckedContinuation<Void, Never>) in
                        box.exportAsynchronously { next.resume() }
                    }
                    if let error = session.error { throw error }
                }
                return
            } catch {
                lastError = error
            }
        }
        try? FileManager.default.removeItem(at: destination)
        throw lastError
    }
}

@MainActor
final class RecordingTrimModel: ObservableObject {
    let url: URL
    let player: AVPlayer
    @Published private(set) var duration: TimeInterval = 0
    @Published var start: TimeInterval = 0
    @Published var end: TimeInterval = 0
    @Published var isPlaying = false
    @Published var isExporting = false
    @Published var savedURL: URL?
    @Published var errorMessage: String?
    private var timeObserver: Any?

    init(url: URL) {
        self.url = url
        player = AVPlayer(url: url)
        Task { await loadDuration() }
        timeObserver = player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.05, preferredTimescale: 600), queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self, self.isPlaying, self.end > 0, time.seconds >= self.end else { return }
                self.pause()
            }
        }
    }

    /// Call before releasing the model; removes the player's time observer.
    func teardown() {
        pause()
        if let timeObserver { player.removeTimeObserver(timeObserver) }
        timeObserver = nil
    }

    private func loadDuration() async {
        let seconds = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
        duration = seconds.isFinite ? seconds : 0
        end = duration
    }

    var range: RecordingTrimRange? {
        RecordingTrimRange.validated(start: start, end: end, clipDuration: duration)
    }

    var canSave: Bool {
        guard let range else { return false }
        return !range.isFullClip(of: duration) && !isExporting
    }

    func setStart(_ value: TimeInterval) {
        start = min(max(0, value), max(0, end - RecordingTrimRange.minimumDuration))
        seek(to: start)
    }

    func setEnd(_ value: TimeInterval) {
        end = max(min(duration, value), min(duration, start + RecordingTrimRange.minimumDuration))
        seek(to: max(start, end - 0.1))
    }

    func seek(to seconds: TimeInterval) {
        player.seek(to: CMTime(seconds: seconds, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func togglePlay() {
        if isPlaying { pause(); return }
        if player.currentTime().seconds < start || player.currentTime().seconds >= end - 0.05 { seek(to: start) }
        player.play()
        isPlaying = true
    }

    func pause() {
        player.pause()
        isPlaying = false
    }

    func save() {
        guard let range, canSave else { return }
        pause()
        isExporting = true
        errorMessage = nil
        savedURL = nil
        let destination = RecordingTrimExporter.trimmedURL(for: url)
        let source = url
        Task { @MainActor in
            do {
                try await RecordingTrimExporter.export(source: source, range: range, to: destination)
                savedURL = destination
            } catch {
                errorMessage = error.localizedDescription
            }
            isExporting = false
        }
    }
}

private struct TrimPlayerView: NSViewRepresentable {
    let player: AVPlayer
    func makeNSView(context: Context) -> AVPlayerView {
        let view = AVPlayerView()
        view.player = player
        view.controlsStyle = .none
        view.showsFullScreenToggleButton = false
        return view
    }
    func updateNSView(_ nsView: AVPlayerView, context: Context) {}
}

/// Two-handle range track.
struct TrimRangeSlider: View {
    let duration: TimeInterval
    @Binding var start: TimeInterval
    @Binding var end: TimeInterval
    var onStartChange: (TimeInterval) -> Void = { _ in }
    var onEndChange: (TimeInterval) -> Void = { _ in }
    private let handleWidth: CGFloat = 14

    var body: some View {
        GeometryReader { proxy in
            let usable = max(1, proxy.size.width - handleWidth * 2)
            let span = max(duration, 0.001)
            let startX = CGFloat(start / span) * usable
            let endLeft = CGFloat(end / span) * usable + handleWidth
            ZStack(alignment: .leading) {
                RoundedRectangle(cornerRadius: 8, style: .continuous).fill(.white.opacity(0.08))
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.accentColor.opacity(0.28))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.accentColor.opacity(0.9), lineWidth: 1.5))
                    .frame(width: max(0, endLeft + handleWidth - startX), height: proxy.size.height)
                    .offset(x: startX)
                handle(systemImage: "chevron.compact.right")
                    .offset(x: startX)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        onStartChange(TimeInterval((value.location.x + startX - handleWidth / 2) / usable) * span)
                    })
                    .accessibilityLabel(L10n.tr("Başlangıç"))
                    .accessibilityValue(ScreenRecordingFormat.elapsed(start))
                handle(systemImage: "chevron.compact.left")
                    .offset(x: endLeft)
                    .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                        onEndChange(TimeInterval((value.location.x + endLeft - handleWidth * 1.5) / usable) * span)
                    })
                    .accessibilityLabel(L10n.tr("Bitiş"))
                    .accessibilityValue(ScreenRecordingFormat.elapsed(end))
            }
        }
        .frame(height: 40)
    }

    private func handle(systemImage: String) -> some View {
        RoundedRectangle(cornerRadius: 6, style: .continuous)
            .fill(Color.accentColor)
            .frame(width: handleWidth, height: 40)
            .overlay(Image(systemName: systemImage).font(.system(size: 10, weight: .bold)).foregroundStyle(.white))
    }
}

struct RecordingTrimView: View {
    @ObservedObject var model: RecordingTrimModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            TrimPlayerView(player: model.player)
                .frame(maxWidth: .infinity, minHeight: 180)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.12)))

            TrimRangeSlider(duration: model.duration, start: $model.start, end: $model.end,
                            onStartChange: { model.setStart($0) }, onEndChange: { model.setEnd($0) })

            HStack(spacing: 12) {
                Button { model.togglePlay() } label: {
                    Label(model.isPlaying ? L10n.tr("Duraklat") : L10n.tr("Seçimi oynat"),
                          systemImage: model.isPlaying ? "pause.fill" : "play.fill")
                }
                Text(verbatim: "\(ScreenRecordingFormat.elapsed(model.start)) – \(ScreenRecordingFormat.elapsed(model.end))")
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.7))
                Text(L10n.tr("Süre \(ScreenRecordingFormat.elapsed(max(0, model.end - model.start)))"))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 8)
            }

            HStack(spacing: 12) {
                if model.isExporting { ProgressView().controlSize(.small) }
                if let saved = model.savedURL {
                    Label(L10n.tr("Kaydedildi"), systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    Button(L10n.tr("Finder'da göster")) { NSWorkspace.shared.activateFileViewerSelecting([saved]) }
                } else if let message = model.errorMessage {
                    Label(message, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange).lineLimit(2)
                }
                Spacer(minLength: 8)
                Button(L10n.tr("Kırpılmış kopyayı kaydet")) { model.save() }
                    .disabled(!model.canSave)
                    .keyboardShortcut(.defaultAction)
            }
            Text(L10n.tr("Özgün kayıt değişmez; kırpılmış kopya yanına kaydedilir."))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.5))
        }
        .padding(22)
    }
}

@MainActor
final class RecordingTrimWindowController {
    static let shared = RecordingTrimWindowController()
    private var window: NSPanel?
    private var model: RecordingTrimModel?

    func show(url: URL) {
        close()
        let model = RecordingTrimModel(url: url)
        self.model = model
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 640, height: 560),
                             styleMask: [.titled, .closable, .resizable, .utilityWindow],
                             backing: .buffered, defer: false)
        window.title = L10n.tr("Kaydı kırp")
        window.minSize = NSSize(width: 520, height: 480)
        window.isReleasedWhenClosed = false
        AppWindowChrome.configure(window)
        window.contentView = AppWindowHostingView(rootView: AppWindowShell(
            title: L10n.tr("Kaydı kırp"), symbol: "scissors",
            onClose: { [weak self] in self?.close() }
        ) { RecordingTrimView(model: model) })
        window.setContentSize(NSSize(width: 640, height: 560))
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        model?.teardown()
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
        model = nil
    }
}
