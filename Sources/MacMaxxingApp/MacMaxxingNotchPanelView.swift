import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI
import UniformTypeIdentifiers

struct MacMaxxingNotchPanelView: View {
    let settings: AppSettings
    let onRefresh: () -> Void
    let onSettings: () -> Void
    let onClose: () -> Void
    let onQuit: () -> Void
    let onFilesDropped: ([URL]) -> Void
    let onHoverChanged: (Bool) -> Void
    let onWidgetVisibilityChanged: (DashboardWidgetID, Bool) -> Void
    let onWidgetSizeChanged: (DashboardWidgetID, AppWidgetSize) -> Void
    let onWidgetPlacementChanged: (DashboardWidgetID, [DashboardWidgetID: AppWidgetPlacement]) -> Void
    let onOpenWidgetLibrary: (DashboardLayoutSlot?) -> Void
    let onSettingsSave: (AppSettings) -> Void
    let dashboardPanelWidth: CGFloat
    let usesNotchConnector: Bool
    var menuBarHeight = 0.0
    @ObservedObject var reveal: NotchRevealModel

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.islandDisplayGlassMaterial) private var displayGlassMaterial
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    /// Çentikten büyüme ilerlemesi (0 çentik, 1 tam panel); içerik şekilden biraz geç gelir.
    @State private var morphProgress: CGFloat = 1
    @State private var contentProgress: CGFloat = 1
    /// Ada düzeninde alttaki sekme çubuğunun görünürlüğü: açılışta içerikten sonra gelir, kapanışta ilk gider.
    @State private var tabBarProgress: CGFloat = 1
    @State private var lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
    @State private var dropTargeted = false
    @StateObject private var systemAppearance = PanelSystemAppearanceModel()
    /// The drag in progress carries only `.mxwidget` files: the overlay offers to install them instead of shelving.
    @State private var draggingWidgetFile = false
    @ObservedObject private var updateBadge = WidgetLibraryUpdateBadge.shared
    @ObservedObject private var island = IslandModel.shared

    private var islandActive: Bool {
        settings.dashboardAppearance.liquidGlass.islandLayoutActive
    }

    private var gridSize: CGSize {
        IslandLayoutMetrics.gridSize(settings: settings)
    }

    /// Seçili sekmenin çentik bölgesi dahil şekil (gövde) boyutu; yaylar ve tab bar hariç.
    private var islandTargetSize: CGSize {
        let body = island.bodySize(gridSize: gridSize)
        return CGSize(width: body.width, height: body.height + connectorHeight)
    }

    /// Ada düzeninde pencerenin tam boyutu: şeffaf paylar ve alttaki sekme çubuğu şeridi dahil.
    private var islandWindowSize: CGSize {
        IslandLayoutMetrics.windowSize(gridSize: gridSize, connectorHeight: connectorHeight)
    }

    private var panelHeight: CGFloat {
        if islandActive { return islandWindowSize.height }
        return CGFloat(NotchPanelLayout.dashboardPanelSize(for: settings.canvasSize, pageCount: settings.dashboardPages.count).height)
            + connectorHeight
    }

    private var connectorMetrics: DashboardNotchConnectorMetrics? {
        guard usesNotchConnector else { return nil }
        return NotchPanelLayout.dashboardNotchConnectorMetrics(
            forPanelWidth: Double(dashboardPanelWidth),
            widthPercentage: settings.dashboardAppearance.notchConnectorWidthPercentage,
            menuBarHeight: menuBarHeight
        )
    }

    private var connectorHeight: CGFloat {
        CGFloat(connectorMetrics?.height ?? 0)
    }

    private var panelShape: DashboardNotchPanelShape {
        DashboardNotchPanelShape(
            connectorMetrics: connectorMetrics,
            cornerRadius: 34,
            style: settings.dashboardAppearance.notchConnectorStyle
        )
    }

    private var liquidGlass: LiquidGlassAppearance {
        let global = settings.dashboardAppearance.liquidGlass
        return displayGlassMaterial.map(global.withMaterial) ?? global
    }

    /// Açık panel yalnızca gerçek cam çizilirken geçerlidir (düz siyah yüzeyde değil).
    private var lightPanel: Bool {
        liquidGlass.lightPanelActive(
            reduceTransparency: reduceTransparency,
            lowPowerMode: lowPowerMode,
            systemIsDark: systemAppearance.isDark
        )
    }

    private var morphActive: Bool {
        liquidGlass.morphTransitionActive && !reduceMotion
    }

    private var glassMaterial: LiquidGlassMaterial? {
        liquidGlass.effectiveMaterial(reduceTransparency: reduceTransparency, lowPowerMode: lowPowerMode)
    }

    /// Adanın tam açık şekli; Şeffaf Cam bunun üzerine kurulur, `activeShape` maske olarak açar.
    private var restingIslandShape: AnyShape {
        AnyShape(islandShape(progress: 1))
    }

    private func islandShape(progress: CGFloat) -> NotchMorphShape {
        NotchMorphShape(
            progress: progress,
            collapsedSize: NotchMorphMotion.collapsedSize(
                notchWidth: reveal.collapsedNotchWidth,
                panelWidth: dashboardPanelWidth,
                connectorHeight: connectorHeight
            ),
            connectorMetrics: connectorMetrics,
            style: settings.dashboardAppearance.notchConnectorStyle,
            expandedSize: islandTargetSize,
            hangsFromEdge: true,
            hasScreenEdge: usesNotchConnector
        )
    }

    /// Morph kapalıyken eski şekil birebir kullanılır.
    private var activeShape: AnyShape {
        if islandActive {
            return AnyShape(islandShape(progress: morphActive ? morphProgress : 1))
        }
        guard morphActive else { return AnyShape(panelShape) }
        return AnyShape(NotchMorphShape(
            progress: morphProgress,
            collapsedSize: NotchMorphMotion.collapsedSize(
                notchWidth: reveal.collapsedNotchWidth,
                panelWidth: dashboardPanelWidth,
                connectorHeight: connectorHeight
            ),
            connectorMetrics: connectorMetrics,
            style: settings.dashboardAppearance.notchConnectorStyle
        ))
    }

    private var motion: NotchMotionProfile {
        NotchMotionProfile(reduceMotion: reduceMotion)
    }

    /// Dashboard ızgarası: klasik düzende doğrudan, ada düzeninde Widgetlar sekmesinde kullanılır.
    private var widgetGrid: some View {
        DynamicIslandDashboardView(
            settings: settings,
            dashboardPanelWidth: islandActive ? gridSize.width : dashboardPanelWidth,
            onWidgetVisibilityChanged: onWidgetVisibilityChanged,
            onWidgetSizeChanged: onWidgetSizeChanged,
            onWidgetPlacementChanged: onWidgetPlacementChanged,
            onOpenWidgetLibrary: onOpenWidgetLibrary,
            onSettingsSave: onSettingsSave,
            fileDropTargeted: $dropTargeted,
            onFilesDropped: onFilesDropped
        )
        .padding(.horizontal, CGFloat(NotchPanelLayout.dashboardHorizontalPadding / 2))
        .padding(.top, CGFloat(NotchPanelLayout.dashboardContentTopPadding))
        .padding(.bottom, CGFloat(NotchPanelLayout.dashboardContentBottomPadding))
        .modifier(PanelContentRevealModifier(
            enabled: !islandActive,
            dropTargeted: dropTargeted,
            morphActive: morphActive,
            contentProgress: contentProgress
        ))
    }

    @ViewBuilder
    private var panelContent: some View {
        if islandActive {
            IslandLayoutView(
                model: island,
                gridSize: gridSize,
                connectorHeight: connectorHeight
            ) {
                widgetGrid
            }
            .environment(\.islandFileDropTargeted, dropTargeted)
            .modifier(PanelContentRevealModifier(
                enabled: true,
                dropTargeted: dropTargeted && !shelfShowsOwnDropZone,
                morphActive: morphActive,
                contentProgress: contentProgress
            ))
            .frame(width: islandWindowSize.width, height: islandWindowSize.height, alignment: .top)
        } else {
            VStack(spacing: 0) {
                if usesNotchConnector {
                    Color.clear
                        .frame(height: connectorHeight)
                        .allowsHitTesting(false)
                }

                widgetGrid
            }
            .frame(width: dashboardPanelWidth, height: panelHeight)
        }
    }

    var body: some View {
        rootContent
        .environment(\.dashboardWidgetColor, settings.dashboardAppearance.widgetColor.swiftUIColor)
        .environment(\.dashboardButtonColor, settings.dashboardAppearance.buttonColor.swiftUIColor)
        // Açık panelde koyu dolgulu düz kart okunmaz; kartlar açık cam olur.
        .environment(\.widgetCardSurfaceStyle, (liquidGlass.minimalCardsActive || lightPanel) ? .glass : .solid)
        .environment(\.widgetPanelIsLight, lightPanel)
        .islandThemed()
        .modifier(PanelLightSchemeModifier(isLight: lightPanel))
        .environment(\.widgetMediaArtworkTintEnabled, liquidGlass.mediaArtworkTintActive)
        .environment(\.widgetAudioLevels, { AudioLevelMonitor.shared.levels()?.map(Double.init) })
        .environment(\.widgetSurfaceColor, settings.dashboardAppearance.widgetColor.swiftUIColor)
        .environment(\.widgetActionColor, settings.dashboardAppearance.buttonColor.swiftUIColor)
        // Ada ana ekranı dahil paneldeki her paket kartı, ayarlardaki widget özelleştirmelerini buradan okur.
        .environment(\.dashboardWidgetPreferences, settings.widgetPreferences)
        .tint(settings.dashboardAppearance.buttonColor.swiftUIColor)
        .animation(.easeOut(duration: motion.contentUpdateDuration), value: dropTargeted)
        .animation(reduceMotion ? nil : IslandMotion.tabSpring, value: islandActive ? islandTargetSize : nil)
        .onHover { hovering in
            // Kapanırken şeffaf alana giren imleç paneli açık tutmasın.
            if hovering && morphActive && !reveal.isExpanded { return }
            onHoverChanged(hovering)
        }
        .onReceive(reveal.$isExpanded) { expanded in
            applyReveal(expanded: expanded, animated: reveal.animatesChange)
        }
        .onReceive(NotificationCenter.default.publisher(for: .NSProcessInfoPowerStateDidChange)) { _ in
            lowPowerMode = ProcessInfo.processInfo.isLowPowerModeEnabled
        }
        .onDrop(of: [UTType.fileURL.identifier], isTargeted: $dropTargeted, perform: loadDroppedFiles)
        .onChange(of: dropTargeted) { _, targeted in
            draggingWidgetFile = targeted && WidgetFileDrop.isDraggingOnlyWidgetFiles
        }
    }

    @ViewBuilder
    private var rootContent: some View {
        if islandActive {
            islandRoot
        } else {
            classicRoot
        }
    }

    private var classicRoot: some View {
        panelContent
            .background {
                panelBackground
            }
            .contentShape(activeShape)
            .contextMenu {
                dashboardContextMenu
            }
            .clipShape(activeShape)
            .overlay(dropOverlay)
    }

    /// Ada düzeni: ada yüzeyi (şekille kırpılır) ve altında ondan bağımsız yüzen sekme çubuğu.
    /// Etkileşim alanı ada, aradaki boşluk ve sekme çubuğunun birleşimidir; kenardaki şeffaf paylar dışarıda kalır.
    private var islandRoot: some View {
        let window = islandWindowSize
        let target = islandTargetSize
        return ZStack(alignment: .top) {
            panelContent
                .background {
                    panelBackground
                }
                .clipShape(activeShape)
                .overlay(dropOverlay)

            IslandTabBar(model: island, material: glassMaterial, glassOpacity: settings.dashboardOpacity)
                .onAppear { island.onRequestWidgetLibrary = { onOpenWidgetLibrary(nil) } }
                .scaleEffect(morphActive ? 0.8 + 0.2 * tabBarProgress : 1, anchor: .top)
                .opacity(morphActive ? Double(min(max(tabBarProgress, 0), 1)) : 1)
                .allowsHitTesting(!morphActive || tabBarProgress > 0.6)
                .offset(y: target.height + IslandLayoutMetrics.tabBarGap)
        }
        .frame(width: window.width, height: window.height, alignment: .top)
        .contentShape(IslandInteractionShape(
            island: activeShape,
            bridgeSize: CGSize(
                width: IslandTabBar.size.width + 2 * IslandLayoutMetrics.tabBarGap,
                height: IslandLayoutMetrics.tabBarReserve + 2
            ),
            bridgeTop: target.height
        ))
        .contextMenu {
            dashboardContextMenu
        }
    }

    @ViewBuilder
    private var dashboardContextMenu: some View {
        Button(action: onRefresh) {
            Label(L10n.tr("Yenile"), systemImage: "arrow.clockwise")
        }

        Button(action: { onOpenWidgetLibrary(nil) }) {
            Label(
                updateBadge.count > 0
                    ? L10n.tr("Widget Kütüphanesi (\(updateBadge.count) güncelleme)")
                    : L10n.tr("Widget Kütüphanesi"),
                systemImage: updateBadge.count > 0 ? "square.grid.2x2.fill" : "square.grid.2x2"
            )
        }

        if islandActive {
            Button(action: { island.beginEditingHome() }) {
                Label(L10n.tr("Ana ekranı düzenle"), systemImage: "rectangle.3.group")
            }
        }

        Divider()

        Button(action: onSettings) {
            Label(L10n.tr("Ayarlar"), systemImage: "gearshape")
        }

        Divider()

        Button(action: onClose) {
            Label(L10n.tr("Dashboard'u Kapat"), systemImage: "xmark.circle")
        }

        Button(action: onQuit) {
            Label(L10n.tr("Uygulamadan Çık"), systemImage: "power")
        }
    }

    private func applyReveal(expanded: Bool, animated: Bool) {
        let target: CGFloat = expanded ? 1 : 0
        guard morphActive, animated else {
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) {
                morphProgress = target
                contentProgress = target
                tabBarProgress = target
            }
            return
        }

        if expanded {
            withAnimation(NotchMorphMotion.openSpring) { morphProgress = 1 }
            withAnimation(NotchMorphMotion.openSpring.delay(NotchMorphMotion.contentOpenDelay)) {
                contentProgress = 1
            }
            withAnimation(NotchMorphMotion.tabBarOpenSpring.delay(NotchMorphMotion.tabBarOpenDelay)) {
                tabBarProgress = 1
            }
        } else {
            // Ada düzeninde sekme çubuğu önce toplanır, ada hemen ardından çentiğe döner.
            let islandDelay = islandActive ? NotchMorphMotion.islandCloseDelay : 0
            withAnimation(NotchMorphMotion.closeSpring.delay(islandDelay)) { morphProgress = 0 }
            withAnimation(.easeIn(duration: NotchMorphMotion.contentCloseDuration).delay(islandDelay / 2)) {
                contentProgress = 0
            }
            withAnimation(.easeIn(duration: NotchMorphMotion.tabBarCloseDuration)) { tabBarProgress = 0 }
        }
    }

    @ViewBuilder
    private var panelBackground: some View {
        if let material = glassMaterial {
            LiquidGlassPanelBackground(
                material: material,
                shape: activeShape,
                opacity: settings.dashboardOpacity,
                connectorHeight: connectorHeight,
                panelHeight: panelHeight,
                visibleHeight: islandActive ? islandTargetSize.height : nil,
                edge: islandActive ? (usesNotchConnector ? .island : .floating) : .classic,
                restingShape: material == .clear && islandActive ? restingIslandShape : nil,
                glassTint: liquidGlass.glassTint.resolvedColor(accent: settings.dashboardAppearance.buttonColor)
            )
        } else {
            classicPanelBackground
        }
    }

    private var classicPanelBackground: some View {
        appSurfaceBackground(
            role: .dashboard,
            cornerRadius: 0,
            opacity: settings.dashboardOpacity,
            dashboardTint: settings.dashboardAppearance.backgroundColor.swiftUIColor,
            usesDashboardDarkOverlay: settings.dashboardAppearance.usesDarkOverlay
        )
    }

    private var overlayShape: AnyShape {
        islandActive ? activeShape : AnyShape(panelShape)
    }

    /// Raf sekmesi kendi bırakma bölgesini vurgular; panel katmanı ve bulanıklık devre dışı kalır.
    private var shelfShowsOwnDropZone: Bool {
        islandActive && island.selectedTab == .shelf && !draggingWidgetFile
    }

    @ViewBuilder
    private var dropOverlay: some View {
        if dropTargeted, !shelfShowsOwnDropZone {
            ZStack {
                overlayShape
                    .fill(Color.black.opacity(0.34))

                if draggingWidgetFile {
                    WidgetFileDropOverlay()
                } else {
                    VStack(spacing: 9) {
                        Image(systemName: "tray.and.arrow.down.fill")
                            .font(.system(size: 28, weight: .semibold))

                        Text(verbatim: L10n.tr("Dosyaları Rafa Bırak"))
                            .font(.system(size: 16, weight: .bold, design: .rounded))

                        Text(verbatim: L10n.tr("Dosya rafına eklemek için bırak"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(.white.opacity(0.68))
                    }
                    .foregroundStyle(Color.green.opacity(0.95))
                }

                overlayShape
                    .stroke(
                        (draggingWidgetFile ? Color.cyan : Color.green).opacity(0.9),
                        style: StrokeStyle(lineWidth: 2, dash: [9, 6])
                    )
                    .padding(4)
            }
            .allowsHitTesting(false)
        }
    }

    private func loadDroppedFiles(_ providers: [NSItemProvider]) -> Bool {
        // The panel is the single owner of file drops. Clear the visual state as
        // soon as the drop is accepted instead of waiting for AppKit to send a
        // later targeting update, which is not guaranteed after performDrop.
        dropTargeted = false
        var didStartLoading = false

        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            didStartLoading = true
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url: URL?
                if let data = item as? Data {
                    url = URL(dataRepresentation: data, relativeTo: nil)
                } else {
                    url = item as? URL
                }

                guard let url else {
                    return
                }

                DispatchQueue.main.async {
                    onFilesDropped([url])
                }
            }
        }

        return didStartLoading
    }
}

/// Açık panelde SwiftUI renk şemasını ve pencere görünümünü açığa çeker; koyuda hiçbir şeye dokunmaz
/// (panel penceresi zaten darkAqua zorlanır).
private struct PanelLightSchemeModifier: ViewModifier {
    let isLight: Bool

    func body(content: Content) -> some View {
        if isLight {
            content
                .environment(\.colorScheme, .light)
                .background(PanelWindowAppearanceSetter(isLight: true))
        } else {
            content
                .background(PanelWindowAppearanceSetter(isLight: false))
        }
    }
}

/// Panel penceresinin görünümünü temaya göre ayarlar (AppKit denetimleri ve çözülen sistem renkleri için).
private struct PanelWindowAppearanceSetter: NSViewRepresentable {
    let isLight: Bool

    func makeNSView(context: Context) -> NSView { NSView() }

    func updateNSView(_ nsView: NSView, context: Context) {
        let name: NSAppearance.Name = isLight ? .aqua : .darkAqua
        DispatchQueue.main.async {
            guard let window = nsView.window, window.appearance?.name != name else { return }
            window.appearance = NSAppearance(named: name)
        }
    }
}

/// macOS'in açık/koyu görünümü (Sistem teması için). Panel penceresi darkAqua zorlandığından
/// uygulamanın kendi görünümüne bakılır.
@MainActor
final class PanelSystemAppearanceModel: ObservableObject {
    @Published private(set) var isDark = PanelSystemAppearanceModel.currentIsDark()
    nonisolated(unsafe) private var observer: NSObjectProtocol?

    init() {
        observer = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                // Sistem değerinin yayılması için kısa bir gecikme.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.1) {
                    self?.isDark = Self.currentIsDark()
                }
            }
        }
    }

    deinit {
        if let observer { DistributedNotificationCenter.default().removeObserver(observer) }
    }

    static func currentIsDark() -> Bool {
        UserDefaults.standard.string(forKey: "AppleInterfaceStyle") == "Dark"
    }
}

/// Çentikten büyürken içeriğin bulanıktan netleşmesi ve dosya sürüklerken hafif bulanıklık.
private struct PanelContentRevealModifier: ViewModifier {
    let enabled: Bool
    let dropTargeted: Bool
    let morphActive: Bool
    let contentProgress: CGFloat

    func body(content: Content) -> some View {
        if enabled {
            content
                .blur(radius: (dropTargeted ? 3 : 0) + (morphActive ? 10 * (1 - contentProgress) : 0))
                .opacity(morphActive ? Double(min(max(contentProgress, 0), 1)) : 1)
                .scaleEffect(morphActive ? 0.94 + 0.06 * contentProgress : 1, anchor: .top)
        } else {
            content
        }
    }
}

/// Ada etkileşim alanı: ada şekli ile hemen altındaki boşluk + sekme çubuğu şeridi.
/// Boşluk ada alt kenarına bitişik başlar, böylece imleç adadan çubuğa geçerken panel dışına çıkmış sayılmaz.
private struct IslandInteractionShape: Shape {
    let island: AnyShape
    let bridgeSize: CGSize
    let bridgeTop: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = island.path(in: rect)
        path.addRect(CGRect(
            x: rect.midX - bridgeSize.width / 2, y: rect.minY + bridgeTop,
            width: bridgeSize.width, height: bridgeSize.height
        ))
        return path
    }
}

struct DashboardNotchPanelShape: Shape {
    let connectorMetrics: DashboardNotchConnectorMetrics?
    let cornerRadius: CGFloat
    var style: DashboardNotchConnectorStyle = .classic

    /// Dar ayarlarda köprü köşesine eklenen en küçük içe kıvrımın ölçüsü.
    static let minimumFilletWidth: CGFloat = 22
    static let minimumFilletRatio: CGFloat = 0.6

    func path(in rect: CGRect) -> Path {
        guard let connectorMetrics else {
            return Path(
                roundedRect: rect,
                cornerRadius: cornerRadius,
                style: .continuous
            )
        }

        let bodyTop = min(CGFloat(connectorMetrics.height), rect.height - cornerRadius * 2)
        let bridgeHalfWidth = min(
            CGFloat(connectorMetrics.bridgeWidth) / 2,
            rect.width / 2 - cornerRadius
        )
        let availableShoulderWidth = max(0, rect.width / 2 - bridgeHalfWidth - cornerRadius)
        let styledShoulderWidth = min(
            CGFloat(connectorMetrics.shoulderWidth) * style.shoulderScale,
            availableShoulderWidth
        )
        let centerX = rect.midX
        let bridgeLeft = centerX - bridgeHalfWidth
        let bridgeRight = centerX + bridgeHalfWidth
        let radius = min(cornerRadius, (rect.height - bodyTop) / 2)
        let height = bodyTop - rect.minY

        // %0 ve çok dar ayarlarda köprü gövdeye dik açıyla bağlanmasın: omuz bu
        // eşiğin altına düştüğünde köşeye küçük, içe kıvrılan bir yay çizilir.
        let minimumFillet = min(height * Self.minimumFilletRatio, Self.minimumFilletWidth, availableShoulderWidth)
        let usesMinimumFillet = styledShoulderWidth < minimumFillet
        let shoulderWidth = usesMinimumFillet ? minimumFillet : styledShoulderWidth

        // Omuz eğrisi köprü kenarından (0, 0) gövde üstüne (1, 1) normalize çizilir;
        // sağ omuz doğrudan, sol omuz aynalanıp ters sırayla eklenir.
        let segments = usesMinimumFillet
            ? DashboardNotchConnectorStyle.island.shoulderSegments
            : style.shoulderSegments
        func right(_ point: CGPoint) -> CGPoint {
            CGPoint(x: bridgeRight + point.x * shoulderWidth, y: rect.minY + point.y * height)
        }
        func left(_ point: CGPoint) -> CGPoint {
            CGPoint(x: bridgeLeft - point.x * shoulderWidth, y: rect.minY + point.y * height)
        }

        var path = Path()
        path.move(to: CGPoint(x: bridgeLeft, y: rect.minY))
        path.addLine(to: CGPoint(x: bridgeRight, y: rect.minY))
        for segment in segments {
            path.addCurve(to: right(segment.end), control1: right(segment.control1), control2: right(segment.control2))
        }
        path.addLine(to: CGPoint(x: rect.maxX - radius, y: bodyTop))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX, y: bodyTop + radius),
            control: CGPoint(x: rect.maxX, y: bodyTop)
        )
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - radius))
        path.addQuadCurve(
            to: CGPoint(x: rect.maxX - radius, y: rect.maxY),
            control: CGPoint(x: rect.maxX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX + radius, y: rect.maxY))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX, y: rect.maxY - radius),
            control: CGPoint(x: rect.minX, y: rect.maxY)
        )
        path.addLine(to: CGPoint(x: rect.minX, y: bodyTop + radius))
        path.addQuadCurve(
            to: CGPoint(x: rect.minX + radius, y: bodyTop),
            control: CGPoint(x: rect.minX, y: bodyTop)
        )
        path.addLine(to: left(CGPoint(x: 1, y: 1)))
        for segment in segments.reversed() {
            path.addCurve(to: left(segment.start), control1: left(segment.control2), control2: left(segment.control1))
        }
        path.closeSubpath()
        return path
    }
}

struct DashboardNotchShoulderSegment {
    let start: CGPoint
    let control1: CGPoint
    let control2: CGPoint
    let end: CGPoint
}

extension DashboardNotchConnectorStyle {
    /// Omuz genişliğinin stile göre çarpanı; köprü genişliği değişmez.
    var shoulderScale: CGFloat {
        switch self {
        case .classic: return 1
        case .island: return 0.55
        case .wave: return 1.45
        case .compact: return 0.7
        case .stepped: return 1.3
        case .liquid: return 1.2
        }
    }

    var shoulderSegments: [DashboardNotchShoulderSegment] {
        func cubic(_ start: CGPoint, _ c1: CGPoint, _ c2: CGPoint, _ end: CGPoint) -> DashboardNotchShoulderSegment {
            DashboardNotchShoulderSegment(start: start, control1: c1, control2: c2, end: end)
        }
        let origin = CGPoint.zero
        let body = CGPoint(x: 1, y: 1)
        switch self {
        case .classic:
            return [cubic(origin, CGPoint(x: 0.34, y: 0), CGPoint(x: 0.58, y: 1), body)]
        case .island:
            // Dynamic Island'ın içe kıvrılan köşeleri: önce dik iner, sonra yatağa oturur.
            return [cubic(origin, CGPoint(x: 0, y: 0.62), CGPoint(x: 0.38, y: 1), body)]
        case .wave:
            return [cubic(origin, CGPoint(x: 0.5, y: 0), CGPoint(x: 0.5, y: 1), body)]
        case .compact:
            return [cubic(origin, CGPoint(x: 0.22, y: 0), CGPoint(x: 0.7, y: 1), body)]
        case .stepped:
            // İki kademeli geçiş: önce kısa bir basamak, ardından geniş bir iniş.
            let step = CGPoint(x: 0.45, y: 0.5)
            return [
                cubic(origin, CGPoint(x: 0.2, y: 0), CGPoint(x: 0.25, y: 0.5), step),
                cubic(step, CGPoint(x: 0.7, y: 0.5), CGPoint(x: 0.75, y: 1), body)
            ]
        case .liquid:
            return [cubic(origin, CGPoint(x: 0.55, y: 0), CGPoint(x: 0.32, y: 1), body)]
        }
    }
}
