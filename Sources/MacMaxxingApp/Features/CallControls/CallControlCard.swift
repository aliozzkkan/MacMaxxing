import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

/// Pinned Liquid Glass card under the call pill. The pure view takes plain values so it renders in tests.
struct CallControlCardView: View {
    static let width: CGFloat = 300
    static let padding: CGFloat = 14
    static let spacing: CGFloat = 10
    static let headerHeight: CGFloat = 36
    static let micHeight: CGFloat = 42
    static let buttonHeight: CGFloat = 32
    static let buttonSpacing: CGFloat = 6
    static let permissionHeight: CGFloat = 70
    static let footerHeight: CGFloat = 30

    var appName: String
    var startedAt: Date
    var now: Date = Date()
    var isMuted: Bool
    var canMute: Bool
    var accessibilityGranted: Bool
    var shortcuts: [CallShortcut]
    var onToggleMute: () -> Void = {}
    var onShortcut: (CallShortcut) -> Void = { _ in }
    var onGrantAccess: () -> Void = {}
    var onBringToFront: () -> Void = {}

    @State private var confirmingHangUp = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private var plain: [CallShortcut] { shortcuts.filter { !$0.action.needsConfirmation } }
    private var destructive: [CallShortcut] { shortcuts.filter { $0.action.needsConfirmation } }

    /// Exact height for the given content; pure, tested.
    static func height(shortcutCount plain: Int, hasConfirmable: Bool, accessibilityGranted: Bool) -> CGFloat {
        var sections: [CGFloat] = [headerHeight, micHeight]
        if plain > 0 || hasConfirmable {
            if accessibilityGranted {
                let rows = (plain + 1) / 2 + (hasConfirmable ? 1 : 0)
                sections.append(CGFloat(rows) * buttonHeight + CGFloat(rows - 1) * buttonSpacing)
            } else {
                sections.append(permissionHeight)
            }
        }
        sections.append(footerHeight)
        return padding * 2 + sections.reduce(0, +) + CGFloat(sections.count - 1) * spacing
    }

    static func height(for shortcuts: [CallShortcut], accessibilityGranted: Bool) -> CGFloat {
        height(shortcutCount: shortcuts.filter { !$0.action.needsConfirmation }.count,
               hasConfirmable: shortcuts.contains { $0.action.needsConfirmation }, accessibilityGranted: accessibilityGranted)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22, style: .continuous) }

    /// The stacked controls without the glass chrome; tests measure it against `height(for:accessibilityGranted:)`.
    var content: some View {
        VStack(alignment: .leading, spacing: Self.spacing) {
            header
            micButton
            if !shortcuts.isEmpty { appSection }
            frontButton
        }
    }

    var body: some View {
        content
        .padding(Self.padding)
        .frame(width: Self.width, height: Self.height(for: shortcuts, accessibilityGranted: accessibilityGranted), alignment: .topLeading)
        .background { glass }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
        .environment(\.colorScheme, .dark)
        .scaleEffect(reduceMotion || appeared ? 1 : 0.94, anchor: .top)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.38, dampingFraction: 0.82)) { appeared = true }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var glass: some View {
        ZStack {
            if #available(macOS 26.0, *) {
                Color.clear.glassEffect(.regular, in: shape)
            } else {
                AppGlassMaterialView()
            }
            Color.black.opacity(0.38)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Image(systemName: "phone.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color(red: 0.36, green: 0.86, blue: 0.46))
                .frame(width: 24, height: 24)
            Text(appName)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white)
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Text(CallControlFormat.elapsed(since: startedAt, now: now))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.85))
                .lineLimit(1)
                .layoutPriority(1)
        }
        .frame(height: Self.headerHeight)
    }

    private var micButton: some View {
        Button(action: onToggleMute) {
            HStack(spacing: 8) {
                Image(systemName: isMuted ? "mic.slash.fill" : "mic.fill")
                    .font(.system(size: 14, weight: .semibold))
                    .frame(width: 20)
                Text(L10n.tr("Mikrofon"))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                Spacer(minLength: 6)
                Text(isMuted ? L10n.tr("Kapalı") : L10n.tr("Açık"))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(isMuted ? Color.orange : Color.white.opacity(0.6))
                    .lineLimit(1)
            }
            .foregroundStyle(isMuted ? Color.orange : Color.white.opacity(0.95))
            .padding(.horizontal, 12)
            .frame(maxWidth: .infinity)
            .frame(height: Self.micHeight)
            .background(Capsule().fill(isMuted ? Color.orange.opacity(0.16) : Color.white.opacity(0.12)))
            .overlay(Capsule().strokeBorder(isMuted ? Color.orange.opacity(0.4) : Color.white.opacity(0.16), lineWidth: 0.75))
        }
        .buttonStyle(IslandButtonStyle())
        .disabled(!canMute)
        .opacity(canMute ? 1 : 0.5)
        .accessibilityLabel(L10n.tr("Mikrofon"))
        .accessibilityValue(isMuted ? L10n.tr("Kapalı") : L10n.tr("Açık"))
    }

    @ViewBuilder private var appSection: some View {
        if accessibilityGranted {
            VStack(spacing: Self.buttonSpacing) {
                ForEach(rows.indices, id: \.self) { index in
                    HStack(spacing: Self.buttonSpacing) {
                        ForEach(rows[index]) { shortcutButton($0) }
                    }
                }
                if let hangUp = destructive.first { hangUpRow(hangUp) }
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(L10n.tr("Kamera ve paylaşım düğmeleri için Erişilebilirlik izni gerekir."))
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.62))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                Button(action: onGrantAccess) {
                    Text(L10n.tr("İzin ver"))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.95))
                        .frame(maxWidth: .infinity)
                        .frame(height: 28)
                        .background(Capsule().fill(Color.white.opacity(0.14)))
                        .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
                }
                .buttonStyle(IslandButtonStyle())
            }
            .frame(height: Self.permissionHeight, alignment: .topLeading)
        }
    }

    private var rows: [[CallShortcut]] {
        stride(from: 0, to: plain.count, by: 2).map { Array(plain[$0..<min($0 + 2, plain.count)]) }
    }

    private func shortcutButton(_ shortcut: CallShortcut) -> some View {
        Button { onShortcut(shortcut) } label: {
            HStack(spacing: 5) {
                Image(systemName: shortcut.action.symbol).font(.system(size: 11, weight: .semibold))
                Text(shortcut.action.title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white.opacity(0.92))
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity)
            .frame(height: Self.buttonHeight)
            .background(Capsule().fill(Color.white.opacity(0.12)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
        }
        .buttonStyle(IslandButtonStyle())
        .accessibilityLabel(shortcut.action.title)
    }

    private func hangUpRow(_ shortcut: CallShortcut) -> some View {
        HStack(spacing: Self.buttonSpacing) {
            if confirmingHangUp {
                Button { confirmingHangUp = false } label: {
                    Text(L10n.tr("Vazgeç"))
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.92))
                        .frame(maxWidth: .infinity).frame(height: Self.buttonHeight)
                        .background(Capsule().fill(Color.white.opacity(0.12)))
                }
                .buttonStyle(IslandButtonStyle())
            }
            Button {
                if confirmingHangUp { confirmingHangUp = false; onShortcut(shortcut) } else { confirmingHangUp = true }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: shortcut.action.symbol).font(.system(size: 11, weight: .semibold))
                    Text(confirmingHangUp ? L10n.tr("Görüşmeden ayrıl") : shortcut.action.title)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
                .foregroundStyle(.white)
                .padding(.horizontal, 8)
                .frame(maxWidth: .infinity)
                .frame(height: Self.buttonHeight)
                .background(Capsule().fill(Color.red.opacity(confirmingHangUp ? 0.85 : 0.5)))
            }
            .buttonStyle(IslandButtonStyle())
            .accessibilityLabel(shortcut.action.title)
        }
    }

    private var frontButton: some View {
        Button(action: onBringToFront) {
            Text(L10n.tr("Uygulamayı öne getir"))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.92))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
                .frame(height: Self.footerHeight)
                .background(Capsule().fill(Color.white.opacity(0.12)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
        }
        .buttonStyle(IslandButtonStyle())
        .accessibilityLabel(L10n.tr("Uygulamayı öne getir"))
    }
}

enum CallControlFormat {
    static func elapsed(since start: Date, now: Date) -> String {
        LiveActivityFormat.countdown(max(0, now.timeIntervalSince(start)))
    }
}

/// Live wrapper: observes the service, re-reads Accessibility every second.
private struct CallControlCardContainer: View {
    @ObservedObject var service: CallControlsService
    @ObservedObject var mic: MicMuteController
    let accessibilityGranted: () -> Bool
    let grantAccess: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            if let session = service.session {
                CallControlCardView(
                    appName: service.displayName, startedAt: session.startedAt, now: timeline.date,
                    isMuted: mic.isMuted, canMute: mic.canMute, accessibilityGranted: accessibilityGranted(),
                    shortcuts: service.shortcuts,
                    onToggleMute: { service.toggleMute() },
                    onShortcut: { service.perform($0) },
                    onGrantAccess: grantAccess,
                    onBringToFront: { service.bringToFront() })
            }
        }
    }
}

private final class CallControlPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private final class CallControlHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Owns the card's panel; dismisses on outside click or Esc.
@MainActor
final class CallControlCardController {
    private let service: CallControlsService
    private let accessibilityGranted: () -> Bool
    private let grantAccess: () -> Void
    private var panel: CallControlPanel?
    private var globalMonitor: Any?
    private var localMonitor: Any?
    private var lastOutsideDismiss = Date.distantPast
    private(set) var isVisible = false

    init(service: CallControlsService, accessibilityGranted: @escaping () -> Bool, grantAccess: @escaping () -> Void) {
        self.service = service
        self.accessibilityGranted = accessibilityGranted
        self.grantAccess = grantAccess
    }

    func toggle() {
        if isVisible { dismiss(); return }
        // The click that closed the card by landing outside it is the same click on the pill: do not reopen.
        guard Date().timeIntervalSince(lastOutsideDismiss) > 0.3 else { return }
        present()
    }

    func present() {
        guard let session = service.session else { return }
        let screen = Self.pillScreen()
        let metrics = LiveActivityLayout.metrics(for: screen)
        let pillFrame = LiveActivityLayout.frame(on: screen.frame, visibleFrame: screen.visibleFrame, metrics: metrics)
        let size = NSSize(width: CallControlCardView.width,
                          height: CallControlCardView.height(for: service.shortcuts, accessibilityGranted: accessibilityGranted()))
        let frame = AgentDetailPlacement.frame(pillFrame: pillFrame, metrics: metrics, hasSecondary: false, side: .leading,
                                               size: size, screenFrame: screen.frame)
        let panel = self.panel ?? makePanel()
        self.panel = panel
        let view = CallControlCardContainer(service: service, mic: service.mic,
                                            accessibilityGranted: accessibilityGranted, grantAccess: grantAccess)
        let host = CallControlHostingView(rootView: AnyView(view))
        host.autoresizingMask = [.width, .height]
        panel.contentView = host
        panel.setFrame(frame, display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        isVisible = true
        installMonitors()
    }

    func dismiss() {
        guard isVisible else { return }
        panel?.orderOut(nil)
        panel?.contentView = nil
        isVisible = false
        removeMonitors()
    }

    private func makePanel() -> CallControlPanel {
        let panel = CallControlPanel(contentRect: NSRect(x: 0, y: 0, width: CallControlCardView.width, height: 200),
                                     styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.onCancel = { [weak self] in self?.dismiss() }
        return panel
    }

    private static func pillScreen() -> NSScreen {
        let mouse = NSEvent.mouseLocation
        return NSScreen.screens.first { $0.frame.contains(mouse) } ?? NSScreen.main ?? NSScreen.screens[0]
    }

    private func installMonitors() {
        removeMonitors()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.dismissFromOutside() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { self.dismiss(); return nil }
                return event
            }
            if event.window !== self.panel { self.dismissFromOutside() }
            return event
        }
    }

    private func dismissFromOutside() {
        guard isVisible else { return }
        lastOutsideDismiss = Date()
        dismiss()
    }

    private func removeMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
    }
}
