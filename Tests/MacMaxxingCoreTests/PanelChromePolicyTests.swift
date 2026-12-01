import XCTest
@testable import MacMaxxingCore

final class PanelChromePolicyTests: LocalizedTestCase {
    func testSettingsPanelUsesIslandThemeAndAllowsDragging() {
        XCTAssertTrue(PanelChromePolicy.default.settingsPanelUsesDynamicIslandTheme)
        XCTAssertTrue(PanelChromePolicy.default.settingsPanelAllowsWindowDrag)
        XCTAssertTrue(PanelChromePolicy.default.settingsPanelOpensBesideDashboard)
    }
}
