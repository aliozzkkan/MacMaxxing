import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class DashboardWidgetDragLifecycleTests: LocalizedTestCase {
    func testFreeformDashboardEnablesDraggingButTemplateLayoutLocksIt() {
        XCTAssertTrue(
            DashboardWidgetDragAvailability.isEnabled(
                widget: .legacy("nowPlaying"),
                hasSelectedTemplate: false
            )
        )
        XCTAssertFalse(
            DashboardWidgetDragAvailability.isEnabled(
                widget: .legacy("nowPlaying"),
                hasSelectedTemplate: true
            )
        )
        XCTAssertFalse(
            DashboardWidgetDragAvailability.isEnabled(
                widget: nil,
                hasSelectedTemplate: false
            )
        )
    }

    func testDragStaysActiveAcrossRepeatedMovementUntilExplicitEnd() {
        var lifecycle = DashboardWidgetDragLifecycle()

        for column in 1...40 {
            lifecycle.update(
                widget: .legacy("nowPlaying"),
                previewPlacements: [.legacy("nowPlaying"): AppWidgetPlacement(column: column, row: 0)]
            )
            XCTAssertTrue(lifecycle.isActive)
            XCTAssertEqual(lifecycle.activeWidget, .legacy("nowPlaying"))
        }

        XCTAssertEqual(
            lifecycle.previewPlacements?[.legacy("nowPlaying")],
            AppWidgetPlacement(column: 40, row: 0)
        )
    }

    func testEndingDragCommitsLatestLayoutAndClearsTransientState() {
        var lifecycle = DashboardWidgetDragLifecycle()
        let placements: [DashboardWidgetID: AppWidgetPlacement] = [
            .legacy("nowPlaying"): AppWidgetPlacement(column: 3, row: 1),
            .legacy("calendar"): AppWidgetPlacement(column: 0, row: 0)
        ]
        lifecycle.update(widget: .legacy("nowPlaying"), previewPlacements: placements)

        let completion = lifecycle.finish(widget: .legacy("nowPlaying"), placements: placements)

        XCTAssertEqual(completion?.widget, .legacy("nowPlaying"))
        XCTAssertEqual(completion?.placements, placements)
        XCTAssertFalse(lifecycle.isActive)
        XCTAssertNil(lifecycle.activeWidget)
        XCTAssertNil(lifecycle.previewPlacements)
    }

    func testCancellingDragClearsGridPreviewWithoutCommitting() {
        var lifecycle = DashboardWidgetDragLifecycle()
        lifecycle.update(
            widget: .legacy("nowPlaying"),
            previewPlacements: [.legacy("nowPlaying"): AppWidgetPlacement(column: 2, row: 0)]
        )

        lifecycle.cancel()

        XCTAssertFalse(lifecycle.isActive)
        XCTAssertNil(lifecycle.activeWidget)
        XCTAssertNil(lifecycle.previewPlacements)
    }

    func testFreeformDragResolverMovesPreferredWidgetAndKeepsLayoutValid() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("clipboardHistory"), .legacy("screenshots")],
            widgetSizes: [
                .legacy("clipboardHistory"): .twoByTwo,
                .legacy("screenshots"): .twoByTwo
            ],
            widgetPlacements: [
                .legacy("clipboardHistory"): AppWidgetPlacement(column: 0, row: 0),
                .legacy("screenshots"): AppWidgetPlacement(column: 2, row: 0)
            ],
            canvasSize: WidgetCanvasSize(columns: 4, rows: 2)
        )
        let metrics = WidgetGridDropMetrics(
            unitWidth: 100,
            rowHeight: 100,
            columnGap: 8,
            rowGap: 8
        )

        let placements = DashboardWidgetDragLayoutResolver.placements(
            for: .legacy("screenshots"),
            translation: CGSize(width: -220, height: 0),
            settings: settings,
            metrics: metrics
        )

        XCTAssertEqual(placements[.legacy("screenshots")], AppWidgetPlacement(column: 0, row: 0))
        XCTAssertEqual(placements[.legacy("clipboardHistory")], AppWidgetPlacement(column: 2, row: 0))
    }

    func testSmallDragDoesNotMoveWidgetBasedOnGrabbedPointerLocation() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("clipboardHistory"), .legacy("screenshots"), .legacy("calendar")],
            widgetSizes: [
                .legacy("clipboardHistory"): .twoByOne,
                .legacy("screenshots"): .twoByOne,
                .legacy("calendar"): .twoByOne
            ],
            widgetPlacements: [
                .legacy("clipboardHistory"): AppWidgetPlacement(column: 0, row: 0),
                .legacy("screenshots"): AppWidgetPlacement(column: 2, row: 0),
                .legacy("calendar"): AppWidgetPlacement(column: 4, row: 0)
            ],
            canvasSize: WidgetCanvasSize(columns: 6, rows: 1)
        )
        let metrics = WidgetGridDropMetrics(unitWidth: 100, rowHeight: 100, columnGap: 8, rowGap: 8)

        let placements = DashboardWidgetDragLayoutResolver.placements(
            for: .legacy("screenshots"),
            translation: CGSize(width: 30, height: 0),
            settings: settings,
            metrics: metrics
        )

        XCTAssertEqual(placements, settings.widgetPlacements)
    }

    func testTrailingResizeChangesColumnsWithoutChangingRows() {
        let result = DashboardWidgetResizeResolver.size(
            from: .twoByThree,
            handle: .trailing,
            translation: CGSize(width: 110, height: 400),
            allowedSizes: [.twoByThree, .threeByThree, .fourByThree],
            columnStride: 100,
            rowStride: 100
        )

        XCTAssertEqual(result, .threeByThree)
    }

    func testBottomResizeCanReachRequiredTwoByFourSize() {
        let result = DashboardWidgetResizeResolver.size(
            from: .twoByThree,
            handle: .bottom,
            translation: CGSize(width: 400, height: 105),
            allowedSizes: [.twoByTwo, .twoByThree, .twoByFour],
            columnStride: 100,
            rowStride: 100
        )

        XCTAssertEqual(result, .twoByFour)
    }

    func testCornerResizeUsesNearestSupportedFootprint() {
        let result = DashboardWidgetResizeResolver.size(
            from: .twoByTwo,
            handle: .bottomTrailing,
            translation: CGSize(width: 205, height: 205),
            allowedSizes: [.twoByTwo, .threeByThree, .fourByThree, .fourByFour],
            columnStride: 100,
            rowStride: 100
        )

        XCTAssertEqual(result, .fourByFour)
    }
}
