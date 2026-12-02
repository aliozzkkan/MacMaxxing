import AppKit
import MacMaxxingCore
import QuartzCore

enum TopBarHandleLayout {
    static func size(
        for placement: PanelPlacement,
        sizePercentage: Int,
        widthAdjustment: Int = AppSettings.defaultTopCapsuleWidthAdjustment
    ) -> NSSize {
        let scale = CGFloat(sizePercentage) / 100
        return NSSize(
            width: CGFloat(placement.handleWidth) * scale + CGFloat(widthAdjustment),
            height: CGFloat(placement.handleHeight) * scale
        )
    }

    static func frame(
        on screenFrame: NSRect,
        placement: PanelPlacement,
        offsetX: Int,
        offsetY: Int,
        sizePercentage: Int,
        widthAdjustment: Int = AppSettings.defaultTopCapsuleWidthAdjustment
    ) -> NSRect {
        let size = size(
            for: placement,
            sizePercentage: sizePercentage,
            widthAdjustment: widthAdjustment
        )
        return NSRect(
            x: screenFrame.midX - size.width / 2 + CGFloat(offsetX),
            y: screenFrame.maxY - size.height - CGFloat(placement.verticalOffset) - CGFloat(offsetY),
            width: size.width,
            height: size.height
        )
    }
}

@MainActor
final class TopBarHandleController: NSObject {
    private let window: NSPanel
    private let button: FileDropButton
    private var placement: PanelPlacement
    private let onToggle: (NSView) -> Void
    private let onMenuAction: (TopBarHandleMenuAction, NSView) -> Void
    private let onFilesDropped: ([URL]) -> Void
    private let onHoverChanged: (Bool) -> Void
    private let suppressor: TopSurfaceSuppressor
    private var currentPresentation = CapsulePresentation(title: L10n.tr("MacMaxxing"), accent: .neutral)
    private var offsetX = AppSettings.defaultTopCapsuleOffsetX
    private var offsetY = AppSettings.defaultTopCapsuleOffsetY
    private var sizePercentage = AppSettings.defaultTopCapsuleSizePercentage
    private var widthAdjustment = AppSettings.defaultTopCapsuleWidthAdjustment

    var anchorView: NSView {
        button
    }

    init(
        placement: PanelPlacement,
        onToggle: @escaping (NSView) -> Void,
        onMenuAction: @escaping (TopBarHandleMenuAction, NSView) -> Void,
        onFilesDropped: @escaping ([URL]) -> Void = { _ in },
        onHoverChanged: @escaping (Bool) -> Void = { _ in }
    ) {
        self.placement = placement
        self.onToggle = onToggle
        self.onMenuAction = onMenuAction
        self.onFilesDropped = onFilesDropped
        self.onHoverChanged = onHoverChanged

        let size = NSSize(width: placement.handleWidth, height: placement.handleHeight)
        window = NSPanel(
            contentRect: NSRect(origin: .zero, size: size),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary]
        window.hidesOnDeactivate = false

        suppressor = TopSurfaceSuppressor(window: window)
        button = FileDropButton(frame: NSRect(origin: .zero, size: size))
        button.isBordered = false
        button.title = L10n.tr("MacMaxxing")
        button.font = .systemFont(ofSize: 11, weight: .semibold)
        button.image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: L10n.tr("MacMaxxing"))
        button.imagePosition = .imageLeading
        button.alignment = .center
        button.lineBreakMode = .byTruncatingTail
        button.wantsLayer = true
        button.layer?.cornerRadius = size.height / 2
        button.layer?.backgroundColor = NSColor.black.cgColor
        button.layer?.borderWidth = 1
        button.layer?.borderColor = NSColor.white.withAlphaComponent(0.08).cgColor
        button.contentTintColor = .white
        button.setAccessibilityLabel(L10n.tr("MacMaxxing panelini aç"))

        super.init()
        button.target = self
        button.action = #selector(toggle)
        button.onFilesDropped = { [weak self] urls in
            self?.onFilesDropped(urls)
        }
        button.onHoverChanged = { [weak self] hovering in
            self?.onHoverChanged(hovering)
        }
        button.onContextMenuRequested = { [weak self] event in
            self?.showContextMenu(for: event)
        }
        button.onDragTargetChanged = { [weak self] targeted in
            self?.handleDragTargetChanged(targeted)
        }
        window.contentView = button
    }

    /// Hedef ekran değişince tutamacın yerleşimi (çentikli/çentiksiz) o ekrana göre yenilenir.
    func updatePlacement(for screen: NSScreen?) {
        guard let screen else { return }
        placement = PanelPlacementResolver.placement(for: ScreenProfileProvider.profile(for: screen))
    }

    func show(on screen: NSScreen?) {
        guard let screen = screen ?? NSScreen.main else {
            return
        }

        applyGeometry(on: screen)
        suppressor.show()
    }

    var isSuppressed: Bool { suppressor.isSuppressed }

    /// Test seam for the backing panel.
    var panelWindow: NSPanel { window }

    func setSuppressed(_ suppressed: Bool, animated: Bool = true) {
        suppressor.setSuppressed(suppressed, animated: animated)
    }

    func updateCustomization(
        offsetX: Int,
        offsetY: Int,
        sizePercentage: Int,
        widthAdjustment: Int,
        on screen: NSScreen?
    ) {
        self.offsetX = offsetX
        self.offsetY = offsetY
        self.sizePercentage = IslandScreenPreferences.shared.effectiveCapsuleSize(
            global: sizePercentage, on: screen ?? window.screen
        )
        self.widthAdjustment = widthAdjustment
        applyButtonGeometry()
        if let screen = screen ?? window.screen ?? NSScreen.main {
            applyGeometry(on: screen)
        }
        apply(currentPresentation)
    }

    func update(presentation: CapsulePresentation) {
        currentPresentation = presentation
        apply(presentation)
    }

    private func apply(_ presentation: CapsulePresentation) {
        let title = presentation.compactTitle(maxLength: 14)
        let scale = CGFloat(sizePercentage) / 100
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.monospacedDigitSystemFont(ofSize: 11 * scale, weight: .semibold),
            .foregroundColor: NSColor.white.withAlphaComponent(0.9)
        ]
        button.attributedTitle = NSAttributedString(string: " \(title)", attributes: attributes)
        let symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 11 * scale, weight: .semibold)
        button.image = NSImage(systemSymbolName: "bolt.fill", accessibilityDescription: L10n.tr("MacMaxxing"))?
            .withSymbolConfiguration(symbolConfiguration)
        button.setAccessibilityLabel(presentation.accessibilityLabel)
        button.contentTintColor = tintColor(for: presentation.accent)
    }

    private func applyGeometry(on screen: NSScreen) {
        let frame = TopBarHandleLayout.frame(
            on: screen.visibleFrame,
            placement: placement,
            offsetX: offsetX,
            offsetY: offsetY,
            sizePercentage: sizePercentage,
            widthAdjustment: widthAdjustment
        )
        window.setFrame(frame, display: true)
        button.frame = NSRect(origin: .zero, size: frame.size)
    }

    private func applyButtonGeometry() {
        let size = TopBarHandleLayout.size(
            for: placement,
            sizePercentage: sizePercentage,
            widthAdjustment: widthAdjustment
        )
        button.frame = NSRect(origin: .zero, size: size)
        button.layer?.cornerRadius = size.height / 2
    }

    func hide() {
        suppressor.hide()
    }

    @objc private func toggle() {
        onToggle(button)
    }

    private func showContextMenu(for event: NSEvent) {
        let menu = NSMenu(title: L10n.tr("MacMaxxing"))
        for item in TopBarHandleMenuItem.defaultItems {
            let menuItem = NSMenuItem(
                title: item.title,
                action: #selector(handleMenuItem(_:)),
                keyEquivalent: ""
            )
            menuItem.target = self
            menuItem.representedObject = item.action
            menuItem.image = NSImage(systemSymbolName: item.systemImageName, accessibilityDescription: item.title)
            menu.addItem(menuItem)

            if item.action == .widgetLibrary || item.action == .settings {
                menu.addItem(.separator())
            }
        }

        NSMenu.popUpContextMenu(menu, with: event, for: button)
    }

    @objc private func handleMenuItem(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? TopBarHandleMenuAction else {
            return
        }

        onMenuAction(action, button)
    }

    private func handleDragTargetChanged(_ targeted: Bool) {
        if targeted {
            apply(CapsulePresentation(title: L10n.tr("Bırak"), accent: .charging))
        } else {
            apply(currentPresentation)
        }
    }

    private func tintColor(for accent: CapsuleAccent) -> NSColor {
        switch accent {
        case .charging:
            return .systemGreen
        case .draining:
            return .systemOrange
        case .warning:
            return .systemYellow
        case .neutral:
            return .white
        }
    }

}

final class FileDropButton: NSButton {
    var onFilesDropped: (([URL]) -> Void)?
    var onHoverChanged: ((Bool) -> Void)?
    var onContextMenuRequested: ((NSEvent) -> Void)?
    var onDragTargetChanged: ((Bool) -> Void)?
    private var trackingArea: NSTrackingArea?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        registerForDraggedTypes([.fileURL])
    }

    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        setEmphasized(true)
        onDragTargetChanged?(true)
        return .copy
    }

    override func draggingExited(_ sender: NSDraggingInfo?) {
        setEmphasized(false)
        onDragTargetChanged?(false)
    }

    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = sender.draggingPasteboard.readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
        guard !urls.isEmpty else {
            setEmphasized(false)
            onDragTargetChanged?(false)
            return false
        }

        onFilesDropped?(urls)
        setEmphasized(false)
        onDragTargetChanged?(false)
        return true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let trackingArea {
            removeTrackingArea(trackingArea)
        }
        let area = NSTrackingArea(
            rect: bounds,
            options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func mouseEntered(with event: NSEvent) {
        setEmphasized(true)
        onHoverChanged?(true)
    }

    override func mouseExited(with event: NSEvent) {
        setEmphasized(false)
        onHoverChanged?(false)
    }

    override func rightMouseDown(with event: NSEvent) {
        onContextMenuRequested?(event)
    }

    private func setEmphasized(_ emphasized: Bool) {
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.16
            animator().layer?.backgroundColor = NSColor.black
                .withAlphaComponent(1)
                .cgColor
            animator().layer?.borderColor = NSColor.white
                .withAlphaComponent(emphasized ? 0.18 : 0.08)
                .cgColor
            animator().layer?.transform = CATransform3DMakeScale(emphasized ? 1.025 : 1.0, emphasized ? 1.025 : 1.0, 1)
        }
    }

}
