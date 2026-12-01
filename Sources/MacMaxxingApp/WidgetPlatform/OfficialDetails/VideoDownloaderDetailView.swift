import AppKit
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import SwiftUI

/// The download as the old built-in widget reported it (`NotchPanelVideoDownload` plus its message).
struct VideoDownloaderDetailDownload: Equatable {
    var phase: VideoDownloadPhase = .idle
    var progress = 0.0
    var title: String?
    var destinationPath: String?
    /// The status line (`VideoDownloadService.statusMessage`).
    var message = L10n.tr("Video bağlantısını buraya bırak")

    init(phase: VideoDownloadPhase = .idle, progress: Double = 0, title: String? = nil,
         destinationPath: String? = nil, message: String = L10n.tr("Video bağlantısını buraya bırak")) {
        self.phase = phase
        self.progress = min(max(progress, 0), 1)
        self.title = title
        self.destinationPath = destinationPath
        self.message = message
    }

    /// From the capability's host-side status.
    init(_ status: VideoDownloadStatus) {
        let phase: VideoDownloadPhase
        switch status.state {
        case .idle, .cancelled: phase = .idle
        case .preparing: phase = .preparing
        case .downloading: phase = .downloading
        case .finished: phase = .completed
        case .failed: phase = .failed
        }
        self.init(
            phase: phase, progress: status.progress ?? 0, title: status.title,
            destinationPath: status.file?.path,
            message: status.message ?? L10n.tr("Video bağlantısını buraya bırak")
        )
    }

    var primaryText: String {
        switch phase {
        case .idle: return L10n.tr("Bağlantıyı bırak")
        case .preparing: return L10n.tr("Hazırlanıyor")
        case .downloading: return L10n.tr("%\(Int((progress * 100).rounded()))")
        case .completed: return L10n.tr("İndirme tamamlandı")
        case .failed: return L10n.tr("İndirme başarısız")
        }
    }

    var state: DetailWidgetState {
        phase == .failed ? .unavailable : (phase == .idle ? .empty : .available)
    }
}

/// Video İndirici detayı: indirme aşamaları, ölçülen ilerleme ve dosya eylemleri.
struct VideoDownloaderDetailView: View {
    var title = L10n.tr("Video İndirici")
    var symbol = "arrow.down.circle.fill"
    let download: VideoDownloaderDetailDownload
    let onReveal: (() -> Void)?
    /// Starts the clipboard link; false when the clipboard holds no valid video link.
    let onDownloadFromClipboard: () -> Bool
    let onCancel: () -> Void
    let onClose: () -> Void

    @State private var clipboardMessage: String?

    private let accent = Color.cyan

    private var rows: [HistoryDetailRowValue] {
        (download.title == nil ? [HistoryDetailRowValue(id: "file", title: L10n.tr("Dosya"), value: L10n.tr("Henüz indirme yok"))] : []) + [
            HistoryDetailRowValue(id: "folder", title: L10n.tr("Klasör"), value: L10n.tr("İndirilenler"))
        ]
    }

    private var isBusy: Bool { download.phase == .preparing || download.phase == .downloading }

    private var phaseTint: Color {
        switch download.phase {
        case .failed: return .red
        case .completed: return .green
        default: return accent
        }
    }

    private var phaseTitle: String {
        switch download.phase {
        case .idle: return L10n.tr("Bağlantı bekleniyor")
        case .preparing: return L10n.tr("Video hazırlanıyor")
        case .downloading: return L10n.tr("Video indiriliyor")
        case .completed: return L10n.tr("İndirme tamamlandı")
        case .failed: return L10n.tr("İndirme başarısız")
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            WidgetDetailHeader(
                icon: symbol,
                title: title,
                subtitle: L10n.tr("Bağlantıdan videoyu İndirilenler klasörüne kaydeder"),
                statusTitle: download.phase == .idle ? L10n.tr("Hazır") : phaseTitle,
                statusIcon: isBusy ? "arrow.down.circle" : download.state.statusIcon,
                tint: phaseTint,
                onClose: onClose
            )

            WidgetDetailInsight(
                icon: download.phase == .failed ? "exclamationmark.triangle.fill" : "arrow.down.to.line.circle.fill",
                title: download.title ?? phaseTitle,
                detail: download.message,
                tint: phaseTint
            )

            WidgetDetailTwoColumn(leadingWidth: 220) {
                VStack(alignment: .leading, spacing: 10) {
                    if download.phase == .idle || download.phase == .failed {
                        dropZone
                    } else {
                        WidgetDetailRing(
                            progress: download.phase == .completed ? 1 : (download.phase == .downloading ? download.progress : nil),
                            tint: phaseTint,
                            value: ringValue,
                            caption: download.phase == .downloading ? L10n.tr("Anlık ilerleme") : L10n.tr("Durum")
                        )
                        .frame(width: 200, height: 200)
                        .frame(maxWidth: .infinity)
                    }
                }
            } trailing: {
                VStack(alignment: .leading, spacing: 8) {
                    WidgetDetailSectionTitle(title: L10n.tr("Aşamalar"))
                    phaseSteps
                    WidgetDetailSectionTitle(title: L10n.tr("İndirme ayrıntıları"))
                    WidgetDetailMeasurementList(items: rows.map {
                        WidgetDetailMeasurement(id: $0.id, title: $0.title, value: $0.value, detail: $0.detail)
                    } + (download.destinationPath.map {
                        [WidgetDetailMeasurement(id: "format", title: L10n.tr("Biçim"), value: URL(fileURLWithPath: $0).pathExtension.uppercased())]
                    } ?? []))
                    actions
                }
            }
        }
    }

    private var ringValue: String {
        switch download.phase {
        case .downloading: return L10n.tr("%\(Int((download.progress * 100).rounded()))")
        case .completed: return L10n.tr("Bitti")
        case .failed: return L10n.tr("Hata")
        case .preparing: return "…"
        case .idle: return "—"
        }
    }

    private var dropZone: some View {
        VStack(spacing: 12) {
            Image(systemName: download.phase == .failed ? "exclamationmark.triangle.fill" : "arrow.down.to.line.compact")
                .font(.system(size: 40, weight: .semibold))
                .foregroundStyle(phaseTint)
            Text(verbatim: download.phase == .failed ? L10n.tr("İndirme başarısız") : L10n.tr("Bağlantıyı bırak"))
                .detailFont(size: 17, weight: .bold)
                .foregroundStyle(WidgetInk.fg(0.92))
            Text(verbatim: download.phase == .failed ? download.message : L10n.tr("Ya da panodaki bağlantıyı indirin"))
                .detailFont(size: WidgetDetailStyle.captionSize, weight: .semibold)
                .foregroundStyle(WidgetInk.fg(0.5))
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .frame(maxHeight: .infinity)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(WidgetInk.fg(0.05)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
            .strokeBorder(phaseTint.opacity(0.35), style: StrokeStyle(lineWidth: 1.5, dash: [6, 5])))
    }

    private var phaseSteps: some View {
        let steps: [(VideoDownloadPhase, String, String)] = [
            (.preparing, L10n.tr("Hazırlık"), "hourglass"),
            (.downloading, L10n.tr("İndirme"), "arrow.down.circle"),
            (.completed, L10n.tr("Kayıt"), "checkmark.circle")
        ]
        let order: [VideoDownloadPhase: Int] = [.idle: 0, .preparing: 1, .downloading: 2, .completed: 3, .failed: 0]
        let current = order[download.phase] ?? 0
        return VStack(spacing: 4) {
            ForEach(Array(steps.enumerated()), id: \.offset) { index, step in
                let done = current > index + 1 || current == 3
                let active = current == index + 1 && current != 3
                HStack(spacing: 10) {
                    Image(systemName: done ? "checkmark.circle.fill" : step.2)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(done || active ? AnyShapeStyle(phaseTint) : AnyShapeStyle(WidgetInk.fg(0.3)))
                        .frame(width: 22)
                    Text(verbatim: step.1)
                        .detailFont(size: WidgetDetailStyle.bodySize, weight: .bold)
                        .foregroundStyle(WidgetInk.fg(done || active ? 0.9 : 0.4))
                    Spacer(minLength: 4)
                    Text(verbatim: done ? L10n.tr("Tamamlandı") : (active ? L10n.tr("Sürüyor") : L10n.tr("Bekliyor")))
                        .detailFont(size: WidgetDetailStyle.captionSize, weight: .semibold)
                        .foregroundStyle(WidgetInk.fg(done || active ? 0.6 : 0.3))
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(WidgetInk.fg(active ? 0.09 : 0.04)))
            }
        }
        .allowsHitTesting(false)
    }

    @ViewBuilder
    private var actions: some View {
        if let clipboardMessage {
            Text(verbatim: clipboardMessage)
                .detailFont(size: WidgetDetailStyle.captionSize, weight: .semibold)
                .foregroundStyle(.orange.opacity(0.85))
        }
        HStack(spacing: 8) {
            if isBusy {
                WidgetDetailActionButton(title: L10n.tr("İptal et"), icon: "xmark.circle", tint: .red) {
                    onCancel()
                }
            } else {
                WidgetDetailActionButton(title: L10n.tr("Panodakini indir"), icon: "doc.on.clipboard", tint: accent, isProminent: true, action: downloadFromClipboard)
            }
            if let onReveal, download.destinationPath != nil {
                WidgetDetailActionButton(title: L10n.tr("Finder'da göster"), icon: "folder", tint: accent, action: onReveal)
            }
        }
    }

    private func downloadFromClipboard() {
        guard onDownloadFromClipboard() else {
            clipboardMessage = L10n.tr("Panoda geçerli bir video bağlantısı yok")
            return
        }
        clipboardMessage = nil
    }
}
