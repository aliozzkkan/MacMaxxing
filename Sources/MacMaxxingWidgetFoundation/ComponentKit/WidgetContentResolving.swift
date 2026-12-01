import AppKit
import SwiftUI

/// Resolves the content handles (`"h_<uuid>"`) a package state carries into what the host
/// keeps for them. Images, files and secure text never enter the script's state; only the
/// handle does, and Component Kit parts look it up here while drawing.
@MainActor
public protocol WidgetContentResolving: AnyObject {
    func image(for handle: String) -> NSImage?
    func fileURL(for handle: String) -> URL?
    func text(for handle: String) -> String?
}

private struct WidgetContentResolverKey: EnvironmentKey {
    static var defaultValue: (any WidgetContentResolving)? { nil }
}

public extension EnvironmentValues {
    /// The host's content store. Nil in previews and tests without one: handles resolve to nothing.
    var widgetContentResolver: (any WidgetContentResolving)? {
        get { self[WidgetContentResolverKey.self] }
        set { self[WidgetContentResolverKey.self] = newValue }
    }
}
