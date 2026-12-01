public enum TopSurface: Equatable, Sendable {
    case capsule
    case handle
    case none
}

/// Decides which notch-pinned surface (media capsule or handle) is visible.
/// While the dashboard is open, none of them may be shown.
public enum TopSurfacePolicy {
    /// The surface that would be visible when the dashboard is closed.
    public static func normalSurface(keepsMediaPlayerVisible: Bool, showsTopBarHandle: Bool) -> TopSurface {
        if keepsMediaPlayerVisible { return .capsule }
        return showsTopBarHandle ? .handle : .none
    }

    public static func visibleSurface(
        dashboardVisible: Bool,
        keepsMediaPlayerVisible: Bool,
        showsTopBarHandle: Bool
    ) -> TopSurface {
        guard !dashboardVisible else { return .none }
        return normalSurface(keepsMediaPlayerVisible: keepsMediaPlayerVisible, showsTopBarHandle: showsTopBarHandle)
    }
}
