import Foundation
import XCTest
@testable import MacMaxxingCore

final class DashboardWidgetIDMigrationTests: LocalizedTestCase {
    private let pageID = UUID(uuidString: "00000000-0000-0000-0000-0000000000AA")!
    private let packageID = DashboardWidgetID.package(WidgetPackageID(rawValue: "community.x.y"))

    func testLegacyPageDecodesAndUnknownIDsAreDropped() throws {
        // The exact shape written before downloadable widgets: [AppWidget: …]
        // dictionaries are Swift's synthesized key/value arrays.
        let json = """
        {
          "id": "\(pageID.uuidString)",
          "name": "Ana Sayfa",
          "visibleWidgets": ["systemHealth", "bogus"],
          "widgetSizes": ["systemHealth", "2x2", "bogus", "3x2"],
          "widgetPlacements": ["systemHealth", {"column": 1, "row": 0}, "bogus", {"column": 4, "row": 0}],
          "canvasSize": "8x3"
        }
        """

        let page = try JSONDecoder().decode(DashboardPage.self, from: Data(json.utf8))

        XCTAssertEqual(page.visibleWidgets, [.legacy("systemHealth")])
        XCTAssertEqual(page.widgetSizes, [.legacy("systemHealth"): .twoByTwo])
        XCTAssertEqual(page.widgetPlacements, [.legacy("systemHealth"): AppWidgetPlacement(column: 1, row: 0)])
        XCTAssertEqual(page.canvasSize, WidgetCanvasSize(columns: 8, rows: 3))
    }

    func testCurrentFormatDropsUnknownIDsWithoutThrowing() throws {
        let json = """
        {
          "id": "\(pageID.uuidString)",
          "name": "Sayfa",
          "visibleWidgets": ["builtin:calendar", "builtin:removedWidget", "package:", "package:app.x"],
          "widgetSizes": {"builtin:calendar": "3x2", "builtin:removedWidget": "2x2", "package:app.x": "2x3"},
          "widgetPlacements": {"builtin:calendar": {"column": 0, "row": 0}, "package:app.x": {"column": 3, "row": 0}},
          "canvasSize": "8x3"
        }
        """

        let page = try JSONDecoder().decode(DashboardPage.self, from: Data(json.utf8))
        let package = DashboardWidgetID.package(WidgetPackageID(rawValue: "app.x"))

        XCTAssertEqual(page.visibleWidgets, [.legacy("calendar"), package])
        XCTAssertEqual(page.widgetSizes, [.legacy("calendar"): .threeByTwo, package: .twoByThree])
        XCTAssertEqual(page.widgetPlacements[package], AppWidgetPlacement(column: 3, row: 0))
    }

    func testPageRoundTripsWithPackageIDs() throws {
        let page = DashboardPage(
            id: pageID,
            name: "Sayfa",
            nameKind: .numbered(2),
            visibleWidgets: [.legacy("calendar"), packageID],
            widgetSizes: [.legacy("calendar"): .threeByTwo, packageID: .twoByFour],
            widgetPlacements: [
                .legacy("calendar"): AppWidgetPlacement(column: 0, row: 0),
                packageID: AppWidgetPlacement(column: 3, row: 0)
            ],
            canvasSize: WidgetCanvasSize(columns: 8, rows: 4)
        )

        let data = try JSONEncoder().encode(page)
        let decoded = try JSONDecoder().decode(DashboardPage.self, from: data)

        XCTAssertEqual(decoded, page)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        let sizes = try XCTUnwrap(object["widgetSizes"] as? [String: String])
        XCTAssertEqual(sizes["package:community.x.y"], "2x4")
        XCTAssertEqual(sizes["builtin:calendar"], "3x2")
    }

    func testLegacyRepresentationContainsOnlyBuiltInWidgetsInOldShape() throws {
        let page = DashboardPage(
            id: pageID,
            name: "Sayfa",
            visibleWidgets: [.legacy("calendar"), packageID],
            widgetSizes: [.legacy("calendar"): .threeByTwo, packageID: .twoByFour],
            widgetPlacements: [
                .legacy("calendar"): AppWidgetPlacement(column: 0, row: 0),
                packageID: AppWidgetPlacement(column: 3, row: 0)
            ],
            canvasSize: .default
        )

        let data = try JSONEncoder().encode(page.legacyBuiltInRepresentation)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])

        XCTAssertEqual(object["visibleWidgets"] as? [String], ["calendar"])
        XCTAssertEqual(object["widgetSizes"] as? [String], ["calendar", "3x2"])
        let placements = try XCTUnwrap(object["widgetPlacements"] as? [Any])
        XCTAssertEqual(placements.count, 2)
        XCTAssertEqual(placements.first as? String, "calendar")
    }

    func testDefaultSizeForUnknownPackageIsTwoByTwo() {
        let known = WidgetPackageID(rawValue: "app.known")
        let packages = [
            known: WidgetPackagePresentation(
                title: "Known",
                summary: "",
                category: "test",
                systemImageName: "square",
                defaultSize: .twoByThree,
                allowedSizes: [.twoByThree, .twoByFour]
            )
        ]

        XCTAssertEqual(WidgetGridLayout.defaultSize(for: .package(WidgetPackageID(rawValue: "app.unknown")), packages: packages), .twoByTwo)
        XCTAssertEqual(WidgetGridLayout.defaultSize(for: .package(known), packages: packages), .twoByThree)
        XCTAssertEqual(WidgetGridLayout.defaultSize(for: .legacy("calendar"), packages: packages), .twoByTwo)
    }

    func testMovingPackageWidgetRelocatesBuiltInNeighbor() {
        let sizes: [DashboardWidgetID: AppWidgetSize] = [
            .legacy("clipboardHistory"): .twoByOne,
            packageID: .twoByOne,
            .legacy("calendar"): .twoByOne
        ]
        let original: [DashboardWidgetID: AppWidgetPlacement] = [
            .legacy("clipboardHistory"): AppWidgetPlacement(column: 0, row: 0),
            packageID: AppWidgetPlacement(column: 2, row: 0),
            .legacy("calendar"): AppWidgetPlacement(column: 4, row: 0)
        ]

        let placements = WidgetGridLayout.placementsByMovingWidget(
            packageID,
            to: AppWidgetPlacement(column: 4, row: 0),
            visibleWidgets: [.legacy("clipboardHistory"), packageID, .legacy("calendar")],
            widgetSizes: sizes,
            currentPlacements: original,
            canvasSize: WidgetCanvasSize(columns: 6, rows: 1)
        )

        XCTAssertEqual(placements[.legacy("clipboardHistory")], original[.legacy("clipboardHistory")])
        XCTAssertEqual(placements[packageID], AppWidgetPlacement(column: 4, row: 0))
        XCTAssertEqual(placements[.legacy("calendar")], AppWidgetPlacement(column: 2, row: 0))
    }

    func testSanitizationKeepsPackageWidgetsBesideBuiltIns() {
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: [.legacy("calendar"), packageID, packageID],
            widgetSizes: [.legacy("calendar"): .threeByTwo, packageID: .twoByThree],
            widgetPlacements: [
                .legacy("calendar"): AppWidgetPlacement(column: 0, row: 0),
                packageID: AppWidgetPlacement(column: 3, row: 0)
            ],
            widgetPreferences: [packageID: WidgetPreferences(refreshIntervalSeconds: 30)],
            packageWidgetSettings: ["k": ["city": .string("İzmir")]],
            canvasSize: .default
        )

        XCTAssertEqual(settings.visibleWidgets.filter { $0 == packageID }.count, 1)
        XCTAssertEqual(settings.widgetSizes[packageID], .twoByThree)
        XCTAssertEqual(settings.widgetPlacements[packageID], AppWidgetPlacement(column: 3, row: 0))
        XCTAssertEqual(settings.widgetPreferences[packageID]?.refreshIntervalSeconds, 30)
        XCTAssertEqual(settings.packageWidgetSettings["k"]?["city"], .string("İzmir"))
        XCTAssertEqual(settings.dashboardPages.first?.visibleWidgets, settings.visibleWidgets)
    }

    func testLegacyRawValueHelperDistinguishesPackages() {
        XCTAssertEqual(DashboardWidgetID.legacy("calendar").legacyRawValue, "calendar")
        XCTAssertNil(packageID.legacyRawValue)
        XCTAssertNil(DashboardWidgetID.legacy("calendar").packageID)
        XCTAssertEqual(packageID.packageID?.rawValue, "community.x.y")
    }

    func testStoredValuesKeepLegacyAndPackageIDsApart() {
        XCTAssertEqual(DashboardWidgetID.legacy("calendar").storedValue, "builtin:calendar")
        XCTAssertEqual(DashboardWidgetID(storedValue: "builtin:calendar"), .legacy("calendar"))
        XCTAssertEqual(DashboardWidgetID(storedValue: "calendar"), .legacy("calendar"), "pre-package layouts stored bare raw values")
        XCTAssertNil(DashboardWidgetID(storedValue: "builtin:notAWidget"))
        XCTAssertNil(DashboardWidgetID(storedValue: "notAWidget"))
    }

    func testLegacyRepresentationEncodesIdenticallyForEqualPages() throws {
        let widgets: [String] = ["calendar", "reminders", "mirror", "systemControls", "nowPlaying", "clipboardHistory"]
        func page(_ order: [String]) -> DashboardPage {
            var sizes: [DashboardWidgetID: AppWidgetSize] = [:]
            var placements: [DashboardWidgetID: AppWidgetPlacement] = [:]
            for (index, widget) in order.enumerated() {
                sizes[.legacy(widget)] = .twoByTwo
                placements[.legacy(widget)] = AppWidgetPlacement(column: index, row: 0)
            }
            return DashboardPage(
                id: UUID(uuidString: "00000000-0000-0000-0000-000000000009")!,
                name: "A",
                visibleWidgets: widgets.map(DashboardWidgetID.legacy),
                widgetSizes: sizes,
                widgetPlacements: placements.mapValues { _ in AppWidgetPlacement(column: 0, row: 0) },
                canvasSize: .default
            )
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let first = try encoder.encode(page(widgets).legacyBuiltInRepresentation)
        for _ in 0..<10 {
            let shuffled = try encoder.encode(page(widgets.shuffled()).legacyBuiltInRepresentation)
            XCTAssertEqual(first, shuffled, "Equal pages must encode to identical bytes so saves are not rewritten")
        }
    }
}
