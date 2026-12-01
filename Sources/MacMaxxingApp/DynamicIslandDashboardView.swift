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

@MainActor
final class WidgetLibraryViewModel: ObservableObject {
    struct Content {
        var settings = AppSettings.default
        var packages: [WidgetLibraryPackageItem] = []
        var targetSlot: DashboardLayoutSlot?
        var catalogState = WidgetLibraryCatalogState.live
        var developerModeEnabled = false
    }

    @Published private(set) var content = Content()
    /// The consent sheet waiting for the user; the package is placed only after approval.
    @Published private(set) var pendingConsent: PackageConsentRequest?

    /// The placement that waits for the consent sheet; true when the package was placed.
    private var pendingPlacement: (() -> Bool)?
    private var consentGate: PackageConsentGate?
    private var onVisibilityChanged: (DashboardWidgetID, Bool) -> Void = { _, _ in }
    private var onWidgetAdded: (DashboardWidgetID, AppWidgetSize) -> Bool = { _, _ in false }
    private var onWidgetSelected: (DashboardWidgetID, DashboardLayoutSlot) -> Bool = { _, _ in false }
    private var onOpenDeveloper: () -> Void = {}
    private var onPackagesChanged: () async -> Void = {}
    private var onClose: () -> Void = {}
    /// Install, update, rollback and report against the signed catalog; nil in contexts without a catalog.
    private(set) var catalogActions: WidgetLibraryCatalogActions?
    /// The placement that waits for a catalog install to finish.
    private var catalogPlacement: (() -> Bool)?
    /// Installs a `.mxwidget` file through the same checks and consent as the catalog; nil without a store.
    private(set) var fileInstaller: WidgetFileInstaller?

    func configure(
        settings: AppSettings,
        packages: [WidgetLibraryPackageItem] = [],
        consentGate: PackageConsentGate? = nil,
        targetSlot: DashboardLayoutSlot?,
        onVisibilityChanged: @escaping (DashboardWidgetID, Bool) -> Void,
        onWidgetAdded: @escaping (DashboardWidgetID, AppWidgetSize) -> Bool,
        onWidgetSelected: @escaping (DashboardWidgetID, DashboardLayoutSlot) -> Bool,
        catalogActions: WidgetLibraryCatalogActions? = nil,
        fileInstaller: WidgetFileInstaller? = nil,
        catalogState: WidgetLibraryCatalogState = .live,
        developerModeEnabled: Bool = false,
        onOpenDeveloper: @escaping () -> Void = {},
        onPackagesChanged: @escaping () async -> Void = {},
        onClose: @escaping () -> Void
    ) {
        self.catalogActions = catalogActions
        self.fileInstaller = fileInstaller
        self.onOpenDeveloper = onOpenDeveloper
        self.onPackagesChanged = onPackagesChanged
        catalogPlacement = nil
        catalogActions?.cancel()
        self.consentGate = consentGate
        self.onVisibilityChanged = onVisibilityChanged
        self.onWidgetAdded = onWidgetAdded
        self.onWidgetSelected = onWidgetSelected
        self.onClose = onClose
        pendingConsent = nil
        pendingPlacement = nil
        content = Content(
            settings: settings,
            packages: packages,
            targetSlot: targetSlot,
            catalogState: catalogState,
            developerModeEnabled: developerModeEnabled
        )
    }

    func update(
        settings: AppSettings,
        packages: [WidgetLibraryPackageItem]? = nil,
        catalogState: WidgetLibraryCatalogState? = nil
    ) {
        let packages = packages ?? content.packages
        let catalogState = catalogState ?? content.catalogState
        guard content.settings != settings || content.packages != packages || content.catalogState != catalogState else {
            return
        }
        var updatedContent = content
        updatedContent.settings = settings
        updatedContent.packages = packages
        updatedContent.catalogState = catalogState
        content = updatedContent
        // The package was removed or replaced while its sheet was open: that consent is stale.
        if let pending = pendingConsent,
           !packages.contains(where: { $0.manifest == pending.manifest }) {
            cancelConsent()
        }
    }

    func changeVisibility(of widget: DashboardWidgetID, to isVisible: Bool) {
        onVisibilityChanged(widget, isVisible)
    }

    /// Adds a package to the active page at its declared default size; one that declares
    /// permission-bearing capabilities the user has not granted waits for consent first.
    func add(_ widget: DashboardWidgetID) {
        guard let item = packageItem(for: widget) else { return }
        place(item) { [onWidgetAdded] in onWidgetAdded(widget, item.presentation.defaultSize) }
    }

    /// Places a package into a template slot, with the same consent rule as `add`.
    func select(_ widget: DashboardWidgetID, in slot: DashboardLayoutSlot) {
        guard let item = packageItem(for: widget) else { return }
        place(item) { [weak self] in
            guard let self, self.onWidgetSelected(widget, slot) else { return false }
            self.onClose()
            return true
        }
    }

    private func packageItem(for widget: DashboardWidgetID) -> WidgetLibraryPackageItem? {
        guard case .package(let id) = widget else { return nil }
        // Until capability registration finished it is unknown what needs consent.
        guard consentGate?.isReady != false else { return nil }
        return content.packages.first(where: { $0.id == id })
    }

    private func place(_ item: WidgetLibraryPackageItem, placement: @escaping () -> Bool) {
        if item.isCatalogInstall {
            // A catalog package is downloaded and verified first; the consent sheet comes before anything is installed.
            guard item.unavailable == nil, let entry = item.catalogEntry, let actions = catalogActions else { return }
            catalogPlacement = placement
            Task { await actions.requestInstall(entry) }
            return
        }
        if let request = consentGate?.requestForAdding(item.manifest, origin: item.origin) {
            pendingPlacement = placement
            pendingConsent = request
            return
        }
        _ = placement()
    }

    /// Places the package, then grants what the sheet showed; a failed placement grants nothing.
    func approveConsent() {
        guard let request = pendingConsent, let placement = pendingPlacement else { return }
        pendingConsent = nil
        pendingPlacement = nil
        if placement() {
            consentGate?.approve(request)
        }
    }

    func cancelConsent() {
        pendingConsent = nil
        pendingPlacement = nil
    }

    func openDeveloper() {
        onOpenDeveloper()
    }

    // MARK: Catalog

    /// Installs (or updates) after the user approved the catalog consent sheet; a new install is then placed.
    func approveCatalog() {
        guard let actions = catalogActions, let pending = actions.pending else { return }
        let placement = catalogPlacement
        catalogPlacement = nil
        Task { [weak self] in
            let ids = await actions.approve()
            await self?.onPackagesChanged()
            if case .install(let entry, _) = pending, ids.contains(entry.id) { _ = placement?() }
        }
    }

    func cancelCatalog() {
        catalogPlacement = nil
        catalogActions?.cancel()
    }

    // MARK: Widget files

    /// Hands dropped files to the installer; only `.mxwidget` files are taken.
    func installFiles(_ urls: [URL]) {
        guard let installer = fileInstaller else { return }
        let files = urls.filter(WidgetFileInstaller.isWidgetFile)
        guard !files.isEmpty else { return }
        Task { for file in files { await installer.prepare(fileURL: file) } }
    }

    /// Installs the approved file, then places the package like an approved catalog install:
    /// first free spot, default size. A package that is already on the dashboard keeps its place.
    func approveFile() {
        guard let installer = fileInstaller, installer.pending != nil else { return }
        Task { [weak self] in
            let ids = await installer.approve()
            await self?.onPackagesChanged()
            for id in ids { self?.placeInstalledFile(id) }
        }
    }

    func cancelFile() {
        fileInstaller?.cancel()
    }

    private func placeInstalledFile(_ id: WidgetPackageID) {
        let widget = DashboardWidgetID.package(id)
        guard !content.settings.visibleWidgets.contains(widget),
              let item = content.packages.first(where: { $0.id == id }) else { return }
        _ = onWidgetAdded(widget, item.presentation.defaultSize)
    }

    func update(_ id: WidgetPackageID) {
        guard let actions = catalogActions,
              let offer = content.packages.first(where: { $0.id == id })?.updateOffer else { return }
        Task { await actions.requestUpdate(offer) }
    }

    func updateAll() {
        guard let actions = catalogActions else { return }
        Task { await actions.requestUpdateAll() }
    }

    func rollback(_ id: WidgetPackageID) {
        guard let actions = catalogActions else { return }
        Task { [weak self] in
            await actions.rollback(id)
            await self?.onPackagesChanged()
        }
    }

    func report(_ id: WidgetPackageID) {
        guard let item = content.packages.first(where: { $0.id == id }) else { return }
        catalogActions?.report(item)
    }

    func openSource(_ id: WidgetPackageID) {
        guard let item = content.packages.first(where: { $0.id == id }) else { return }
        catalogActions?.openSource(of: item)
    }

    func close() {
        onClose()
    }

    /// Reads the catalog and installed packages again (the offline, error and empty states' action).
    func retryCatalog() {
        let refresh = onPackagesChanged
        Task { await refresh() }
    }
}

private struct WidgetLibraryRootView: View {
    @ObservedObject var model: WidgetLibraryViewModel
    @State private var dropTargeted = false

    var body: some View {
        Group {
            if let installer = model.fileInstaller {
                WidgetFileInstallerObserver(installer: installer) { catalogLayer(installer) }
            } else {
                catalogLayer(nil)
            }
        }
        .overlay {
            if dropTargeted, WidgetFileDrop.isDraggingOnlyWidgetFiles {
                ZStack {
                    Color.black.opacity(0.4)
                    WidgetFileDropOverlay()
                }
                .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
                .allowsHitTesting(false)
            }
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropTargeted) { providers in
            dropTargeted = false
            return WidgetFileDrop.loadFileURLs(from: providers) { urls in model.installFiles(urls) }
        }
    }

    @ViewBuilder
    private func catalogLayer(_ installer: WidgetFileInstaller?) -> some View {
        if let actions = model.catalogActions {
            WidgetLibraryActionsObserver(actions: actions) { library(actions, installer: installer) }
        } else {
            library(nil, installer: installer)
        }
    }

    private func library(_ actions: WidgetLibraryCatalogActions?, installer: WidgetFileInstaller?) -> some View {
        let content = model.content
        return IslandWidgetEditorPopup(
            settings: content.settings,
            onClose: model.close,
            targetSlot: content.targetSlot,
            packages: content.packages,
            onPackageAdded: { model.add(.package($0)) },
            onPackageRemoved: { model.changeVisibility(of: .package($0), to: false) },
            onPackageSelected: { id, slot in model.select(.package(id), in: slot) },
            catalogState: content.catalogState,
            busyPackages: actions?.busy ?? [],
            statusText: installer?.statusText ?? actions?.statusText,
            offersDeveloperPanel: installer?.offersDeveloperPanel ?? false,
            developerModeEnabled: content.developerModeEnabled,
            onOpenDeveloper: model.openDeveloper,
            onUpdatePackage: { model.update($0) },
            onUpdateAll: model.updateAll,
            onRollbackPackage: { model.rollback($0) },
            onReportPackage: { model.report($0) },
            onOpenSource: { model.openSource($0) },
            onRetryCatalog: model.retryCatalog
        )
        .overlay {
            if let request = model.pendingConsent {
                PackageConsentOverlay(
                    request: request,
                    onApprove: model.approveConsent,
                    onCancel: model.cancelConsent
                )
                .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
            }
        }
        .overlay {
            if let pending = actions?.pending {
                WidgetLibraryCatalogConsent(
                    pending: pending,
                    onApprove: model.approveCatalog,
                    onCancel: model.cancelCatalog
                )
                .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
            }
        }
        .overlay {
            if let pending = installer?.pending {
                PackageConsentOverlay(
                    request: pending.request,
                    onApprove: model.approveFile,
                    onCancel: model.cancelFile
                )
                .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
            }
        }
    }
}

/// Re-renders the library when the file installer changes (pending consent, status).
private struct WidgetFileInstallerObserver<Content: View>: View {
    @ObservedObject var installer: WidgetFileInstaller
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// Re-renders the library when the catalog actions change (busy ids, status, pending consent).
private struct WidgetLibraryActionsObserver<Content: View>: View {
    @ObservedObject var actions: WidgetLibraryCatalogActions
    @ViewBuilder let content: () -> Content

    var body: some View { content() }
}

/// The consent sheet for a catalog install, one update, or all updates.
struct WidgetLibraryCatalogConsent: View {
    let pending: WidgetLibraryCatalogActions.Pending
    let onApprove: () -> Void
    let onCancel: () -> Void

    var body: some View {
        switch pending {
        case .install(_, let request), .update(_, let request):
            PackageConsentOverlay(request: request, onApprove: onApprove, onCancel: onCancel)
        case .updateAll(let offers, let requests):
            PackageUpdateAllOverlay(offers: offers, requests: requests, onApprove: onApprove, onCancel: onCancel)
        }
    }
}

private struct FloatingWidgetDetailPresenter: NSViewRepresentable {
    let popup: IslandPopup?
    let size: CGSize
    let opacity: Double
    let surfaceOpacity: Double
    /// Cam görünümde panelin açık/koyu teması; nil: klasik, pencere görünümüne dokunulmaz.
    var glassIsLight: Bool?
    let content: () -> AnyView

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> NSView {
        NSView(frame: .zero)
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        guard popup != nil else {
            context.coordinator.close()
            return
        }

        context.coordinator.show(
            rootView: AnyView(
                content()
                    // Detay yüzeyi isabet testine katılmaz; boş ve pasif alanlara
                    // basıldığında bu katman pencereyi sürükler.
                    .background(AppWindowDragArea())
                    .environment(\.detailSurfaceOpacity, opacity)
                    .environment(\.widgetDetailSurfaceOpacity, surfaceOpacity)
            ),
            size: NSSize(width: size.width, height: size.height),
            anchorWindow: nsView.window,
            glassIsLight: glassIsLight
        )
    }

    static func dismantleNSView(_ nsView: NSView, coordinator: Coordinator) {
        coordinator.close()
    }

    @MainActor
    final class Coordinator {
        private var panel: NSPanel?

        func show(rootView: AnyView, size: NSSize, anchorWindow: NSWindow?, glassIsLight: Bool?) {
            let panel = panel ?? makePanel()
            // Açık cam temasında AppKit denetimleri ve sistem renkleri de açık çözülsün.
            panel.appearance = glassIsLight.flatMap { NSAppearance(named: $0 ? .aqua : .darkAqua) }
            let shouldPlaceInitially = !panel.isVisible
            self.panel = panel

            // Fare basılıyken kök görünümü değiştirmek, mouseDown ile mouseUp
            // arasındaki Button kimliğini yok ederek tıklamayı düşürür.
            guard FloatingDetailUpdatePolicy.shouldRefreshContent(
                isVisible: panel.isVisible,
                isPointerButtonPressed: NSEvent.pressedMouseButtons != 0
            ) else {
                return
            }

            // Cam görünümde her açılış taze bir görünümle başlar; böylece açılış animasyonu yeniden oynar.
            if glassIsLight != nil, shouldPlaceInitially { panel.contentView = nil }

            if let hostingView = panel.contentView as? AppWindowHostingView<AnyView> {
                hostingView.rootView = rootView
            } else {
                panel.contentView = AppWindowHostingView(rootView: rootView)
            }

            panel.setContentSize(size)
            if shouldPlaceInitially {
                place(panel, beside: anchorWindow)
                panel.orderFrontRegardless()
                panel.makeKey()
            }
        }

        func close() {
            panel?.orderOut(nil)
        }

        private func makePanel() -> NSPanel {
            let panel = NSPanel(
                contentRect: NSRect(x: 0, y: 0, width: 600, height: 430),
                styleMask: [.titled, .utilityWindow, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            panel.title = L10n.tr("Widget Detayı")
            panel.titleVisibility = .hidden
            panel.titlebarAppearsTransparent = true
            panel.titlebarSeparatorStyle = .none
            panel.standardWindowButton(.closeButton)?.isHidden = true
            panel.standardWindowButton(.miniaturizeButton)?.isHidden = true
            panel.standardWindowButton(.zoomButton)?.isHidden = true
            panel.backgroundColor = .clear
            panel.isOpaque = false
            panel.hasShadow = true
            panel.isMovable = true
            // Teleprompter ile aynı pencere davranışı: kontroller tıklanabilir
            // kalırken detay yüzeyinin boş alanları pencereyi sürükler.
            panel.isMovableByWindowBackground = true
            AppWindowChrome.configure(panel)
            panel.minSize = NSSize(width: 320, height: 300)
            panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
            panel.hidesOnDeactivate = false
            panel.isReleasedWhenClosed = false
            return panel
        }

        /// Opens under the panel (not centred over it, where the panel window would cover it).
        private func place(_ panel: NSPanel, beside anchorWindow: NSWindow?) {
            let screen = anchorWindow?.screen ?? NSScreen.main
            guard let visibleFrame = screen?.visibleFrame else {
                panel.center()
                return
            }
            let midX = anchorWindow?.frame.midX ?? visibleFrame.midX
            let topLimit = AppWindowPlacement.panelBottom(on: screen, excluding: panel)
            panel.setFrameOrigin(AppWindowPlacement.origin(
                for: panel.frame.size, centeredOn: midX, in: visibleFrame, below: topLimit))
        }
    }
}

enum FloatingDetailUpdatePolicy {
    static func shouldRefreshContent(
        isVisible: Bool,
        isPointerButtonPressed: Bool
    ) -> Bool {
        !isVisible || !isPointerButtonPressed
    }
}

/// SwiftUI'nin DragGesture'i gerçek trackpad/mouse scroll olaylarını görmez.
/// Bu görünüm yalnızca kendi dashboard alanındaki AppKit scroll olaylarını
/// dinler ve bir fiziksel hareketi en fazla bir sayfa geçişine dönüştürür.
private struct DashboardPageScrollEventReader: NSViewRepresentable {
    let interaction: DashboardLayoutInteraction
    let isPopupOpen: Bool
    let preferredAxis: DashboardPageTransitionAxis
    let onPageOffset: (Int) -> Void

    func makeNSView(context: Context) -> DashboardPageScrollCaptureView {
        let view = DashboardPageScrollCaptureView()
        view.interaction = interaction
        view.isPopupOpen = isPopupOpen
        view.preferredAxis = preferredAxis
        view.onPageOffset = onPageOffset
        return view
    }

    func updateNSView(_ nsView: DashboardPageScrollCaptureView, context: Context) {
        nsView.interaction = interaction
        nsView.isPopupOpen = isPopupOpen
        nsView.preferredAxis = preferredAxis
        nsView.onPageOffset = onPageOffset
    }

    static func dismantleNSView(_ nsView: DashboardPageScrollCaptureView, coordinator: ()) {
        nsView.stopMonitoring()
    }
}

private final class DashboardPageScrollCaptureView: NSView {
    weak var interaction: DashboardLayoutInteraction?
    var isPopupOpen = false
    private var scrollGate = DashboardPageScrollGate()
    var preferredAxis: DashboardPageTransitionAxis = .horizontal
    var onPageOffset: (Int) -> Void = { _ in }

    private var localMonitor: Any?
    private var accumulatedDelta: CGFloat = 0
    private var gestureHasTriggered = false
    private var cooldownUntil = Date.distantPast

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeMonitor()
        guard window != nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handle(event) ?? event
        }
    }

    func stopMonitoring() {
        removeMonitor()
    }

    private func removeMonitor() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        let localPoint = convert(event.locationInWindow, from: nil)
        guard bounds.contains(localPoint) else { return event }

        guard scrollGate.allowsEvent(
            navigationAllowed: interaction?.allowsPageNavigation == true && !isPopupOpen,
            mouseButtonDown: NSEvent.pressedMouseButtons != 0,
            beginsGesture: event.phase == .began,
            isDiscreteWheel: event.phase.isEmpty && event.momentumPhase.isEmpty
        ) else {
            accumulatedDelta = 0
            gestureHasTriggered = false
            return event
        }

        if event.phase == .began {
            accumulatedDelta = 0
            gestureHasTriggered = false
        }

        let horizontal = CGFloat(event.scrollingDeltaX)
        let vertical = CGFloat(event.scrollingDeltaY)
        let preferredDelta: CGFloat
        switch preferredAxis {
        case .horizontal:
            // İki parmak sağ-sol önceliklidir. Klasik mouse tekerleğinde yatay
            // veri olmadığı için dikey tekerlek hareketi de sayfa değiştirebilir.
            preferredDelta = abs(horizontal) > abs(vertical) * 0.55 ? horizontal : vertical
        case .vertical:
            preferredDelta = abs(vertical) > abs(horizontal) * 0.55 ? vertical : horizontal
        }

        let normalizedDelta = event.hasPreciseScrollingDeltas ? preferredDelta : preferredDelta * 12
        if !gestureHasTriggered {
            accumulatedDelta += normalizedDelta
        }

        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 34 : 12
        let now = Date()
        if !gestureHasTriggered,
           now >= cooldownUntil,
           abs(accumulatedDelta) >= threshold {
            gestureHasTriggered = true
            cooldownUntil = now.addingTimeInterval(0.42)
            onPageOffset(accumulatedDelta < 0 ? 1 : -1)
            if event.phase.isEmpty && event.momentumPhase.isEmpty {
                // Klasik mouse tekerleği begin/end fazı göndermez. Cooldown
                // süresi dolduğunda sonraki tekerlek adımına izin ver.
                accumulatedDelta = 0
                gestureHasTriggered = false
            }
            // Eşik olayını widget içeriğine iletmeyerek aynı scroll'un hem
            // sayfayı hem de kart içeriğini hareket ettirmesini önlüyoruz.
            return nil
        }

        if event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended {
            accumulatedDelta = 0
        }
        return event
    }
}

struct DynamicIslandDashboardView: View {
    @ObservedObject private var language = AppLanguageStore.shared
    let settings: AppSettings
    let dashboardPanelWidth: CGFloat
    let onWidgetVisibilityChanged: (DashboardWidgetID, Bool) -> Void
    let onWidgetSizeChanged: (DashboardWidgetID, AppWidgetSize) -> Void
    let onWidgetPlacementChanged: (DashboardWidgetID, [DashboardWidgetID: AppWidgetPlacement]) -> Void
    let onOpenWidgetLibrary: (DashboardLayoutSlot?) -> Void
    let onSettingsSave: (AppSettings) -> Void
    @Binding var fileDropTargeted: Bool
    let onFilesDropped: ([URL]) -> Void

    @Environment(\.packageWidgetHost) private var packageHost
    @Environment(\.widgetCardSurfaceStyle) private var cardSurfaceStyle
    @Environment(\.widgetPanelIsLight) private var panelIsLight
    @Environment(\.widgetSurfaceColor) private var cardSurfaceColor
    @Environment(\.widgetActionColor) private var cardActionColor
    @State private var popup: IslandPopup?
    @State private var draggedWidget: DashboardWidgetID?
    @StateObject private var layoutInteraction = DashboardLayoutInteraction()
    @State private var pageSwipeWasBlocked = false
    @State private var pageMoveDirection = 1

    private var availableWidth: CGFloat {
        max(1, dashboardPanelWidth - CGFloat(NotchPanelLayout.dashboardHorizontalPadding))
    }

    private var widgetCanvasWidth: CGFloat {
        availableWidth
    }

    private var dashboardCanvasHeight: CGFloat {
        IslandDashboardCanvasMetrics.height(
            availableWidth: widgetCanvasWidth,
            for: settings.canvasSize
        )
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                dashboardPageContent
                    .id(settings.activeDashboardPageID)
                    .transition(pageTransition)
            }
            .frame(width: widgetCanvasWidth, height: dashboardCanvasHeight, alignment: .leading)
            .clipped() // Page transitions stay above the reserved navigation area.

            if settings.dashboardPages.count > 1 {
                pageIndicator
                    .disabled(layoutInteraction.isEditing)
                    .opacity(layoutInteraction.isEditing ? 0.3 : 1)
                    .padding(.top, CGFloat(NotchPanelLayout.dashboardPageIndicatorGap))
            }
        }
        .contentShape(Rectangle())
        .simultaneousGesture(pageSwipeGesture)
        .onReceive(IslandModel.shared.$pendingPackageDetail) { instance in
            guard let instance else { return }
            IslandModel.shared.pendingPackageDetail = nil
            popup = .packageDetail(instance)
        }
        .background {
            ZStack {
                if settings.dashboardPages.count > 1 {
                    DashboardPageScrollEventReader(
                        interaction: layoutInteraction,
                        isPopupOpen: popup != nil,
                        preferredAxis: settings.dashboardPageTransitionAxis,
                        onPageOffset: switchDashboardPage(offset:)
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }

                FloatingWidgetDetailPresenter(
                    popup: popup,
                    size: CGSize(
                        width: popup.map { popupWidth(for: $0) } ?? 600,
                        height: CGFloat(NotchPanelLayout.dashboardPopupHeight)
                    ),
                    opacity: settings.detailPanelOpacity,
                    surfaceOpacity: popup.map(detailSurfaceOpacity(for:)) ?? 1,
                    glassIsLight: cardSurfaceStyle == .glass ? panelIsLight : nil,
                    content: {
                        guard let popup else {
                            return AnyView(EmptyView())
                        }
                        // The popup lives in its own panel: pass the package host along.
                        return AnyView(
                            popupView(popup)
                                .frame(
                                    width: popupWidth(for: popup),
                                    height: CGFloat(NotchPanelLayout.dashboardPopupHeight)
                                )
                                .environment(\.packageWidgetHost, packageHost)
                                // Detay kendi NSPanel'inde yaşar; ada ortamı otomatik geçmez.
                                .environment(\.widgetCardSurfaceStyle, cardSurfaceStyle)
                                .environment(\.widgetPanelIsLight, panelIsLight)
                                .environment(\.colorScheme, panelIsLight ? .light : .dark)
                                .environment(\.widgetSurfaceColor, cardSurfaceColor)
                                .environment(\.widgetActionColor, cardActionColor)
                                .modifier(DetailGlassEntrance())
                            )
                    }
                )
                .frame(width: 0, height: 0)
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.88), value: settings.activeDashboardPageID)
        .animation(.spring(response: 0.24, dampingFraction: 0.9), value: popup)
        .onReceive(NotificationCenter.default.publisher(for: .macMaxxingOpenWidget)) { notification in
            // The command palette opens a package widget's details.
            guard let instance = notification.object as? WidgetInstanceID else { return }
            popup = .packageDetail(instance)
        }
    }

    private var dashboardPageContent: some View {
        ZStack {
            IslandWidgetCanvas(
                interaction: layoutInteraction,
                settings: settings,
                availableWidth: widgetCanvasWidth,
                onWidgetSizeChanged: onWidgetSizeChanged,
                onWidgetVisibilityChanged: onWidgetVisibilityChanged,
                draggedWidget: $draggedWidget,
                onPlacementChanged: onWidgetPlacementChanged,
                onOpenWidgetLibraryAtSlot: { onOpenWidgetLibrary($0) },
                onWidgetSettings: { widgetID in
                    popup = .packageSettings(WidgetInstanceID(pageID: settings.activeDashboardPageID, widget: widgetID))
                },
                fileDropTargeted: $fileDropTargeted,
                onOpenPackageDetails: { instance in
                    popup = .packageDetail(instance)
                }
            )

            if !settings.visibleWidgets.contains(where: { $0.packageID != nil }) {
                VStack(spacing: 10) {
                    Image(systemName: "rectangle.stack.badge.plus")
                        .font(.system(size: 26, weight: .medium))
                    Text(verbatim: L10n.tr("Bu dashboard sayfası boş"))
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                    Button(L10n.tr("Widget ekle")) {
                        onOpenWidgetLibrary(nil)
                    }
                    .buttonStyle(.borderedProminent)
                }
                .foregroundStyle(Color.white.opacity(0.72))
            }
        }
        .frame(width: widgetCanvasWidth, height: dashboardCanvasHeight, alignment: .leading)
    }

    private var pageIndicator: some View {
        DashboardPageIndicator(
            pages: settings.dashboardPages,
            selectedID: settings.activeDashboardPageID,
            onSelect: switchDashboardPage(to:)
        )
    }

    private var pageTransition: AnyTransition {
        let insertionEdge: Edge
        let removalEdge: Edge
        switch settings.dashboardPageTransitionAxis {
        case .horizontal:
            insertionEdge = pageMoveDirection > 0 ? .trailing : .leading
            removalEdge = pageMoveDirection > 0 ? .leading : .trailing
        case .vertical:
            insertionEdge = pageMoveDirection > 0 ? .bottom : .top
            removalEdge = pageMoveDirection > 0 ? .top : .bottom
        }
        return .asymmetric(
            insertion: .move(edge: insertionEdge).combined(with: .opacity),
            removal: .move(edge: removalEdge).combined(with: .opacity)
        )
    }

    private var pageSwipeGesture: some Gesture {
        DragGesture(minimumDistance: 28)
            .onChanged { _ in
                if !layoutInteraction.allowsPageNavigation || draggedWidget != nil || popup != nil {
                    pageSwipeWasBlocked = true
                }
            }
            .onEnded { value in
                let wasBlocked = pageSwipeWasBlocked
                pageSwipeWasBlocked = false
                guard !wasBlocked, layoutInteraction.allowsPageNavigation,
                      draggedWidget == nil, popup == nil else { return }
                guard settings.dashboardPages.count > 1 else { return }
                let primaryDistance: CGFloat
                let crossDistance: CGFloat
                switch settings.dashboardPageTransitionAxis {
                case .horizontal:
                    primaryDistance = value.translation.width
                    crossDistance = value.translation.height
                case .vertical:
                    primaryDistance = value.translation.height
                    crossDistance = value.translation.width
                }
                guard abs(primaryDistance) > 54, abs(primaryDistance) > abs(crossDistance) * 1.15 else { return }
                switchDashboardPage(offset: primaryDistance < 0 ? 1 : -1)
            }
    }

    private func switchDashboardPage(offset: Int) {
        guard layoutInteraction.allowsPageNavigation, popup == nil else { return }
        guard let currentIndex = settings.dashboardPages.firstIndex(where: { $0.id == settings.activeDashboardPageID }) else { return }
        let targetIndex = currentIndex + offset
        guard settings.dashboardPages.indices.contains(targetIndex) else { return }
        pageMoveDirection = offset
        switchDashboardPage(to: settings.dashboardPages[targetIndex].id)
    }

    private func switchDashboardPage(to pageID: UUID) {
        guard layoutInteraction.allowsPageNavigation else { return }
        guard let targetIndex = settings.dashboardPages.firstIndex(where: { $0.id == pageID }),
              let currentIndex = settings.dashboardPages.firstIndex(where: { $0.id == settings.activeDashboardPageID }),
              targetIndex != currentIndex else { return }
        pageMoveDirection = targetIndex > currentIndex ? 1 : -1
        let page = settings.dashboardPages[targetIndex]
        popup = nil
        draggedWidget = nil
        onSettingsSave(AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            theme: settings.theme,
            dashboardOpacity: settings.dashboardOpacity,
            detailPanelOpacity: settings.detailPanelOpacity,
            dashboardOffsetX: settings.dashboardOffsetX,
            dashboardOffsetY: settings.dashboardOffsetY,
            dashboardOpeningAnimation: settings.dashboardOpeningAnimation,
            dashboardAppearance: settings.dashboardAppearance,
            notchHiderEnabled: settings.notchHiderEnabled,
            launchAtLogin: settings.launchAtLogin,
            visibleWidgets: page.visibleWidgets,
            widgetSizes: page.widgetSizes,
            widgetPlacements: page.widgetPlacements,
            widgetPreferences: settings.widgetPreferences,
            packageWidgetSettings: settings.packageWidgetSettings,
            removedBundledPackages: settings.removedBundledPackages,
            canvasSize: page.canvasSize,
            dashboardTemplateID: page.dashboardTemplateID,
            dashboardPages: settings.dashboardPages,
            activeDashboardPageID: page.id,
            dashboardPageTransitionAxis: settings.dashboardPageTransitionAxis,
            capsuleMetric: settings.capsuleMetric,
            widgetHoverEffect: settings.widgetHoverEffect,
            hoverOpenDelayMilliseconds: settings.hoverOpenDelayMilliseconds,
            hoverCloseDelayMilliseconds: settings.hoverCloseDelayMilliseconds,
            browserMediaControlsEnabled: settings.browserMediaControlsEnabled,
            screenshotShelfEnabled: settings.screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: settings.screenshotShelfReplacesSystemThumbnail,
            packages: packageHost?.presentations ?? [:]
        ))
    }

    @ViewBuilder
    private func popupView(_ popup: IslandPopup) -> some View {
        switch popup {
        case .packageDetail(let instance):
            PackageWidgetDetailPopup(
                instance: instance,
                appearance: settings.widgetPreferences[instance.widget] ?? WidgetPreferences(),
                size: settings.widgetSizes[instance.widget]
                    ?? WidgetGridLayout.defaultSize(for: instance.widget, packages: packageHost?.presentations ?? [:]),
                onClose: { self.popup = nil }
            )
            .frame(width: popupWidth(for: popup), height: CGFloat(NotchPanelLayout.dashboardPopupHeight))
        case .packageSettings(let instance):
            PackageWidgetSettingsPopup(
                instance: instance,
                size: settings.widgetSizes[instance.widget]
                    ?? WidgetGridLayout.defaultSize(for: instance.widget, packages: packageHost?.presentations ?? [:]),
                canvasSize: settings.canvasSize,
                preferences: settings.widgetPreferences[instance.widget] ?? WidgetPreferences(),
                onPreferencesChanged: { savePreferences($0, for: instance.widget) },
                onReset: { resetPackageWidget(instance) },
                onClose: { self.popup = nil },
                onSizeChanged: { onWidgetSizeChanged(instance.widget, $0) }
            )
            .frame(width: popupWidth(for: popup), height: CGFloat(NotchPanelLayout.dashboardPopupHeight))
        }
    }

    private func popupWidth(for popup: IslandPopup) -> CGFloat {
        switch popup {
        case .packageDetail:
            // Detay penceresi dashboarddan bağımsızdır; veri grafikleri ve ölçüm
            // ayrıntıları dar dashboard genişliği yüzünden sıkıştırılmamalıdır.
            return 600
        case .packageSettings:
            return min(600, max(320, dashboardPanelWidth - 92))
        }
    }

    private func detailSurfaceOpacity(for popup: IslandPopup) -> Double {
        switch popup {
        case .packageSettings:
            return 1
        case .packageDetail(let instance):
            let preferences = settings.widgetPreferences[instance.widget] ?? WidgetPreferences()
            return Double(WidgetAppearancePreferences.detailOpacityPercentage(in: preferences)) / 100
        }
    }

    private func savePreferences(_ preferences: WidgetPreferences, for widget: DashboardWidgetID) {
        var updatedPreferences = settings.widgetPreferences
        updatedPreferences[widget] = WidgetPreferences.sanitized(preferences)
        save(widgetPreferences: updatedPreferences, packageWidgetSettings: settings.packageWidgetSettings)
    }

    /// One save that drops the package instance's settings and appearance preferences.
    private func resetPackageWidget(_ instance: WidgetInstanceID) {
        var preferences = settings.widgetPreferences
        var packageSettings = settings.packageWidgetSettings
        PackageWidgetSettings.resetting(instance, preferences: &preferences, settings: &packageSettings)
        save(widgetPreferences: preferences, packageWidgetSettings: packageSettings)
    }

    private func save(
        widgetPreferences updatedPreferences: [DashboardWidgetID: WidgetPreferences],
        packageWidgetSettings: [String: [String: JSONValue]]
    ) {
        onSettingsSave(AppSettings.sanitized(
            refreshIntervalSeconds: settings.refreshIntervalSeconds,
            showsTopBarHandle: settings.showsTopBarHandle,
            keepsMediaPlayerVisible: settings.keepsMediaPlayerVisible,
            topCapsuleOffsetX: settings.topCapsuleOffsetX,
            topCapsuleOffsetY: settings.topCapsuleOffsetY,
            topCapsuleSizePercentage: settings.topCapsuleSizePercentage,
            topCapsuleWidthAdjustment: settings.topCapsuleWidthAdjustment,
            theme: settings.theme,
            dashboardOpacity: settings.dashboardOpacity,
            detailPanelOpacity: settings.detailPanelOpacity,
            dashboardOffsetX: settings.dashboardOffsetX,
            dashboardOffsetY: settings.dashboardOffsetY,
            dashboardOpeningAnimation: settings.dashboardOpeningAnimation,
            dashboardAppearance: settings.dashboardAppearance,
            notchHiderEnabled: settings.notchHiderEnabled,
            launchAtLogin: settings.launchAtLogin,
            visibleWidgets: settings.visibleWidgets,
            widgetSizes: settings.widgetSizes,
            widgetPlacements: settings.widgetPlacements,
            widgetPreferences: updatedPreferences,
            packageWidgetSettings: packageWidgetSettings,
            removedBundledPackages: settings.removedBundledPackages,
            canvasSize: settings.canvasSize,
            dashboardTemplateID: settings.dashboardTemplateID,
            dashboardPages: settings.dashboardPages,
            activeDashboardPageID: settings.activeDashboardPageID,
            dashboardPageTransitionAxis: settings.dashboardPageTransitionAxis,
            capsuleMetric: settings.capsuleMetric,
            widgetHoverEffect: settings.widgetHoverEffect,
            hoverOpenDelayMilliseconds: settings.hoverOpenDelayMilliseconds,
            hoverCloseDelayMilliseconds: settings.hoverCloseDelayMilliseconds,
            browserMediaControlsEnabled: settings.browserMediaControlsEnabled,
            screenshotShelfEnabled: settings.screenshotShelfEnabled,
            screenshotShelfReplacesSystemThumbnail: settings.screenshotShelfReplacesSystemThumbnail,
            packages: packageHost?.presentations ?? [:]
        ))
    }

}

enum IslandPopup: Equatable {
    case packageDetail(WidgetInstanceID)
    case packageSettings(WidgetInstanceID)
}

/// Dedicated footer; its hit targets never overlap the widget canvas.
struct DashboardPageIndicator: View {
    let pages: [DashboardPage]
    let selectedID: UUID
    let onSelect: (UUID) -> Void

    var body: some View {
        HStack(spacing: 2) {
            ForEach(pages) { page in
                Button { onSelect(page.id) } label: {
                    Capsule(style: .continuous)
                        .fill(Color.white.opacity(page.id == selectedID ? 0.85 : 0.3))
                        .frame(width: page.id == selectedID ? 18 : 6, height: 6)
                        .frame(width: 24, height: CGFloat(NotchPanelLayout.dashboardPageIndicatorHeight))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(page.displayName)
                .accessibilityLabel(page.displayName)
                .accessibilityAddTraits(page.id == selectedID ? [.isSelected] : [])
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: CGFloat(NotchPanelLayout.dashboardPageIndicatorHeight))
    }
}
