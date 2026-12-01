import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Bluetooth cihaz etkinliklerinin (bağlanma, ayrılma, AirPods ayrıntısı, düşük pil) saf mantığı.
@MainActor
final class LiveActivityDevicesEventsTests: LocalizedTestCase {
    typealias Source = LiveActivityDevicesSource

    @MainActor
    final class FakeObserver: BluetoothConnectionObserving {
        var onEvent: (@MainActor (BluetoothConnectionEvent) -> Void)?
        var available = true
        private(set) var started = false
        func start() -> Bool { started = true; return available }
        func stop() { started = false }
        func emit(_ name: String, connected: Bool) {
            onEvent?(BluetoothConnectionEvent(name: name, connected: connected))
        }
    }

    final class ReadCounter: @unchecked Sendable {
        private let lock = NSLock()
        private var value = 0
        var count: Int { lock.withLock { value } }
        func hit() { lock.withLock { value += 1 } }
    }

    private func makeCenter() -> LiveActivityCenter {
        let center = LiveActivityCenter()
        center.update(preferences: NotchExtrasPreferences(
            liveActivitiesEnabled: true, enabledLiveActivities: Set(LiveActivityKind.allCases)
        ))
        return center
    }

    private func waitUntil(_ timeout: TimeInterval = 2, _ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(timeout)
        while !condition(), Date() < deadline { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testConnectEventReadsOnceAndPostsPill() async {
        let center = makeCenter()
        let observer = FakeObserver()
        let counter = ReadCounter()
        let pods = Source.Device(name: "AirPods Pro", percent: 70, left: 80, right: 70, caseLevel: 55)
        let source = Source(
            center: center, pollInterval: .seconds(3600), fallbackPollInterval: .seconds(3600),
            connectDelay: .milliseconds(20), observer: observer
        ) { counter.hit(); return [pods] }
        source.start()
        await waitUntil { counter.count >= 1 } // temel okuma
        center.endAll(kind: .devices)
        let baseline = counter.count

        observer.emit("AirPods Pro", connected: true)
        await waitUntil { center.visible != nil }

        XCTAssertEqual(counter.count, baseline + 1, "Bağlanma başına tek okuma")
        XCTAssertEqual(center.visible?.id, "devices.AirPods Pro")
        XCTAssertEqual(center.visible?.trailing, .ring(progress: 0.7, label: "%70"))
        source.stop()
    }

    func testDisconnectPostsPillWithoutRing() {
        let center = makeCenter()
        let observer = FakeObserver()
        let source = Source(center: center, observer: observer) { [] }
        source.start()
        observer.emit("AirPods Pro", connected: false)
        let pill = center.visible
        XCTAssertEqual(pill?.id, "devices.AirPods Pro")
        XCTAssertEqual(pill?.accessibilityLabel, L10n.tr("AirPods Pro ayrıldı"))
        if let trailing = pill?.trailing, case .ring = trailing { XCTFail("Ayrılma hapında halka olmamalı") }
        XCTAssertEqual(pill?.tint, .secondary)
        let remaining = pill?.expiresAt?.timeIntervalSinceNow ?? 0
        XCTAssertTrue(remaining > 2 && remaining <= 3, "3 sn ömür")
        source.stop()
    }

    func testAirPodsDetailLines() {
        let full = Source.Device(name: "AirPods", percent: 60, left: 60, right: 80, caseLevel: 40)
        XCTAssertEqual(full.detailLine, "Sol %60 · Sağ %80 · Kutu %40")
        let partial = Source.Device(name: "AirPods", percent: 80, left: nil, right: 80, caseLevel: 40)
        XCTAssertEqual(partial.detailLine, "Sağ %80 · Kutu %40")
        XCTAssertNil(Source.Device(name: "Mouse", percent: 50).detailLine)

        let activity = Source.activity(for: full, now: Date())
        XCTAssertEqual(activity.detailLines, ["Sol %60 · Sağ %80 · Kutu %40"])
        XCTAssertEqual(activity.trailing, .ring(progress: 0.6, label: "%60"))
        XCTAssertTrue(activity.accessibilityLabel.contains("Sol %60 · Sağ %80 · Kutu %40"))
    }

    func testParserKeepsPerBudLevels() throws {
        let json = """
        {"SPBluetoothDataType":[{"device_connected":[{"AirPods Pro":{"device_batteryLevelLeft":"85%","device_batteryLevelRight":"70%","device_batteryLevelCase":"40%","device_isconnected":"attrib_Yes"}},{"Magic Mouse":{"device_batteryLevelMain":"55%"}}]}]}
        """
        let devices = try XCTUnwrap(BluetoothBatterySnapshotParser.parseDevices(Data(json.utf8)))
        XCTAssertEqual(devices.map(\.name), ["AirPods Pro", "Magic Mouse"])
        XCTAssertEqual(devices[0], BluetoothDeviceBattery(name: "AirPods Pro", left: 85, right: 70, caseLevel: 40))
        XCTAssertEqual(devices[0].effectivePercent, 70)
        XCTAssertEqual(devices[1].effectivePercent, 55)
    }

    func testLowBatteryCrossingAndRateLimit() {
        var policy = LowBatteryAlertPolicy()
        let t0 = Date(timeIntervalSince1970: 1_000)
        XCTAssertFalse(policy.shouldAlert(name: "A", percent: 25, now: t0), "Temel okuma")
        XCTAssertTrue(policy.shouldAlert(name: "A", percent: 20, now: t0 + 60), "Eşiğe iniş")
        XCTAssertFalse(policy.shouldAlert(name: "A", percent: 15, now: t0 + 120), "Zaten düşük")
        XCTAssertFalse(policy.shouldAlert(name: "B", percent: 10, now: t0), "Düşük başlayan uyarmaz")
        // Şarj olup tekrar düşme: 30 dk dolmadan susar, sonra uyarır.
        XCTAssertFalse(policy.shouldAlert(name: "A", percent: 60, now: t0 + 300))
        XCTAssertFalse(policy.shouldAlert(name: "A", percent: 19, now: t0 + 600), "30 dk sınırı")
        XCTAssertFalse(policy.shouldAlert(name: "A", percent: 50, now: t0 + 1_000))
        XCTAssertTrue(policy.shouldAlert(name: "A", percent: 18, now: t0 + 60 + 30 * 60 + 1))
    }

    func testIngestPostsLowBatteryPillOnCrossing() {
        let center = makeCenter()
        let source = Source(center: center) { [] }
        let now = Date()
        source.ingest([Source.Device(name: "Mouse", percent: 30)], now: now)
        XCTAssertNil(center.visible)
        source.ingest([Source.Device(name: "Mouse", percent: 19)], now: now.addingTimeInterval(60))
        XCTAssertEqual(center.visible?.id, "devices.low.Mouse")
        XCTAssertEqual(center.visible?.tint, .orange)
        XCTAssertEqual(center.visible?.accessibilityLabel, L10n.tr("Mouse pili düşük %19"))
    }

    func testPollFallbackWhenObserverUnavailable() async {
        let center = makeCenter()
        let observer = FakeObserver()
        observer.available = false
        let counter = ReadCounter()
        let source = Source(
            center: center, pollInterval: .seconds(3600), fallbackPollInterval: .milliseconds(30), observer: observer
        ) { counter.hit(); return [] }
        source.start()
        await waitUntil { counter.count >= 3 }
        XCTAssertFalse(source.usesEvents)
        XCTAssertGreaterThanOrEqual(counter.count, 3, "Kayıt başarısızsa kısa aralıklı yoklama sürer")
        source.stop()
    }

    func testEventModeUsesLongPollInterval() async {
        let center = makeCenter()
        let observer = FakeObserver()
        let counter = ReadCounter()
        let source = Source(
            center: center, pollInterval: .seconds(3600), fallbackPollInterval: .milliseconds(10), observer: observer
        ) { counter.hit(); return [] }
        source.start()
        try? await Task.sleep(for: .milliseconds(200))
        XCTAssertTrue(source.usesEvents)
        XCTAssertEqual(counter.count, 1, "Olaylı modda yoklama uzun aralıklıdır")
        source.stop()
    }
}
