import MacMaxxingCore
import XCTest

final class AppVersionLabelTests: XCTestCase {
    func testBetaChannelIsAppendedToVersion() {
        let info: [String: Any] = ["CFBundleShortVersionString": "2.0.0", "MacMaxxingReleaseChannel": "beta"]
        XCTAssertEqual(AppVersionLabel.text(infoDictionary: info), "2.0.0 Beta")
    }

    func testStableOrMissingChannelShowsPlainVersion() {
        XCTAssertEqual(AppVersionLabel.text(infoDictionary: ["CFBundleShortVersionString": "2.0.0"]), "2.0.0")
        XCTAssertEqual(
            AppVersionLabel.text(infoDictionary: ["CFBundleShortVersionString": "2.0.0", "MacMaxxingReleaseChannel": "stable"]),
            "2.0.0"
        )
        XCTAssertEqual(AppVersionLabel.text(infoDictionary: nil), "—")
    }
}
