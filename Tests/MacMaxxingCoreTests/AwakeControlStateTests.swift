import XCTest
@testable import MacMaxxingCore

final class AwakeControlStateTests: LocalizedTestCase {
    func testDurationOptionsExposeUserFacingTitlesAndSeconds() {
        XCTAssertEqual(AwakeDurationOption.fifteenMinutes.title, "15 dk")
        XCTAssertEqual(AwakeDurationOption.thirtyMinutes.seconds, 1_800)
        XCTAssertEqual(AwakeDurationOption.oneHour.title, "1 saat")
        XCTAssertNil(AwakeDurationOption.indefinite.seconds)
        XCTAssertEqual(AwakeDurationOption.custom(minutes: 47).title, "47 dk")
        XCTAssertEqual(AwakeDurationOption.custom(minutes: 47).seconds, 2_820)
    }

    func testUntilAndExtensionDurationsUseExpectedSeconds() {
        let now = Date(timeIntervalSince1970: 1_000)
        let target = now.addingTimeInterval(3_601)

        XCTAssertEqual(AwakeDurationOption.until(target).seconds(from: now), 3_601)
        XCTAssertEqual(AwakeDurationOption.add(minutes: 15).seconds(from: now), 900)
        XCTAssertEqual(AwakeDurationOption.add(minutes: 15).title, "+15 dk")
    }

}
