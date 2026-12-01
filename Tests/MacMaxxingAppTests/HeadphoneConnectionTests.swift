import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

@MainActor
final class HeadphoneConnectionTests: LocalizedTestCase {
    typealias H = HeadphoneConnection

    func testSymbolByProduct() {
        XCTAssertEqual(H.symbol(forName: "Ali's AirPods Pro"), "airpodspro")
        XCTAssertEqual(H.symbol(forName: "AirPods Max"), "airpodsmax")
        XCTAssertEqual(H.symbol(forName: "AirPods"), "airpods")
        XCTAssertEqual(H.symbol(forName: "Beats Studio Pro"), "beats.headphones")
        XCTAssertEqual(H.symbol(forName: "Beats Fit Pro"), "beats.earphones")
        XCTAssertEqual(H.symbol(forName: "WH-1000XM5"), "headphones")
        XCTAssertEqual(H.symbol(forName: "Bilinmeyen"), "headphones")
    }

    func testRingsHideUnknownParts() {
        let full = H.rings(percent: 60, left: 60, right: 80, caseLevel: 40)
        XCTAssertEqual(full.map(\.part), [.left, .right, .caseBox])
        let partial = H.rings(percent: 80, left: nil, right: 80, caseLevel: nil)
        XCTAssertEqual(partial, [HeadphoneBatteryRing(part: .right, percent: 80)])
        let single = H.rings(percent: 55, left: nil, right: nil, caseLevel: nil)
        XCTAssertEqual(single, [HeadphoneBatteryRing(part: .single, percent: 55)])
        XCTAssertTrue(H.rings(percent: nil, left: nil, right: nil, caseLevel: nil).isEmpty)
        XCTAssertEqual(H.rings(percent: 150, left: nil, right: nil, caseLevel: nil).first?.percent, 100)
    }

    func testParsesProfilerFixture() throws {
        let json = """
        {"SPBluetoothDataType":[{"device_connected":[{"AirPods Pro":{"device_batteryLevelLeft":"85%","device_batteryLevelRight":"70%","device_batteryLevelCase":"40%","device_isconnected":"attrib_Yes"}},{"Beats Solo":{"device_batteryLevelMain":"55%"}}]}]}
        """
        let devices = try XCTUnwrap(H.devices(fromProfilerJSON: Data(json.utf8)))
        XCTAssertEqual(devices.map(\.name), ["AirPods Pro", "Beats Solo"])
        XCTAssertEqual(devices[0].left, 85)
        XCTAssertEqual(devices[0].percent, 70)
        XCTAssertEqual(devices[1].percent, 55)
        XCTAssertNil(devices[1].left)
        XCTAssertNil(H.devices(fromProfilerJSON: Data("not json".utf8)))
    }

    func testActivityForAirPods() {
        let now = Date(timeIntervalSince1970: 100)
        let device = LiveActivityDevicesSource.Device(name: "AirPods Pro", percent: 70, left: 80, right: 70, caseLevel: 55)
        let activity = LiveActivityDevicesSource.activity(for: device, now: now)
        XCTAssertEqual(activity.leading, .symbol("airpodspro"))
        XCTAssertEqual(activity.trailing, .ring(progress: 0.7, label: "%70"))
        XCTAssertEqual(activity.expiresAt, now.addingTimeInterval(6))
        XCTAssertEqual(activity.headphoneDetail?.rings.count, 3)
        XCTAssertEqual(activity.tint, .green)
        XCTAssertEqual(H.summary(for: try! XCTUnwrap(activity.headphoneDetail)), "Sol %80 · Sağ %70 · Kutu %55")
    }

    func testNonHeadphoneKeepsOldPill() {
        let device = LiveActivityDevicesSource.Device(name: "Magic Mouse", percent: 50)
        let activity = LiveActivityDevicesSource.activity(for: device, now: Date())
        XCTAssertNil(activity.headphoneDetail)
        XCTAssertEqual(activity.leading, .symbol("computermouse.fill"))
    }

    func testWithoutBatteryStillShowsCardTitle() {
        let activity = LiveActivityDevicesSource.connectedWithoutBattery(name: "AirPods Max", now: Date())
        XCTAssertEqual(activity.leading, .symbol("airpodsmax"))
        XCTAssertEqual(activity.headphoneDetail?.rings, [])
    }

    func testCardHeightGrowsWithRings() {
        let none = HeadphoneCardDetail(name: "x", symbol: "headphones", rings: [])
        let some = HeadphoneCardDetail(name: "x", symbol: "headphones", rings: [HeadphoneBatteryRing(part: .single, percent: 5)])
        XCTAssertLessThan(HeadphoneCardContent.height(for: none), HeadphoneCardContent.height(for: some))
    }
}
