import AppKit
import MacMaxxingCore
import SwiftUI

/// Live level bars; the newest sample is on the right.
struct DictationWaveform: View {
    static let barCount = 22
    static let height: CGFloat = 22
    let levels: [Float]
    let active: Bool
    var tint: Color = .white

    var body: some View {
        let samples = Array(levels.suffix(Self.barCount))
        let padded = Array(repeating: Float(0), count: max(0, Self.barCount - samples.count)) + samples
        HStack(alignment: .center, spacing: 2) {
            ForEach(Array(padded.enumerated()), id: \.offset) { _, level in
                Capsule()
                    .fill(tint.opacity(active ? 0.92 : 0.38))
                    .frame(width: 3, height: Self.barHeight(for: active ? level : 0))
            }
        }
        .frame(width: CGFloat(Self.barCount) * 5 - 2, height: Self.height)
        .accessibilityHidden(true)
    }

    static func barHeight(for level: Float) -> CGFloat {
        3 + CGFloat(pow(Double(min(1, max(0, level))), 0.6)) * (height - 3)
    }
}

/// The floating Liquid Glass capsule shown while dictating.
struct DictationCapsuleView: View {
    static let size = CGSize(width: 460, height: 112)
    private static let corner: CGFloat = 30

    @ObservedObject var session: DictationSession
    var languages: [DictationLanguageOption] = []
    var onOpenSettings: (FeatureRequirement) -> Void = { _ in }
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.corner, style: .continuous)
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                DictationWaveform(levels: session.levels, active: session.state == .listening, tint: statusTint)
                Text(statusText)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(statusTint.opacity(0.9))
                    .lineLimit(1)
                Spacer(minLength: 4)
                languageChip
                Text(verbatim: ScreenRecordingFormat.elapsed(session.elapsed))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
                CapsuleRoundButton(symbol: "xmark", label: L10n.tr("İptal"), prominent: false) { session.cancel() }
                CapsuleRoundButton(symbol: "checkmark", label: L10n.tr("Bitir"), prominent: true) { session.finish() }
                    .disabled(session.state.isTerminal || session.state == .finishing)
            }
            transcript
        }
        .padding(.horizontal, 18).padding(.vertical, 14)
        .frame(width: Self.size.width, height: Self.size.height)
        .background { surface(shape) }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.8))
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .contain)
    }

    // MARK: Pieces

    @ViewBuilder
    private var transcript: some View {
        if case .failed(let failure) = session.state {
            HStack(alignment: .top, spacing: 8) {
                Text(failure.message)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.orange)
                    .lineLimit(3)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                if let permission = failure.permission {
                    Button(L10n.tr("Ayarlar")) { onOpenSettings(permission) }
                        .buttonStyle(.plain)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .overlay(Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.8))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            let tail = session.tail
            VStack(alignment: .leading, spacing: 1) {
                if tail.lines.isEmpty {
                    Text(placeholder)
                        .font(.system(size: 15, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.4))
                        .lineLimit(1)
                } else {
                    ForEach(Array(tail.lines.enumerated()), id: \.offset) { index, line in
                        let isLast = index == tail.lines.count - 1
                        Text(verbatim: (index == 0 && tail.hasEarlier ? "…" : "") + line)
                            .font(.system(size: 15, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(isLast ? 0.95 : 0.5))
                            .lineLimit(1)
                            .truncationMode(.head)
                    }
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .animation(nil, value: tail)
        }
    }

    private var languageChip: some View {
        let label = Text(verbatim: session.language.chipCode)
            .font(.system(size: 11, weight: .bold, design: .rounded))
            .padding(.horizontal, 9).padding(.vertical, 3)
            .overlay(Capsule().strokeBorder(.white.opacity(0.3), lineWidth: 0.8))
        return Group {
            if languages.count > 1 {
                Menu {
                    ForEach(languages) { option in
                        Button(option.name) { session.changeLanguage(option) }
                    }
                } label: { label }
                .menuStyle(.button)
                .buttonStyle(.plain)
                .menuIndicator(.hidden)
                .fixedSize()
            } else {
                label
            }
        }
        .help(session.language.name)
        .accessibilityLabel(L10n.tr("Dil: \(session.language.name)"))
    }

    private var statusText: String {
        switch session.state {
        case .preparing: return L10n.tr("Hazırlanıyor…")
        case .listening: return L10n.tr("Dinliyor")
        case .paused: return L10n.tr("Duraklatıldı")
        case .finishing: return L10n.tr("Bitiriyor…")
        case .finished: return L10n.tr("Bitti")
        case .cancelled: return L10n.tr("İptal edildi")
        case .failed: return L10n.tr("Hata")
        }
    }

    private var statusTint: Color {
        switch session.state {
        case .failed: return .orange
        case .paused, .preparing, .cancelled: return .white.opacity(0.7)
        default: return .white
        }
    }

    private var placeholder: String {
        switch session.state {
        case .preparing: return L10n.tr("Mikrofon açılıyor…")
        case .finished, .cancelled: return ""
        default: return L10n.tr("Konuşun…")
        }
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

private struct CapsuleRoundButton: View {
    let symbol: String
    let label: String
    let prominent: Bool
    let action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(prominent ? Color.black.opacity(0.85) : .white)
                .frame(width: 28, height: 28)
                .background(prominent ? Color.white.opacity(hovering ? 1 : 0.9) : Color.white.opacity(hovering ? 0.2 : 0.1), in: Circle())
                .overlay(Circle().strokeBorder(.white.opacity(0.16), lineWidth: 0.6))
                .opacity(enabled ? 1 : 0.4)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(label)
        .accessibilityLabel(label)
    }
}

/// A short confirmation or fallback notice in the same glass language.
struct DictationToastView: View {
    static let size = CGSize(width: 380, height: 52)
    let message: String
    var isWarning = false
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        let shape = Capsule()
        HStack(spacing: 8) {
            Image(systemName: isWarning ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(isWarning ? Color.orange : Color.white)
            Text(message)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .lineLimit(2)
                .minimumScaleFactor(0.85)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.horizontal, 20)
        .frame(width: Self.size.width, height: Self.size.height)
        .background { surface(shape) }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.16), lineWidth: 0.8))
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
    }

    @ViewBuilder
    private func surface(_ shape: Capsule) -> some View {
        if reduceTransparency {
            Color(white: 0.12)
        } else if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            AppGlassMaterialView()
        }
    }
}

// MARK: - Panel

private final class DictationPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

/// What the feature needs from the UI; a fake in tests.
@MainActor
protocol DictationPresenting: AnyObject {
    func show(session: DictationSession, languages: [DictationLanguageOption])
    func showToast(_ message: String, isWarning: Bool)
    func dismiss()
}

/// Hosts the capsule and toasts in one nonactivating panel under the notch. Never takes focus.
@MainActor
final class DictationPanelController: DictationPresenting {
    private var panel: NSPanel?
    private var toastTask: Task<Void, Never>?
    private var tickTimer: Timer?

    func show(session: DictationSession, languages: [DictationLanguageOption]) {
        dismiss()
        let view = DictationCapsuleView(session: session, languages: languages) { Self.openSettings(for: $0) }
        present(AnyView(view), size: DictationCapsuleView.size, fade: true)
        tickTimer = Timer.scheduledTimer(withTimeInterval: 0.1, repeats: true) { [weak session] _ in
            MainActor.assumeIsolated { session?.tick() }
        }
        tickTimer?.tolerance = 0.03
    }

    func showToast(_ message: String, isWarning: Bool) {
        stopTimer()
        toastTask?.cancel()
        present(AnyView(DictationToastView(message: message, isWarning: isWarning)),
                size: DictationToastView.size, fade: panel == nil)
        toastTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(isWarning ? 3.5 : 1.8))
            guard !Task.isCancelled else { return }
            self?.dismiss()
        }
    }

    func dismiss() {
        stopTimer()
        toastTask?.cancel()
        toastTask = nil
        panel?.orderOut(nil)
        panel?.contentView = nil
        panel = nil
    }

    private func stopTimer() {
        tickTimer?.invalidate()
        tickTimer = nil
    }

    private func present(_ content: AnyView, size: CGSize, fade: Bool) {
        let panel = self.panel ?? {
            let created = DictationPanel(contentRect: NSRect(origin: .zero, size: size),
                                         styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            created.isOpaque = false
            created.backgroundColor = .clear
            created.hasShadow = true
            created.level = .statusBar
            created.isReleasedWhenClosed = false
            created.hidesOnDeactivate = false
            created.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
            return created
        }()
        let host = NSHostingView(rootView: content)
        host.frame = NSRect(origin: .zero, size: size)
        panel.contentView = host
        let screen = NSScreen.underPointer ?? NSScreen.main
        let frame = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height - 12,
                              width: size.width, height: size.height), display: true)
        if self.panel == nil {
            panel.alphaValue = fade ? 0 : 1
            panel.orderFrontRegardless()
            if fade { NSAnimationContext.runAnimationGroup { $0.duration = 0.18; panel.animator().alphaValue = 1 } }
            self.panel = panel
        }
    }

    private static func openSettings(for requirement: FeatureRequirement) {
        let kind: PermissionKind
        switch requirement {
        case .microphone: kind = .microphone
        case .speechRecognition: kind = .speechRecognition
        case .accessibility: kind = .accessibility
        case .screenRecording: kind = .screenCapture
        }
        if let url = PermissionCenter.settingsURL(for: kind) { NSWorkspace.shared.open(url) }
    }
}
