import XCTest
@testable import MacMaxxingCore

final class WidgetGridLayoutTests: LocalizedTestCase {
    func testCanvasSizeExposesColumnAndRowRanges() {
        let size = WidgetCanvasSize(columns: 10, rows: 3)

        XCTAssertEqual(size.columnRange, 0..<10)
        XCTAssertEqual(size.rowRange, 0..<3)
        XCTAssertEqual(size.rawValue, "10x3")
    }

    func testCellBasedSizesMapToGridSpans() {
        XCTAssertEqual(WidgetGridLayout.span(for: .oneByOne), WidgetGridSpan(columns: 1, rows: 1))
        XCTAssertEqual(WidgetGridLayout.span(for: .twoByOne), WidgetGridSpan(columns: 2, rows: 1))
        XCTAssertEqual(WidgetGridLayout.span(for: .threeByOne), WidgetGridSpan(columns: 3, rows: 1))
        XCTAssertEqual(WidgetGridLayout.span(for: .fourByOne), WidgetGridSpan(columns: 4, rows: 1))
        XCTAssertEqual(WidgetGridLayout.span(for: .twoByTwo), WidgetGridSpan(columns: 2, rows: 2))
        XCTAssertEqual(WidgetGridLayout.span(for: .threeByTwo), WidgetGridSpan(columns: 3, rows: 2))
        XCTAssertEqual(WidgetGridLayout.span(for: .fourByTwo), WidgetGridSpan(columns: 4, rows: 2))
        XCTAssertEqual(WidgetGridLayout.span(for: .twoByThree), WidgetGridSpan(columns: 2, rows: 3))
        XCTAssertEqual(WidgetGridLayout.span(for: .threeByThree), WidgetGridSpan(columns: 3, rows: 3))
        XCTAssertEqual(WidgetGridLayout.span(for: .fourByThree), WidgetGridSpan(columns: 4, rows: 3))
        XCTAssertEqual(WidgetGridLayout.span(for: .twoByFour), WidgetGridSpan(columns: 2, rows: 4))
        XCTAssertEqual(WidgetGridLayout.span(for: .fourByFour), WidgetGridSpan(columns: 4, rows: 4))
        XCTAssertEqual(WidgetGridLayout.span(for: .eightByFour), WidgetGridSpan(columns: 8, rows: 4))
    }

    func testRejectsPlacementOutsideSelectedCanvas() {
        let placements = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: [.legacy("clipboardHistory")],
            widgetSizes: [.legacy("clipboardHistory"): .fourByOne],
            requestedPlacements: [.legacy("clipboardHistory"): AppWidgetPlacement(column: 7, row: 0)],
            canvasSize: WidgetCanvasSize(columns: 8, rows: 2)
        )

        XCTAssertEqual(placements[.legacy("clipboardHistory")], AppWidgetPlacement(column: 0, row: 0))
    }

    func testCorruptHugePlacementDoesNotTrap() {
        let huge = AppWidgetPlacement(column: Int.max, row: Int.max)
        let span = WidgetGridSpan(columns: 2, rows: 2)
        XCTAssertTrue(WidgetGridLayout.cells(placement: huge, span: span).isEmpty)
        XCTAssertFalse(WidgetGridLayout.isValid(
            huge, span: span, occupied: [], canvasSize: WidgetCanvasSize(columns: 8, rows: 4)
        ))
        XCTAssertEqual(
            WidgetGridLayout.occupiedColumnCount(
                placements: [.legacy("clipboardHistory"): huge],
                widgetSizes: [.legacy("clipboardHistory"): .twoByTwo]
            ),
            Int.max
        )
    }

    func testFindsFirstAvailablePlacementInsideSelectedCanvas() {
        let placement = WidgetGridLayout.firstAvailablePlacement(
            for: WidgetGridSpan(columns: 2, rows: 1),
            occupied: [
                WidgetGridCell(column: 0, row: 0),
                WidgetGridCell(column: 1, row: 0),
                WidgetGridCell(column: 2, row: 0)
            ],
            canvasSize: WidgetCanvasSize(columns: 4, rows: 2)
        )

        XCTAssertEqual(placement, AppWidgetPlacement(column: 0, row: 1))
    }

    func testRejectsPlacementWhenTargetCellsAreOccupied() {
        XCTAssertFalse(WidgetGridLayout.isValid(
            AppWidgetPlacement(column: 0, row: 0),
            span: WidgetGridSpan(columns: 2, rows: 1),
            occupied: [
                WidgetGridCell(column: 1, row: 0)
            ],
            canvasSize: WidgetCanvasSize(columns: 8, rows: 3)
        ))
    }

    func testMapsDropPointToClampedCanvasPlacement() {
        let metrics = WidgetGridDropMetrics(
            unitWidth: 70,
            rowHeight: 120,
            columnGap: 8,
            rowGap: 10
        )

        XCTAssertEqual(
            WidgetGridLayout.placement(
                forDropPointX: 165,
                y: 135,
                span: WidgetGridSpan(columns: 2, rows: 1),
                canvasSize: WidgetCanvasSize(columns: 8, rows: 2),
                metrics: metrics
            ),
            AppWidgetPlacement(column: 2, row: 1)
        )
        XCTAssertEqual(
            WidgetGridLayout.placement(
                forDropPointX: 900,
                y: 900,
                span: WidgetGridSpan(columns: 3, rows: 2),
                canvasSize: WidgetCanvasSize(columns: 8, rows: 3),
                metrics: metrics
            ),
            AppWidgetPlacement(column: 5, row: 1)
        )
    }

    func testCanvasMetricsKeepSingleCellWidgetsSquare() {
        let metrics = WidgetGridLayout.canvasMetrics(
            availableWidth: 708,
            canvasSize: WidgetCanvasSize(columns: 8, rows: 3),
            columnGap: 8,
            rowGap: 8,
            minimumUnitWidth: 52
        )

        XCTAssertEqual(metrics.unitWidth, 81.5)
        XCTAssertEqual(metrics.rowHeight, metrics.unitWidth)
        XCTAssertEqual(
            WidgetGridLayout.canvasHeight(canvasSize: WidgetCanvasSize(columns: 8, rows: 3), metrics: metrics),
            260.5
        )
    }

    func testReturnsNilWhenNoCanvasSpaceExists() {
        let placement = WidgetGridLayout.firstAvailablePlacement(
            for: WidgetGridSpan(columns: 2, rows: 1),
            occupied: Set(WidgetCanvasSize(columns: 2, rows: 2).columnRange.flatMap { column in
                WidgetCanvasSize(columns: 2, rows: 2).rowRange.map { row in
                    WidgetGridCell(column: column, row: row)
                }
            }),
            canvasSize: WidgetCanvasSize(columns: 2, rows: 2)
        )

        XCTAssertNil(placement)
    }

    func testRejectsZeroOrNegativeSpanAsInvalid() {
        XCTAssertFalse(WidgetGridLayout.isValid(
            AppWidgetPlacement(column: 0, row: 0),
            span: WidgetGridSpan(columns: 0, rows: 1),
            occupied: [],
            canvasSize: .default
        ))
        XCTAssertFalse(WidgetGridLayout.isValid(
            AppWidgetPlacement(column: 0, row: 0),
            span: WidgetGridSpan(columns: 1, rows: 0),
            occupied: [],
            canvasSize: .default
        ))
        XCTAssertFalse(WidgetGridLayout.isValid(
            AppWidgetPlacement(column: 0, row: 0),
            span: WidgetGridSpan(columns: -1, rows: 1),
            occupied: [],
            canvasSize: .default
        ))
        XCTAssertFalse(WidgetGridLayout.isValid(
            AppWidgetPlacement(column: 0, row: 0),
            span: WidgetGridSpan(columns: 1, rows: -1),
            occupied: [],
            canvasSize: .default
        ))
    }

    func testFirstAvailablePlacementRejectsZeroOrNegativeSpan() {
        XCTAssertNil(WidgetGridLayout.firstAvailablePlacement(
            for: WidgetGridSpan(columns: 0, rows: 1),
            occupied: [],
            canvasSize: .default
        ))
        XCTAssertNil(WidgetGridLayout.firstAvailablePlacement(
            for: WidgetGridSpan(columns: 1, rows: 0),
            occupied: [],
            canvasSize: .default
        ))
        XCTAssertNil(WidgetGridLayout.firstAvailablePlacement(
            for: WidgetGridSpan(columns: -1, rows: 1),
            occupied: [],
            canvasSize: .default
        ))
        XCTAssertNil(WidgetGridLayout.firstAvailablePlacement(
            for: WidgetGridSpan(columns: 1, rows: -1),
            occupied: [],
            canvasSize: .default
        ))
    }

    func testDoesNotPlaceOptionalWidgetsThatDoNotFitCanvas() {
        let placements = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: [.legacy("clipboardHistory"), .legacy("screenshots"), .legacy("nowPlaying")],
            widgetSizes: [
                .legacy("clipboardHistory"): .fourByTwo,
                .legacy("screenshots"): .fourByTwo,
                .legacy("nowPlaying"): .fourByTwo
            ],
            requestedPlacements: [:],
            canvasSize: WidgetCanvasSize(columns: 4, rows: 2)
        )

        XCTAssertEqual(Set(placements.keys), Set<DashboardWidgetID>([.legacy("clipboardHistory")]))
    }

    func testOccupiedColumnCountUsesOnlyPlacedWidgets() {
        let occupiedColumns = WidgetGridLayout.occupiedColumnCount(
            placements: [.legacy("clipboardHistory"): AppWidgetPlacement(column: 6, row: 0)],
            widgetSizes: [.legacy("clipboardHistory"): .twoByOne]
        )

        XCTAssertEqual(occupiedColumns, 8)
    }

    func testPacksVisibleWidgetsIntoDefaultCanvasWithoutOverlapping() {
        let placements = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: [.legacy("appPower"), .legacy("clipboardHistory"), .legacy("screenshots"), .legacy("nowPlaying"), .legacy("calendar")],
            // Built-ins are gone, so an unsized widget defaults to 2x2; every size is explicit here.
            widgetSizes: [
                .legacy("appPower"): .threeByOne,
                .legacy("clipboardHistory"): .threeByOne,
                .legacy("screenshots"): .threeByOne,
                .legacy("nowPlaying"): .threeByTwo,
                .legacy("calendar"): .twoByOne
            ],
            requestedPlacements: [:]
        )

        XCTAssertEqual(placements[.legacy("appPower")], AppWidgetPlacement(column: 0, row: 0))
        XCTAssertEqual(placements[.legacy("clipboardHistory")], AppWidgetPlacement(column: 3, row: 0))
        XCTAssertEqual(placements[.legacy("screenshots")], AppWidgetPlacement(column: 0, row: 1))
        XCTAssertEqual(placements[.legacy("nowPlaying")], AppWidgetPlacement(column: 3, row: 1))
        XCTAssertNoWidgetOverlap(placements: placements, sizes: [
            .legacy("appPower"): .threeByOne,
            .legacy("clipboardHistory"): .threeByOne,
            .legacy("screenshots"): .threeByOne,
            .legacy("nowPlaying"): .threeByTwo,
            .legacy("calendar"): .twoByOne
        ])
    }

    func testKeepsValidUserPlacementWhenItDoesNotOverlap() {
        let placements = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: [.legacy("clipboardHistory"), .legacy("nowPlaying")],
            widgetSizes: [
                .legacy("clipboardHistory"): .fourByOne,
                .legacy("nowPlaying"): .fourByTwo
            ],
            requestedPlacements: [
                .legacy("nowPlaying"): AppWidgetPlacement(column: 4, row: 1)
            ]
        )

        XCTAssertEqual(placements[.legacy("nowPlaying")], AppWidgetPlacement(column: 4, row: 1))
        XCTAssertNoWidgetOverlap(placements: placements, sizes: [
            .legacy("clipboardHistory"): .fourByOne,
            .legacy("nowPlaying"): .fourByTwo
        ])
    }

    func testFinalizedDragLayoutStaysIdenticalWhenDashboardReopens() {
        let widgets: [DashboardWidgetID] = [.legacy("appPower"), .legacy("clipboardHistory"), .legacy("screenshots"), .legacy("calendar")]
        let sizes: [DashboardWidgetID: AppWidgetSize] = [
            .legacy("appPower"): .twoByTwo,
            .legacy("clipboardHistory"): .threeByOne,
            .legacy("screenshots"): .threeByOne,
            .legacy("calendar"): .twoByOne
        ]
        let movedLayout = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: widgets,
            widgetSizes: sizes,
            requestedPlacements: [
                .legacy("appPower"): AppWidgetPlacement(column: 3, row: 0),
                .legacy("clipboardHistory"): AppWidgetPlacement(column: 0, row: 0),
                .legacy("screenshots"): AppWidgetPlacement(column: 0, row: 1),
                .legacy("calendar"): AppWidgetPlacement(column: 6, row: 0)
            ],
            preferredWidget: .legacy("appPower")
        )

        let reopenedLayout = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: widgets,
            widgetSizes: sizes,
            requestedPlacements: movedLayout
        )

        XCTAssertEqual(reopenedLayout, movedLayout)
        XCTAssertNoWidgetOverlap(placements: reopenedLayout, sizes: sizes)
    }

    func testKeepsValidUserPlacementForRequiredDashboardWidgetAndOptionalWidgets() {
        let placements = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: [.legacy("appPower"), .legacy("clipboardHistory"), .legacy("nowPlaying")],
            widgetSizes: [
                .legacy("appPower"): .twoByTwo,
                .legacy("clipboardHistory"): .threeByTwo,
                .legacy("nowPlaying"): .threeByOne
            ],
            requestedPlacements: [
                .legacy("appPower"): AppWidgetPlacement(column: 0, row: 0),
                .legacy("clipboardHistory"): AppWidgetPlacement(column: 2, row: 1),
                .legacy("nowPlaying"): AppWidgetPlacement(column: 5, row: 0)
            ]
        )

        XCTAssertEqual(placements[.legacy("appPower")], AppWidgetPlacement(column: 0, row: 0))
        XCTAssertEqual(placements[.legacy("clipboardHistory")], AppWidgetPlacement(column: 2, row: 1))
        XCTAssertEqual(placements[.legacy("nowPlaying")], AppWidgetPlacement(column: 5, row: 0))
        XCTAssertNoWidgetOverlap(placements: placements, sizes: [
            .legacy("appPower"): .twoByTwo,
            .legacy("clipboardHistory"): .threeByTwo,
            .legacy("nowPlaying"): .threeByOne
        ])
    }

    func testRepairsInvalidAndOverlappingPlacements() {
        let placements = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: [.legacy("clipboardHistory"), .legacy("screenshots"), .legacy("calendar")],
            widgetSizes: [
                .legacy("clipboardHistory"): .fourByOne,
                .legacy("screenshots"): .fourByOne,
                .legacy("calendar"): .twoByOne
            ],
            requestedPlacements: [
                .legacy("clipboardHistory"): AppWidgetPlacement(column: 0, row: 0),
                .legacy("screenshots"): AppWidgetPlacement(column: 0, row: 0),
                .legacy("calendar"): AppWidgetPlacement(column: -2, row: 9)
            ]
        )

        XCTAssertEqual(placements[.legacy("clipboardHistory")], AppWidgetPlacement(column: 0, row: 0))
        XCTAssertNotEqual(placements[.legacy("screenshots")], AppWidgetPlacement(column: 0, row: 0))
        XCTAssertGreaterThanOrEqual(placements[.legacy("calendar")]?.column ?? -1, 0)
        XCTAssertTrue((0..<WidgetGridLayout.rowCount).contains(placements[.legacy("calendar")]?.row ?? -1))
        XCTAssertNoWidgetOverlap(placements: placements, sizes: [
            .legacy("clipboardHistory"): .fourByOne,
            .legacy("screenshots"): .fourByOne,
            .legacy("calendar"): .twoByOne
        ])
    }

    func testPreferredWidgetMovesFirstWhenResolvingOverlaps() {
        let placements = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: [.legacy("appPower"), .legacy("clipboardHistory")],
            widgetSizes: [
                .legacy("appPower"): .threeByOne,
                .legacy("clipboardHistory"): .fourByOne
            ],
            requestedPlacements: [
                .legacy("appPower"): AppWidgetPlacement(column: 4, row: 0),
                .legacy("clipboardHistory"): AppWidgetPlacement(column: 4, row: 0)
            ],
            preferredWidget: .legacy("clipboardHistory")
        )

        XCTAssertEqual(placements[.legacy("clipboardHistory")], AppWidgetPlacement(column: 4, row: 0))
        XCTAssertEqual(placements[.legacy("appPower")], AppWidgetPlacement(column: 0, row: 0))
        XCTAssertNoWidgetOverlap(placements: placements, sizes: [
            .legacy("appPower"): .threeByOne,
            .legacy("clipboardHistory"): .fourByOne
        ])
    }

    func testMovingWidgetIntoFullCanvasRelocatesTheDisplacedWidget() {
        let placements = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: [.legacy("clipboardHistory"), .legacy("screenshots")],
            widgetSizes: [
                .legacy("clipboardHistory"): .twoByTwo,
                .legacy("screenshots"): .twoByTwo
            ],
            requestedPlacements: [
                .legacy("clipboardHistory"): AppWidgetPlacement(column: 0, row: 0),
                .legacy("screenshots"): AppWidgetPlacement(column: 0, row: 0)
            ],
            canvasSize: WidgetCanvasSize(columns: 4, rows: 2),
            preferredWidget: .legacy("screenshots")
        )

        XCTAssertEqual(placements[.legacy("screenshots")], AppWidgetPlacement(column: 0, row: 0))
        XCTAssertEqual(placements[.legacy("clipboardHistory")], AppWidgetPlacement(column: 2, row: 0))
        XCTAssertNoWidgetOverlap(placements: placements, sizes: [
            .legacy("clipboardHistory"): .twoByTwo,
            .legacy("screenshots"): .twoByTwo
        ])
    }

    func testMovingMiddleWidgetRightSwapsOnlyWithDisplacedWidget() {
        let sizes: [DashboardWidgetID: AppWidgetSize] = [
            .legacy("clipboardHistory"): .twoByOne,
            .legacy("screenshots"): .twoByOne,
            .legacy("calendar"): .twoByOne
        ]
        let original: [DashboardWidgetID: AppWidgetPlacement] = [
            .legacy("clipboardHistory"): AppWidgetPlacement(column: 0, row: 0),
            .legacy("screenshots"): AppWidgetPlacement(column: 2, row: 0),
            .legacy("calendar"): AppWidgetPlacement(column: 4, row: 0)
        ]

        let placements = WidgetGridLayout.placementsByMovingWidget(
            .legacy("screenshots"),
            to: AppWidgetPlacement(column: 4, row: 0),
            visibleWidgets: [.legacy("clipboardHistory"), .legacy("screenshots"), .legacy("calendar")],
            widgetSizes: sizes,
            currentPlacements: original,
            canvasSize: WidgetCanvasSize(columns: 6, rows: 1)
        )

        XCTAssertEqual(placements[.legacy("clipboardHistory")], original[.legacy("clipboardHistory")])
        XCTAssertEqual(placements[.legacy("screenshots")], AppWidgetPlacement(column: 4, row: 0))
        XCTAssertEqual(placements[.legacy("calendar")], AppWidgetPlacement(column: 2, row: 0))
        XCTAssertNoWidgetOverlap(placements: placements, sizes: sizes)
    }

    func testDragTranslationUsesOriginalOriginAndHalfCellSnapThreshold() {
        let metrics = WidgetGridDropMetrics(unitWidth: 100, rowHeight: 100, columnGap: 8, rowGap: 8)
        let original = AppWidgetPlacement(column: 2, row: 0)

        XCTAssertEqual(
            WidgetGridLayout.placement(
                forDragTranslationX: 30,
                y: 0,
                from: original,
                span: WidgetGridSpan(columns: 2, rows: 1),
                canvasSize: WidgetCanvasSize(columns: 6, rows: 1),
                metrics: metrics
            ),
            original
        )
        XCTAssertEqual(
            WidgetGridLayout.placement(
                forDragTranslationX: 60,
                y: 0,
                from: original,
                span: WidgetGridSpan(columns: 2, rows: 1),
                canvasSize: WidgetCanvasSize(columns: 6, rows: 1),
                metrics: metrics
            ),
            AppWidgetPlacement(column: 3, row: 0)
        )
    }

    func testSettingsSanitizesWidgetPlacementsForVisibleWidgetsOnly() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("clipboardHistory")],
            widgetSizes: [
                .legacy("clipboardHistory"): .fourByOne,
                .legacy("nowPlaying"): .fourByTwo
            ],
            widgetPlacements: [
                .legacy("clipboardHistory"): AppWidgetPlacement(column: 4, row: 1),
                .legacy("nowPlaying"): AppWidgetPlacement(column: 3, row: 0)
            ]
        )

        XCTAssertEqual(settings.widgetPlacements[.legacy("clipboardHistory")], AppWidgetPlacement(column: 4, row: 1))
        XCTAssertNil(settings.widgetPlacements[.legacy("nowPlaying")])
        XCTAssertNil(settings.widgetPlacements[.legacy("powerCenter")])
        XCTAssertNil(settings.widgetPlacements[.legacy("appPower")])
        XCTAssertFalse(settings.visibleWidgets.contains(.legacy("powerCenter")))
    }

    func testDefaultPlacementsCoverVisibleWidgetsWithoutOverlap() {
        let canvasWidgets = AppSettings.defaultVisibleWidgets.filter(WidgetCatalog.isDashboardCanvasWidget)
        XCTAssertEqual(Set(AppSettings.defaultWidgetPlacements.keys), Set(canvasWidgets))
        XCTAssertNotNil(AppSettings.defaultWidgetPlacements[.package(WidgetPackageID(rawValue: "app.macmaxxing.current-power"))])

        var occupied: Set<WidgetGridCell> = []
        for widget in canvasWidgets {
            guard let placement = AppSettings.defaultWidgetPlacements[widget] else {
                XCTFail("Missing default placement for \(widget)")
                continue
            }

            let span = WidgetGridLayout.span(for: AppSettings.defaultWidgetSizes[widget] ?? WidgetGridLayout.defaultSize(for: widget, packages: [:]))
            XCTAssertTrue(
                WidgetGridLayout.isValid(
                    placement,
                    span: span,
                    occupied: occupied,
                    // The first-launch home page is laid out on the profile's 16x3 canvas.
                    canvasSize: WidgetCanvasSize(columns: 16, rows: 3)
                ),
                "\(widget) should have a valid default placement inside the first-launch canvas"
            )
            for cell in WidgetGridLayout.cells(placement: placement, span: span) {
                occupied.insert(cell)
            }
        }
    }

    func testPrimaryDashboardWidgetsFitInFirstViewport() {
        let primaryWidgets: [DashboardWidgetID] = [.legacy("appPower"), .legacy("clipboardHistory"), .legacy("screenshots"), .legacy("nowPlaying")]
        let placements = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: primaryWidgets,
            widgetSizes: AppSettings.defaultWidgetSizes,
            requestedPlacements: AppSettings.defaultWidgetPlacements,
            canvasSize: WidgetCanvasSize(columns: 8, rows: 4)
        )
        let occupiedColumns = WidgetGridLayout.occupiedColumnCount(
            placements: placements,
            widgetSizes: AppSettings.defaultWidgetSizes
        )

        XCTAssertLessThanOrEqual(occupiedColumns, WidgetGridLayout.firstViewportColumnCount)
    }

    func testFourRowCanvasFitsFourLargeWidgetsWithoutOverlap() {
        let sizes: [DashboardWidgetID: AppWidgetSize] = [
            .legacy("appPower"): .fourByTwo,
            .legacy("clipboardHistory"): .fourByTwo,
            .legacy("screenshots"): .fourByTwo,
            .legacy("nowPlaying"): .fourByTwo
        ]
        let placements = WidgetGridLayout.sanitizedPlacements(
            visibleWidgets: [.legacy("appPower"), .legacy("clipboardHistory"), .legacy("screenshots"), .legacy("nowPlaying")],
            widgetSizes: sizes,
            requestedPlacements: [:],
            canvasSize: WidgetCanvasSize(columns: 8, rows: 4)
        )

        XCTAssertEqual(Set(placements.keys), Set<DashboardWidgetID>([.legacy("appPower"), .legacy("clipboardHistory"), .legacy("screenshots"), .legacy("nowPlaying")]))
        XCTAssertNoWidgetOverlap(placements: placements, sizes: sizes)
    }

    private func XCTAssertNoWidgetOverlap(
        placements: [DashboardWidgetID: AppWidgetPlacement],
        sizes: [DashboardWidgetID: AppWidgetSize],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        var occupied: Set<WidgetGridCell> = []
        for (widget, placement) in placements {
            let span = WidgetGridLayout.span(for: sizes[widget] ?? WidgetGridLayout.defaultSize(for: widget, packages: [:]))
            for cell in WidgetGridLayout.cells(placement: placement, span: span) {
                XCTAssertFalse(occupied.contains(cell), "\(widget) overlaps at \(cell)", file: file, line: line)
                occupied.insert(cell)
            }
        }
    }
}
