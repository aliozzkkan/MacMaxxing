import XCTest
@testable import MacMaxxingCore

final class CapsulePresentationTests: LocalizedTestCase {
    func testCapsulePresentationUsesDirectionAndAccentForCharging() {
        let metrics = PowerMetrics(
            adapterWatts: 70,
            incomingWatts: 44,
            systemLoadWatts: 20,
            batteryWatts: 24,
            batteryPercent: 88,
            isCharging: true,
            isConnected: true
        )

        let capsule = CapsulePresentation.make(from: metrics, metric: .incomingPower)

        XCTAssertEqual(capsule.title, "+24.0 W")
        XCTAssertEqual(capsule.accessibilityLabel, "MacMaxxing anlık watt artı 24.0 W")
        XCTAssertEqual(capsule.accent, .charging)
    }

    func testCapsulePresentationUsesDirectionAndAccentForBatteryDrain() {
        let metrics = PowerMetrics(
            adapterWatts: nil,
            incomingWatts: nil,
            systemLoadWatts: 9,
            batteryWatts: -9,
            batteryPercent: 62,
            isCharging: false,
            isConnected: false
        )

        let capsule = CapsulePresentation.make(from: metrics, metric: .incomingPower)

        XCTAssertEqual(capsule.title, "-9.0 W")
        XCTAssertEqual(capsule.accessibilityLabel, "MacMaxxing anlık watt eksi 9.0 W")
        XCTAssertEqual(capsule.accent, .draining)
    }

    func testCapsulePresentationDescribesBalancedPowerAsApproximate() {
        let metrics = PowerMetrics(
            adapterWatts: 70,
            incomingWatts: 12,
            systemLoadWatts: 12,
            batteryWatts: -0.0,
            batteryPercent: 80,
            isCharging: true,
            isConnected: true
        )

        let capsule = CapsulePresentation.make(from: metrics, metric: .incomingPower)

        XCTAssertEqual(capsule.title, "~0.0 W")
        XCTAssertEqual(capsule.accessibilityLabel, "MacMaxxing anlık watt yaklaşık 0.0 W")
    }

    func testCapsulePresentationTruncatesLongFallbackText() {
        let capsule = CapsulePresentation(title: "çok çok çok uzun bir kapsül metni", accent: .neutral)

        XCTAssertEqual(capsule.compactTitle(maxLength: 12), "çok çok çok…")
    }

    func testTopBarHandleContextMenuUsesPrimaryDashboardActions() {
        XCTAssertEqual(
            TopBarHandleMenuItem.defaultItems.map(\.title),
            ["Paneli Aç", "Yenile", "Widget Kütüphanesi", "Hızlı Notlar", "Ayarlar", "Çıkış"]
        )
    }
}
