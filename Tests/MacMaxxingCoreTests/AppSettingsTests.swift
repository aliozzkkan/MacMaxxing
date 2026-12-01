import XCTest
@testable import MacMaxxingCore

final class AppSettingsTests: LocalizedTestCase {
    func testDefaultDashboardBackgroundIsPureBlack() {
        XCTAssertEqual(DashboardAppearance.default.backgroundColor.rawValue, "000000")
        XCTAssertEqual(DashboardAppearance.default.widgetColor.rawValue, "1F2623")
        XCTAssertTrue(DashboardAppearance.default.usesDarkOverlay)
    }

    func testAppColorValueNormalizesValidHexColors() {
        XCTAssertEqual(AppColorValue(rawValue: "#4a9bff")?.rawValue, "4A9BFF")
        XCTAssertNil(AppColorValue(rawValue: "mavi"))
        XCTAssertNil(AppColorValue(rawValue: "FFF"))
    }

    func testKeepsDashboardAppearanceDuringSanitization() {
        let appearance = DashboardAppearance(
            backgroundColor: AppColorValue(red: 12, green: 34, blue: 56),
            widgetColor: AppColorValue(red: 78, green: 90, blue: 123),
            buttonColor: AppColorValue(red: 45, green: 200, blue: 110),
            borderColor: AppColorValue(red: 240, green: 180, blue: 30),
            usesDarkOverlay: false
        )

        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            dashboardAppearance: appearance
        )

        XCTAssertEqual(settings.dashboardAppearance, appearance)
    }

    func testDefaultSettingsFavorLightweightBehavior() {
        XCTAssertEqual(
            AppSettings.default,
            AppSettings(
                refreshIntervalSeconds: 10,
                showsTopBarHandle: true,
                theme: .dark,
                launchAtLogin: false,
                visibleWidgets: AppSettings.defaultVisibleWidgets,
                canvasSize: .default,
                capsuleMetric: .incomingPower,
                hoverOpenDelayMilliseconds: 220,
                hoverCloseDelayMilliseconds: 320
            )
        )
        XCTAssertEqual(AppSettings.default.widgetHoverEffect, .frame)
        XCTAssertEqual(AppSettings.default.dashboardOffsetY, 2)
        XCTAssertEqual(AppSettings.default.detailPanelOpacity, 1)
        XCTAssertEqual(AppSettings.default.dashboardOpeningAnimation, .dynamicIsland)
        XCTAssertTrue(AppSettings.default.notchHiderEnabled)
    }

    func testProvidesTenDashboardOpeningAnimations() {
        XCTAssertEqual(DashboardOpeningAnimation.allCases.count, 10)
        XCTAssertEqual(Set(DashboardOpeningAnimation.allCases.map(\.title)).count, 10)
        XCTAssertTrue(DashboardOpeningAnimation.allCases.allSatisfy { !$0.summary.isEmpty })
    }

    func testProvidesEightSelectableWidgetHoverEffects() {
        XCTAssertEqual(WidgetHoverEffect.allCases.count, 8)
        XCTAssertEqual(Set(WidgetHoverEffect.allCases.map(\.title)).count, 8)
        XCTAssertTrue(WidgetHoverEffect.allCases.allSatisfy { !$0.summary.isEmpty })
    }

    func testCanvasSizeSupportsOnlyProductApprovedSizes() {
        let expectedSizes = (2...4).flatMap { rows in
            (5...16).map { columns in
                WidgetCanvasSize(columns: columns, rows: rows)
            }
        }

        XCTAssertEqual(WidgetCanvasSize.allowed, expectedSizes)
        XCTAssertEqual(WidgetCanvasSize.default, WidgetCanvasSize(columns: 8, rows: 3))
    }

    func testSanitizesUnsupportedCanvasSizeToDefault() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            canvasSize: WidgetCanvasSize(columns: 8, rows: 5)
        )

        XCTAssertEqual(settings.canvasSize, .default)
    }

    func testKeepsSupportedCanvasSize() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            canvasSize: WidgetCanvasSize(columns: 10, rows: 2)
        )

        XCTAssertEqual(settings.canvasSize, WidgetCanvasSize(columns: 10, rows: 2))
    }

    func testKeepsMaximumCanvasSize() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            canvasSize: WidgetCanvasSize(columns: 16, rows: 4)
        )

        XCTAssertEqual(settings.canvasSize, WidgetCanvasSize(columns: 16, rows: 4))
    }

    func testDashboardOpacityIsClampedToGlassSurfaceRange() {
        let solid = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            dashboardOpacity: 0.0
        )
        let belowRange = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            dashboardOpacity: -0.4
        )
        let tooOpaque = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            dashboardOpacity: 1.4
        )

        XCTAssertEqual(solid.dashboardOpacity, 0)
        XCTAssertEqual(belowRange.dashboardOpacity, AppSettings.dashboardOpacityRange.lowerBound)
        XCTAssertEqual(tooOpaque.dashboardOpacity, AppSettings.dashboardOpacityRange.upperBound)
    }

    func testDetailPanelOpacityIsClampedToGlassSurfaceRange() {
        let solid = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            detailPanelOpacity: 0
        )
        let belowRange = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            detailPanelOpacity: -0.5
        )
        let tooOpaque = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            detailPanelOpacity: 1.4
        )

        XCTAssertEqual(solid.detailPanelOpacity, 0)
        XCTAssertEqual(belowRange.detailPanelOpacity, AppSettings.detailPanelOpacityRange.lowerBound)
        XCTAssertEqual(tooOpaque.detailPanelOpacity, AppSettings.detailPanelOpacityRange.upperBound)
    }

    func testDashboardPositionOffsetsAreSanitized() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            dashboardOffsetX: AppSettings.dashboardOffsetRange.lowerBound - 100,
            dashboardOffsetY: AppSettings.dashboardOffsetRange.upperBound + 100
        )

        XCTAssertEqual(settings.dashboardOffsetX, AppSettings.dashboardOffsetRange.lowerBound)
        XCTAssertEqual(settings.dashboardOffsetY, AppSettings.dashboardOffsetRange.upperBound)
        XCTAssertEqual(AppSettings.default.dashboardOffsetX, 0)
        XCTAssertEqual(AppSettings.default.dashboardOffsetY, 2)
    }

    func testTopCapsuleCustomizationIsSanitized() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            topCapsuleOffsetX: AppSettings.topCapsuleOffsetRange.lowerBound - 100,
            topCapsuleOffsetY: AppSettings.topCapsuleOffsetRange.upperBound + 100,
            topCapsuleSizePercentage: AppSettings.topCapsuleSizePercentageRange.upperBound + 20,
            topCapsuleWidthAdjustment: AppSettings.topCapsuleWidthAdjustmentRange.upperBound + 100,
            mediaPlayerOpacity: 1.4,
            theme: .dark
        )

        XCTAssertEqual(settings.topCapsuleOffsetX, AppSettings.topCapsuleOffsetRange.lowerBound)
        XCTAssertEqual(settings.topCapsuleOffsetY, AppSettings.topCapsuleOffsetRange.upperBound)
        XCTAssertEqual(settings.topCapsuleSizePercentage, AppSettings.topCapsuleSizePercentageRange.upperBound)
        XCTAssertEqual(settings.topCapsuleWidthAdjustment, AppSettings.topCapsuleWidthAdjustmentRange.upperBound)
        XCTAssertEqual(settings.mediaPlayerOpacity, AppSettings.mediaPlayerOpacityRange.upperBound)
        XCTAssertEqual(AppSettings.default.topCapsuleOffsetX, 0)
        XCTAssertEqual(AppSettings.default.topCapsuleOffsetY, 0)
        XCTAssertEqual(AppSettings.default.topCapsuleSizePercentage, 100)
        XCTAssertEqual(AppSettings.default.topCapsuleWidthAdjustment, 0)
        XCTAssertEqual(AppSettings.default.mediaPlayerOpacity, 1)
    }

    func testRejectsUnsupportedRefreshIntervals() {
        XCTAssertEqual(
            AppSettings.sanitized(
                refreshIntervalSeconds: 1,
                showsTopBarHandle: true,
                theme: .system,
                launchAtLogin: false,
                visibleWidgets: AppSettings.defaultVisibleWidgets,
                capsuleMetric: .incomingPower,
                hoverOpenDelayMilliseconds: 220,
                hoverCloseDelayMilliseconds: 320
            ).refreshIntervalSeconds,
            10
        )
        XCTAssertEqual(
            AppSettings.sanitized(
                refreshIntervalSeconds: 30,
                showsTopBarHandle: false,
                theme: .dark,
                launchAtLogin: false,
                visibleWidgets: AppSettings.defaultVisibleWidgets,
                capsuleMetric: .incomingPower,
                hoverOpenDelayMilliseconds: 220,
                hoverCloseDelayMilliseconds: 320
            ).refreshIntervalSeconds,
            30
        )
    }

    func testSanitizesVisibleWidgets() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            launchAtLogin: false,
            visibleWidgets: [.legacy("calendar"), .legacy("powerCenter"), .legacy("calendar")],
            capsuleMetric: .incomingPower,
            hoverOpenDelayMilliseconds: 220,
            hoverCloseDelayMilliseconds: 320
        )

        XCTAssertEqual(settings.visibleWidgets, [.legacy("calendar"), .legacy("powerCenter")])
    }

    func testAllowsCompletelyEmptyDashboard() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            launchAtLogin: false,
            visibleWidgets: [],
            widgetSizes: Dictionary(
                uniqueKeysWithValues: AppSettings.defaultVisibleWidgets.map { widget in
                    (widget, AppWidgetSize.oneByOne)
                }
            ),
            capsuleMetric: .incomingPower,
            hoverOpenDelayMilliseconds: 220,
            hoverCloseDelayMilliseconds: 320
        )

        XCTAssertTrue(settings.visibleWidgets.isEmpty)
    }

    func testCustomizablePowerWidgetsAreNotForcedIntoVisibleWidgets() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("calendar"), .legacy("screenshots")]
        )

        XCTAssertEqual(settings.visibleWidgets, [.legacy("calendar"), .legacy("screenshots")])
        XCTAssertFalse(settings.visibleWidgets.contains(.legacy("powerCenter")))
        XCTAssertFalse(settings.visibleWidgets.contains(.legacy("appPower")))
    }

    func testSanitizesVisibleWidgetsKeepsUserOrder() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("systemControls"), .legacy("calendar"), .legacy("nowPlaying")],
            widgetSizes: [
                .legacy("powerCenter"): .twoByOne,
                .legacy("appPower"): .twoByOne,
                .legacy("systemControls"): .twoByOne,
                .legacy("calendar"): .twoByOne,
                .legacy("nowPlaying"): .twoByOne
            ]
        )

        XCTAssertEqual(settings.visibleWidgets, [.legacy("systemControls"), .legacy("calendar"), .legacy("nowPlaying")])
    }

    func testSanitizesVisibleWidgetsAllowsLibraryWidgetsOutsideActiveDefaults() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("awakeControl"), .legacy("nowPlaying"), .legacy("reminders"), .legacy("fileShelf"), .legacy("mirror")],
            widgetSizes: [
                .legacy("powerCenter"): .oneByOne,
                .legacy("appPower"): .oneByOne,
                .legacy("awakeControl"): .oneByOne,
                .legacy("nowPlaying"): .oneByOne,
                .legacy("reminders"): .oneByOne,
                .legacy("fileShelf"): .oneByOne,
                .legacy("mirror"): .oneByOne
            ]
        )

        XCTAssertEqual(settings.visibleWidgets, [.legacy("awakeControl"), .legacy("nowPlaying"), .legacy("reminders"), .legacy("fileShelf"), .legacy("mirror")])
    }

    func testSanitizesInteractionSettings() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            launchAtLogin: false,
            visibleWidgets: AppSettings.defaultVisibleWidgets,
            capsuleMetric: .battery,
            hoverOpenDelayMilliseconds: 123,
            hoverCloseDelayMilliseconds: 999
        )

        XCTAssertEqual(settings.capsuleMetric, .battery)
        XCTAssertEqual(settings.hoverOpenDelayMilliseconds, 220)
        XCTAssertEqual(settings.hoverCloseDelayMilliseconds, 320)
        XCTAssertTrue(settings.browserMediaControlsEnabled)
    }

    func testSanitizesWidgetSizesAndKeepsHiddenWidgetPreferences() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("powerCenter"), .legacy("clipboardHistory"), .legacy("screenshots")],
            widgetSizes: [
                .legacy("powerCenter"): .fourByTwo,
                .legacy("clipboardHistory"): .threeByOne,
                .legacy("screenshots"): .fourByOne,
                .legacy("nowPlaying"): .fourByTwo
            ]
        )

        XCTAssertEqual(settings.widgetSizes[.legacy("powerCenter")], .fourByTwo)
        XCTAssertEqual(settings.widgetSizes[.legacy("clipboardHistory")], .threeByOne)
        XCTAssertEqual(settings.widgetSizes[.legacy("screenshots")], .fourByOne)
        XCTAssertEqual(settings.widgetSizes[.legacy("nowPlaying")], .fourByTwo)
    }

    func testHiddenWidgetKeepsPreselectedSizeWhenItIsAdded() {
        let preselected = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("clipboardHistory")],
            widgetSizes: [
                .legacy("clipboardHistory"): .threeByOne,
                .legacy("internetHealth"): .oneByOne
            ],
            widgetPlacements: [.legacy("clipboardHistory"): AppWidgetPlacement(column: 0, row: 0)]
        )

        let added = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: preselected.visibleWidgets + [.legacy("internetHealth")],
            widgetSizes: preselected.widgetSizes,
            widgetPlacements: preselected.widgetPlacements,
            preferredWidget: .legacy("internetHealth")
        )

        XCTAssertTrue(added.visibleWidgets.contains(.legacy("internetHealth")))
        XCTAssertEqual(added.widgetSizes[.legacy("internetHealth")], .oneByOne)
        XCTAssertNotNil(added.widgetPlacements[.legacy("internetHealth")])
    }

    func testDefaultWidgetSizesFavorDashboardLayout() {
        let sizes = AppSettings.default.widgetSizes
        func size(_ name: String) -> AppWidgetSize? { sizes[.package(WidgetPackageID(rawValue: "app.macmaxxing.\(name)"))] }
        XCTAssertEqual(size("keep-awake"), .twoByThree)
        XCTAssertEqual(size("current-power"), .twoByThree)
        XCTAssertEqual(size("clipboard-history"), .threeByOne)
        XCTAssertEqual(size("screenshot-shelf"), .threeByOne)
        XCTAssertNil(size("media"), "Media lives on the second first-launch page")
    }

    func testSanitizesWidgetSizesAgainstCatalogAllowedSizes() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("powerCenter"), .legacy("appPower"), .legacy("calendar"), .legacy("clipboardHistory")],
            widgetSizes: [
                .legacy("powerCenter"): .twoByOne,
                .legacy("appPower"): .twoByOne,
                .legacy("calendar"): .fourByTwo,
                .legacy("clipboardHistory"): .twoByTwo
            ]
        )

        XCTAssertEqual(settings.widgetSizes[.legacy("powerCenter")], .twoByOne)
        XCTAssertEqual(settings.widgetSizes[.legacy("appPower")], .twoByOne)
        XCTAssertEqual(settings.widgetSizes[.legacy("calendar")], .fourByTwo)
        XCTAssertEqual(settings.widgetSizes[.legacy("clipboardHistory")], .twoByTwo)
    }

    func testFourRowCanvasKeepsRequestedLargeDashboardWidgetsWithoutOverlap() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("clipboardHistory"), .legacy("screenshots"), .legacy("nowPlaying")],
            widgetSizes: [
                .legacy("powerCenter"): .fourByTwo,
                .legacy("appPower"): .fourByTwo,
                .legacy("clipboardHistory"): .fourByTwo,
                .legacy("screenshots"): .fourByTwo,
                .legacy("nowPlaying"): .fourByTwo
            ],
            widgetPlacements: [:],
            canvasSize: WidgetCanvasSize(columns: 8, rows: 4)
        )

        XCTAssertNil(settings.widgetPlacements[.legacy("powerCenter")])
        XCTAssertNil(settings.widgetPlacements[.legacy("appPower")])
        XCTAssertEqual(Set(settings.widgetPlacements.keys), [.legacy("clipboardHistory"), .legacy("screenshots"), .legacy("nowPlaying")])
        XCTAssertTrue(settings.visibleWidgets.contains(.legacy("nowPlaying")))
        XCTAssertTrue(settings.visibleWidgets.contains(.legacy("screenshots")))
        XCTAssertFalse(settings.visibleWidgets.contains(.legacy("powerCenter")))
        XCTAssertEqual(
            Set(settings.widgetPlacements.keys),
            Set(settings.visibleWidgets.filter(WidgetCatalog.isDashboardCanvasWidget))
        )
    }

    func testSizeTallerThanCanvasFallsBackWithoutHidingWidget() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("appPower")],
            widgetSizes: [.legacy("appPower"): .fourByFour],
            widgetPlacements: [:],
            canvasSize: WidgetCanvasSize(columns: 8, rows: 3),
            preferredWidget: .legacy("appPower")
        )

        XCTAssertEqual(settings.widgetSizes[.legacy("appPower")], .twoByTwo)
        XCTAssertTrue(settings.visibleWidgets.contains(.legacy("appPower")))
        XCTAssertNotNil(settings.widgetPlacements[.legacy("appPower")])
    }

    func testPreferredWidgetIsPackedFirstWhenResolvingOverlaps() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("awakeControl"), .legacy("powerCenter"), .legacy("appPower")],
            widgetSizes: [
                .legacy("powerCenter"): .fourByTwo,
                .legacy("appPower"): .fourByTwo,
                .legacy("awakeControl"): .fourByTwo
            ],
            widgetPlacements: [:],
            canvasSize: WidgetCanvasSize(columns: 8, rows: 4),
            preferredWidget: .legacy("awakeControl")
        )

        XCTAssertTrue(settings.visibleWidgets.contains(.legacy("powerCenter")))
        XCTAssertTrue(settings.visibleWidgets.contains(.legacy("appPower")))
        XCTAssertTrue(settings.visibleWidgets.contains(.legacy("awakeControl")))
        XCTAssertEqual(settings.widgetPlacements[.legacy("awakeControl")], AppWidgetPlacement(column: 0, row: 0))
        XCTAssertEqual(settings.widgetPlacements[.legacy("powerCenter")], AppWidgetPlacement(column: 4, row: 0))
        XCTAssertEqual(settings.widgetPlacements[.legacy("appPower")], AppWidgetPlacement(column: 0, row: 2))
    }

    func testResizingWidgetDoesNotHideAnotherWidgetWhenCanvasIsFull() {
        let visibleWidgets: [DashboardWidgetID] = [.legacy("powerCenter"), .legacy("appPower"), .legacy("clipboardHistory")]
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: visibleWidgets,
            widgetSizes: [
                .legacy("powerCenter"): .fourByTwo,
                .legacy("appPower"): .twoByTwo,
                .legacy("clipboardHistory"): .fourByTwo
            ],
            widgetPlacements: [
                .legacy("powerCenter"): AppWidgetPlacement(column: 0, row: 0),
                .legacy("appPower"): AppWidgetPlacement(column: 4, row: 0),
                .legacy("clipboardHistory"): AppWidgetPlacement(column: 6, row: 0)
            ],
            canvasSize: WidgetCanvasSize(columns: 8, rows: 2),
            preferredWidget: .legacy("clipboardHistory")
        )

        XCTAssertEqual(settings.visibleWidgets, visibleWidgets)
        XCTAssertEqual(Set(settings.widgetPlacements.keys), Set(visibleWidgets))
        XCTAssertEqual(settings.widgetSizes[.legacy("powerCenter")], .fourByTwo)
        XCTAssertEqual(settings.widgetSizes[.legacy("appPower")], .twoByTwo)
        XCTAssertEqual(settings.widgetSizes[.legacy("clipboardHistory")], .twoByTwo)
    }

    func testShrinkingCanvasFitsWidgetsWithoutRemovingThemFromVisibleSettings() {
        let visibleWidgets: [DashboardWidgetID] = [.legacy("powerCenter"), .legacy("appPower"), .legacy("clipboardHistory"), .legacy("screenshots")]
        let requestedCanvasSize = WidgetCanvasSize(columns: 5, rows: 2)
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: visibleWidgets,
            widgetSizes: Dictionary(uniqueKeysWithValues: visibleWidgets.map { ($0, AppWidgetSize.fourByTwo) }),
            widgetPlacements: [:],
            canvasSize: requestedCanvasSize
        )

        XCTAssertEqual(settings.canvasSize, requestedCanvasSize)
        XCTAssertEqual(settings.visibleWidgets, visibleWidgets)
        XCTAssertEqual(Set(settings.widgetPlacements.keys), Set(visibleWidgets))
    }

    func testShrinkingCanvasKeepsEightOversizedWidgetsVisible() {
        let visibleWidgets = LegacyWidgetRawValue.all.prefix(8).map(DashboardWidgetID.legacy)
        let requestedCanvasSize = WidgetCanvasSize(columns: 5, rows: 2)
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: visibleWidgets,
            widgetSizes: Dictionary(uniqueKeysWithValues: visibleWidgets.map { ($0, AppWidgetSize.fourByTwo) }),
            widgetPlacements: [:],
            canvasSize: requestedCanvasSize
        )

        XCTAssertEqual(settings.canvasSize, requestedCanvasSize)
        XCTAssertEqual(settings.visibleWidgets, visibleWidgets)
        XCTAssertEqual(Set(settings.widgetPlacements.keys), Set(visibleWidgets))

        let occupiedArea = visibleWidgets.reduce(into: 0) { total, widget in
            let size = settings.widgetSizes[widget] ?? WidgetGridLayout.defaultSize(for: widget, packages: [:])
            let span = WidgetGridLayout.span(for: size)
            total += span.columns * span.rows
        }
        XCTAssertLessThanOrEqual(occupiedArea, requestedCanvasSize.columns * requestedCanvasSize.rows)
    }

    func testCanvasGrowsOnlyWhenMinimumWidgetSizesCannotPreserveAllVisibleWidgets() {
        let visibleWidgets = LegacyWidgetRawValue.all.map(DashboardWidgetID.legacy)
        let requestedCanvasSize = WidgetCanvasSize(columns: 5, rows: 2)
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: visibleWidgets,
            widgetSizes: Dictionary(uniqueKeysWithValues: visibleWidgets.map { ($0, AppWidgetSize.fourByTwo) }),
            widgetPlacements: [:],
            canvasSize: requestedCanvasSize
        )

        XCTAssertGreaterThan(settings.canvasSize.columns * settings.canvasSize.rows, requestedCanvasSize.columns * requestedCanvasSize.rows)
        XCTAssertEqual(settings.visibleWidgets, visibleWidgets)
        XCTAssertEqual(Set(settings.widgetPlacements.keys), Set(visibleWidgets))
    }

    func testMultipleDashboardPagesKeepIndependentWidgetLayouts() {
        let mainID = UUID()
        let emptyID = UUID()
        let pages = [
            DashboardPage(
                id: mainID,
                name: "Ana Sayfa",
                visibleWidgets: [.legacy("calendar")],
                widgetSizes: [.legacy("calendar"): .twoByOne],
                widgetPlacements: [.legacy("calendar"): AppWidgetPlacement(column: 0, row: 0)],
                canvasSize: .default
            ),
            DashboardPage(
                id: emptyID,
                name: "Odak",
                visibleWidgets: [],
                widgetSizes: [:],
                widgetPlacements: [:],
                canvasSize: WidgetCanvasSize(columns: 10, rows: 2)
            )
        ]

        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [],
            widgetSizes: [:],
            widgetPlacements: [:],
            canvasSize: WidgetCanvasSize(columns: 10, rows: 2),
            dashboardPages: pages,
            activeDashboardPageID: emptyID,
            dashboardPageTransitionAxis: .vertical
        )

        XCTAssertEqual(settings.activeDashboardPageID, emptyID)
        XCTAssertEqual(settings.dashboardPageTransitionAxis, .vertical)
        XCTAssertTrue(settings.visibleWidgets.isEmpty)
        XCTAssertEqual(settings.dashboardPages.first(where: { $0.id == mainID })?.visibleWidgets, [.legacy("calendar")])
        XCTAssertEqual(settings.dashboardPages.first(where: { $0.id == emptyID })?.canvasSize, WidgetCanvasSize(columns: 10, rows: 2))
    }
}
