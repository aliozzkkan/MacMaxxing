import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import XCTest

/// Records every call; nothing here reaches IOBluetooth or `SonyHeadphonesController.shared`.
@MainActor
private final class FakeSonyControl: SonyHeadphonesControlling {
    var snapshot = SonyHeadphonesSnapshot(
        connection: .connected,
        ambient: SonyAmbientSoundState(mode: .ambientSound, level: 12, focusOnVoice: true),
        battery: SonyBatteryStatus(level: 80, isCharging: false),
        equalizer: SonyEqualizerState(presetCode: SonyEqualizerPreset.clear.rawValue),
        devices: [SonyMultipointDevice(macAddress: "AA:BB", name: "Mac", connectedStatus: 1, isPlayback: true)]
    )
    var onChange: (@MainActor () -> Void)?
    private(set) var calls: [String] = []
    private(set) var levels: [Int] = []

    func start() { calls.append("start") }
    func connect() { calls.append("connect") }
    func refresh() { calls.append("refresh") }
    func setNoiseControl(_ mode: SonyNoiseControlMode) { calls.append("noise:\(mode.rawValue)") }
    func setAmbientLevel(_ level: Int) { levels.append(level) }
    func setFocusOnVoice(_ enabled: Bool) { calls.append("focus:\(enabled)") }
    func setEqualizer(_ preset: SonyEqualizerPreset) { calls.append("eq:\(preset.rawValue)") }
    func setSpeakToChat(_ enabled: Bool) { calls.append("speak:\(enabled)") }
    func setSpeakToChatConfig(_ config: SonySpeakToChatConfig) { calls.append("speakConfig") }
    func setPauseWhenTakenOff(_ enabled: Bool) { calls.append("pause:\(enabled)") }
    func setAutomaticPowerOff(_ mode: SonyAutomaticPowerOffMode) { calls.append("autoOff:\(mode.rawValue)") }
    func switchPlayback(deviceID: String) { calls.append("switch:\(deviceID)") }
}

@MainActor
final class SonyHeadphonesCapabilityTests: LocalizedTestCase {
    func testSonyCapabilityNeverTouchesIOBluetoothInTests() async throws {
        let control = FakeSonyControl()
        let capability = SonyHeadphonesCapability(control: control)
        await capability.start()
        XCTAssertEqual(control.calls, ["start"], "start() only asks the (fake) controller to connect")

        let state = try await capability.invoke(method: "state", arguments: .null)
        XCTAssertEqual(state["connection"], .string("connected"))
        XCTAssertEqual(state["noiseControl"], .string("ambientSound"))
        XCTAssertEqual(state["equalizer"], .string("clear"))
        XCTAssertEqual(state["battery"]?["level"], .number(80))

        _ = try await capability.invoke(method: "setNoiseControl", arguments: .object(["mode": .string("off")]))
        _ = try await capability.invoke(method: "switchPlayback", arguments: .object(["deviceID": .string("AA:BB")]))
        XCTAssertEqual(control.calls, ["start", "noise:off", "switch:AA:BB"])

        do {
            _ = try await capability.invoke(method: "setNoiseControl", arguments: .object(["mode": .string("loud")]))
            XCTFail("an unknown mode must be rejected")
        } catch {
            XCTAssertEqual(error as? SonyHeadphonesCapability.CapabilityError, .invalidArguments("setNoiseControl"))
        }
    }

    func testSetAmbientLevelClampsToRange() async throws {
        let control = FakeSonyControl()
        let capability = SonyHeadphonesCapability(control: control)
        for value in [99.0, -5.0, 7.4, 20.0] {
            _ = try await capability.invoke(method: "setAmbientLevel", arguments: .object(["value": .number(value)]))
        }
        XCTAssertEqual(control.levels, [20, 0, 7, 20])
        do {
            _ = try await capability.invoke(method: "setAmbientLevel", arguments: .object(["value": .string("x")]))
            XCTFail("a non-number level must be rejected")
        } catch {
            XCTAssertEqual(error as? SonyHeadphonesCapability.CapabilityError, .invalidArguments("setAmbientLevel"))
        }
    }

    func testCapabilityAsksForBluetoothAndKeepsRunningInTheBackground() {
        XCTAssertEqual(SonyHeadphonesCapability.permission, .bluetooth)
        XCTAssertFalse(SonyHeadphonesCapability.runsOnlyWhileDashboardVisible)
    }

    func testSonyPreferencesMigrationHasNoSettings() throws {
        let entry = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "sonyHeadphones"))
        XCTAssertEqual(entry.packageID, WidgetPackageID(rawValue: "app.macmaxxing.sony-headphones"))
    }
}
