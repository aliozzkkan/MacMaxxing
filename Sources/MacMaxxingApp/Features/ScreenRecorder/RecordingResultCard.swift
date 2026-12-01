import MacMaxxingCore
import AppKit
import AVFoundation
import SwiftUI

struct RecordingInfo: Equatable {
    var url: URL
    var duration: TimeInterval
    var bytes: Int64
    var thumbnail: NSImage?

    static func == (lhs: RecordingInfo, rhs: RecordingInfo) -> Bool {
        lhs.url == rhs.url && lhs.duration == rhs.duration && lhs.bytes == rhs.bytes
    }

    static func load(_ url: URL) async -> RecordingInfo {
        let asset = AVURLAsset(url: url)
        let duration = (try? await asset.load(.duration).seconds) ?? 0
        let bytes = ((try? FileManager.default.attributesOfItem(atPath: url.path)[.size]) as? NSNumber)?.int64Value ?? 0
        var thumbnail: NSImage?
        let generator = AVAssetImageGenerator(asset: asset)
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 480, height: 300)
        if let result = try? await generator.image(at: CMTime(seconds: min(0.3, max(0, duration / 2)), preferredTimescale: 600)) {
            thumbnail = NSImage(cgImage: result.image, size: .zero)
        }
        return RecordingInfo(url: url, duration: duration.isFinite ? duration : 0, bytes: bytes, thumbnail: thumbnail)
    }
}

@MainActor
final class RecordingResultModel: ObservableObject {
    @Published var info: RecordingInfo
    @Published var isHovering = false
    var onOpen: () -> Void = {}
    var onReveal: () -> Void = {}
    var onAddToShelf: () -> Void = {}
    var onTrim: () -> Void = {}
    var onTrash: () -> Void = {}
    var onClose: () -> Void = {}

    init(info: RecordingInfo) { self.info = info }
}

/// Small Liquid Glass card shown after a recording finishes.
struct RecordingResultCard: View {
    static let size = CGSize(width: 400, height: 112)
    private static let corner: CGFloat = 22

    @ObservedObject var model: RecordingResultModel
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        HStack(spacing: 14) {
            thumbnail
            VStack(alignment: .leading, spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(L10n.tr("Ekran kaydı hazır"))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                    Text(verbatim: "\(ScreenRecordingFormat.elapsed(model.info.duration)) · \(ScreenRecordingFormat.fileSize(model.info.bytes))")
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.6))
                        .lineLimit(1)
                }
                HStack(spacing: 6) {
                    ResultCardButton(symbol: "play.fill", label: L10n.tr("Aç"), action: model.onOpen)
                    ResultCardButton(symbol: "folder", label: L10n.tr("Finder'da göster"), action: model.onReveal)
                    ResultCardButton(symbol: "tray.and.arrow.down", label: L10n.tr("Rafa ekle"), action: model.onAddToShelf)
                    ResultCardButton(symbol: "scissors", label: L10n.tr("Kırp…"), action: model.onTrim)
                    ResultCardButton(symbol: "trash", label: L10n.tr("Sil"), tint: .red.opacity(0.9), action: model.onTrash)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 14).padding(.trailing, 12).padding(.vertical, 12)
        .frame(width: Self.size.width, height: Self.size.height)
        .overlay(alignment: .topTrailing) {
            Button(action: model.onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 18, height: 18)
                    .background(.white.opacity(0.1), in: Circle())
            }
            .buttonStyle(.plain)
            .padding(8)
            .help(L10n.tr("Kapat"))
            .accessibilityLabel(L10n.tr("Kapat"))
        }
        .background { surface(shape) }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.8))
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .onHover { model.isHovering = $0 }
        .accessibilityElement(children: .contain)
    }

    private var thumbnail: some View {
        ZStack {
            Color.black.opacity(0.35)
            if let image = model.info.thumbnail {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                Image(systemName: "film").font(.system(size: 22)).foregroundStyle(.white.opacity(0.5))
            }
        }
        .frame(width: 120, height: Self.size.height - 28)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.14), lineWidth: 0.8))
        .accessibilityHidden(true)
    }

    @ViewBuilder
    private func surface(_ shape: RoundedRectangle) -> some View {
        if reduceTransparency {
            Color(white: 0.12)
        } else if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            AppGlassMaterialView()
        }
    }
}

private struct ResultCardButton: View {
    let symbol: String
    let label: String
    var tint: Color = .white
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: 34, height: 26)
                .background(.white.opacity(hovering ? 0.18 : 0.08), in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.14), lineWidth: 0.6))
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

private final class RecordingResultPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// Shows the card near the top centre; auto-dismisses after 12 s unless hovered.
@MainActor
final class RecordingResultController {
    static let dismissDelay: TimeInterval = 12

    private var panel: NSPanel?
    private var model: RecordingResultModel?
    private var dismissTask: Task<Void, Never>?
    private let addToShelf: ([URL]) -> Void

    init(addToShelf: @escaping ([URL]) -> Void) { self.addToShelf = addToShelf }

    func show(url: URL) {
        Task { @MainActor [weak self] in
            let info = await RecordingInfo.load(url)
            self?.present(info)
        }
    }

    private func present(_ info: RecordingInfo) {
        dismiss()
        let model = RecordingResultModel(info: info)
        let url = info.url
        model.onOpen = { NSWorkspace.shared.open(url) }
        model.onReveal = { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        model.onAddToShelf = { [weak self] in self?.addToShelf([url]); self?.dismiss() }
        model.onTrim = { [weak self] in
            self?.dismiss()
            RecordingTrimWindowController.shared.show(url: url)
        }
        model.onTrash = { [weak self] in self?.confirmTrash(url) }
        model.onClose = { [weak self] in self?.dismiss() }
        self.model = model

        let size = RecordingResultCard.size
        let panel = RecordingResultPanel(contentRect: NSRect(origin: .zero, size: size),
                                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .statusBar
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        let host = NSHostingView(rootView: RecordingResultCard(model: model))
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
        let screen = NSScreen.underPointer ?? NSScreen.main
        let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height - 14,
                              width: size.width, height: size.height), display: true)
        panel.alphaValue = 0
        panel.orderFrontRegardless()
        NSAnimationContext.runAnimationGroup { $0.duration = 0.2; panel.animator().alphaValue = 1 }
        self.panel = panel
        scheduleDismiss(after: Self.dismissDelay)
    }

    private func scheduleDismiss(after delay: TimeInterval) {
        dismissTask?.cancel()
        dismissTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled, let self else { return }
            if self.model?.isHovering == true { self.scheduleDismiss(after: 2) } else { self.dismiss() }
        }
    }

    private func confirmTrash(_ url: URL) {
        dismissTask?.cancel()
        if ScreenRecorderAlerts.confirmTrash(name: url.lastPathComponent) {
            try? FileManager.default.trashItem(at: url, resultingItemURL: nil)
            dismiss()
        } else {
            scheduleDismiss(after: Self.dismissDelay)
        }
    }

    func dismiss() {
        dismissTask?.cancel()
        dismissTask = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
        model = nil
    }
}
