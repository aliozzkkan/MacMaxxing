public enum PanelInteractionMode: Equatable, Sendable {
    case clickToggle
    case hover
}

public struct PanelInteractionPolicy: Equatable, Sendable {
    public let mode: PanelInteractionMode

    public var opensOnHover: Bool {
        mode == .hover
    }

    public var closesOnHover: Bool {
        mode == .hover
    }

    public static let `default` = PanelInteractionPolicy(mode: .clickToggle)

    public init(mode: PanelInteractionMode) {
        self.mode = mode
    }
}
