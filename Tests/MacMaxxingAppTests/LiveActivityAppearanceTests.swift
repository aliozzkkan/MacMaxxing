@testable import MacMaxxingApp
import XCTest

final class LiveActivityAppearanceTests: XCTestCase {
    private func makePreferences() -> LiveActivityAppearancePreferences {
        let suite = "LiveActivityAppearanceTests-\(UUID().uuidString)"
        let defaults = InMemoryTestDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        return LiveActivityAppearancePreferences(defaults: defaults)
    }

    func testDefaultsMatchTheOriginalLayout() {
        let prefs = makePreferences()
        XCTAssertTrue(prefs.isDefault)
        let metrics = LiveActivityLayout.metrics(
            notch: IslandNotchMetrics(width: 192, height: 32, isVirtual: false), appearance: prefs
        )
        XCTAssertEqual(metrics.height, 32 + LiveActivityLayout.pillExtraHeight)
        XCTAssertEqual(metrics.notchHeight, 32)
        XCTAssertEqual(metrics.earWidth, LiveActivityLayout.earWidth)
        XCTAssertEqual(metrics.contentScale, 1)
    }

    func testZeroExtraHeightKeepsThePillInsideTheMenuBarStrip() {
        let prefs = makePreferences()
        prefs.extraHeight = 0
        prefs.earWidth = 120
        prefs.contentScale = 0.8
        let metrics = LiveActivityLayout.metrics(
            notch: IslandNotchMetrics(width: 192, height: 32, isVirtual: false), appearance: prefs
        )
        XCTAssertEqual(metrics.height, 32)
        XCTAssertEqual(metrics.notchHeight, 32)
        XCTAssertEqual(metrics.expandedWidth, 192 + 240)
        let content = metrics.unscaledContent
        XCTAssertEqual(content.expandedWidth * 0.8, metrics.expandedWidth, accuracy: 0.001)
        XCTAssertEqual(content.height * 0.8, metrics.height, accuracy: 0.001)
    }

    func testValuesAreClampedAndResettable() {
        let prefs = makePreferences()
        prefs.extraHeight = 99
        prefs.contentScale = 0.1
        XCTAssertEqual(prefs.extraHeight, CGFloat(LiveActivityAppearancePreferences.extraHeightRange.upperBound))
        XCTAssertEqual(prefs.contentScale, CGFloat(LiveActivityAppearancePreferences.contentScaleRange.lowerBound))
        prefs.reset()
        XCTAssertTrue(prefs.isDefault)
    }
}
