import Combine
import Foundation
import MacMaxxingCore

/// Shared by mouse gestures, native scroll events and the layout editor.
/// The short release fence also covers SwiftUI delivering a parent's onEnded
/// after its child has already cleared its drag/resize state.
@MainActor
final class DashboardLayoutInteraction: ObservableObject {
    enum Activity: Hashable { case pressing, moving, resizing, sizePicker }
    @Published private(set) var activities: Set<Activity> = []
    private var navigationResumesAt: TimeInterval = 0
    private let now: () -> TimeInterval

    init(now: @escaping () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) {
        self.now = now
    }

    var isEditing: Bool { !activities.isEmpty }
    var allowsPageNavigation: Bool { !isEditing && now() >= navigationResumesAt }

    func begin(_ activity: Activity) {
        guard !activities.contains(activity) else { return }
        activities.insert(activity)
    }
    func end(_ activity: Activity) {
        guard activities.contains(activity) else { return }
        activities.remove(activity)
        navigationResumesAt = now() + 0.3
    }
    func reset() {
        guard !activities.isEmpty else { return }
        navigationResumesAt = now() + 0.3
        activities.removeAll()
    }
}

enum DashboardResizeLayoutPolicy {
    /// Direct handles keep the upper-left corner anchored and never evict a
    /// neighbouring widget when the canvas is full. The size studio can still
    /// be used for broader layout changes.
    static func allowedSizes(
        for widget: DashboardWidgetID,
        settings: AppSettings,
        placements: [DashboardWidgetID: AppWidgetPlacement],
        packages: [WidgetPackageID: WidgetPackagePresentation] = [:]
    ) -> [AppWidgetSize] {
        guard let anchor = placements[widget] else { return [] }
        let widgets = settings.visibleWidgets.filter(WidgetCatalog.isDashboardCanvasWidget)
        return WidgetCatalog.allowedSizes(for: widget, canvasSize: settings.canvasSize, packages: packages).filter { size in
            let span = WidgetGridLayout.span(for: size)
            guard anchor.column + span.columns <= settings.canvasSize.columns,
                  anchor.row + span.rows <= settings.canvasSize.rows else { return false }
            var sizes = settings.widgetSizes
            sizes[widget] = size
            let preview = WidgetGridLayout.sanitizedPlacements(
                visibleWidgets: widgets, widgetSizes: sizes,
                requestedPlacements: placements, canvasSize: settings.canvasSize,
                preferredWidget: widget,
                packages: packages
            )
            return preview.count == widgets.count && preview[widget] == anchor
        }
    }
}

struct DashboardPageScrollGate {
    private var ignoresCurrentGesture = false

    mutating func allowsEvent(navigationAllowed: Bool, mouseButtonDown: Bool, beginsGesture: Bool, isDiscreteWheel: Bool) -> Bool {
        guard navigationAllowed, !mouseButtonDown else {
            ignoresCurrentGesture = true
            return false
        }
        if beginsGesture || isDiscreteWheel { ignoresCurrentGesture = false }
        return !ignoresCurrentGesture
    }
}
