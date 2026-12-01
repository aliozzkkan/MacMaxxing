import CoreGraphics
@testable import MacMaxxingApp
import XCTest

@MainActor
private final class FakeSeparator: MenuBarSeparatorControlling {
    var length: CGFloat = MenuBarOrganizerLengths.expanded
    var chevronCollapsed = false
    var removed = false
    var current: MenuBarOrganizerGeometry? = FakeSeparator.safeExpanded

    static let screen = CGRect(x: 0, y: 0, width: 1512, height: 982)
    static let safeExpanded = MenuBarOrganizerGeometry(
        toggleFrame: CGRect(x: 1300, y: 960, width: 24, height: 22),
        separatorFrame: CGRect(x: 1270, y: 960, width: 8, height: 22), screenFrame: screen)

    func setSeparatorLength(_ length: CGFloat) { self.length = length }
    func setChevron(collapsed: Bool) { chevronCollapsed = collapsed }
    func geometry() -> MenuBarOrganizerGeometry? { current }
    func remove() { removed = true }
}

@MainActor
final class MenuBarOrganizerTests: LocalizedTestCase {
    private var clock = Date(timeIntervalSince1970: 1_000)
    private var verifications: [@MainActor () -> Void] = []

    private func make(autoCollapse: Int? = 10, hover: Bool = false) -> (MenuBarOrganizerCoordinator, FakeSeparator) {
        let fake = FakeSeparator()
        let coordinator = MenuBarOrganizerCoordinator(
            controller: fake, config: MenuBarOrganizerConfig(autoCollapseSeconds: autoCollapse, expandOnHover: hover),
            now: { [unowned self] in self.clock },
            scheduleVerification: { [unowned self] work in self.verifications.append(work) })
        return (coordinator, fake)
    }

    func testLengths() {
        XCTAssertEqual(MenuBarOrganizerLengths.collapsed, 10_000)
        XCTAssertLessThan(MenuBarOrganizerLengths.expanded, 20)
    }

    func testCollapseAndExpandChangeLengthAndChevron() {
        let (coordinator, fake) = make()
        coordinator.start(collapsed: false)
        XCTAssertEqual(coordinator.mode, .expanded)
        coordinator.collapse()
        XCTAssertEqual(coordinator.mode, .collapsed)
        XCTAssertEqual(fake.length, MenuBarOrganizerLengths.collapsed)
        XCTAssertTrue(fake.chevronCollapsed)
        coordinator.toggle()
        XCTAssertEqual(coordinator.mode, .expanded)
        XCTAssertEqual(fake.length, MenuBarOrganizerLengths.expanded)
        XCTAssertFalse(fake.chevronCollapsed)
    }

    func testStartCollapsedWhenRequested() {
        let (coordinator, fake) = make()
        coordinator.start(collapsed: true)
        XCTAssertEqual(coordinator.mode, .collapsed)
        XCTAssertEqual(fake.length, MenuBarOrganizerLengths.collapsed)
    }

    func testAutoCollapseAfterConfiguredDelay() {
        let (coordinator, fake) = make(autoCollapse: 10)
        coordinator.start(collapsed: false)
        XCTAssertTrue(coordinator.needsTicker)
        clock.addTimeInterval(9)
        XCTAssertFalse(coordinator.tick())
        clock.addTimeInterval(1)
        XCTAssertTrue(coordinator.tick())
        XCTAssertEqual(fake.length, MenuBarOrganizerLengths.collapsed)
        XCTAssertFalse(coordinator.needsTicker)
    }

    func testReExpandingRestartsTheCountdown() {
        let (coordinator, _) = make(autoCollapse: 5)
        coordinator.start(collapsed: true)
        clock.addTimeInterval(100)
        coordinator.expand()
        clock.addTimeInterval(4)
        XCTAssertFalse(coordinator.tick())
        clock.addTimeInterval(1)
        XCTAssertTrue(coordinator.tick())
    }

    func testNeverAutoCollapsesWhenDisabled() {
        let (coordinator, _) = make(autoCollapse: nil)
        coordinator.start(collapsed: false)
        XCTAssertFalse(coordinator.needsTicker)
        clock.addTimeInterval(3_600)
        XCTAssertFalse(coordinator.tick())
        XCTAssertEqual(coordinator.mode, .expanded)
    }

    func testHoverExpandsOnlyWhenEnabled() {
        let (off, _) = make(hover: false)
        off.start(collapsed: true)
        off.hoverEntered()
        XCTAssertEqual(off.mode, .collapsed)
        let (on, _) = make(hover: true)
        on.start(collapsed: true)
        on.hoverEntered()
        XCTAssertEqual(on.mode, .expanded)
    }

    func testNarrowScreenNeverCollapses() {
        let (coordinator, fake) = make()
        fake.current = MenuBarOrganizerGeometry(toggleFrame: nil, separatorFrame: nil,
                                                screenFrame: CGRect(x: 0, y: 0, width: 640, height: 480))
        coordinator.start(collapsed: true)
        XCTAssertEqual(coordinator.mode, .expanded)
        XCTAssertEqual(fake.length, MenuBarOrganizerLengths.expanded)
    }

    func testSeparatorRightOfChevronDoesNotCollapse() {
        let (coordinator, fake) = make()
        var geometry = FakeSeparator.safeExpanded
        geometry.separatorFrame = CGRect(x: 1400, y: 960, width: 8, height: 22)
        fake.current = geometry
        coordinator.start(collapsed: true)
        XCTAssertEqual(coordinator.mode, .expanded)
    }

    func testSafetyExpandsWhenChevronEndsUpOffscreen() {
        let (coordinator, fake) = make()
        coordinator.start(collapsed: true)
        XCTAssertEqual(coordinator.mode, .collapsed)
        XCTAssertEqual(verifications.count, 1)
        fake.current = MenuBarOrganizerGeometry(toggleFrame: CGRect(x: -80, y: 960, width: 24, height: 22),
                                                separatorFrame: nil, screenFrame: FakeSeparator.screen)
        verifications.removeFirst()()
        XCTAssertEqual(coordinator.mode, .expanded)
        XCTAssertEqual(fake.length, MenuBarOrganizerLengths.expanded)
    }

    func testSafetyExpandsWhenGeometryDisappears() {
        let (coordinator, fake) = make()
        coordinator.start(collapsed: true)
        fake.current = nil
        coordinator.verifySafety()
        XCTAssertEqual(coordinator.mode, .expanded)
    }

    func testSafetyKeepsCollapsedWhenChevronIsReachable() {
        let (coordinator, _) = make()
        coordinator.start(collapsed: true)
        coordinator.verifySafety()
        XCTAssertEqual(coordinator.mode, .collapsed)
    }

    func testStopRestoresAndRemovesItems() {
        let (coordinator, fake) = make()
        coordinator.start(collapsed: true)
        coordinator.stop()
        XCTAssertEqual(fake.length, MenuBarOrganizerLengths.expanded)
        XCTAssertTrue(fake.removed)
        coordinator.collapse()
        XCTAssertEqual(fake.length, MenuBarOrganizerLengths.expanded, "a stopped coordinator ignores input")
    }

    func testFeatureMetadataAndConfig() {
        let feature = MenuBarOrganizerFeature()
        XCTAssertEqual(feature.id, "menu-bar-organizer")
        XCTAssertFalse(feature.defaultEnabled)
        XCTAssertEqual(feature.category, .island)
        let defaults = InMemoryTestDefaults(suiteName: "organizer-\(UUID().uuidString)")!
        let store = FeatureDefaults(featureID: feature.id, defaults: defaults)
        XCTAssertEqual(MenuBarOrganizerFeature.config(in: store), MenuBarOrganizerConfig(autoCollapseSeconds: 10, expandOnHover: false))
        store.set(0, for: MenuBarOrganizerFeature.autoCollapseKey)
        store.set(true, for: MenuBarOrganizerFeature.hoverKey)
        XCTAssertEqual(MenuBarOrganizerFeature.config(in: store), MenuBarOrganizerConfig(autoCollapseSeconds: nil, expandOnHover: true))
    }
}
