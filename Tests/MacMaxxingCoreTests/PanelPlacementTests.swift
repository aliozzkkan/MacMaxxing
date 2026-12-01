import XCTest
@testable import MacMaxxingCore

final class PanelPlacementTests: LocalizedTestCase {
    func testUsesNotchPlacementWhenScreenHasTopSafeArea() {
        let profile = ScreenProfile(
            name: "Built-in Liquid Retina XDR Display",
            width: 1512,
            height: 982,
            topSafeAreaInset: 74
        )

        let placement = PanelPlacementResolver.placement(for: profile)

        XCTAssertEqual(
            placement,
            PanelPlacement(kind: .notch, handleWidth: 188, handleHeight: 32, verticalOffset: 6)
        )
    }

    func testUsesTopCenterPlacementWhenScreenHasNoNotch() {
        let profile = ScreenProfile(
            name: "Studio Display",
            width: 1728,
            height: 1117,
            topSafeAreaInset: 0
        )

        let placement = PanelPlacementResolver.placement(for: profile)

        XCTAssertEqual(
            placement,
            PanelPlacement(kind: .topCenter, handleWidth: 148, handleHeight: 28, verticalOffset: 8)
        )
    }
}
