public struct PanelChromePolicy: Equatable, Sendable {
    public let settingsPanelUsesDynamicIslandTheme: Bool
    public let settingsPanelAllowsWindowDrag: Bool
    public let settingsPanelOpensBesideDashboard: Bool

    public static let `default` = PanelChromePolicy(
        settingsPanelUsesDynamicIslandTheme: true,
        settingsPanelAllowsWindowDrag: true,
        settingsPanelOpensBesideDashboard: true
    )

    public init(
        settingsPanelUsesDynamicIslandTheme: Bool,
        settingsPanelAllowsWindowDrag: Bool,
        settingsPanelOpensBesideDashboard: Bool
    ) {
        self.settingsPanelUsesDynamicIslandTheme = settingsPanelUsesDynamicIslandTheme
        self.settingsPanelAllowsWindowDrag = settingsPanelAllowsWindowDrag
        self.settingsPanelOpensBesideDashboard = settingsPanelOpensBesideDashboard
    }
}
