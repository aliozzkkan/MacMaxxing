import Foundation

/// One placed widget: the dashboard page it sits on plus the widget identity.
/// A package placed twice gets two instances, each with its own runtime and storage.
public struct WidgetInstanceID: Hashable, Codable, Sendable {
    public let pageID: UUID
    public let widget: DashboardWidgetID

    public init(pageID: UUID, widget: DashboardWidgetID) {
        self.pageID = pageID
        self.widget = widget
    }

    /// A stable key for per-instance persistence (for example package storage).
    public var storageKey: String {
        "\(pageID.uuidString)|\(widget.storedValue)"
    }
}
