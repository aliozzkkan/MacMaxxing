import XCTest
@testable import MacMaxxingApp

final class ConnectivityActivitiesTests: XCTestCase {
    private let t0 = Date(timeIntervalSince1970: 1_000_000)

    // MARK: Çevrimdışı

    func testOfflineNeedsFiveSecondsBeforeShowing() {
        var tracker = OfflineTracker()
        XCTAssertEqual(tracker.update(satisfied: false, now: t0), .scheduleCheck(after: 5))
        XCTAssertEqual(tracker.check(now: t0.addingTimeInterval(4.9)), .none)
        XCTAssertEqual(tracker.check(now: t0.addingTimeInterval(5)), .show)
        XCTAssertEqual(tracker.check(now: t0.addingTimeInterval(6)), .none)
    }

    func testShortOutageNeverShows() {
        var tracker = OfflineTracker()
        _ = tracker.update(satisfied: false, now: t0)
        XCTAssertEqual(tracker.update(satisfied: true, now: t0.addingTimeInterval(2)), .none)
        XCTAssertEqual(tracker.check(now: t0.addingTimeInterval(6)), .none)
    }

    func testOfflineHidesWhenPathReturns() {
        var tracker = OfflineTracker()
        _ = tracker.update(satisfied: false, now: t0)
        _ = tracker.check(now: t0.addingTimeInterval(5))
        XCTAssertEqual(tracker.update(satisfied: false, now: t0.addingTimeInterval(8)), .none)
        XCTAssertEqual(tracker.update(satisfied: true, now: t0.addingTimeInterval(9)), .hide)
        XCTAssertFalse(tracker.isShowing)
    }

    // MARK: VPN

    func testVPNInterfaceDetection() {
        XCTAssertTrue(VPNTracker.isVPNInterface("utun4"))
        XCTAssertTrue(VPNTracker.isVPNInterface("ipsec0"))
        XCTAssertTrue(VPNTracker.isVPNInterface("ppp0"))
        XCTAssertFalse(VPNTracker.isVPNInterface("en0"))
        XCTAssertFalse(VPNTracker.isVPNInterface(nil))
    }

    func testVPNTransitionsFromSnapshotSequence() {
        var tracker = VPNTracker()
        let wifi = NetworkInterfaceSnapshot(primary: "en0", serviceInterfaces: ["en0"])
        let vpn = NetworkInterfaceSnapshot(primary: "utun3", serviceInterfaces: ["en0", "utun3"])
        XCTAssertNil(tracker.update(wifi, now: t0))
        XCTAssertEqual(tracker.update(vpn, now: t0.addingTimeInterval(10)), .connected(t0.addingTimeInterval(10)))
        XCTAssertNil(tracker.update(vpn, now: t0.addingTimeInterval(20)))
        XCTAssertEqual(tracker.connectedSince, t0.addingTimeInterval(10))
        XCTAssertEqual(tracker.update(wifi, now: t0.addingTimeInterval(130)), .disconnected(duration: 120))
        XCTAssertNil(tracker.connectedSince)
    }

    func testVPNAlreadyOnAtStartIsSilentBaselineButCounts() {
        var tracker = VPNTracker()
        let vpn = NetworkInterfaceSnapshot(primary: "en0", serviceInterfaces: ["en0", "utun2"])
        XCTAssertNil(tracker.update(vpn, now: t0))
        XCTAssertEqual(tracker.connectedSince, t0)
    }

    // MARK: Wi-Fi

    func testWiFiTransitions() {
        let down = WiFiSnapshot(isUp: false, ssid: nil)
        let up = WiFiSnapshot(isUp: true, ssid: "Ev")
        XCTAssertNil(WiFiTracker.transition(from: nil, to: up))
        XCTAssertEqual(WiFiTracker.transition(from: down, to: up), .connected(ssid: "Ev"))
        XCTAssertEqual(WiFiTracker.transition(from: up, to: down), .disconnected)
        XCTAssertEqual(WiFiTracker.transition(from: up, to: WiFiSnapshot(isUp: true, ssid: "Ofis")), .connected(ssid: "Ofis"))
        XCTAssertNil(WiFiTracker.transition(from: up, to: up))
        XCTAssertEqual(WiFiTracker.transition(from: down, to: WiFiSnapshot(isUp: true, ssid: nil)), .connected(ssid: nil))
    }

    // MARK: Disk

    func testEjectableDriveShowsEjectAndCapacity() throws {
        let drive = DriveInfo(name: "SSD", path: "/Volumes/SSD", capacityBytes: 500_000_000_000, isRemovable: false, isEjectable: true, isInternal: false)
        let content = try XCTUnwrap(DrivePillPolicy.content(for: drive))
        XCTAssertTrue(content.showsEject)
        XCTAssertEqual(content.title, "SSD")
        XCTAssertNotNil(content.detail)
        let activity = ConnectivityActivityBuilder.drive(drive, content: content, now: t0, eject: {})
        XCTAssertNotNil(activity.tapAction)
        XCTAssertEqual(activity.kind, .devices)
    }

    func testNonEjectableExternalDriveHasNoEjectButton() throws {
        let drive = DriveInfo(name: "Sabit", path: "/Volumes/Sabit", capacityBytes: nil, isRemovable: false, isEjectable: false, isInternal: false)
        let content = try XCTUnwrap(DrivePillPolicy.content(for: drive))
        XCTAssertFalse(content.showsEject)
        let activity = ConnectivityActivityBuilder.drive(drive, content: content, now: t0, eject: {})
        XCTAssertNil(activity.tapAction)
    }

    func testInternalAndNetworkVolumesAreIgnored() {
        let internalDrive = DriveInfo(name: "Macintosh HD", path: "/", capacityBytes: 1, isRemovable: false, isEjectable: false, isInternal: true)
        let network = DriveInfo(name: "NAS", path: "/Volumes/NAS", capacityBytes: 1, isRemovable: false, isEjectable: false, isInternal: false, isLocal: false)
        XCTAssertNil(DrivePillPolicy.content(for: internalDrive))
        XCTAssertNil(DrivePillPolicy.content(for: network))
    }

    // MARK: Süre biçimi

    func testDurationFormatting() {
        // Metinler yerelleştirilir; sayıların ve parçaların doğru seçildiğini denetler.
        XCTAssertFalse(ConnectivityFormat.duration(30).contains("0"))
        XCTAssertTrue(ConnectivityFormat.duration(60).hasPrefix("1 "))
        XCTAssertTrue(ConnectivityFormat.duration(12 * 60 + 40).hasPrefix("12 "))
        XCTAssertTrue(ConnectivityFormat.duration(3600).hasPrefix("1 "))
        let hourMinute = ConnectivityFormat.duration(3600 + 5 * 60)
        XCTAssertTrue(hourMinute.contains("5") && hourMinute.hasPrefix("1 "))
        let dayHour = ConnectivityFormat.duration(27 * 3600)
        XCTAssertTrue(dayHour.hasPrefix("1 ") && dayHour.contains("3"))
        XCTAssertNotEqual(ConnectivityFormat.duration(60), ConnectivityFormat.duration(3600))
    }

    func testPreferencesDefaultOn() {
        let defaults = InMemoryTestDefaults()
        let prefs = ConnectivityPreferences(defaults: defaults)
        XCTAssertTrue(prefs.wifi && prefs.offline && prefs.vpn && prefs.drives)
        prefs.vpn = false
        XCTAssertFalse(ConnectivityPreferences(defaults: defaults).vpn)
    }
}
