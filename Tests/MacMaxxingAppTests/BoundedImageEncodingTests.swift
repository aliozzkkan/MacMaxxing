import CoreGraphics
import Foundation
import ImageIO
@testable import MacMaxxingApp
import XCTest

final class BoundedImageEncodingTests: XCTestCase {
    private func image() throws -> CGImage {
        let context = try XCTUnwrap(CGContext(data: nil, width: 32, height: 16, bitsPerComponent: 8,
                                             bytesPerRow: 128, space: CGColorSpaceCreateDeviceRGB(),
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        context.setFillColor(CGColor(red: 0.2, green: 0.6, blue: 0.8, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: 32, height: 16))
        return try XCTUnwrap(context.makeImage())
    }

    func testTIFFRetainsPixelsAtExactByteLimitAndRejectsOneByteBelow() throws {
        let image = try image()
        let data = try BoundedImageEncoding.tiff(image, maximumBytes: 1_048_576)
        XCTAssertEqual(try BoundedImageEncoding.tiff(image, maximumBytes: data.count), data)
        XCTAssertThrowsError(try BoundedImageEncoding.tiff(image, maximumBytes: data.count - 1)) {
            XCTAssertEqual(($0 as NSError).code, NSFileWriteOutOfSpaceError)
        }
        let source = try XCTUnwrap(CGImageSourceCreateWithData(data as CFData, nil))
        let decoded = try XCTUnwrap(CGImageSourceCreateImageAtIndex(source, 0, nil))
        XCTAssertEqual(decoded.width, image.width)
        XCTAssertEqual(decoded.height, image.height)
        XCTAssertEqual(decoded.dataProvider?.data as Data?, image.dataProvider?.data as Data?)
    }

    func testOutputStopsAcceptingChunksAfterLimitFailure() throws {
        let output = BoundedImageEncoding.Output(maximumBytes: 4, cancelled: { false })
        let bytes = Data([1, 2, 3, 4])
        bytes.withUnsafeBytes { p in
            XCTAssertEqual(output.append(p.baseAddress!, count: 4), 4)
            XCTAssertEqual(output.append(p.baseAddress!, count: 1), 0)
            XCTAssertEqual(output.append(p.baseAddress!, count: 1), 0)
        }
        XCTAssertThrowsError(try output.result())
    }

    func testCancellationNeverReturnsPartialEncodedImage() throws {
        let output = BoundedImageEncoding.Output(maximumBytes: 100, cancelled: { true })
        Data([1]).withUnsafeBytes { p in XCTAssertEqual(output.append(p.baseAddress!, count: 1), 0) }
        XCTAssertThrowsError(try output.result()) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertThrowsError(try BoundedImageEncoding.tiff(image(), maximumBytes: 1_048_576, cancelled: { true })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }
}
