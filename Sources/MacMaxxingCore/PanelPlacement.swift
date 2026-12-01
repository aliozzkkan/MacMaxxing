public struct ScreenProfile: Equatable {
    public let name: String
    public let width: Double
    public let height: Double
    public let topSafeAreaInset: Double

    public init(name: String, width: Double, height: Double, topSafeAreaInset: Double) {
        self.name = name
        self.width = width
        self.height = height
        self.topSafeAreaInset = topSafeAreaInset
    }
}

public enum PanelPlacementKind: Equatable {
    case notch
    case topCenter
}

public struct PanelPlacement: Equatable {
    public let kind: PanelPlacementKind
    public let handleWidth: Double
    public let handleHeight: Double
    public let verticalOffset: Double

    public init(kind: PanelPlacementKind, handleWidth: Double, handleHeight: Double, verticalOffset: Double) {
        self.kind = kind
        self.handleWidth = handleWidth
        self.handleHeight = handleHeight
        self.verticalOffset = verticalOffset
    }
}

public enum PanelPlacementResolver {
    public static func placement(for profile: ScreenProfile) -> PanelPlacement {
        if profile.topSafeAreaInset > 0 {
            return PanelPlacement(kind: .notch, handleWidth: 188, handleHeight: 32, verticalOffset: 6)
        }

        return PanelPlacement(kind: .topCenter, handleWidth: 148, handleHeight: 28, verticalOffset: 8)
    }
}
