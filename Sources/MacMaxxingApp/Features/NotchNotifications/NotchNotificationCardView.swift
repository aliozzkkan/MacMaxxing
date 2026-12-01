import AppKit
import MacMaxxingCore
import SwiftUI

/// Pinned Liquid Glass card under the pill: sender, text, relative time and the actions.
struct NotchNotificationCardView: View {
    static let width: CGFloat = 320
    static let padding: CGFloat = 14
    static let maxBodyLines = 6

    let entry: NotificationEntry
    var icon: NSImage?
    var olderCount = 0
    var now = Date()
    var onOpen: () -> Void = {}
    var onClose: () -> Void = {}
    var onOlder: () -> Void = {}

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var appeared = false

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            VStack(alignment: .leading, spacing: 3) {
                if !entry.previewHidden {
                    Text(entry.title)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if let subtitle = entry.subtitle {
                        Text(subtitle)
                            .font(.system(size: 12, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.78))
                            .lineLimit(1)
                    }
                }
                if let body = entry.body {
                    Text(body)
                        .font(.system(size: 12, weight: .regular, design: .rounded))
                        .foregroundStyle(.white.opacity(entry.previewHidden ? 0.62 : 0.7))
                        .lineLimit(Self.maxBodyLines)
                        .truncationMode(.tail)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            footer
        }
        .padding(Self.padding)
        .frame(width: Self.width, alignment: .topLeading)
        .fixedSize(horizontal: false, vertical: true)
        .background { glass }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
        .environment(\.colorScheme, .dark)
        .scaleEffect(reduceMotion || appeared ? 1 : 0.94, anchor: .top)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.38, dampingFraction: 0.82)) {
                appeared = true
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var glass: some View {
        ZStack {
            if reduceTransparency {
                Color(white: 0.1)
            } else if #available(macOS 26.0, *) {
                Color.clear.glassEffect(.regular, in: shape)
            } else {
                AppGlassMaterialView()
            }
            Color.black.opacity(reduceTransparency ? 0.2 : 0.38)
        }
    }

    private var header: some View {
        HStack(spacing: 10) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().scaledToFill()
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    Image(systemName: "bell.fill").font(.system(size: 14, weight: .semibold)).foregroundStyle(.white.opacity(0.85))
                }
            }
            .frame(width: 24, height: 24)
            Text(entry.appName)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.9))
                .lineLimit(1)
                .truncationMode(.tail)
            Spacer(minLength: 8)
            Text(Self.relativeTime(since: entry.receivedAt, now: now))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.5))
                .lineLimit(1)
                .fixedSize()
        }
        .frame(height: 26)
    }

    private var footer: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                button(L10n.tr("Aç"), prominent: true, action: onOpen)
                button(L10n.tr("Kapat"), prominent: false, action: onClose)
            }
            if olderCount > 0 || entry.isStack {
                Button(action: onOlder) {
                    HStack(spacing: 4) {
                        Image(systemName: "square.stack.fill").font(.system(size: 10, weight: .semibold))
                        Text(olderCount > 0 ? L10n.tr("Sonrakiler (\(olderCount))") : L10n.tr("Sonrakiler"))
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                    }
                    .foregroundStyle(.white.opacity(0.7))
                    .frame(maxWidth: .infinity, minHeight: 20)
                }
                .buttonStyle(IslandButtonStyle())
                .disabled(olderCount == 0)
                .accessibilityLabel(L10n.tr("Sonrakiler"))
            }
        }
    }

    private func button(_ title: String, prominent: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(prominent ? 0.95 : 0.8))
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(Capsule().fill(Color.white.opacity(prominent ? 0.16 : 0.08)))
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
        }
        .buttonStyle(IslandButtonStyle())
        .accessibilityLabel(title)
    }

    static func relativeTime(since date: Date, now: Date) -> String {
        if now.timeIntervalSince(date) < 5 { return L10n.tr("şimdi") }
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

// MARK: - Placement

enum NotchNotificationCardPlacement {
    /// Centered under the notch/pill, a small gap below the pill, clamped to the screen.
    static func frame(screenFrame: NSRect, pillHeight: CGFloat, size: NSSize) -> NSRect {
        var x = screenFrame.midX - size.width / 2
        x = max(min(x, screenFrame.maxX - size.width - 4), screenFrame.minX + 4)
        let y = screenFrame.maxY - pillHeight - 4 - size.height
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }
}

// MARK: - Panel

private final class NotificationCardPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private final class NotificationCardHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// The card's window: opens under the pill, closes on Esc or a click elsewhere.
@MainActor
final class NotchNotificationCardPresenter {
    private let controller: NotchNotificationsController
    private let apps: NotificationAppResolving
    private var panel: NotificationCardPanel?
    private var globalMonitor: Any?
    private var localMonitor: Any?

    init(controller: NotchNotificationsController, apps: NotificationAppResolving) {
        self.controller = controller
        self.apps = apps
    }

    var isVisible: Bool { panel?.isVisible ?? false }

    func show() {
        guard let entry = controller.currentEntry else { return }
        let screen = NSScreen.screens.first(where: { $0.frame.contains(NSEvent.mouseLocation) }) ?? NSScreen.main
        guard let screen else { return }
        let view = NotchNotificationCardView(
            entry: entry, icon: apps.icon(forAppNamed: entry.appName), olderCount: controller.olderCount,
            onOpen: { [weak self] in self?.controller.openCurrent() },
            onClose: { [weak self] in self?.controller.closeCurrent() },
            onOlder: { [weak self] in
                self?.controller.showOlder()
                self?.show()
            }
        )
        let host = NotificationCardHostingView(rootView: AnyView(view))
        let size = host.fittingSize
        let panel = self.panel ?? makePanel()
        panel.contentView = host
        let metrics = LiveActivityLayout.metrics(for: screen)
        panel.setFrame(NotchNotificationCardPlacement.frame(screenFrame: screen.frame, pillHeight: metrics.height, size: size), display: true)
        panel.orderFrontRegardless()
        panel.makeKey()
        self.panel = panel
        installMonitors()
    }

    func hide() {
        panel?.orderOut(nil)
        panel?.contentView = nil
        removeMonitors()
    }

    private func makePanel() -> NotificationCardPanel {
        let panel = NotificationCardPanel(
            contentRect: NSRect(x: 0, y: 0, width: NotchNotificationCardView.width, height: 120),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.onCancel = { [weak self] in self?.dismissAll() }
        return panel
    }

    private func dismissAll() {
        controller.dismissCurrent()
    }

    private func installMonitors() {
        removeMonitors()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.hide() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown]) { [weak self] event in
            if event.keyCode == 53 { self?.dismissAll(); return nil }
            return event
        }
    }

    private func removeMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
    }
}
