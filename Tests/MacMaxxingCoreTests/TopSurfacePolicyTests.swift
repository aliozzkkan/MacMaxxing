import MacMaxxingCore
import XCTest

final class TopSurfacePolicyTests: XCTestCase {
    func testTruthTable() {
        for keeps in [true, false] {
            for handle in [true, false] {
                for dashboard in [true, false] {
                    let expected: TopSurface
                    if dashboard { expected = .none }
                    else if keeps { expected = .capsule }
                    else { expected = handle ? .handle : .none }
                    XCTAssertEqual(
                        TopSurfacePolicy.visibleSurface(
                            dashboardVisible: dashboard,
                            keepsMediaPlayerVisible: keeps,
                            showsTopBarHandle: handle
                        ),
                        expected
                    )
                }
            }
        }
    }

    func testNormalSurfaceIgnoresDashboard() {
        XCTAssertEqual(TopSurfacePolicy.normalSurface(keepsMediaPlayerVisible: true, showsTopBarHandle: true), .capsule)
        XCTAssertEqual(TopSurfacePolicy.normalSurface(keepsMediaPlayerVisible: false, showsTopBarHandle: true), .handle)
        XCTAssertEqual(TopSurfacePolicy.normalSurface(keepsMediaPlayerVisible: false, showsTopBarHandle: false), .none)
    }
}
