import Foundation

public enum SonyMessageType: UInt8, Equatable, Sendable {
    case acknowledgement = 0x01
    case command = 0x0c
    case command2 = 0x0e
}

public struct SonyMessage: Equatable, Sendable {
    public static let header: UInt8 = 0x3e
    public static let trailer: UInt8 = 0x3c
    public static let escapeMarker: UInt8 = 0x3d
    private static let escapeMask: UInt8 = 0xef

    public let type: SonyMessageType
    public let sequenceNumber: UInt8
    public let payload: [UInt8]

    public init(type: SonyMessageType, sequenceNumber: UInt8, payload: [UInt8]) {
        self.type = type
        self.sequenceNumber = sequenceNumber
        self.payload = payload
    }

    public func encoded() -> [UInt8] {
        let count = UInt32(payload.count)
        var body = [
            type.rawValue,
            sequenceNumber,
            UInt8((count >> 24) & 0xff),
            UInt8((count >> 16) & 0xff),
            UInt8((count >> 8) & 0xff),
            UInt8(count & 0xff)
        ]
        body.append(contentsOf: payload)
        let checksum = body.reduce(UInt32.zero) { $0 &+ UInt32($1) }
        return [Self.header]
            + Self.escape(body + [UInt8(checksum & 0xff)])
            + [Self.trailer]
    }

    public static func decode(_ frame: [UInt8]) -> SonyMessage? {
        guard frame.first == header, frame.last == trailer else { return nil }
        let body = unescape(Array(frame.dropFirst().dropLast()))
        guard body.count >= 7,
              let type = SonyMessageType(rawValue: body[0]) else { return nil }
        let payloadLength = (UInt32(body[2]) << 24)
            | (UInt32(body[3]) << 16)
            | (UInt32(body[4]) << 8)
            | UInt32(body[5])
        guard Int(payloadLength) == body.count - 7 else { return nil }
        let checksum = body.dropLast().reduce(UInt32.zero) { $0 &+ UInt32($1) }
        guard body.last == UInt8(checksum & 0xff) else { return nil }
        return SonyMessage(
            type: type,
            sequenceNumber: body[1],
            payload: Array(body[6..<(6 + Int(payloadLength))])
        )
    }

    private static func escape(_ bytes: [UInt8]) -> [UInt8] {
        bytes.flatMap { byte in
            if byte == header || byte == trailer || byte == escapeMarker {
                return [escapeMarker, byte & escapeMask]
            }
            return [byte]
        }
    }

    private static func unescape(_ bytes: [UInt8]) -> [UInt8] {
        var result: [UInt8] = []
        var index = 0
        while index < bytes.count {
            if bytes[index] == escapeMarker, index + 1 < bytes.count {
                index += 1
                result.append(bytes[index] | ~escapeMask)
            } else {
                result.append(bytes[index])
            }
            index += 1
        }
        return result
    }
}

public final class SonyFrameParser {
    private var buffer: [UInt8] = []

    public init() {}

    public func reset() {
        buffer.removeAll(keepingCapacity: true)
    }

    public func feed(_ bytes: [UInt8]) -> [SonyMessage] {
        buffer.append(contentsOf: bytes)
        var messages: [SonyMessage] = []
        while let start = buffer.firstIndex(of: SonyMessage.header) {
            if start > 0 { buffer.removeFirst(start) }
            guard let end = buffer.dropFirst().firstIndex(of: SonyMessage.trailer) else { break }
            let frame = Array(buffer[...end])
            if let message = SonyMessage.decode(frame) { messages.append(message) }
            buffer.removeFirst(end + 1)
        }
        trimBuffer()
        return messages
    }

    /// Upper bound for an incomplete frame; real Sony frames are far smaller.
    static let maxBufferedBytes = 4096

    /// Drops garbage so the buffer cannot grow without bound: bytes with no header are useless,
    /// and a frame that never gets its trailer is discarded once it exceeds the cap.
    private func trimBuffer() {
        guard let lastHeader = buffer.lastIndex(of: SonyMessage.header) else {
            buffer.removeAll(keepingCapacity: true)
            return
        }
        if buffer.count > Self.maxBufferedBytes {
            // Keep only the newest possible frame start.
            buffer.removeFirst(lastHeader)
            if buffer.count > Self.maxBufferedBytes { buffer.removeAll(keepingCapacity: true) }
        }
    }

    var bufferedByteCount: Int { buffer.count }
}

public enum SonyNoiseControlMode: String, CaseIterable, Equatable, Sendable {
    case noiseCancelling
    case ambientSound
    case off
}

public struct SonyAmbientSoundState: Equatable, Sendable {
    public var mode: SonyNoiseControlMode
    public var level: Int
    public var focusOnVoice: Bool
    public var subtype: UInt8
    public var hasWindNoiseByte: Bool

    public init(
        mode: SonyNoiseControlMode = .noiseCancelling,
        level: Int = 15,
        focusOnVoice: Bool = false,
        subtype: UInt8 = 0x15,
        hasWindNoiseByte: Bool = false
    ) {
        self.mode = mode
        self.level = min(max(level, 0), 20)
        self.focusOnVoice = focusOnVoice
        self.subtype = subtype
        self.hasWindNoiseByte = hasWindNoiseByte
    }
}

public struct SonyBatteryStatus: Equatable, Sendable {
    public let level: Int
    public let isCharging: Bool

    public init(level: Int, isCharging: Bool) {
        self.level = min(max(level, 0), 100)
        self.isCharging = isCharging
    }
}

public enum SonyCommands {
    public static func initialize() -> [UInt8] { [0x00, 0x00] }
    public static func ambientSoundStatus(subtype: UInt8) -> [UInt8] { [0x66, subtype] }
    public static func batteryStatus() -> [UInt8] { [0x22, 0x00] }

    public static func setAmbientSound(_ state: SonyAmbientSoundState) -> [UInt8] {
        let enabled: UInt8 = state.mode == .off ? 0 : 1
        let ambient: UInt8 = state.mode == .ambientSound ? 1 : 0
        var payload: [UInt8] = [0x68, state.subtype, 0x01, enabled, ambient]
        if state.hasWindNoiseByte { payload.append(0x02) }
        payload.append(state.focusOnVoice ? 1 : 0)
        payload.append(UInt8(state.level))
        return payload
    }

    public static func decodeAmbientSound(_ payload: [UInt8]) -> SonyAmbientSoundState? {
        guard payload.count >= 6, payload.count <= 8,
              payload[0] == 0x67 || payload[0] == 0x69,
              [0x15, 0x17, 0x22].contains(payload[1]) else { return nil }
        let subtype = payload[1]
        let hasWindNoiseByte = subtype == 0x17 && payload.count > 7
        let mode: SonyNoiseControlMode
        if payload[3] == 0 {
            mode = .off
        } else if hasWindNoiseByte, payload[5] == 0x03 || payload[5] == 0x05 {
            mode = .noiseCancelling
        } else if subtype == 0x22 || payload[4] == 1 {
            mode = .ambientSound
        } else {
            mode = .noiseCancelling
        }
        let focusIndex = payload.count - 2
        let level = Int(payload[focusIndex + 1])
        guard (0...20).contains(level), payload[focusIndex] <= 1 else { return nil }
        return SonyAmbientSoundState(
            mode: mode,
            level: level,
            focusOnVoice: payload[focusIndex] == 1,
            subtype: subtype,
            hasWindNoiseByte: hasWindNoiseByte
        )
    }

    public static func decodeBattery(_ payload: [UInt8]) -> SonyBatteryStatus? {
        guard payload.count >= 4,
              payload[0] == 0x23 || payload[0] == 0x25,
              payload[1] == 0x00 else { return nil }
        return SonyBatteryStatus(level: Int(payload[2]), isCharging: payload[3] == 1)
    }
}
