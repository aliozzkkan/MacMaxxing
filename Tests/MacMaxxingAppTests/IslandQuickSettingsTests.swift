import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

@MainActor
private final class FakeQuickSettingsService: QuickSettingsService {
    var wifi: Bool? = true
    var bluetooth: Bool? = false
    var controllable = true
    var dark = false
    var focus: FocusStatus?
    var darkResult: DarkModeToggleResult = .changed(isDark: true)
    var openedFocus = 0
    var openedAutomation = 0
    var wifiSetOK = true

    func wifiPower() -> Bool? { wifi }
    func setWifiPower(_ on: Bool) -> Bool { if wifiSetOK { wifi = on }; return wifiSetOK }
    var bluetoothControllable: Bool { controllable }
    func bluetoothPower() -> Bool? { bluetooth }
    func setBluetoothPower(_ on: Bool) -> Bool { bluetooth = on; return true }
    func isDarkMode() -> Bool { dark }
    func toggleDarkMode(completion: @escaping @MainActor (DarkModeToggleResult) -> Void) { completion(darkResult) }
    func openAutomationSettings() { openedAutomation += 1 }
    func focusStatus() -> FocusStatus? { focus }
    func openFocusSettings() { openedFocus += 1 }
}

@MainActor
final class IslandQuickSettingsTests: LocalizedTestCase {
    func testWifiAndBluetoothToggleAndRefresh() {
        let fake = FakeQuickSettingsService()
        let model = QuickSettingsModel(service: fake)
        XCTAssertTrue(model.isOn(.wifi))
        XCTAssertFalse(model.isOn(.bluetooth))
        model.tap(.wifi)
        model.tap(.bluetooth)
        XCTAssertEqual(fake.wifi, false)
        XCTAssertEqual(fake.bluetooth, true)
        XCTAssertFalse(model.isOn(.wifi))
        XCTAssertTrue(model.isOn(.bluetooth))
    }

    func testMissingBluetoothSymbolDisablesButton() {
        let fake = FakeQuickSettingsService()
        fake.controllable = false
        let model = QuickSettingsModel(service: fake)
        XCTAssertFalse(model.isEnabled(.bluetooth))
        model.tap(.bluetooth)
        XCTAssertNil(fake.bluetooth.flatMap { $0 ? true : nil })
        XCTAssertFalse(QuickSettingsLabels.help(.bluetooth, state: model.state).isEmpty)
    }

    func testFailedWifiSetShowsNotice() {
        let fake = FakeQuickSettingsService()
        fake.wifiSetOK = false
        let model = QuickSettingsModel(service: fake)
        model.tap(.wifi)
        XCTAssertNotNil(model.notice)
    }

    func testDarkModeToggleAndPermissionDenied() {
        let fake = FakeQuickSettingsService()
        let model = QuickSettingsModel(service: fake)
        model.tap(.darkMode)
        XCTAssertTrue(model.isOn(.darkMode))
        fake.darkResult = .permissionDenied
        model.tap(.darkMode)
        XCTAssertEqual(fake.openedAutomation, 1)
        XCTAssertNotNil(model.notice)
    }

    func testFocusOnlyOpensSettingsAndReportsKnownState() {
        let fake = FakeQuickSettingsService()
        let model = QuickSettingsModel(service: fake)
        XCTAssertFalse(model.isOn(.focus))
        model.tap(.focus)
        XCTAssertEqual(fake.openedFocus, 1)
        fake.focus = FocusStatus(isActive: true, name: "Çalışma")
        model.refresh()
        XCTAssertTrue(model.isOn(.focus))
        XCTAssertEqual(QuickSettingsLabels.subtitle(.focus, state: model.state), "Çalışma")
    }

    func testLayoutKindsRoundTripAndStaySmallWhenAdded() throws {
        var layout = IslandHomeLayout.default
        layout = try XCTUnwrap(layout.resizing(.calendar, to: .small))
        layout = try XCTUnwrap(layout.resizing(.player, to: .small))
        layout = try XCTUnwrap(layout.adding(.quickSettings))
        layout = try XCTUnwrap(layout.adding(.focusTimer))
        XCTAssertEqual(layout.items.map(\.size), [.small, .small, .small, .small])
        let decoded = IslandHomeLayout.decoded(from: layout.encoded())
        XCTAssertEqual(decoded, layout)
        XCTAssertFalse(decoded.hasDivider(after: 2), "yüzeyli karolar arasında ayırıcı yok")
        let unknown = #"[{"kind":"gelecek","size":"wide"},{"kind":"quickSettings","size":"wide"}]"#
        XCTAssertEqual(IslandHomeLayout.decoded(from: Data(unknown.utf8)).items.map(\.kind), [.quickSettings])
    }
}
