import XCTest
@testable import MacMaxxingApp

final class CapturePinsAndTimerTests: XCTestCase {
    func testSmallImageKeepsOneToOneSize() {
        let size = CapturePinSizing.imageSize(for: CGSize(width: 300, height: 200), screen: CGSize(width: 1440, height: 900))
        XCTAssertEqual(size, CGSize(width: 300, height: 200))
    }

    func testLargeImageScalesDownToSixtyPercentOfScreen() {
        let screen = CGSize(width: 1000, height: 800)
        let size = CapturePinSizing.imageSize(for: CGSize(width: 2000, height: 1000), screen: screen)
        XCTAssertEqual(size.width, 600)
        XCTAssertEqual(size.height, 300)
        let tall = CapturePinSizing.imageSize(for: CGSize(width: 500, height: 2000), screen: screen)
        XCTAssertEqual(tall.height, 480)
        XCTAssertEqual(tall.width, 120)
    }

    func testWindowAddsChromeInsetAndRejectsEmpty() {
        let size = CapturePinSizing.windowSize(for: CGSize(width: 100, height: 50), screen: CGSize(width: 1000, height: 800))
        XCTAssertEqual(size, CGSize(width: 108, height: 58))
        XCTAssertEqual(CapturePinSizing.windowSize(for: .zero, screen: CGSize(width: 1000, height: 800)), .zero)
    }

    func testOpacityChoices() {
        XCTAssertEqual(CapturePinSizing.opacityChoices, [0.5, 0.75, 1.0])
    }

    func testDelayOptionsAndNormalization() {
        XCTAssertEqual(CaptureTimerOption.delays, [0, 3, 5, 10])
        XCTAssertEqual(CaptureTimerOption.normalized(5), 5)
        XCTAssertEqual(CaptureTimerOption.normalized(7), 0)
    }

    func testCommandIDs() {
        XCTAssertEqual(CaptureTimerOption.commandID(mode: .area, seconds: 5), "element-capture.area-5s")
        XCTAssertEqual(CaptureTimerOption.commandID(mode: .area, seconds: 10), "element-capture.area-10s")
        XCTAssertEqual(CaptureTimerOption.closePinsCommandID, "element-capture.close-pins")
    }

    @MainActor
    func testFeatureOffersTimerAndClosePinsCommands() {
        let ids = Set(ElementCaptureFeature().paletteCommands().map(\.id))
        XCTAssertTrue(ids.isSuperset(of: ["element-capture.area-5s", "element-capture.area-10s", "element-capture.close-pins"]))
    }

    @MainActor
    func testPinControllerOpensAndClosesPins() throws {
        let context = try XCTUnwrap(CGContext(data: nil, width: 40, height: 30, bitsPerComponent: 8, bytesPerRow: 0,
                                              space: CGColorSpaceCreateDeviceRGB(),
                                              bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        let image = try XCTUnwrap(context.makeImage())
        let controller = CapturePinController()
        controller.pin(image)
        controller.pin(image)
        XCTAssertEqual(controller.count, 2)
        controller.closeAll()
        XCTAssertEqual(controller.count, 0)
    }
}
