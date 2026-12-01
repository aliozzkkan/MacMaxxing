import AppKit

/// `Çentik` biçimi seçilen çentiksiz ekranlarda, ada kapalıyken ekranın üst ortasına yapışık siyah,
/// altı yuvarlak bir "sanal çentik" çizer; hap, HUD ve ada paneli bunun içinden büyür.
/// Fare olaylarını geçirir; menü çubuğunu engellemez.
@MainActor
final class VirtualNotchController {
    /// Sanal çentik şekli: üst kenar düz, alt köşeler yuvarlak (gerçek çentik gibi).
    final class ShapeView: NSView {
        override var isFlipped: Bool { false }
        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.backgroundColor = NSColor.black.cgColor
            layer?.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner]
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }
        override func layout() {
            super.layout()
            layer?.cornerRadius = min(LiveActivityLayout.bottomCornerRadius, bounds.height * 0.46)
        }
    }

    private var panels: [String: NSPanel] = [:]
    private var openDisplayID: String?
    private let preferences: IslandScreenPreferences

    init(preferences: IslandScreenPreferences = .shared) {
        self.preferences = preferences
    }

    /// Şu an görünen sanal çentik ekranlarının kimlikleri (test ve hata ayıklama için).
    var visibleDisplayIDs: Set<String> { Set(panels.filter { $0.value.isVisible }.keys) }

    /// Ada bu ekranda açıkken sanal çentik gizlenir (panelin kendi çentik köprüsü onun yerini alır).
    func setIslandOpen(on screen: NSScreen?) {
        let id = screen.map(IslandScreenResolver.displayID(of:))
        guard id != openDisplayID else { return }
        openDisplayID = id
        refresh()
    }

    /// Ekranlar ya da tercihler değişince panelleri kurar, yerleştirir ve gereksizleri kaldırır.
    func refresh() {
        var wanted: Set<String> = []
        for screen in NSScreen.screens {
            let id = IslandScreenResolver.displayID(of: screen)
            guard IslandScreenResolver.isAllowed(screen, preferences: preferences),
                  let notch = IslandScreenResolver.notchMetrics(for: screen, preferences: preferences),
                  notch.isVirtual else { continue }
            wanted.insert(id)
            let panel = panels[id] ?? makePanel()
            panels[id] = panel
            panel.setFrame(
                NSRect(
                    x: screen.frame.midX - notch.width / 2, y: screen.frame.maxY - notch.height,
                    width: notch.width, height: notch.height
                ),
                display: true
            )
            if id == openDisplayID {
                panel.orderOut(nil)
            } else {
                panel.orderFrontRegardless()
            }
        }
        for id in panels.keys where !wanted.contains(id) {
            panels[id]?.orderOut(nil)
            panels[id] = nil
        }
    }

    func tearDown() {
        panels.values.forEach { $0.orderOut(nil) }
        panels.removeAll()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: LiveActivityLayout.fallbackNotchWidth, height: 32),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = false
        // Hap ve ada panelinin hemen altında kalır.
        panel.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        panel.ignoresMouseEvents = true
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        let view = ShapeView(frame: NSRect(origin: .zero, size: panel.frame.size))
        view.autoresizingMask = [.width, .height]
        panel.contentView = view
        return panel
    }
}
