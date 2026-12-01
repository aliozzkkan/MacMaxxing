import Combine
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit

/// Everything the capability reports about the headphones, in the kit's own types.
struct SonyHeadphonesSnapshot: Equatable, Sendable {
    var connection: SonyConnectionState = .disconnected
    var deviceName = "WH-1000XM6"
    var ambient: SonyAmbientSoundState?
    var battery: SonyBatteryStatus?
    var equalizer: SonyEqualizerState?
    var speakToChat: Bool?
    var speakToChatConfig: SonySpeakToChatConfig?
    var pauseWhenTakenOff: Bool?
    var automaticPowerOff: SonyAutomaticPowerOffMode?
    var devices: [SonyMultipointDevice] = []
}

/// `SonyHeadphonesController` (RFCOMM over IOBluetooth) behind a protocol, so tests never touch Bluetooth.
@MainActor
protocol SonyHeadphonesControlling: AnyObject, Sendable {
    var snapshot: SonyHeadphonesSnapshot { get }
    var onChange: (@MainActor () -> Void)? { get set }
    func start()
    func connect()
    func refresh()
    func setNoiseControl(_ mode: SonyNoiseControlMode)
    func setAmbientLevel(_ level: Int)
    func setFocusOnVoice(_ enabled: Bool)
    func setEqualizer(_ preset: SonyEqualizerPreset)
    func setSpeakToChat(_ enabled: Bool)
    func setSpeakToChatConfig(_ config: SonySpeakToChatConfig)
    func setPauseWhenTakenOff(_ enabled: Bool)
    func setAutomaticPowerOff(_ mode: SonyAutomaticPowerOffMode)
    func switchPlayback(deviceID: String)
}

/// The real controller. `SonyHeadphonesController.shared` is only touched when this is created
/// (the app delegate does it), never by the capability itself.
@MainActor
final class LiveSonyHeadphonesControl: SonyHeadphonesControlling {
    private let provider: @MainActor () -> SonyHeadphonesController
    /// Created on first use, so a Mac without a Sony tile never sets up Bluetooth.
    private lazy var controller: SonyHeadphonesController = provider()
    private var observation: AnyCancellable?
    var onChange: (@MainActor () -> Void)? {
        didSet { observeIfNeeded() }
    }

    init(controller provider: @escaping @MainActor () -> SonyHeadphonesController = { .shared }) {
        self.provider = provider
    }

    private func observeIfNeeded() {
        guard onChange != nil, observation == nil else { return }
        // `objectWillChange` fires before the values change: read them one turn later.
        observation = controller.objectWillChange.sink { [weak self] _ in
            Task { @MainActor in self?.onChange?() }
        }
    }

    var snapshot: SonyHeadphonesSnapshot {
        SonyHeadphonesSnapshot(
            connection: controller.connectionState,
            deviceName: controller.deviceName,
            ambient: controller.ambientSound,
            battery: controller.battery,
            equalizer: controller.equalizer,
            speakToChat: controller.speakToChatEnabled,
            speakToChatConfig: controller.speakToChatConfig,
            pauseWhenTakenOff: controller.pauseWhenTakenOff,
            automaticPowerOff: controller.automaticPowerOff,
            devices: controller.multipointDevices
        )
    }

    func start() { controller.start() }
    func connect() { controller.connect() }
    func refresh() { controller.refresh() }
    func setNoiseControl(_ mode: SonyNoiseControlMode) { controller.setNoiseControl(mode) }
    func setAmbientLevel(_ level: Int) { controller.setAmbientLevel(level) }
    func setFocusOnVoice(_ enabled: Bool) { controller.setFocusOnVoice(enabled) }
    func setEqualizer(_ preset: SonyEqualizerPreset) { controller.setEqualizer(preset) }
    func setSpeakToChat(_ enabled: Bool) { controller.setSpeakToChat(enabled) }
    func setSpeakToChatConfig(_ config: SonySpeakToChatConfig) { controller.updateSpeakToChatConfig(config) }
    func setPauseWhenTakenOff(_ enabled: Bool) { controller.setPauseWhenTakenOff(enabled) }
    func setAutomaticPowerOff(_ mode: SonyAutomaticPowerOffMode) { controller.setAutomaticPowerOff(mode) }

    func switchPlayback(deviceID: String) {
        guard let device = controller.multipointDevices.first(where: { $0.id == deviceID }) else { return }
        controller.switchPlayback(to: device)
    }
}

/// `sony.headphones` — Sony WH-1000XM6 control over Bluetooth.
///
/// Not visible-only: the connection is kept while an instance uses the capability (`start()`
/// connects, as the old dashboard did when the tile was shown).
///
/// Methods:
/// - `state()` → `{connection: "disconnected" | "connecting" | "connected" | "failed", deviceName,
///   battery: {level?, charging?}, noiseControl, ambientLevel, focusOnVoice, equalizer,
///   speakToChat, speakToChatConfig: {sensitivity, timeout}, pauseWhenTakenOff, automaticPowerOff,
///   devices: [{id, name, active}]}`. The headset reports one battery level, so the battery object
///   has `level` and `charging` rather than left/right/case; missing values are left out.
/// - `connect()`, `refresh()`.
/// - `setNoiseControl({mode})`, `setAmbientLevel({value: 0...20})`, `setFocusOnVoice({enabled})`,
///   `setEqualizer({preset})`, `setSpeakToChat({enabled})`,
///   `setSpeakToChatConfig({sensitivity, timeout})`, `setPauseWhenTakenOff({enabled})`,
///   `setAutomaticPowerOff({mode})`, `switchPlayback({deviceID})` → state.
/// Event `changed` carries the state.
final class SonyHeadphonesCapability: WidgetCapability {
    static let name = "sony.headphones"
    static let version = 1
    static let permission: WidgetPackageCapability? = .bluetooth
    /// Everything that connects or changes a headset setting; `state` and `refresh` stay available to timers.
    static let userActionMethods: Set<String> = [
        "connect", "setNoiseControl", "setAmbientLevel", "setFocusOnVoice", "setEqualizer", "setSpeakToChat",
        "setSpeakToChatConfig", "setPauseWhenTakenOff", "setAutomaticPowerOff", "switchPlayback"
    ]

    enum CapabilityError: Error, Equatable, LocalizedError {
        case invalidArguments(String)

        var errorDescription: String? {
            switch self {
            case .invalidArguments(let method): return "\(method): invalid arguments"
            }
        }
    }

    static let noiseModes: [(String, SonyNoiseControlMode)] = [
        ("noiseCancelling", .noiseCancelling), ("ambientSound", .ambientSound), ("off", .off)
    ]
    static let equalizerPresets: [(String, SonyEqualizerPreset)] = [
        ("off", .off), ("heavy", .heavy), ("clear", .clear), ("hard", .hard), ("soft", .soft), ("custom", .custom)
    ]
    static let sensitivities: [(String, SonySpeakToChatSensitivity)] = [
        ("automatic", .automatic), ("high", .high), ("low", .low)
    ]
    static let timeouts: [(String, SonySpeakToChatTimeout)] = [
        ("short", .short), ("standard", .standard), ("long", .long), ("off", .off)
    ]
    static let powerOffModes: [(String, SonyAutomaticPowerOffMode)] = [
        ("whenTakenOff", .whenTakenOff), ("never", .never)
    ]

    private let control: any SonyHeadphonesControlling
    private let relay = CapabilityEventRelay()

    init(control: any SonyHeadphonesControlling) {
        self.control = control
    }

    func attach(events: any WidgetCapabilityEventSink) {
        relay.attach(events)
    }

    func start() async {
        await MainActor.run {
            control.onChange = { [weak self] in self?.notifyChanged() }
            control.start()
        }
    }

    func stop() async {
        await MainActor.run { control.onChange = nil }
    }

    func notifyChanged() {
        Task { relay.emit(Self.name, "changed", await state()) }
    }

    /// Host-side typed accessor for the native detail view. It is not a bridge method.
    @MainActor
    var latestSnapshot: SonyHeadphonesSnapshot { control.snapshot }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "state":
            break
        case "connect":
            await control.connect()
        case "refresh":
            await control.refresh()
        case "setNoiseControl":
            let mode = try Self.lookup(arguments["mode"], in: Self.noiseModes, method)
            await control.setNoiseControl(mode)
        case "setAmbientLevel":
            guard let value = arguments["value"]?.doubleValue, value.isFinite else { throw CapabilityError.invalidArguments(method) }
            await control.setAmbientLevel(Self.clampedLevel(value))
        case "setFocusOnVoice":
            await control.setFocusOnVoice(try Self.flag(arguments, method))
        case "setEqualizer":
            await control.setEqualizer(try Self.lookup(arguments["preset"], in: Self.equalizerPresets, method))
        case "setSpeakToChat":
            await control.setSpeakToChat(try Self.flag(arguments, method))
        case "setSpeakToChatConfig":
            let sensitivity = try Self.lookup(arguments["sensitivity"], in: Self.sensitivities, method)
            let timeout = try Self.lookup(arguments["timeout"], in: Self.timeouts, method)
            await control.setSpeakToChatConfig(SonySpeakToChatConfig(sensitivity: sensitivity, timeout: timeout))
        case "setPauseWhenTakenOff":
            await control.setPauseWhenTakenOff(try Self.flag(arguments, method))
        case "setAutomaticPowerOff":
            await control.setAutomaticPowerOff(try Self.lookup(arguments["mode"], in: Self.powerOffModes, method))
        case "switchPlayback":
            guard let id = arguments["deviceID"]?.stringValue, !id.isEmpty else { throw CapabilityError.invalidArguments(method) }
            await control.switchPlayback(deviceID: id)
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
        return await state()
    }

    /// The ambient level the headset accepts: 0...20.
    static func clampedLevel(_ value: Double) -> Int {
        Int(min(max(value.rounded(), 0), 20))
    }

    private static func flag(_ arguments: JSONValue, _ method: String) throws -> Bool {
        guard case .bool(let value)? = arguments["enabled"] else { throw CapabilityError.invalidArguments(method) }
        return value
    }

    private static func lookup<Value>(_ raw: JSONValue?, in table: [(String, Value)], _ method: String) throws -> Value {
        guard let name = raw?.stringValue, let match = table.first(where: { $0.0 == name }) else {
            throw CapabilityError.invalidArguments(method)
        }
        return match.1
    }

    private func state() async -> JSONValue {
        await MainActor.run { Self.value(control.snapshot) }
    }

    // MARK: Encoding

    static func value(_ snapshot: SonyHeadphonesSnapshot) -> JSONValue {
        var fields: [String: JSONValue] = ["deviceName": .string(snapshot.deviceName)]
        switch snapshot.connection {
        case .disconnected: fields["connection"] = .string("disconnected")
        case .connecting: fields["connection"] = .string("connecting")
        case .connected: fields["connection"] = .string("connected")
        case .failed(let message):
            fields["connection"] = .string("failed")
            fields["connectionMessage"] = .string(message)
        }
        var battery: [String: JSONValue] = [:]
        if let level = snapshot.battery?.level { battery["level"] = .number(Double(level)) }
        if let charging = snapshot.battery?.isCharging { battery["charging"] = .bool(charging) }
        fields["battery"] = .object(battery)
        if let ambient = snapshot.ambient {
            fields["noiseControl"] = .string(noiseModes.first { $0.1 == ambient.mode }?.0 ?? "off")
            fields["ambientLevel"] = .number(Double(ambient.level))
            fields["focusOnVoice"] = .bool(ambient.focusOnVoice)
        }
        if let preset = snapshot.equalizer?.preset, let name = equalizerPresets.first(where: { $0.1 == preset })?.0 {
            fields["equalizer"] = .string(name)
        }
        if let enabled = snapshot.speakToChat { fields["speakToChat"] = .bool(enabled) }
        if let config = snapshot.speakToChatConfig {
            fields["speakToChatConfig"] = .object([
                "sensitivity": .string(sensitivities.first { $0.1 == config.sensitivity }?.0 ?? "automatic"),
                "timeout": .string(timeouts.first { $0.1 == config.timeout }?.0 ?? "standard")
            ])
        }
        if let pause = snapshot.pauseWhenTakenOff { fields["pauseWhenTakenOff"] = .bool(pause) }
        if let mode = snapshot.automaticPowerOff, let name = powerOffModes.first(where: { $0.1 == mode })?.0 {
            fields["automaticPowerOff"] = .string(name)
        }
        fields["devices"] = .array(snapshot.devices.map { device in
            .object(["id": .string(device.id), "name": .string(device.name), "active": .bool(device.isPlayback)])
        })
        return .object(fields)
    }
}
