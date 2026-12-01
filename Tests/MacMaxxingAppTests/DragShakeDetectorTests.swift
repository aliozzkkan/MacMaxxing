import CoreGraphics
import XCTest
@testable import MacMaxxingApp

final class DragShakeDetectorTests: LocalizedTestCase {
    /// Feeds `strokes` alternating strokes of `length` points, `interval` seconds apart per sample.
    private func shake(_ detector: inout DragShakeDetector, strokes: Int, length: CGFloat = 60,
                       strokeDuration: TimeInterval = 0.08, startX: CGFloat = 500, startTime: TimeInterval = 0) -> [Bool] {
        var results: [Bool] = []
        var x = startX
        var time = startTime
        results.append(detector.feed(CGPoint(x: x, y: 300), at: time))
        let steps = 4
        for stroke in 0..<strokes {
            let sign: CGFloat = stroke % 2 == 0 ? 1 : -1
            for _ in 0..<steps {
                x += sign * length / CGFloat(steps)
                time += strokeDuration / Double(steps)
                results.append(detector.feed(CGPoint(x: x, y: 300), at: time))
            }
        }
        // One small step back so the final stroke counts as a turn: N strokes give N reversals.
        x -= (strokes % 2 == 1 ? 1 : -1) * 12
        time += 0.01
        results.append(detector.feed(CGPoint(x: x, y: 300), at: time))
        return results
    }

    func testThreeFastReversalsFire() {
        var detector = DragShakeDetector(requiredReversals: 3)
        let results = shake(&detector, strokes: 3)
        XCTAssertEqual(results.filter { $0 }.count, 1)
    }

    func testFiresOnlyOnceUntilReset() {
        var detector = DragShakeDetector(requiredReversals: 3)
        XCTAssertEqual(shake(&detector, strokes: 5).filter { $0 }.count, 1)
        XCTAssertTrue(detector.didFire)
        XCTAssertEqual(shake(&detector, strokes: 6, startTime: 5).filter { $0 }.count, 0)
        detector.reset()
        XCTAssertFalse(detector.didFire)
        XCTAssertEqual(shake(&detector, strokes: 3, startTime: 10).filter { $0 }.count, 1)
    }

    func testSlowWiggleDoesNotFire() {
        var detector = DragShakeDetector(requiredReversals: 3)
        let results = shake(&detector, strokes: 8, strokeDuration: 0.5)
        XCTAssertFalse(results.contains(true))
    }

    func testShortJitterDoesNotFire() {
        var detector = DragShakeDetector(requiredReversals: 2)
        let results = shake(&detector, strokes: 12, length: 20, strokeDuration: 0.05)
        XCTAssertFalse(results.contains(true))
    }

    func testVerticalShakeIsIgnored() {
        var detector = DragShakeDetector(requiredReversals: 2)
        var fired = false
        var y: CGFloat = 300
        for index in 0..<40 {
            y += index % 2 == 0 ? 60 : -60
            fired = detector.feed(CGPoint(x: 500, y: y), at: Double(index) * 0.02) || fired
        }
        XCTAssertFalse(fired)
    }

    func testSensitivityLevelsChangeReversalCount() {
        XCTAssertEqual(DragShakeSensitivity.low.reversals, 4)
        XCTAssertEqual(DragShakeSensitivity.medium.reversals, 3)
        XCTAssertEqual(DragShakeSensitivity.high.reversals, 2)

        // N strokes give N reversals.
        func fires(_ sensitivity: DragShakeSensitivity, strokes: Int) -> Bool {
            var detector = DragShakeDetector(requiredReversals: sensitivity.reversals)
            return shake(&detector, strokes: strokes).contains(true)
        }
        XCTAssertTrue(fires(.high, strokes: 2))
        XCTAssertFalse(fires(.medium, strokes: 2))
        XCTAssertTrue(fires(.medium, strokes: 3))
        XCTAssertFalse(fires(.low, strokes: 3))
        XCTAssertTrue(fires(.low, strokes: 4))
    }

    // MARK: Placement

    func testPlacementSitsBelowPointerInsideOpenScreen() {
        let screen = CGRect(x: 0, y: 0, width: 1440, height: 900)
        let frame = FloatingShelfPlacement.frame(pointer: CGPoint(x: 700, y: 500), visibleFrame: screen)
        XCTAssertEqual(frame.size, FloatingShelfPlacement.panelSize)
        XCTAssertEqual(frame.midX, 700, accuracy: 0.5)
        XCTAssertLessThan(frame.maxY, 500)
    }

    func testPlacementClampsInEveryCorner() {
        let screen = CGRect(x: 100, y: 50, width: 1440, height: 850)
        let corners = [CGPoint(x: 100, y: 50), CGPoint(x: 1540, y: 50), CGPoint(x: 100, y: 900),
                       CGPoint(x: 1540, y: 900), CGPoint(x: -500, y: -500), CGPoint(x: 9_000, y: 9_000)]
        for pointer in corners {
            let frame = FloatingShelfPlacement.frame(pointer: pointer, visibleFrame: screen)
            XCTAssertTrue(screen.contains(frame), "\(pointer) -> \(frame)")
        }
    }

    func testPlacementOnTinyScreenDoesNotCrash() {
        let tiny = CGRect(x: 0, y: 0, width: 200, height: 100)
        let frame = FloatingShelfPlacement.frame(pointer: CGPoint(x: 100, y: 50), visibleFrame: tiny)
        XCTAssertEqual(frame.origin.x, 0)
        XCTAssertEqual(frame.origin.y, 0)
    }
}
