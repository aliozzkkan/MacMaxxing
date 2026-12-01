import XCTest
@testable import MacMaxxingCore

final class WidgetCatalogTests: LocalizedTestCase {
    private let packageID = WidgetPackageID(rawValue: "test.sized")

    private func presentation(allowedSizes: [AppWidgetSize]) -> WidgetPackagePresentation {
        WidgetPackagePresentation(
            title: "Sized",
            summary: "",
            category: "Tools",
            systemImageName: "square",
            defaultSize: .twoByTwo,
            allowedSizes: allowedSizes
        )
    }

    func testFirstLaunchHomePageIsTheSevenBundledPackages() {
        let ids = AppSettings.defaultVisibleWidgets.compactMap(\.packageID).map(\.rawValue)
        // The seventh bundled package (Media) lives on the second first-launch page.
        XCTAssertEqual(ids.count, 6)
        XCTAssertTrue(ids.allSatisfy { $0.hasPrefix(WidgetPackageID.officialPrefix) })
        XCTAssertEqual(Set(AppSettings.defaultWidgetSizes.keys), Set(AppSettings.defaultVisibleWidgets))
        XCTAssertEqual(Set(AppSettings.defaultWidgetPlacements.keys), Set(AppSettings.defaultVisibleWidgets))
    }

    func testDashboardCanvasWidgetsIncludeEveryPackage() {
        XCTAssertTrue(WidgetCatalog.isDashboardCanvasWidget(.package(packageID)))
    }

    func testWidgetSizesUseCellBasedRawValues() {
        XCTAssertEqual(AppWidgetSize.oneByOne.rawValue, "1x1")
        XCTAssertEqual(AppWidgetSize.twoByOne.rawValue, "2x1")
        XCTAssertEqual(AppWidgetSize.threeByOne.rawValue, "3x1")
        XCTAssertEqual(AppWidgetSize.fourByOne.rawValue, "4x1")
        XCTAssertEqual(AppWidgetSize.twoByTwo.rawValue, "2x2")
        XCTAssertEqual(AppWidgetSize.threeByTwo.rawValue, "3x2")
        XCTAssertEqual(AppWidgetSize.fourByTwo.rawValue, "4x2")
        XCTAssertEqual(AppWidgetSize.twoByThree.rawValue, "2x3")
        XCTAssertEqual(AppWidgetSize.threeByThree.rawValue, "3x3")
        XCTAssertEqual(AppWidgetSize.fourByThree.rawValue, "4x3")
        XCTAssertEqual(AppWidgetSize.twoByFour.rawValue, "2x4")
        XCTAssertEqual(AppWidgetSize.fourByFour.rawValue, "4x4")
        XCTAssertEqual(AppWidgetSize.eightByFour.rawValue, "8x4")
    }

    func testWidgetSizesDecodeLegacyNames() {
        XCTAssertEqual(AppWidgetSize(storedRawValue: "small"), .twoByOne)
        XCTAssertEqual(AppWidgetSize(storedRawValue: "medium"), .threeByOne)
        XCTAssertEqual(AppWidgetSize(storedRawValue: "wide"), .fourByOne)
        XCTAssertEqual(AppWidgetSize(storedRawValue: "vertical"), .twoByTwo)
        XCTAssertEqual(AppWidgetSize(storedRawValue: "square"), .threeByTwo)
        XCTAssertEqual(AppWidgetSize(storedRawValue: "large"), .fourByTwo)
        XCTAssertEqual(AppWidgetSize(storedRawValue: "4x2"), .fourByTwo)
        XCTAssertEqual(AppWidgetSize(storedRawValue: "2x3"), .twoByThree)
        XCTAssertEqual(AppWidgetSize(storedRawValue: "3x3"), .threeByThree)
        XCTAssertEqual(AppWidgetSize(storedRawValue: "4x3"), .fourByThree)
        XCTAssertEqual(AppWidgetSize(storedRawValue: "2x4"), .twoByFour)
        XCTAssertEqual(AppWidgetSize(storedRawValue: "4x4"), .fourByFour)
        XCTAssertEqual(AppWidgetSize(storedRawValue: "8x4"), .eightByFour)
        XCTAssertNil(AppWidgetSize(storedRawValue: "bad"))
    }

    func testUnknownPackageAcceptsEverySharedSizeButNotEightByFour() {
        let sizes = WidgetCatalog.allowedSizes(for: .package(packageID))
        XCTAssertEqual(sizes, WidgetCatalog.allWidgetSizes)
        XCTAssertFalse(sizes.contains(.eightByFour))
    }

    func testPackageDeclaresItsOwnSizesIncludingEightByFour() {
        let declared: [AppWidgetSize] = [.twoByTwo, .fourByThree, .eightByFour]
        let packages = [packageID: presentation(allowedSizes: declared)]

        XCTAssertEqual(
            WidgetCatalog.allowedSizes(for: .package(packageID), packages: packages),
            [.twoByTwo, .fourByThree, .eightByFour]
        )
    }

    func testEightByFourNeedsAFourRowCanvas() {
        let packages = [packageID: presentation(allowedSizes: [.threeByTwo, .eightByFour])]

        let fourRows = WidgetCatalog.allowedSizes(
            for: .package(packageID), canvasSize: WidgetCanvasSize(columns: 8, rows: 4), packages: packages
        )
        let threeRows = WidgetCatalog.allowedSizes(
            for: .package(packageID), canvasSize: WidgetCanvasSize(columns: 8, rows: 3), packages: packages
        )

        XCTAssertEqual(fourRows.last, .eightByFour)
        XCTAssertFalse(threeRows.contains(.eightByFour))
        XCTAssertTrue(threeRows.contains(.threeByTwo))
    }

    func testSizesTallerThanTheCanvasAreHidden() {
        let threeRows = WidgetCatalog.allowedSizes(
            for: .package(packageID), canvasSize: WidgetCanvasSize(columns: 8, rows: 3)
        )
        let twoRows = WidgetCatalog.allowedSizes(
            for: .package(packageID), canvasSize: WidgetCanvasSize(columns: 8, rows: 2)
        )

        XCTAssertEqual(
            threeRows,
            [.oneByOne, .twoByOne, .threeByOne, .fourByOne, .twoByTwo, .threeByTwo, .fourByTwo, .twoByThree, .threeByThree, .fourByThree]
        )
        XCTAssertEqual(
            twoRows,
            [.oneByOne, .twoByOne, .threeByOne, .fourByOne, .twoByTwo, .threeByTwo, .fourByTwo]
        )
    }

    func testCanvasSmallerThanEveryDeclaredSizeStillOffersASize() {
        let packages = [packageID: presentation(allowedSizes: [.fourByFour])]
        let sizes = WidgetCatalog.allowedSizes(
            for: .package(packageID), canvasSize: WidgetCanvasSize(columns: 8, rows: 2), packages: packages
        )

        XCTAssertFalse(sizes.isEmpty)
        XCTAssertFalse(sizes.contains(.fourByFour))
    }

    func testPastePrimaryActionsHaveTitles() {
        XCTAssertFalse(WidgetContextMenuAction.paste.title.isEmpty)
        XCTAssertFalse(WidgetContextMenuAction.settings.title.isEmpty)
        XCTAssertFalse(WidgetContextMenuAction.details.title.isEmpty)
    }
}
