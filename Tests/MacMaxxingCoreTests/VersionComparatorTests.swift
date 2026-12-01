import MacMaxxingCore
import XCTest

final class VersionComparatorTests: LocalizedTestCase {
    func testDetectsNewerSemanticVersion() {
        XCTAssertTrue(VersionComparator.is("1.2.0", newerThan: "1.1.9"))
        XCTAssertTrue(VersionComparator.is("2.0", newerThan: "1.9.9"))
    }

    func testDoesNotTreatEqualOrOlderVersionAsNewer() {
        XCTAssertFalse(VersionComparator.is("1.0.0", newerThan: "1.0"))
        XCTAssertFalse(VersionComparator.is("1.0.0", newerThan: "1.0.1"))
    }

    func testIgnoresLeadingReleasePrefix() {
        XCTAssertTrue(VersionComparator.is("v1.0.1", newerThan: "1.0.0"))
    }
}
