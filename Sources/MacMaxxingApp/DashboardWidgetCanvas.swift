import AppKit
import Charts
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

enum IslandDashboardCanvasMetrics {
    static let gridGap: CGFloat = 8
    static let gridRowGap: CGFloat = CGFloat(NotchPanelLayout.dashboardGridRowSpacing)

    private static let minimumGridUnitWidth: CGFloat = 52

    static func metrics(availableWidth: CGFloat, canvasSize: WidgetCanvasSize) -> WidgetGridDropMetrics {
        WidgetGridLayout.canvasMetrics(
            availableWidth: Double(availableWidth),
            canvasSize: WidgetCanvasSize.sanitized(canvasSize),
            columnGap: Double(gridGap),
            rowGap: Double(gridRowGap),
            minimumUnitWidth: Double(minimumGridUnitWidth)
        )
    }

    static func unitWidth(availableWidth: CGFloat, canvasSize: WidgetCanvasSize) -> CGFloat {
        CGFloat(metrics(availableWidth: availableWidth, canvasSize: canvasSize).unitWidth)
    }

    static func rowHeight(availableWidth: CGFloat, for canvasSize: WidgetCanvasSize) -> CGFloat {
        CGFloat(metrics(availableWidth: availableWidth, canvasSize: canvasSize).rowHeight)
    }

    static func height(availableWidth: CGFloat, for canvasSize: WidgetCanvasSize) -> CGFloat {
        let canvasSize = WidgetCanvasSize.sanitized(canvasSize)
        let metrics = metrics(availableWidth: availableWidth, canvasSize: canvasSize)
        return CGFloat(WidgetGridLayout.canvasHeight(canvasSize: canvasSize, metrics: metrics))
    }
}

struct DashboardWidgetDragCompletion: Equatable {
    let widget: DashboardWidgetID
    let placements: [DashboardWidgetID: AppWidgetPlacement]
}

/// Dashboard tasimasinin gecici durumunu tek yerde tutar. Bu model zamanlayici
/// kullanmaz; oturum yalnizca acik bir bitis veya iptal olayi ile kapanir.
struct DashboardWidgetDragLifecycle: Equatable {
    private(set) var activeWidget: DashboardWidgetID?
    private(set) var previewPlacements: [DashboardWidgetID: AppWidgetPlacement]?

    var isActive: Bool { activeWidget != nil }

    mutating func update(
        widget: DashboardWidgetID,
        previewPlacements: [DashboardWidgetID: AppWidgetPlacement]
    ) {
        activeWidget = widget
        self.previewPlacements = previewPlacements
    }

    mutating func finish(
        widget: DashboardWidgetID,
        placements: [DashboardWidgetID: AppWidgetPlacement]
    ) -> DashboardWidgetDragCompletion? {
        guard activeWidget == widget else {
            cancel()
            return nil
        }
        let completion = DashboardWidgetDragCompletion(widget: widget, placements: placements)
        cancel()
        return completion
    }

    mutating func cancel() {
        activeWidget = nil
        previewPlacements = nil
    }
}

struct DashboardWidgetResizeSession: Equatable {
    let widget: DashboardWidgetID
    let startSize: AppWidgetSize
    var previewSize: AppWidgetSize
    var dragStartSize: AppWidgetSize
    let allowedSizes: [AppWidgetSize]

    mutating func finishDrag() { dragStartSize = previewSize }
}

enum DashboardWidgetDragAvailability {
    static func isEnabled(widget: DashboardWidgetID?, hasSelectedTemplate: Bool) -> Bool {
        widget != nil && !hasSelectedTemplate
    }
}

enum DashboardWidgetDragLayoutResolver {
    static func placements(
        for widget: DashboardWidgetID,
        translation: CGSize,
        settings: AppSettings,
        metrics: WidgetGridDropMetrics,
        packages: [WidgetPackageID: WidgetPackagePresentation] = [:]
    ) -> [DashboardWidgetID: AppWidgetPlacement] {
        let canvasSize = WidgetCanvasSize.sanitized(settings.canvasSize)
        let size = settings.widgetSizes[widget] ?? WidgetGridLayout.defaultSize(for: widget, packages: packages)
        let span = WidgetGridLayout.span(for: size)
        // Package widgets stay in the layout so their cells remain reserved.
        let visibleWidgets = settings.visibleWidgets.filter(WidgetCatalog.isDashboardCanvasWidget)
        let currentPlacements = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: visibleWidgets,
            widgetSizes: settings.widgetSizes,
            requestedPlacements: settings.widgetPlacements,
            canvasSize: canvasSize,
            packages: packages
        )
        let originalPlacement = currentPlacements[widget] ?? AppWidgetPlacement(column: 0, row: 0)
        let placement = WidgetGridLayout.placement(
            forDragTranslationX: Double(translation.width),
            y: Double(translation.height),
            from: originalPlacement,
            span: span,
            canvasSize: canvasSize,
            metrics: metrics
        )
        return WidgetGridLayout.placementsByMovingWidget(
            widget,
            to: placement,
            visibleWidgets: visibleWidgets,
            widgetSizes: settings.widgetSizes,
            currentPlacements: currentPlacements,
            canvasSize: canvasSize,
            packages: packages
        )
    }
}

struct IslandWidgetCanvas: View {
    @ObservedObject var interaction: DashboardLayoutInteraction
    let settings: AppSettings
    let availableWidth: CGFloat
    let onWidgetSizeChanged: (DashboardWidgetID, AppWidgetSize) -> Void
    let onWidgetVisibilityChanged: (DashboardWidgetID, Bool) -> Void
    @Binding var draggedWidget: DashboardWidgetID?
    let onPlacementChanged: (DashboardWidgetID, [DashboardWidgetID: AppWidgetPlacement]) -> Void
    let onOpenWidgetLibraryAtSlot: (DashboardLayoutSlot) -> Void
    let onWidgetSettings: (DashboardWidgetID) -> Void
    @Binding var fileDropTargeted: Bool
    /// Opens the detail popup of a package instance on this page.
    var onOpenPackageDetails: (WidgetInstanceID) -> Void = { _ in }
    @Environment(\.packageWidgetHost) private var packageHost
    @State private var dragLifecycle = DashboardWidgetDragLifecycle()
    @State private var resizeSession: DashboardWidgetResizeSession?

    private let dragCoordinateSpace = "IslandWidgetCanvas"

    var body: some View {
        // Sanitizing the grid is the expensive part of a resize step: do it once per update.
        let placements = displayedPlacements
        ZStack(alignment: .topLeading) {
            dropTargets

            ForEach(tileItems, id: \.storageKey) { item in
                draggableTile(item, placements: placements)
            }
        }
        .frame(width: contentWidth, height: gridHeight, alignment: .topLeading)
        .coordinateSpace(name: dragCoordinateSpace)
        .contentShape(Rectangle())
        .clipped()
        .animation(.interactiveSpring(response: 0.26, dampingFraction: 0.86), value: placements)
        .onChange(of: draggedWidget) { _, widget in
            if widget == nil {
                dragLifecycle.cancel()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didResignActiveNotification)) { _ in
            resetInteractionState()
        }
        .onDisappear {
            resetInteractionState()
        }
    }

    @ViewBuilder
    private var dropTargets: some View {
        if let selectedTemplate {
            ForEach(selectedTemplate.slots) { slot in
                if !isOccupied(slot) {
                    let frame = widgetFrame(for: slot.size)
                    Button {
                        onOpenWidgetLibraryAtSlot(slot)
                    } label: {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .fill(Color.white.opacity(0.035))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(Color.white.opacity(0.16), style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
                            )
                            .overlay {
                                VStack(spacing: 7) {
                                    Image(systemName: "plus")
                                        .font(.system(size: 18, weight: .semibold))
                                    Text(slot.size.rawValue)
                                        .font(.system(size: 9, weight: .bold, design: .rounded))
                                }
                                .foregroundStyle(Color.white.opacity(0.55))
                            }
                    }
                    .buttonStyle(.plain)
                    .appInteractiveHover(scale: 1.012, cornerRadius: 18)
                    .frame(width: frame.width, height: frame.height)
                    .offset(x: gridX(forColumn: slot.placement.column), y: gridY(forRow: slot.placement.row))
                    .help(L10n.tr("Bu alana widget ekle"))
                }
            }
        } else {
            ForEach(canvasSize.columnRange, id: \.self) { column in
                ForEach(canvasSize.rowRange, id: \.self) { row in
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .fill(Color.white.opacity(isEditingLayout ? 0.035 : 0))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.white.opacity(isEditingLayout ? 0.18 : 0), lineWidth: 1)
                        )
                        .frame(width: gridUnitWidth, height: gridRowHeight)
                        .offset(x: gridX(forColumn: column), y: gridY(forRow: row))
                }
            }
        }
    }

    private func draggableTile(
        _ instance: WidgetInstanceID,
        placements: [DashboardWidgetID: AppWidgetPlacement]
    ) -> some View {
        let widgetID = instance.widget
        let storedSize = settings.widgetSizes[widgetID]
            ?? WidgetGridLayout.defaultSize(for: widgetID, packages: packages)
        let size = displayedSize(for: widgetID, fallback: storedSize)
        let preferences = settings.widgetPreferences[widgetID] ?? WidgetPreferences()
        let widgetSurfaceColor = WidgetAppearancePreferences.surfaceColor(in: preferences)?.swiftUIColor
            ?? settings.dashboardAppearance.widgetColor.swiftUIColor
        let widgetActionColor = WidgetAppearancePreferences.actionColor(in: preferences)?.swiftUIColor
            ?? settings.dashboardAppearance.buttonColor.swiftUIColor
        let widgetOpacity = Double(WidgetAppearancePreferences.opacityPercentage(in: preferences)) / 100
        let placement = placements[widgetID] ?? AppWidgetPlacement(column: 0, row: 0)
        let frame = widgetFrame(for: size)

        return IslandWidgetTile(
            instance: instance,
            size: size,
            preferences: preferences,
            canvasSize: canvasSize,
            hoverEffect: settings.widgetHoverEffect,
            hoverTint: settings.dashboardAppearance.buttonColor.swiftUIColor,
            onWidgetSettings: { onWidgetSettings(widgetID) },
            onOpenDetails: { onOpenPackageDetails(instance) },
            onSizeChanged: { newSize in onWidgetSizeChanged(widgetID, newSize) },
            isResizeMode: resizeSession?.widget == widgetID,
            allowsDirectResize: selectedTemplate == nil && WidgetResizePreferences.directResizeEnabled(in: preferences),
            onResizeModeRequested: {
                guard selectedTemplate == nil else { return }
                beginResize(widgetID, size: storedSize)
            },
            onResizeChanged: { handle, translation in
                updateResize(widgetID, handle: handle, translation: translation)
            },
            onResizeDragEnded: {
                resizeSession?.finishDrag()
            },
            onResizeEnded: {
                finishResize(widgetID)
            },
            onResizePressingChanged: { pressing in
                if pressing { interaction.begin(.pressing) }
                else { interaction.end(.pressing) }
            },
            onSizePickerChanged: { shown in
                if shown { interaction.begin(.sizePicker) }
                else { interaction.end(.sizePicker) }
            },
            onResizeCancelled: cancelResize,
            onRemove: { onWidgetVisibilityChanged(widgetID, false) },
            isSizeLocked: selectedTemplate != nil,
            allowedSizes: WidgetCatalog.allowedSizes(for: widgetID, canvasSize: canvasSize, packages: packages)
        )
        .frame(width: frame.width, height: frame.height)
        .environment(\.widgetSurfaceColor, widgetSurfaceColor)
        .environment(\.widgetActionColor, widgetActionColor)
        .environment(\.widgetSurfaceOpacity, widgetOpacity)
        .tint(widgetActionColor)
        .widgetOuterBoundary()
        .scaleEffect(draggedWidget == widgetID ? 1.025 : 1)
        .opacity(draggedWidget == widgetID ? 0.78 : (resizeSession != nil && resizeSession?.widget != widgetID ? 0.42 : 1))
        .allowsHitTesting(resizeSession == nil || resizeSession?.widget == widgetID)
        .shadow(
            color: .black.opacity(draggedWidget == widgetID ? 0.42 : 0),
            radius: draggedWidget == widgetID ? 18 : 0,
            y: draggedWidget == widgetID ? 10 : 0
        )
        .offset(x: gridX(forColumn: placement.column), y: gridY(forRow: placement.row))
        .zIndex(draggedWidget == widgetID || resizeSession?.widget == widgetID ? 4 : 2)
        .modifier(IslandWidgetDragModifier(
            isEnabled: DashboardWidgetDragAvailability.isEnabled(
                widget: widgetID,
                hasSelectedTemplate: selectedTemplate != nil
            ) && resizeSession == nil,
            coordinateSpaceName: dragCoordinateSpace,
            onChanged: { translation in
                updateWidgetDrag(widgetID, translation: translation)
            },
            onEnded: { translation in
                finishWidgetDrag(widgetID, translation: translation)
            },
            onCancelled: resetDragState
        ))
    }

    private func widgetFrame(for size: AppWidgetSize) -> CGSize {
        let span = WidgetGridLayout.span(for: size)
        return CGSize(
            width: CGFloat(span.columns) * gridUnitWidth + CGFloat(max(0, span.columns - 1)) * gridGap,
            height: CGFloat(span.rows) * gridRowHeight + CGFloat(max(0, span.rows - 1)) * gridRowGap
        )
    }

    /// The page's package widgets: their cells stay reserved even when a package is not installed.
    private var layoutWidgets: [DashboardWidgetID] {
        settings.visibleWidgets.filter { $0.packageID != nil }
    }

    /// What the canvas draws: the page's package instances.
    private var tileItems: [WidgetInstanceID] {
        layoutWidgets.map { WidgetInstanceID(pageID: settings.activeDashboardPageID, widget: $0) }
    }

    /// Installed package presentations: package sizes and defaults in layout and resizing.
    private var packages: [WidgetPackageID: WidgetPackagePresentation] {
        packageHost?.presentations ?? [:]
    }

    private var sanitizedPlacements: [DashboardWidgetID: AppWidgetPlacement] {
        let visibleWidgets = layoutWidgets
        let requestedPlacements = requestedPlacementsForCanvas(visibleWidgets: visibleWidgets)

        return WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: visibleWidgets,
            widgetSizes: settings.widgetSizes,
            requestedPlacements: requestedPlacements,
            canvasSize: canvasSize,
            packages: packages
        )
    }

    private var displayedPlacements: [DashboardWidgetID: AppWidgetPlacement] {
        if let previewPlacements = dragLifecycle.previewPlacements {
            return previewPlacements
        }
        guard let resizeSession else { return sanitizedPlacements }
        let visibleWidgets = layoutWidgets
        var previewSizes = settings.widgetSizes
        previewSizes[resizeSession.widget] = resizeSession.previewSize
        return WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: visibleWidgets,
            widgetSizes: previewSizes,
            requestedPlacements: requestedPlacementsForCanvas(visibleWidgets: visibleWidgets),
            canvasSize: canvasSize,
            preferredWidget: resizeSession.widget,
            packages: packages
        )
    }

    private var isEditingLayout: Bool {
        draggedWidget != nil || resizeSession != nil
    }

    private func requestedPlacementsForCanvas(visibleWidgets: [DashboardWidgetID]) -> [DashboardWidgetID: AppWidgetPlacement] {
        let visibleSet = Set(visibleWidgets)
        return settings.widgetPlacements.filter { visibleSet.contains($0.key) }
    }

    private var gridHeight: CGFloat {
        IslandDashboardCanvasMetrics.height(availableWidth: availableWidth, for: canvasSize)
    }

    private var contentWidth: CGFloat {
        let columns = max(1, canvasSize.columns)
        let gapWidth = CGFloat(max(0, columns - 1)) * gridGap
        return CGFloat(columns) * gridUnitWidth + gapWidth
    }

    private var canvasSize: WidgetCanvasSize {
        WidgetCanvasSize.sanitized(settings.canvasSize)
    }

    private var selectedTemplate: DashboardLayoutTemplate? {
        DashboardLayoutTemplateCatalog.template(id: settings.dashboardTemplateID)
    }

    private func isOccupied(_ slot: DashboardLayoutSlot) -> Bool {
        settings.visibleWidgets.contains { widget in
            settings.widgetPlacements[widget] == slot.placement
        }
    }

    private var gridUnitWidth: CGFloat {
        IslandDashboardCanvasMetrics.unitWidth(
            availableWidth: availableWidth,
            canvasSize: canvasSize
        )
    }

    private var gridRowHeight: CGFloat {
        IslandDashboardCanvasMetrics.rowHeight(availableWidth: availableWidth, for: canvasSize)
    }

    private var gridGap: CGFloat {
        IslandDashboardCanvasMetrics.gridGap
    }

    private var gridRowGap: CGFloat {
        IslandDashboardCanvasMetrics.gridRowGap
    }

    private var dropMetrics: WidgetGridDropMetrics {
        WidgetGridDropMetrics(
            unitWidth: Double(gridUnitWidth),
            rowHeight: Double(gridRowHeight),
            columnGap: Double(gridGap),
            rowGap: Double(gridRowGap)
        )
    }

    private func gridX(forColumn column: Int) -> CGFloat {
        CGFloat(column) * (gridUnitWidth + gridGap)
    }

    private func gridY(forRow row: Int) -> CGFloat {
        CGFloat(row) * (gridRowHeight + gridRowGap)
    }

    private func resetDragState() {
        dragLifecycle.cancel()
        draggedWidget = nil
        fileDropTargeted = false
        interaction.end(.moving)
    }

    private func resetInteractionState() {
        resetDragState()
        cancelResize()
        interaction.reset()
    }

    private func updateWidgetDrag(_ widget: DashboardWidgetID, translation: CGSize) {
        interaction.begin(.moving)
        let previewPlacements = placements(for: widget, translation: translation)
        dragLifecycle.update(widget: widget, previewPlacements: previewPlacements)
        draggedWidget = dragLifecycle.activeWidget
    }

    private func finishWidgetDrag(_ widget: DashboardWidgetID, translation: CGSize) {
        let finalizedPlacements = placements(for: widget, translation: translation)
        let completion = dragLifecycle.finish(widget: widget, placements: finalizedPlacements)
        interaction.end(.moving)
        draggedWidget = nil
        fileDropTargeted = false
        if let completion {
            onPlacementChanged(completion.widget, completion.placements)
        }
    }

    private func placements(for widget: DashboardWidgetID, translation: CGSize) -> [DashboardWidgetID: AppWidgetPlacement] {
        DashboardWidgetDragLayoutResolver.placements(
            for: widget,
            translation: translation,
            settings: settings,
            metrics: dropMetrics,
            packages: packages
        )
    }

    private func displayedSize(for widget: DashboardWidgetID, fallback: AppWidgetSize) -> AppWidgetSize {
        guard resizeSession?.widget == widget else { return fallback }
        return resizeSession?.previewSize ?? fallback
    }

    private func beginResize(_ widget: DashboardWidgetID, size: AppWidgetSize) {
        resetDragState()
        interaction.begin(.resizing)
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
        withAnimation(.easeOut(duration: 0.16)) {
            resizeSession = DashboardWidgetResizeSession(
                widget: widget,
                startSize: size,
                previewSize: size,
                dragStartSize: size,
                allowedSizes: DashboardResizeLayoutPolicy.allowedSizes(
                    for: widget,
                    settings: settings,
                    placements: sanitizedPlacements,
                    packages: packages
                )
            )
        }
    }

    private func updateResize(
        _ widget: DashboardWidgetID,
        handle: DashboardWidgetResizeHandle,
        translation: CGSize
    ) {
        guard var session = resizeSession, session.widget == widget else { return }
        let candidate = DashboardWidgetResizeResolver.size(
            from: session.dragStartSize,
            handle: handle,
            translation: translation,
            allowedSizes: session.allowedSizes,
            columnStride: gridUnitWidth + gridGap,
            rowStride: gridRowHeight + gridRowGap,
            currentSize: session.previewSize
        )
        guard candidate != session.previewSize else { return }
        session.previewSize = candidate
        // One spring moves the card, its overlay and the reflowed neighbours together.
        withAnimation(.interactiveSpring(response: 0.26, dampingFraction: 0.86)) { resizeSession = session }
        NSHapticFeedbackManager.defaultPerformer.perform(.alignment, performanceTime: .now)
    }

    private func finishResize(_ widget: DashboardWidgetID) {
        guard let session = resizeSession, session.widget == widget else {
            cancelResize()
            return
        }
        resizeSession = nil
        interaction.end(.resizing)
        if session.previewSize != session.startSize {
            onWidgetSizeChanged(widget, session.previewSize)
        }
    }

    private func cancelResize() {
        interaction.end(.resizing)
        withAnimation(.easeOut(duration: 0.14)) {
            resizeSession = nil
        }
    }
}

struct IslandWidgetTile: View {
    let instance: WidgetInstanceID
    let size: AppWidgetSize
    let preferences: WidgetPreferences
    let canvasSize: WidgetCanvasSize
    let hoverEffect: WidgetHoverEffect
    let hoverTint: Color
    let onWidgetSettings: () -> Void
    let onOpenDetails: () -> Void
    let onSizeChanged: (AppWidgetSize) -> Void
    let isResizeMode: Bool
    let allowsDirectResize: Bool
    let onResizeModeRequested: () -> Void
    let onResizeChanged: (DashboardWidgetResizeHandle, CGSize) -> Void
    let onResizeDragEnded: () -> Void
    let onResizeEnded: () -> Void
    let onResizePressingChanged: (Bool) -> Void
    let onSizePickerChanged: (Bool) -> Void
    let onResizeCancelled: () -> Void
    let onRemove: () -> Void
    let isSizeLocked: Bool
    var allowedSizes: [AppWidgetSize] = []
    @Environment(\.packageWidgetHost) private var packageHost
    @State private var isHovering = false
    @State private var showsSizeSelector = false

    var body: some View {
        PackageWidgetInstanceView(
            instance: instance,
            size: size,
            appearance: preferences,
            onOpenDetails: onOpenDetails
        )
        .allowsHitTesting(!isResizeMode)
        .modifier(DashboardWidgetHoverModifier(
            effect: isResizeMode ? .none : hoverEffect,
            tint: hoverTint,
            isHovering: isHovering
        ))
        .onHover { hovering in
            withAnimation(.easeOut(duration: 0.14)) {
                isHovering = hovering
            }
        }
        .overlay {
            if isResizeMode {
                WidgetDirectResizeControls(
                    size: size,
                    accent: hoverTint,
                    onChanged: onResizeChanged,
                    onEnded: onResizeEnded,
                    onCancel: onResizeCancelled,
                    onDragEnded: onResizeDragEnded
                )
                .transition(.opacity)
            }
        }
        .modifier(IslandWidgetLongPressResizeModifier(
            isEnabled: allowsDirectResize && !isResizeMode,
            onRequested: onResizeModeRequested,
            onPressingChanged: onResizePressingChanged
        ))
        .onChange(of: showsSizeSelector) { _, shown in onSizePickerChanged(shown) }
        .accessibilityAction(named: Text(L10n.tr("Dashboard üzerinde boyutlandır"))) {
            if allowsDirectResize { onResizeModeRequested() }
        }
        .contextMenu {
            if instance.widget == Self.videoDownloaderPackage {
                Button {
                    NotificationCenter.default.post(name: VideoDownloaderEvent.startFromClipboard, object: nil)
                } label: {
                    Label(WidgetContextMenuAction.paste.title, systemImage: "clipboard")
                }
                .disabled(VideoDownloadCapability.clipboardURL() == nil)

                Divider()
            }

            Button {
                onWidgetSettings()
            } label: {
                Label(WidgetContextMenuAction.settings.title, systemImage: "slider.horizontal.3")
            }

            Button {
                onOpenDetails()
            } label: {
                Label(WidgetContextMenuAction.details.title, systemImage: "info.circle")
            }

            Divider()

            if !isSizeLocked {
                if allowsDirectResize {
                    Button(action: onResizeModeRequested) {
                        Label(L10n.tr("Dashboard üzerinde boyutlandır"), systemImage: "arrow.up.left.and.arrow.down.right")
                    }
                }
                Button {
                    DispatchQueue.main.async {
                        showsSizeSelector = true
                    }
                } label: {
                    Label(L10n.tr("Boyutlandır"), systemImage: "rectangle.resize")
                }
            }

            Divider()

            Button(role: .destructive) {
                onRemove()
            } label: {
                Label(L10n.tr("Widget'ı kaldır"), systemImage: "trash")
            }
        }
        .popover(isPresented: $showsSizeSelector, arrowEdge: .trailing) {
            WidgetSizeSelectorPopover(
                subject: sizeSelectorSubject,
                size: size,
                canvasSize: canvasSize,
                style: WidgetResizePreferences.sizeSelectorStyle(in: preferences),
                accent: hoverTint,
                onSizeChanged: onSizeChanged,
                onDismiss: { showsSizeSelector = false }
            )
        }
    }

    private var sizeSelectorSubject: WidgetSizeSelectorSubject {
        let model = packageHost?.tiles[instance] ?? .unavailable(instance.widget.packageID ?? WidgetPackageID(rawValue: ""))
        return WidgetSizeSelectorSubject(title: model.title, systemImageName: model.symbol, allowedSizes: allowedSizes)
    }

    private static let videoDownloaderPackage = DashboardWidgetID.package(.videoDownloader)
}

struct IslandWidgetLongPressResizeModifier: ViewModifier {
    let isEnabled: Bool
    let onRequested: () -> Void
    let onPressingChanged: (Bool) -> Void
    @GestureState private var pressing = false

    func body(content: Content) -> some View {
        content
            // Child buttons keep priority. Resizing starts on passive card space;
            // a short click must still open details or execute the widget action.
            .gesture(
                LongPressGesture(minimumDuration: 0.42, maximumDistance: 9)
                    .updating($pressing) { value, state, _ in state = value }
                    .onEnded { _ in if isEnabled { onRequested() } },
                // Keep child resize handles active when the entry gesture is disabled.
                including: isEnabled ? .all : .subviews
            )
            .onChange(of: pressing) { _, value in onPressingChanged(value) }
            .onDisappear { onPressingChanged(false) }
    }
}

struct DashboardWidgetHoverModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let effect: WidgetHoverEffect
    let tint: Color
    let isHovering: Bool

    private var isActive: Bool { isHovering && effect != .none }
    var showsFrame: Bool { isHovering && effect == .frame }

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: WidgetSurfaceMetrics.outerCornerRadius, style: .continuous)
        content
            .scaleEffect(isActive && effect == .scale && !reduceMotion ? 1.018 : 1)
            .offset(y: isActive && effect == .lift && !reduceMotion ? -4 : 0)
            .brightness(isActive && effect == .brighten ? 0.075 : 0)
            .contrast(isActive && effect == .accent ? 1.04 : 1)
            .shadow(
                color: shadowColor,
                radius: shadowRadius,
                x: 0,
                y: shadowOffset
            )
            .overlay {
                shape
                    .fill(overlayColor)
                    .overlay {
                        shape.strokeBorder(borderColor, lineWidth: borderWidth)
                    }
                    .allowsHitTesting(false)
            }
            .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: isHovering)
    }

    private var overlayColor: Color {
        guard isActive else { return .clear }
        switch effect {
        case .glass: return .white.opacity(0.055)
        case .accent: return tint.opacity(0.055)
        default: return .clear
        }
    }

    private var borderColor: Color {
        showsFrame ? .white.opacity(0.72) : .clear
    }

    private var borderWidth: CGFloat {
        showsFrame ? 1.75 : 0
    }

    private var shadowColor: Color {
        guard isActive else { return .clear }
        switch effect {
        case .softGlow: return tint.opacity(0.48)
        case .lift: return .black.opacity(0.60)
        case .accent: return tint.opacity(0.24)
        default: return .clear
        }
    }

    private var shadowRadius: CGFloat {
        guard isActive else { return 0 }
        switch effect {
        case .softGlow: return 14
        case .lift: return 12
        case .accent: return 8
        default: return 0
        }
    }

    private var shadowOffset: CGFloat {
        isActive && effect == .lift ? 7 : 0
    }
}

private struct IslandWidgetDragModifier: ViewModifier {
    let isEnabled: Bool
    let coordinateSpaceName: String
    let onChanged: (CGSize) -> Void
    let onEnded: (CGSize) -> Void
    let onCancelled: () -> Void
    @GestureState private var isTracking = false
    @State private var didStart = false

    @ViewBuilder
    func body(content: Content) -> some View {
        if isEnabled {
            content
                .simultaneousGesture(dragGesture)
                .onChange(of: isTracking) { wasTracking, tracking in
                    if wasTracking && !tracking && didStart {
                        didStart = false
                        onCancelled()
                    }
                }
        } else {
            content
        }
    }

    private var dragGesture: some Gesture {
        DragGesture(minimumDistance: 7, coordinateSpace: .named(coordinateSpaceName))
            .updating($isTracking) { _, tracking, _ in
                tracking = true
            }
            .onChanged { value in
                didStart = true
                onChanged(value.translation)
            }
            .onEnded { value in
                didStart = false
                onEnded(value.translation)
            }
    }
}

func islandPopupBackground(accent: Color) -> some View {
    IslandPopupBackground(accent: accent)
}

/// Detay penceresinin zemini: Liquid Glass'ta ada ile aynı sakin cam, klasikte eski koyu yüzey.
private struct IslandPopupBackground: View {
    let accent: Color
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    var body: some View {
        if surfaceStyle == .glass {
            DetailGlassBackground()
        } else {
            AppDetailGlassBackground(accent: accent)
        }
    }
}
