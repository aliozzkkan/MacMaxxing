import AppKit
import Combine
import MacMaxxingCore
import MacMaxxingWidgetFoundation
@testable import MacMaxxingApp
import XCTest

final class DashboardResizeInteractionTests: LocalizedTestCase {
    @MainActor
    func testResizeBlocksPageNavigationUntilExplicitCompletionAndReleaseFence() {
        var clock: TimeInterval = 10
        let state = DashboardLayoutInteraction(now: { clock })
        state.begin(.pressing)
        state.begin(.resizing)
        state.end(.pressing)
        clock = 100
        XCTAssertFalse(state.allowsPageNavigation)
        state.end(.resizing)
        XCTAssertFalse(state.allowsPageNavigation, "Parent swipe ending after resize must be rejected")
        clock += 0.31
        XCTAssertTrue(state.allowsPageNavigation)
    }

    @MainActor
    func testDragCompletionBeforeParentSwipeStillBlocksPageChange() {
        var clock: TimeInterval = 10
        let state = DashboardLayoutInteraction(now: { clock })
        state.begin(.moving)
        state.end(.moving)
        XCTAssertFalse(state.allowsPageNavigation)
        clock += 0.31
        XCTAssertTrue(state.allowsPageNavigation)
    }

    @MainActor
    func testCancellingOrClosingReleasesAllActivitiesWithoutAcceptingGestureTail() {
        var clock: TimeInterval = 0
        let state = DashboardLayoutInteraction(now: { clock })
        state.begin(.pressing)
        state.begin(.resizing)
        state.begin(.sizePicker)
        state.reset()
        XCTAssertFalse(state.isEditing)
        XCTAssertFalse(state.allowsPageNavigation)
        clock = 1
        XCTAssertTrue(state.allowsPageNavigation)
    }

    @MainActor
    func testRepeatedDragEventsDoNotRepublishIdenticalInteractionState() {
        let state = DashboardLayoutInteraction()
        var changes = 0
        let observation = state.objectWillChange.sink { changes += 1 }
        for _ in 0..<100 { state.begin(.moving) }
        XCTAssertEqual(changes, 1)
        state.end(.moving)
        for _ in 0..<100 { state.end(.moving) }
        XCTAssertEqual(changes, 2)
        withExtendedLifetime(observation) {}
    }

    func testMomentumFromResizeCannotTurnIntoPageScrollAfterUnlock() {
        var gate = DashboardPageScrollGate()
        XCTAssertFalse(gate.allowsEvent(navigationAllowed: false, mouseButtonDown: true, beginsGesture: true, isDiscreteWheel: false))
        XCTAssertFalse(gate.allowsEvent(navigationAllowed: true, mouseButtonDown: false, beginsGesture: false, isDiscreteWheel: false))
        XCTAssertTrue(gate.allowsEvent(navigationAllowed: true, mouseButtonDown: false, beginsGesture: true, isDiscreteWheel: false))
    }

    func testMouseWheelIsBlockedWhileHoldingWidgetAndWorksOnNextIndependentInput() {
        var gate = DashboardPageScrollGate()
        XCTAssertFalse(gate.allowsEvent(navigationAllowed: true, mouseButtonDown: true, beginsGesture: false, isDiscreteWheel: true))
        XCTAssertTrue(gate.allowsEvent(navigationAllowed: true, mouseButtonDown: false, beginsGesture: false, isDiscreteWheel: true))
    }

    func testSideDragNeverChangesHeightWhenThreeByFourIsUnavailable() {
        let result = DashboardWidgetResizeResolver.size(from: .twoByFour, handle: .trailing,
            translation: CGSize(width: 150, height: -200), allowedSizes: [.twoByFour, .threeByThree, .fourByThree, .fourByFour],
            columnStride: 100, rowStride: 100)
        XCTAssertEqual(result, .fourByFour)
    }

    func testBottomDragNeverChangesWidthToReachAnUnavailableHeight() {
        let result = DashboardWidgetResizeResolver.size(from: .threeByThree, handle: .bottom,
            translation: CGSize(width: 200, height: 200), allowedSizes: [.threeByTwo, .threeByThree, .twoByFour, .fourByFour],
            columnStride: 100, rowStride: 100)
        XCTAssertEqual(result, .threeByThree)
    }

    func testSkippedFootprintSnapsAtThePixelMidpoint() {
        let result = DashboardWidgetResizeResolver.size(from: .twoByFour, handle: .trailing,
            translation: CGSize(width: 110, height: 0), allowedSizes: [.twoByFour, .fourByFour],
            columnStride: 100, rowStride: 100)
        XCTAssertEqual(result, .fourByFour)
    }

    func testSmallPointerJitterDoesNotToggleSizeAtTheSnapBoundary() {
        let sizes: [AppWidgetSize] = [.twoByTwo, .threeByTwo]
        var current = AppWidgetSize.twoByTwo
        func move(_ x: CGFloat) {
            current = DashboardWidgetResizeResolver.size(from: .twoByTwo, handle: .trailing,
                translation: CGSize(width: x, height: 0), allowedSizes: sizes,
                columnStride: 100, rowStride: 100, currentSize: current)
        }
        for x: CGFloat in [49, 51, 48, 52] { move(x); XCTAssertEqual(current, .twoByTwo) }
        move(55)
        XCTAssertEqual(current, .threeByTwo)
        for x: CGFloat in [51, 49, 52, 48] { move(x); XCTAssertEqual(current, .threeByTwo) }
        move(45)
        XCTAssertEqual(current, .twoByTwo)
    }

    @MainActor
    func testPointerCaptureSurvivesMovingAndShrinkingTheGrip() throws {
        let window = NSWindow(contentRect: NSRect(x: 100, y: 200, width: 800, height: 600),
            styleMask: .borderless, backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        defer { window.close() }
        let grip = WidgetResizePointerView(frame: NSRect(x: 300, y: 300, width: 28, height: 28))
        try XCTUnwrap(window.contentView).addSubview(grip)
        var translations: [CGSize] = []
        var releases = 0
        grip.onChanged = { translations.append($0) }
        grip.onEnded = { releases += 1 }
        func event(_ type: NSEvent.EventType, _ x: CGFloat, _ y: CGFloat) throws -> NSEvent {
            try XCTUnwrap(NSEvent.mouseEvent(with: type, location: NSPoint(x: x, y: y),
                modifierFlags: [], timestamp: 0, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        window.orderFront(nil)
        window.sendEvent(try event(.leftMouseDown, 310, 310))
        window.sendEvent(try event(.leftMouseDragged, 410, 210))
        grip.frame = NSRect(x: 400, y: 200, width: 24, height: 24)
        window.sendEvent(try event(.leftMouseDragged, 460, 190))
        window.sendEvent(try event(.leftMouseUp, 480, 170))
        XCTAssertEqual(translations, [.zero, CGSize(width: 100, height: 100),
            CGSize(width: 150, height: 120), CGSize(width: 170, height: 140)])
        XCTAssertEqual(releases, 1)
        window.sendEvent(try event(.leftMouseUp, 480, 170))
        XCTAssertEqual(releases, 1, "The release callback must only finish a captured drag once")
    }

    func testSecondResizeDragStartsFromLatestPreviewWithoutCommittingOriginalSize() {
        var session = DashboardWidgetResizeSession(widget: .legacy("calendar"), startSize: .twoByTwo,
            previewSize: .twoByThree, dragStartSize: .twoByTwo, allowedSizes: [.twoByTwo, .twoByThree, .twoByFour])
        session.finishDrag()
        let next = DashboardWidgetResizeResolver.size(from: session.dragStartSize, handle: .bottom,
            translation: CGSize(width: 0, height: 90), allowedSizes: session.allowedSizes,
            columnStride: 90, rowStride: 90)
        XCTAssertEqual(next, .twoByFour)
        XCTAssertEqual(session.startSize, .twoByTwo, "Escape must still restore the pre-edit layout")
    }

    func testDirectResizeDoesNotOfferSizesThatEvictNeighboursOrMoveTheAnchor() {
        let settings = AppSettings.sanitized(refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
            visibleWidgets: [.legacy("calendar"), .legacy("reminders")], widgetSizes: [.legacy("calendar"): .threeByTwo, .legacy("reminders"): .twoByTwo],
            widgetPlacements: [.legacy("calendar"): .init(column: 0, row: 0), .legacy("reminders"): .init(column: 3, row: 0)],
            canvasSize: .init(columns: 5, rows: 2))
        let sizes = DashboardResizeLayoutPolicy.allowedSizes(for: .legacy("calendar"), settings: settings, placements: settings.widgetPlacements)
        XCTAssertTrue(sizes.contains(.twoByTwo))
        XCTAssertFalse(sizes.contains(.fourByTwo), "Growing into all remaining space must not evict reminders")
        let rightEdge = DashboardResizeLayoutPolicy.allowedSizes(for: .legacy("reminders"), settings: settings, placements: settings.widgetPlacements)
        XCTAssertFalse(rightEdge.contains(.threeByTwo))
    }

    func testTallSizesRemainAvailableWhenThereIsRoom() {
        let settings = AppSettings.sanitized(refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .dark,
            visibleWidgets: [.legacy("calendar")], widgetSizes: [.legacy("calendar"): .twoByTwo],
            widgetPlacements: [.legacy("calendar"): .init(column: 0, row: 0)], canvasSize: .init(columns: 5, rows: 4))
        let sizes = DashboardResizeLayoutPolicy.allowedSizes(for: .legacy("calendar"), settings: settings, placements: settings.widgetPlacements)
        XCTAssertTrue(sizes.contains(.twoByThree))
        XCTAssertTrue(sizes.contains(.twoByFour))
    }

    func testCornerGrowsAWideRowIntoTheFullSquareInOneDrag() {
        let all = AppWidgetSize.allCases
        let wide = DashboardWidgetResizeResolver.size(from: .oneByOne, handle: .bottomTrailing,
            translation: CGSize(width: 300, height: 0), allowedSizes: all, columnStride: 100, rowStride: 100)
        XCTAssertEqual(wide, .fourByOne)
        let square = DashboardWidgetResizeResolver.size(from: .oneByOne, handle: .bottomTrailing,
            translation: CGSize(width: 300, height: 300), allowedSizes: all, columnStride: 100, rowStride: 100,
            currentSize: wide)
        XCTAssertEqual(square, .fourByFour)
        let down = DashboardWidgetResizeResolver.size(from: .fourByOne, handle: .bottom,
            translation: CGSize(width: 0, height: 300), allowedSizes: all, columnStride: 100, rowStride: 100)
        XCTAssertEqual(down, .fourByFour)
    }

    func testEveryHandleStaysOnTheCardAndDoesNotOverlapControlsAtAllRealSizes() {
        for size in AppWidgetSize.allCases {
            let span = WidgetGridLayout.span(for: size)
            let unit = CGFloat(NotchPanelLayout.dashboardGridRowHeight)
            let gap = CGFloat(NotchPanelLayout.dashboardGridRowSpacing)
            let frame = CGSize(width: CGFloat(span.columns) * unit + CGFloat(span.columns - 1) * gap,
                               height: CGFloat(span.rows) * unit + CGFloat(span.rows - 1) * gap)
            let layout = WidgetResizeOverlayLayout(frame: frame, size: size)
            let safe = CGRect(origin: .zero, size: frame).insetBy(dx: WidgetSurfaceMetrics.safeContentInset(for: size), dy: WidgetSurfaceMetrics.safeContentInset(for: size))
            // Toolbar controls stay in the safe area; resize grips sit on the card edge where
            // they are drawn, so they only have to stay inside the card.
            let card = CGRect(origin: .zero, size: frame)
            for rect in [layout.cancel, layout.done, layout.sizeLabel] {
                XCTAssertTrue(safe.contains(rect), "\(size): \(rect) outside \(safe)")
            }
            for rect in [layout.corner] + [layout.trailing, layout.bottom].compactMap({ $0 }) {
                XCTAssertTrue(card.contains(rect), "\(size): grip \(rect) outside the card \(card)")
            }
            if span.columns >= 2 {
                XCTAssertNotNil(layout.bottom, "\(size): a wide card needs a bottom grip to grow taller")
            }
            for (index, rect) in layout.hitTargets.enumerated() {
                XCTAssertGreaterThanOrEqual(rect.width, 24)
                XCTAssertGreaterThanOrEqual(rect.height, 24)
                for other in layout.hitTargets.dropFirst(index + 1) {
                    XCTAssertFalse(rect.intersects(other), "\(size) overlapping interaction targets")
                }
                XCTAssertFalse(rect.intersects(layout.sizeLabel), "\(size) label overlaps a control")
            }
        }
    }
}
