import AppKit
import XCTest
@testable import MacMaxxingApp

final class IslandScrollGestureRecognizerTests: LocalizedTestCase {
    private func sample(_ dx: CGFloat, _ dy: CGFloat, phase: NSEvent.Phase = .changed, momentum: NSEvent.Phase = [],
                        t: TimeInterval = 0, precise: Bool = true, inverted: Bool = true) -> IslandScrollSample {
        IslandScrollSample(deltaX: dx, deltaY: dy, phase: phase, momentumPhase: momentum, timestamp: t,
                           hasPreciseDeltas: precise, isDirectionInverted: inverted)
    }

    private func run(_ samples: [IslandScrollSample], context: IslandScrollGestureContext) -> [IslandScrollGestureAction] {
        var r = IslandScrollGestureRecognizer()
        return samples.compactMap { r.feed($0, context: context) }
    }

    func testSlowDragBelowThresholdDoesNothing() {
        let s = [sample(0, 5, phase: .began)] + (1..<4).map { sample(0, 1, t: Double($0)) } + [sample(0, 0, phase: .ended, t: 5)]
        XCTAssertTrue(run(s, context: .closedNotch).isEmpty)
    }

    func testFastDownSwipeOpensExactlyOnce() {
        let s = [sample(0, 20, phase: .began), sample(0, 20), sample(0, 20), sample(0, 20), sample(0, 0, phase: .ended)]
        XCTAssertEqual(run(s, context: .closedNotch), [.openIsland])
    }

    func testUpSwipeOnOpenTopCloses() {
        let s = [sample(0, -20, phase: .began), sample(0, -20), sample(0, 0, phase: .ended)]
        XCTAssertEqual(run(s, context: .openTop), [.closeIsland])
        XCTAssertTrue(run(s, context: .openBody).isEmpty)
    }

    func testHorizontalMapsToTracksOrTabs() {
        let left = [sample(-25, 0, phase: .began), sample(-25, 0), sample(0, 0, phase: .ended)]
        XCTAssertEqual(run(left, context: .closedNotch), [.nextTrack])
        XCTAssertEqual(run(left, context: .openBody), [.nextTab])
        let right = [sample(25, 0, phase: .began), sample(25, 0), sample(0, 0, phase: .ended)]
        XCTAssertEqual(run(right, context: .closedNotch), [.previousTrack])
        XCTAssertEqual(run(right, context: .openTop), [.previousTab])
    }

    func testDiagonalDominantAxisWins() {
        let s = [sample(30, 12, phase: .began), sample(30, 12), sample(0, 0, phase: .ended)]
        XCTAssertEqual(run(s, context: .openBody), [.previousTab])
        let v = [sample(10, 30, phase: .began), sample(10, 30)]
        XCTAssertEqual(run(v, context: .closedNotch), [.openIsland])
    }

    func testMomentumTailIgnored() {
        var r = IslandScrollGestureRecognizer()
        XCTAssertNil(r.feed(sample(0, 5, phase: .began), context: .closedNotch))
        XCTAssertNil(r.feed(sample(0, 5), context: .closedNotch))
        XCTAssertNil(r.feed(sample(0, 0, phase: .ended), context: .closedNotch))
        XCTAssertNil(r.feed(sample(0, 80, momentum: .changed), context: .closedNotch))
    }

    func testInvertedScrollingMeansSameFingerMotion() {
        // Doğal kaydırma kapalı: parmak aşağı gidince delta negatiftir.
        let s = [sample(0, -20, phase: .began, inverted: false), sample(0, -20, inverted: false)]
        XCTAssertEqual(run(s, context: .closedNotch), [.openIsland])
        let h = [sample(20, 0, phase: .began, inverted: false), sample(20, 0, inverted: false)]
        XCTAssertEqual(run(h, context: .closedNotch), [.nextTrack])
    }

    func testMouseWheelOpensWithTwoNotchesButNeverSwitches() {
        let wheel = [sample(0, 1, t: 0, precise: false), sample(0, 1, t: 0.1, precise: false)]
        XCTAssertEqual(run(wheel, context: .closedNotch), [.openIsland])
        XCTAssertTrue(run([sample(0, 1, t: 0, precise: false)], context: .closedNotch).isEmpty)
        let horizontal = [sample(-5, 0, t: 0, precise: false), sample(-5, 0, t: 0.1, precise: false)]
        XCTAssertTrue(run(horizontal, context: .openBody).isEmpty)
    }

    func testNewGestureAfterEndCanFireAgain() {
        var r = IslandScrollGestureRecognizer()
        XCTAssertEqual(r.feed(sample(0, 30, phase: .began), context: .closedNotch), .openIsland)
        XCTAssertNil(r.feed(sample(0, 30), context: .closedNotch))
        _ = r.feed(sample(0, 0, phase: .ended), context: .closedNotch)
        XCTAssertEqual(r.feed(sample(0, 30, phase: .began), context: .closedNotch), .openIsland)
    }

    func testTabSteppingClamps() {
        XCTAssertEqual(IslandTabStepper.neighbour(of: .home, forward: false), .home)
        XCTAssertEqual(IslandTabStepper.neighbour(of: .home, forward: true), .media)
        XCTAssertEqual(IslandTabStepper.neighbour(of: .widgets, forward: true), .widgets)
        XCTAssertEqual(IslandTabStepper.neighbour(of: .widgets, forward: false), .shelf)
    }
}

final class IslandGestureGeometryTests: LocalizedTestCase {
    func testNotchedScreenHitRect() {
        let profile = IslandGestureScreenProfile(
            frame: CGRect(x: 0, y: 0, width: 1512, height: 982), safeAreaTop: 38,
            auxiliaryLeftWidth: 656, auxiliaryRightWidth: 656, handleFrame: nil)
        let rect = IslandGestureGeometry.hitRect(for: profile)
        XCTAssertNotNil(rect)
        XCTAssertTrue(rect!.contains(CGPoint(x: 756, y: 981)))
        XCTAssertTrue(rect!.contains(CGPoint(x: 756, y: 985)))
        XCTAssertFalse(rect!.contains(CGPoint(x: 600, y: 981)))
        XCTAssertFalse(rect!.contains(CGPoint(x: 756, y: 900)))
    }

    func testNotchlessScreenUsesHandleFrame() {
        let handle = CGRect(x: 800, y: 1050, width: 120, height: 24)
        let profile = IslandGestureScreenProfile(
            frame: CGRect(x: 0, y: 0, width: 1920, height: 1080), safeAreaTop: 0,
            auxiliaryLeftWidth: nil, auxiliaryRightWidth: nil, handleFrame: handle)
        let rect = IslandGestureGeometry.hitRect(for: profile)
        XCTAssertTrue(rect!.contains(CGPoint(x: 860, y: 1060)))
        XCTAssertFalse(rect!.contains(CGPoint(x: 700, y: 1060)))
        var hidden = profile
        hidden.handleFrame = nil
        XCTAssertNil(IslandGestureGeometry.hitRect(for: hidden))
    }
}

final class IslandGesturePreferencesTests: LocalizedTestCase {
    func testDefaultsOnAndRoundTrip() {
        let defaults = InMemoryTestDefaults(suiteName: "IslandGesturePreferencesTests")!
        let prefs = IslandGesturePreferences(defaults: defaults)
        XCTAssertTrue(prefs.opensOnScroll && prefs.switchesTabs && prefs.skipsTracks)
        prefs.opensOnScroll = false
        prefs.switchesTabs = false
        XCTAssertFalse(IslandGesturePreferences(defaults: defaults).opensOnScroll)
        XCTAssertFalse(IslandGesturePreferences(defaults: defaults).switchesTabs)
        XCTAssertTrue(prefs.skipsTracks)
        XCTAssertTrue(prefs.anyEnabled)
        prefs.skipsTracks = false
        XCTAssertFalse(prefs.anyEnabled)
    }
}
