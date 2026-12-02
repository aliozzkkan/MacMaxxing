import AppKit
import Charts
import Combine
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

@MainActor
final class WidgetLibraryWindowController {
    static let sizing = AppWindowSizing(
        defaultSize: NSSize(width: 880, height: 620),
        minimumSize: NSSize(width: 720, height: 520)
    )

    private var panel: NSPanel?
    private let sizeGuard = AppWindowSizeGuard(sizing: WidgetLibraryWindowController.sizing)
    private let model = WidgetLibraryViewModel()

    func show(
        settings: AppSettings,
        packages: [WidgetLibraryPackageItem] = [],
        consentGate: PackageConsentGate? = nil,
        onVisibilityChanged: @escaping (DashboardWidgetID, Bool) -> Void,
        onWidgetAdded: @escaping (DashboardWidgetID, AppWidgetSize) -> Bool,
        targetSlot: DashboardLayoutSlot? = nil,
        onWidgetSelected: @escaping (DashboardWidgetID, DashboardLayoutSlot) -> Bool = { _, _ in false },
        catalogActions: WidgetLibraryCatalogActions? = nil,
        fileInstaller: WidgetFileInstaller? = nil,
        catalogState: WidgetLibraryCatalogState = .live,
        developerModeEnabled: Bool = false,
        onOpenDeveloper: @escaping () -> Void = {},
        onPackagesChanged: @escaping () async -> Void = {}
    ) {
        model.configure(
            settings: settings,
            packages: packages,
            consentGate: consentGate,
            targetSlot: targetSlot,
            onVisibilityChanged: onVisibilityChanged,
            onWidgetAdded: onWidgetAdded,
            onWidgetSelected: onWidgetSelected,
            catalogActions: catalogActions,
            fileInstaller: fileInstaller,
            catalogState: catalogState,
            developerModeEnabled: developerModeEnabled,
            onOpenDeveloper: onOpenDeveloper,
            onPackagesChanged: onPackagesChanged,
            onClose: { [weak self] in self?.close() }
        )

        let panel = panel ?? makePanel()
        if self.panel == nil {
            self.panel = panel
            panel.setSwiftUIContent(WidgetLibraryRootView(model: model))
            panel.place(Self.sizing, on: NSScreen.main)
        }

        panel.orderFrontRegardless()
        panel.makeKey()
        NSApp.activate(ignoringOtherApps: true)
    }

    func update(
        settings: AppSettings,
        packages: [WidgetLibraryPackageItem],
        catalogState: WidgetLibraryCatalogState? = nil
    ) {
        // show() supplies fresh content. Publishing while closed needlessly
        // invalidates the retained library.
        guard panel?.isVisible == true else { return }

        model.update(settings: settings, packages: packages, catalogState: catalogState)
    }

    private func close() {
        panel?.close()
    }

    private func makePanel() -> NSPanel {
        let panel = NSPanel(
            contentRect: NSRect(origin: .zero, size: Self.sizing.defaultSize),
            styleMask: [.titled, .resizable, .utilityWindow, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        panel.title = L10n.tr("Widget Kütüphanesi")
        panel.titleVisibility = .hidden
        panel.titlebarAppearsTransparent = true
        panel.titlebarSeparatorStyle = .none
        panel.standardWindowButton(.closeButton)?.isHidden = true
        panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
        panel.standardWindowButton(.zoomButton)?.isHidden = true
        panel.isMovableByWindowBackground = true
        AppWindowChrome.configure(panel)
        panel.delegate = sizeGuard
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        return panel
    }

}
