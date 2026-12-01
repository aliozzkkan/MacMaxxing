import AppKit
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class SystemHUDTests: XCTestCase {
    func testStateClampsAndMapsPercentAndSymbols() {
        XCTAssertEqual(SystemHUDState(kind: .volume, level: 1.7).percent, 100)
        XCTAssertEqual(SystemHUDState(kind: .volume, level: -1).percent, 0)
        XCTAssertEqual(SystemHUDState(kind: .volume, level: .nan).level, 0)
        XCTAssertEqual(SystemHUDState(kind: .volume, level: 0.5, isMuted: true).percent, 0)
        XCTAssertEqual(SystemHUDState(kind: .volume, level: 0.5, isMuted: true).symbolName, "speaker.slash.fill")
        XCTAssertEqual(SystemHUDState(kind: .volume, level: 0.2).symbolName, "speaker.wave.1.fill")
        XCTAssertEqual(SystemHUDState(kind: .volume, level: 0.5).symbolName, "speaker.wave.2.fill")
        XCTAssertEqual(SystemHUDState(kind: .volume, level: 1).symbolName, "speaker.wave.3.fill")
        XCTAssertEqual(SystemHUDState(kind: .brightness, level: 0.9).symbolName, "sun.max.fill")
        XCTAssertFalse(SystemHUDState(kind: .brightness, level: 0.3, isMuted: true).isMuted)
    }

    func testKeyDecoding() {
        func data(_ key: Int, state: Int, repeatFlag: Int = 0) -> Int { (key << 16) | (state << 8) | repeatFlag }
        XCTAssertEqual(SystemHUDKeyDecoder.decode(subtype: 8, data1: data(0, state: 0xA)),
                       SystemHUDKeyEvent(key: .soundUp, isDown: true, isRepeat: false))
        XCTAssertEqual(SystemHUDKeyDecoder.decode(subtype: 8, data1: data(3, state: 0xA, repeatFlag: 1)),
                       SystemHUDKeyEvent(key: .brightnessDown, isDown: true, isRepeat: true))
        XCTAssertEqual(SystemHUDKeyDecoder.decode(subtype: 8, data1: data(7, state: 0xB))?.isDown, false)
        XCTAssertNil(SystemHUDKeyDecoder.decode(subtype: 7, data1: data(0, state: 0xA)))
        XCTAssertNil(SystemHUDKeyDecoder.decode(subtype: 8, data1: data(16, state: 0xA))) // play/pause is not ours
        XCTAssertNil(SystemHUDKeyDecoder.decode(subtype: 8, data1: data(0, state: 0x5)))
        XCTAssertEqual(SystemHUDMediaKey.mute.kind, .volume)
        XCTAssertEqual(SystemHUDMediaKey.brightnessUp.direction, 1)
        XCTAssertEqual(SystemHUDMediaKey.soundDown.direction, -1)
    }

    func testStepperSnapsToGridAndClamps() {
        XCTAssertEqual(SystemHUDStepper.next(level: 0, direction: 1, fine: false), 1.0 / 16, accuracy: 1e-9)
        XCTAssertEqual(SystemHUDStepper.next(level: 0.51, direction: 1, fine: false), 9.0 / 16, accuracy: 1e-9)
        XCTAssertEqual(SystemHUDStepper.next(level: 0.5, direction: 1, fine: false), 9.0 / 16, accuracy: 1e-9)
        XCTAssertEqual(SystemHUDStepper.next(level: 0.5, direction: -1, fine: false), 7.0 / 16, accuracy: 1e-9)
        XCTAssertEqual(SystemHUDStepper.next(level: 0.51, direction: -1, fine: false), 8.0 / 16, accuracy: 1e-9)
        XCTAssertEqual(SystemHUDStepper.next(level: 1, direction: 1, fine: false), 1)
        XCTAssertEqual(SystemHUDStepper.next(level: 0, direction: -1, fine: false), 0)
        XCTAssertEqual(SystemHUDStepper.next(level: 0.5, direction: 1, fine: true), 33.0 / 64, accuracy: 1e-9)
    }

    func testModifierPolicy() {
        XCTAssertTrue(SystemHUDStepper.shouldHandle(command: false, control: false, option: false, shift: false))
        XCTAssertTrue(SystemHUDStepper.shouldHandle(command: false, control: false, option: true, shift: true))
        XCTAssertFalse(SystemHUDStepper.shouldHandle(command: false, control: false, option: true, shift: false))
        XCTAssertFalse(SystemHUDStepper.shouldHandle(command: true, control: false, option: false, shift: false))
        XCTAssertTrue(SystemHUDStepper.isFine(option: true, shift: true))
        XCTAssertFalse(SystemHUDStepper.isFine(option: false, shift: true))
    }

    func testLayoutSizes() {
        let size = SystemHUDLayout.notchSize(notchWidth: 180, notchHeight: 32)
        XCTAssertEqual(size.width, 180 + SystemHUDLayout.wingWidth * 2 + 40)
        XCTAssertEqual(size.height, 32 + SystemHUDLayout.barRowHeight)
    }

    @MainActor
    func testHUDRendersAtRealSize() throws {
        let states: [SystemHUDState] = [
            SystemHUDState(kind: .volume, level: 0), SystemHUDState(kind: .volume, level: 0.5),
            SystemHUDState(kind: .volume, level: 1), SystemHUDState(kind: .volume, level: 0.6, isMuted: true),
            SystemHUDState(kind: .brightness, level: 0.7)
        ]
        let notch = CGSize(width: 180, height: 32)
        for state in states {
            for notchSize in [notch, nil] as [CGSize?] {
                let size = notchSize.map { SystemHUDLayout.notchSize(notchWidth: $0.width, notchHeight: $0.height) }
                    ?? SystemHUDLayout.noNotchSize
                let view = SystemHUDView(state: state, notchSize: notchSize, isPresented: true)
                let bitmap = try renderTestBitmap(AnyView(view), size: NSSize(width: size.width, height: size.height), scale: 2)
                XCTAssertEqual(bitmap.pixelsWide, Int(size.width * 2))
                XCTAssertEqual(bitmap.pixelsHigh, Int(size.height * 2))
                // Black body: the center-left of the first row must be opaque.
                let probe = try XCTUnwrap(bitmap.colorAt(x: Int(size.width), y: 4))
                XCTAssertGreaterThan(probe.alphaComponent, 0.9, "\(state) notch=\(notchSize != nil)")
                if let dir = ProcessInfo.processInfo.environment["MACMAXXING_HUD_PREVIEW_DIR"] {
                    try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
                    try XCTUnwrap(bitmap.representation(using: .png, properties: [:]))
                        .write(to: URL(fileURLWithPath: dir).appendingPathComponent("hud-\(state.kind)-\(state.percent)-\(state.isMuted)-\(notchSize != nil).png"))
                }
            }
        }
    }
}
