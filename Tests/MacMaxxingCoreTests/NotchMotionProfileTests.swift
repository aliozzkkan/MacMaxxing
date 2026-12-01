import XCTest
@testable import MacMaxxingCore

final class NotchMotionProfileTests: LocalizedTestCase {
    func testDefaultMotionUsesShortNaturalDurations() {
        let motion = NotchMotionProfile.default

        XCTAssertEqual(motion.openDuration, 0.32)
        XCTAssertEqual(motion.closeDuration, 0.24)
        XCTAssertEqual(motion.contentUpdateDuration, 0.16)
        XCTAssertEqual(motion.openYOffset, 6)
        XCTAssertEqual(motion.closeYOffset, 4)
        XCTAssertEqual(motion.openScale, 0.22)
    }

    func testReducedMotionDisablesMovementAndScale() {
        let motion = NotchMotionProfile(reduceMotion: true)

        XCTAssertEqual(motion.openYOffset, 0)
        XCTAssertEqual(motion.closeYOffset, 0)
        XCTAssertEqual(motion.openScale, 1)
        XCTAssertLessThanOrEqual(motion.openDuration, 0.08)
        XCTAssertLessThanOrEqual(motion.closeDuration, 0.08)
    }
}
