import XCTest
@testable import SonyHeadphonesKit

final class SonyProtocolTests: LocalizedTestCase {
    func testMessageRoundTripEscapesReservedBytes() {
        let message = SonyMessage(
            type: .command,
            sequenceNumber: 1,
            payload: [0x3c, 0x3d, 0x3e, 0x22]
        )
        XCTAssertEqual(SonyMessage.decode(message.encoded()), message)
    }

    func testFrameParserReassemblesFragmentedMessage() {
        let message = SonyMessage(type: .command, sequenceNumber: 0, payload: [0x22, 0x00])
        let bytes = message.encoded()
        let parser = SonyFrameParser()
        XCTAssertTrue(parser.feed(Array(bytes.prefix(4))).isEmpty)
        XCTAssertEqual(parser.feed(Array(bytes.dropFirst(4))), [message])
    }

    func testFrameParserDropsGarbageAndCapsIncompleteFrames() {
        let parser = SonyFrameParser()
        XCTAssertTrue(parser.feed([UInt8](repeating: 0x01, count: 10_000)).isEmpty)
        XCTAssertEqual(parser.bufferedByteCount, 0)

        // A header that never gets its trailer must not accumulate without bound.
        XCTAssertTrue(parser.feed([SonyMessage.header] + [UInt8](repeating: 0x02, count: 10_000)).isEmpty)
        XCTAssertLessThanOrEqual(parser.bufferedByteCount, SonyFrameParser.maxBufferedBytes)

        // It still recovers and parses a valid frame afterwards.
        let message = SonyMessage(type: .command, sequenceNumber: 0, payload: [0x22, 0x00])
        XCTAssertEqual(parser.feed(message.encoded()), [message])
    }

    func testAmbientSoundDecoderHandlesXM6StandardReply() {
        let state = SonyCommands.decodeAmbientSound([0x67, 0x15, 0x01, 0x01, 0x01, 0x00, 0x0f])
        XCTAssertEqual(state?.mode, .ambientSound)
        XCTAssertEqual(state?.level, 15)
        XCTAssertEqual(state?.focusOnVoice, false)
    }

    func testAmbientSoundCommandsPreserveReportedSubtype() {
        let state = SonyAmbientSoundState(
            mode: .noiseCancelling,
            level: 12,
            focusOnVoice: true,
            subtype: 0x17,
            hasWindNoiseByte: true
        )
        XCTAssertEqual(SonyCommands.setAmbientSound(state), [0x68, 0x17, 0x01, 0x01, 0x00, 0x02, 0x01, 0x0c])
    }

    func testBatteryDecoderClampsInvalidLevel() {
        XCTAssertEqual(SonyCommands.decodeBattery([0x23, 0x00, 0xff, 0x01]), SonyBatteryStatus(level: 100, isCharging: true))
    }

    func testXM6EqualizerPresetCommandsAndReply() {
        XCTAssertEqual(SonyCommands.setEqualizerPreset(.clear), [0x58, 0x04, 0x31, 0x00])
        XCTAssertEqual(
            SonyCommands.decodeEqualizer([0x57, 0x04, 0x31, 0x03, 0x06, 0x08, 0x04]),
            SonyEqualizerState(presetCode: 0x31, bands: [0, 2, -2], subtype: 0x04)
        )
    }

    func testSpeakToChatAndWearingDetectionCommands() {
        XCTAssertEqual(SonyCommands.setSpeakToChat(true), [0xf8, 0x0c, 0x00, 0x01])
        XCTAssertEqual(SonyCommands.decodeSpeakToChat([0xf7, 0x0c, 0x00, 0x01]), true)
        XCTAssertEqual(SonyCommands.setPauseWhenTakenOff(false), [0xf8, 0x01, 0x01])
        XCTAssertEqual(SonyCommands.decodePauseWhenTakenOff([0xf9, 0x01, 0x00]), true)
    }

    func testSpeakToChatConfigRoundTrip() {
        let config = SonySpeakToChatConfig(sensitivity: .low, timeout: .long)
        XCTAssertEqual(SonyCommands.setSpeakToChatConfig(config), [0xfc, 0x0c, 0x02, 0x02])
        XCTAssertEqual(SonyCommands.decodeSpeakToChatConfig([0xfb, 0x0c, 0x02, 0x02]), config)
    }

    func testAutomaticPowerOffCommands() {
        XCTAssertEqual(SonyCommands.setAutomaticPowerOff(.whenTakenOff), [0x28, 0x05, 0x10, 0x00])
        XCTAssertEqual(SonyCommands.decodeAutomaticPowerOff([0x27, 0x05, 0x11, 0x00]), .never)
    }

    func testMultipointDeviceListAndSourceSwitch() {
        let firstAddress = Array("AA:BB:CC:DD:EE:01".utf8)
        let secondAddress = Array("AA:BB:CC:DD:EE:02".utf8)
        var payload: [UInt8] = [0x37, 0x02, 0x02]
        payload.append(contentsOf: firstAddress)
        payload.append(contentsOf: [0x01, 0x00, 0x00, 0x00, 0x03])
        payload.append(contentsOf: "Mac".utf8)
        payload.append(contentsOf: secondAddress)
        payload.append(contentsOf: [0x02, 0x00, 0x00, 0x00, 0x05])
        payload.append(contentsOf: "Phone".utf8)
        payload.append(0x02)
        let devices = SonyCommands.decodeMultipointDevices(payload)
        XCTAssertEqual(devices?.map(\.name), ["Mac", "Phone"])
        XCTAssertEqual(devices?.map(\.isPlayback), [false, true])
        XCTAssertEqual(
            SonyCommands.switchPlayback(toMacAddress: "AA:BB:CC:DD:EE:01"),
            [0x3c, 0x01] + firstAddress
        )
    }

    func testSecondSonyCommandTableFraming() {
        let message = SonyMessage(type: .command2, sequenceNumber: 1, payload: SonyCommands.multipointDeviceList())
        XCTAssertEqual(SonyMessage.decode(message.encoded()), message)
    }
}
