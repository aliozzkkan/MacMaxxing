@testable import MacMaxxingApp
import XCTest

final class AwakeControlServiceTests: LocalizedTestCase {
    private var defaults: UserDefaults!
    private var clamshellCalls: [Bool] = []
    private var clamshellSucceeds = true

    override func setUp() {
        super.setUp()
        defaults = InMemoryTestDefaults(suiteName: "AwakeControlServiceTests.\(UUID().uuidString)")
        clamshellCalls = []
        clamshellSucceeds = true
    }

    private func makeService() -> AwakeControlService {
        AwakeControlService(defaults: defaults) { [unowned self] disabled in
            clamshellCalls.append(disabled)
            return clamshellSucceeds
        }
    }

    private var markerIsSet: Bool {
        defaults.object(forKey: AwakeControlService.clamshellSleepDisabledMarkerKey) as? Bool == true
    }

    func testLidModeSessionLeavesMarkerUntilDeactivated() {
        let service = makeService()
        let result = service.activate(allowDisplaySleep: true, keepAwakeWithLidClosed: true)

        XCTAssertTrue(result.lidClosedModeEnabled)
        XCTAssertTrue(markerIsSet)

        service.deactivate()
        XCTAssertFalse(markerIsSet)
        XCTAssertEqual(clamshellCalls, [true, false])
    }

    func testNextLaunchRestoresLidSleepAfterCrash() {
        // A crashed session never runs deactivate(); keeping it alive keeps deinit from cleaning up.
        let crashed = makeService()
        crashed.activate(allowDisplaySleep: true, keepAwakeWithLidClosed: true)
        clamshellCalls = []

        withExtendedLifetime(crashed) {
            let relaunched = makeService()
            XCTAssertTrue(relaunched.restoreClamshellSleepIfLeftDisabled())
            XCTAssertEqual(clamshellCalls, [false])
            XCTAssertFalse(markerIsSet)
            XCTAssertFalse(relaunched.restoreClamshellSleepIfLeftDisabled())
        }
    }

    func testLaunchWithoutMarkerLeavesSystemStateAlone() {
        XCTAssertFalse(makeService().restoreClamshellSleepIfLeftDisabled())
        XCTAssertEqual(clamshellCalls, [])
    }

    func testFailedRestoreKeepsMarkerForRetry() {
        defaults.set(true, forKey: AwakeControlService.clamshellSleepDisabledMarkerKey)
        clamshellSucceeds = false

        XCTAssertFalse(makeService().restoreClamshellSleepIfLeftDisabled())
        XCTAssertTrue(markerIsSet)
    }

    func testUnavailableLidModeDoesNotLeaveMarker() {
        clamshellSucceeds = false
        let service = makeService()
        let result = service.activate(allowDisplaySleep: true, keepAwakeWithLidClosed: true)
        defer { service.deactivate() }

        XCTAssertFalse(result.lidClosedModeEnabled)
        XCTAssertFalse(markerIsSet)
    }
}
