import AppKit
import MacMaxxingCore
import UniformTypeIdentifiers

// MARK: - Pure rules

/// Pin window sizing: 1:1 with the capture, scaled down only when it would exceed 60 % of the screen.
enum CapturePinSizing {
    static let screenFraction: CGFloat = 0.6
    static let chromeInset: CGFloat = 4
    static let opacityChoices: [Double] = [0.5, 0.75, 1.0]

    /// Size of the image inside the pin; never upscaled, aspect ratio kept.
    static func imageSize(for image: CGSize, screen: CGSize) -> CGSize {
        guard image.width > 0, image.height > 0, screen.width > 0, screen.height > 0 else { return .zero }
        let scale = min(1, screen.width * screenFraction / image.width, screen.height * screenFraction / image.height)
        return CGSize(width: (image.width * scale).rounded(), height: (image.height * scale).rounded())
    }

    /// Window size: the image plus the thin glass frame around it.
    static func windowSize(for image: CGSize, screen: CGSize) -> CGSize {
        let fitted = imageSize(for: image, screen: screen)
        guard fitted != .zero else { return .zero }
        return CGSize(width: fitted.width + chromeInset * 2, height: fitted.height + chromeInset * 2)
    }
}

/// Capture timer choices and the palette command ids that belong to the feature's pin and timer additions.
enum CaptureTimerOption {
    static let delays = [0, 3, 5, 10]
    static let paletteDelays = [5, 10]
    static let closePinsCommandID = "element-capture.close-pins"

    static func commandID(mode: ElementCaptureMode, seconds: Int) -> String { "element-capture.\(mode.rawValue)-\(seconds)s" }

    static func normalized(_ seconds: Int) -> Int { delays.contains(seconds) ? seconds : 0 }
}

// MARK: - Window

private final class CapturePinPanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }
    var onClose: (() -> Void)?

    override func keyDown(with event: NSEvent) {
        let isCommandW = event.modifierFlags.contains(.command) && event.charactersIgnoringModifiers == "w"
        if event.keyCode == 53 || isCommandW { onClose?() } else { super.keyDown(with: event) }
    }

    override func cancelOperation(_ sender: Any?) { onClose?() }
}

private final class CapturePinContentView: NSView {
    var onCopy: () -> Void = {}
    var onSave: () -> Void = {}
    var onOpacity: (Double) -> Void = { _ in }
    var onClose: () -> Void = {}
    private let closeButton = NSButton()
    private var tracking: NSTrackingArea?

    init(image: CGImage, size: CGSize) {
        super.init(frame: NSRect(origin: .zero, size: size))
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.cornerCurve = .continuous
        layer?.masksToBounds = true
        layer?.borderWidth = 1
        layer?.borderColor = NSColor.white.withAlphaComponent(0.22).cgColor

        // Glass frame (the behind-window material works on every supported macOS version).
        let glass = NSVisualEffectView(frame: bounds)
        glass.material = .hudWindow
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.appearance = NSAppearance(named: .darkAqua)
        glass.autoresizingMask = [.width, .height]
        addSubview(glass)

        let inset = CapturePinSizing.chromeInset
        let imageView = NSImageView(frame: bounds.insetBy(dx: inset, dy: inset))
        imageView.image = NSImage(cgImage: image, size: imageView.frame.size)
        imageView.imageScaling = .scaleProportionallyUpOrDown
        imageView.wantsLayer = true
        imageView.layer?.cornerRadius = 9
        imageView.layer?.cornerCurve = .continuous
        imageView.layer?.masksToBounds = true
        imageView.autoresizingMask = [.width, .height]
        imageView.setAccessibilityLabel(L10n.tr("Sabitlenmiş yakalama"))
        addSubview(imageView)

        closeButton.isBordered = false
        closeButton.image = NSImage(systemSymbolName: "xmark.circle.fill", accessibilityDescription: L10n.tr("Kapat"))
        closeButton.contentTintColor = .white
        closeButton.target = self
        closeButton.action = #selector(closePressed)
        closeButton.toolTip = L10n.tr("Kapat")
        closeButton.frame = NSRect(x: bounds.width - 26, y: bounds.height - 26, width: 20, height: 20)
        closeButton.autoresizingMask = [.minXMargin, .minYMargin]
        closeButton.alphaValue = 0
        addSubview(closeButton)
    }

    required init?(coder: NSCoder) { nil }

    override var mouseDownCanMoveWindow: Bool { true }

    @objc private func closePressed() { onClose() }

    override func updateTrackingAreas() {
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: bounds, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
        super.updateTrackingAreas()
    }

    override func mouseEntered(with event: NSEvent) { closeButton.animator().alphaValue = 1 }
    override func mouseExited(with event: NSEvent) { closeButton.animator().alphaValue = 0 }

    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2 { onCopy() } else { super.mouseDown(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        let menu = NSMenu()
        menu.addItem(item(L10n.tr("Kopyala"), #selector(copyPressed)))
        menu.addItem(item(L10n.tr("Kaydet…"), #selector(savePressed)))
        let opacity = NSMenuItem(title: L10n.tr("Opaklık"), action: nil, keyEquivalent: "")
        let submenu = NSMenu()
        for value in CapturePinSizing.opacityChoices {
            let entry = item("%\(Int(value * 100))", #selector(opacityPressed(_:)))
            entry.representedObject = value
            submenu.addItem(entry)
        }
        opacity.submenu = submenu
        menu.addItem(opacity)
        menu.addItem(.separator())
        menu.addItem(item(L10n.tr("Kapat"), #selector(closePressed)))
        return menu
    }

    private func item(_ title: String, _ action: Selector) -> NSMenuItem {
        let entry = NSMenuItem(title: title, action: action, keyEquivalent: "")
        entry.target = self
        return entry
    }

    @objc private func copyPressed() { onCopy() }
    @objc private func savePressed() { onSave() }
    @objc private func opacityPressed(_ sender: NSMenuItem) {
        if let value = sender.representedObject as? Double { onOpacity(value) }
    }
}

// MARK: - Controller

/// Keeps captures floating on screen. Pins are never persisted across launches.
@MainActor
final class CapturePinController {
    static let shared = CapturePinController()
    private var panels: [CapturePinPanel] = []
    var count: Int { panels.count }

    func pin(_ image: CGImage) {
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        let scale = screen?.backingScaleFactor ?? 2
        let visible = screen?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let pointSize = CGSize(width: CGFloat(image.width) / scale, height: CGFloat(image.height) / scale)
        let size = CapturePinSizing.windowSize(for: pointSize, screen: visible.size)
        guard size != .zero else { return }

        let panel = CapturePinPanel(contentRect: NSRect(origin: .zero, size: size),
                                    styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        let content = CapturePinContentView(image: image, size: size)
        panel.contentView = content
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        AppWindowChrome.configure(panel)
        panel.level = .floating
        panel.setContentSize(size)
        // Cascade so several pins do not hide each other.
        let offset = CGFloat(panels.count % 6) * 24
        panel.setFrameOrigin(NSPoint(x: visible.midX - size.width / 2 + offset, y: visible.midY - size.height / 2 - offset))

        let close: () -> Void = { [weak self, weak panel] in
            guard let self, let panel else { return }
            self.remove(panel)
        }
        panel.onClose = close
        content.onClose = close
        content.onCopy = { Self.copy(image) }
        content.onSave = { Self.save(image) }
        content.onOpacity = { [weak panel] value in panel?.alphaValue = CGFloat(value) }
        panels.append(panel)
        panel.orderFrontRegardless()
        panel.makeKey()
    }

    func closeAll() {
        for panel in panels { panel.orderOut(nil) }
        panels.removeAll()
    }

    private func remove(_ panel: CapturePinPanel) {
        panel.orderOut(nil)
        panels.removeAll { $0 === panel }
    }

    private static func copy(_ image: CGImage) {
        guard let data = try? ElementCapturePipeline.pngData(image) else { return }
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setData(data, forType: .png)
    }

    private static func save(_ image: CGImage) {
        guard let data = try? ElementCapturePipeline.pngData(image) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = L10n.tr("Sabitlenmiş yakalama") + ".png"
        NSApp.activate(ignoringOtherApps: true)
        guard AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { ScreenshotAnnotationService.reportSaveError(error) }
    }
}
