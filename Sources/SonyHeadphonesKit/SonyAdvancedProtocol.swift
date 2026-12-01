import MacMaxxingCore
import Foundation

public enum SonyEqualizerPreset: UInt8, CaseIterable, Identifiable, Sendable {
    case off = 0x00
    case heavy = 0x30
    case clear = 0x31
    case hard = 0x32
    case soft = 0x33
    case custom = 0xa0

    public var id: UInt8 { rawValue }
    public var title: String {
        switch self {
        case .off: return L10n.tr("Kapalı")
        case .heavy: return L10n.tr("Güçlü")
        case .clear: return L10n.tr("Net")
        case .hard: return L10n.tr("Sert")
        case .soft: return L10n.tr("Yumuşak")
        case .custom: return L10n.tr("Özel")
        }
    }
}

public struct SonyEqualizerState: Equatable, Sendable {
    public var presetCode: UInt8
    public var bands: [Int]
    public var subtype: UInt8

    public var preset: SonyEqualizerPreset? { SonyEqualizerPreset(rawValue: presetCode) }

    public init(presetCode: UInt8, bands: [Int] = [], subtype: UInt8 = 0x04) {
        self.presetCode = presetCode
        self.bands = bands
        self.subtype = subtype
    }
}

public enum SonySpeakToChatSensitivity: UInt8, CaseIterable, Identifiable, Sendable {
    case automatic = 0x00
    case high = 0x01
    case low = 0x02

    public var id: UInt8 { rawValue }
    public var title: String {
        switch self {
        case .automatic: return L10n.tr("Otomatik")
        case .high: return L10n.tr("Yüksek")
        case .low: return L10n.tr("Düşük")
        }
    }
}

public enum SonySpeakToChatTimeout: UInt8, CaseIterable, Identifiable, Sendable {
    case short = 0x00
    case standard = 0x01
    case long = 0x02
    case off = 0x03

    public var id: UInt8 { rawValue }
    public var title: String {
        switch self {
        case .short: return L10n.tr("Kısa")
        case .standard: return L10n.tr("Standart")
        case .long: return L10n.tr("Uzun")
        case .off: return L10n.tr("Otomatik kapatma yok")
        }
    }
}

public struct SonySpeakToChatConfig: Equatable, Sendable {
    public var sensitivity: SonySpeakToChatSensitivity
    public var timeout: SonySpeakToChatTimeout

    public init(
        sensitivity: SonySpeakToChatSensitivity = .automatic,
        timeout: SonySpeakToChatTimeout = .standard
    ) {
        self.sensitivity = sensitivity
        self.timeout = timeout
    }
}

public enum SonyAutomaticPowerOffMode: UInt8, CaseIterable, Identifiable, Sendable {
    case whenTakenOff = 0x10
    case never = 0x11

    public var id: UInt8 { rawValue }
    public var title: String { self == .whenTakenOff ? L10n.tr("Çıkarınca") : L10n.tr("Asla") }
}

public struct SonyMultipointDevice: Equatable, Identifiable, Sendable {
    public var macAddress: String
    public var name: String
    public var connectedStatus: UInt8
    public var isPlayback: Bool

    public var id: String { macAddress }
    public var isConnected: Bool { connectedStatus != 0 }

    public init(macAddress: String, name: String, connectedStatus: UInt8, isPlayback: Bool) {
        self.macAddress = macAddress
        self.name = name
        self.connectedStatus = connectedStatus
        self.isPlayback = isPlayback
    }
}

private enum AdvancedOpcode {
    static let equalizerGet: UInt8 = 0x56
    static let equalizerReply: UInt8 = 0x57
    static let equalizerSet: UInt8 = 0x58
    static let equalizerNotify: UInt8 = 0x59

    static let peripheralGet: UInt8 = 0x36
    static let peripheralReply: UInt8 = 0x37
    static let peripheralNotify: UInt8 = 0x39
    static let peripheralSetExtended: UInt8 = 0x3c

    static let automaticPowerGet: UInt8 = 0x26
    static let automaticPowerReply: UInt8 = 0x27
    static let automaticPowerSet: UInt8 = 0x28
    static let automaticPowerNotify: UInt8 = 0x29

    static let systemGet: UInt8 = 0xf6
    static let systemReply: UInt8 = 0xf7
    static let systemSet: UInt8 = 0xf8
    static let systemNotify: UInt8 = 0xf9

    static let chatConfigGet: UInt8 = 0xfa
    static let chatConfigReply: UInt8 = 0xfb
    static let chatConfigSet: UInt8 = 0xfc
    static let chatConfigNotify: UInt8 = 0xfd
}

public extension SonyCommands {
    static func equalizerStatus(subtype: UInt8 = 0x04) -> [UInt8] {
        [AdvancedOpcode.equalizerGet, subtype]
    }

    static func setEqualizerPreset(_ preset: SonyEqualizerPreset, subtype: UInt8 = 0x04) -> [UInt8] {
        [AdvancedOpcode.equalizerSet, subtype, preset.rawValue, 0x00]
    }

    static func decodeEqualizer(_ payload: [UInt8]) -> SonyEqualizerState? {
        guard payload.count >= 4,
              payload[0] == AdvancedOpcode.equalizerReply || payload[0] == AdvancedOpcode.equalizerNotify,
              [0x00, 0x02, 0x04].contains(payload[1]) else { return nil }
        let bandCount = Int(payload[3])
        guard bandCount == 0 || payload.count >= 4 + bandCount else { return nil }
        let offset = bandCount == 6 ? 10 : 6
        let bands = bandCount == 0 ? [] : payload[4..<(4 + bandCount)].map { Int($0) - offset }
        return SonyEqualizerState(presetCode: payload[2], bands: bands, subtype: payload[1])
    }

    static func speakToChatStatus() -> [UInt8] {
        [AdvancedOpcode.systemGet, 0x0c]
    }

    static func setSpeakToChat(_ enabled: Bool) -> [UInt8] {
        [AdvancedOpcode.systemSet, 0x0c, enabled ? 0x00 : 0x01, 0x01]
    }

    static func decodeSpeakToChat(_ payload: [UInt8]) -> Bool? {
        guard payload.count == 4,
              payload[0] == AdvancedOpcode.systemReply || payload[0] == AdvancedOpcode.systemNotify,
              payload[1] == 0x0c, payload[2] <= 1 else { return nil }
        return payload[2] == 0
    }

    static func speakToChatConfigStatus() -> [UInt8] {
        [AdvancedOpcode.chatConfigGet, 0x0c]
    }

    static func setSpeakToChatConfig(_ config: SonySpeakToChatConfig) -> [UInt8] {
        [AdvancedOpcode.chatConfigSet, 0x0c, config.sensitivity.rawValue, config.timeout.rawValue]
    }

    static func decodeSpeakToChatConfig(_ payload: [UInt8]) -> SonySpeakToChatConfig? {
        guard payload.count == 4,
              payload[0] == AdvancedOpcode.chatConfigReply || payload[0] == AdvancedOpcode.chatConfigNotify,
              payload[1] == 0x0c,
              let sensitivity = SonySpeakToChatSensitivity(rawValue: payload[2]),
              let timeout = SonySpeakToChatTimeout(rawValue: payload[3]) else { return nil }
        return SonySpeakToChatConfig(sensitivity: sensitivity, timeout: timeout)
    }

    static func pauseWhenTakenOffStatus() -> [UInt8] {
        [AdvancedOpcode.systemGet, 0x01]
    }

    static func setPauseWhenTakenOff(_ enabled: Bool) -> [UInt8] {
        [AdvancedOpcode.systemSet, 0x01, enabled ? 0x00 : 0x01]
    }

    static func decodePauseWhenTakenOff(_ payload: [UInt8]) -> Bool? {
        guard payload.count == 3,
              payload[0] == AdvancedOpcode.systemReply || payload[0] == AdvancedOpcode.systemNotify,
              payload[1] == 0x01, payload[2] <= 1 else { return nil }
        return payload[2] == 0
    }

    static func automaticPowerOffStatus() -> [UInt8] {
        [AdvancedOpcode.automaticPowerGet, 0x05]
    }

    static func setAutomaticPowerOff(_ mode: SonyAutomaticPowerOffMode) -> [UInt8] {
        [AdvancedOpcode.automaticPowerSet, 0x05, mode.rawValue, 0x00]
    }

    static func decodeAutomaticPowerOff(_ payload: [UInt8]) -> SonyAutomaticPowerOffMode? {
        guard payload.count == 4,
              payload[0] == AdvancedOpcode.automaticPowerReply || payload[0] == AdvancedOpcode.automaticPowerNotify,
              payload[1] == 0x05 else { return nil }
        return SonyAutomaticPowerOffMode(rawValue: payload[2])
    }

    static func multipointDeviceList() -> [UInt8] {
        [AdvancedOpcode.peripheralGet, 0x02]
    }

    static func switchPlayback(toMacAddress macAddress: String) -> [UInt8]? {
        let bytes = Array(macAddress.utf8)
        guard bytes.count == 17 else { return nil }
        return [AdvancedOpcode.peripheralSetExtended, 0x01] + bytes
    }

    static func decodeMultipointDevices(_ payload: [UInt8]) -> [SonyMultipointDevice]? {
        guard payload.count >= 4,
              payload[0] == AdvancedOpcode.peripheralReply || payload[0] == AdvancedOpcode.peripheralNotify,
              payload[1] == 0x02 || payload[1] == 0x00 else { return nil }
        let includesClass = payload[1] == 0x02
        let count = Int(payload[2])
        guard count > 0, count < 16, let playbackStatus = payload.last else { return [] }

        var result: [SonyMultipointDevice] = []
        var index = 3
        for _ in 0..<count {
            guard index + 17 <= payload.count,
                  let address = String(bytes: payload[index..<(index + 17)], encoding: .utf8) else { return nil }
            index += 17
            guard index < payload.count else { return nil }
            let status = payload[index]
            index += 1
            if includesClass { index += 3 }
            guard index < payload.count else { return nil }
            let nameLength = Int(payload[index])
            index += 1
            guard index + nameLength <= payload.count else { return nil }
            let name = String(bytes: payload[index..<(index + nameLength)], encoding: .utf8) ?? L10n.tr("Bilinmeyen cihaz")
            index += nameLength
            result.append(SonyMultipointDevice(
                macAddress: address,
                name: name,
                connectedStatus: status,
                isPlayback: status != 0 && status == playbackStatus
            ))
        }
        return result
    }
}
