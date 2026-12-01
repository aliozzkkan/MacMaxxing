import XCTest
@testable import MacMaxxingCore

final class DashboardLayoutTemplateTests: LocalizedTestCase {
    func testEveryCanvasOffersMultipleCompleteTemplates() {
        for canvasSize in WidgetCanvasSize.allowed {
            let templates = DashboardLayoutTemplateCatalog.templates(for: canvasSize)
            XCTAssertGreaterThanOrEqual(templates.count, 2, canvasSize.rawValue)

            for template in templates {
                var occupied: Set<WidgetGridCell> = []
                for slot in template.slots {
                    let span = WidgetGridLayout.span(for: slot.size)
                    XCTAssertTrue(WidgetGridLayout.isValid(
                        slot.placement,
                        span: span,
                        occupied: occupied,
                        canvasSize: canvasSize
                    ), "\(template.id) contains an invalid slot")
                    occupied.formUnion(WidgetGridLayout.cells(placement: slot.placement, span: span))
                }
                XCTAssertEqual(occupied.count, canvasSize.columns * canvasSize.rows, template.id)
            }
        }
    }

    func testSixteenByFourIncludesRequestedLargeAndShowcaseTemplates() throws {
        let canvasSize = WidgetCanvasSize(columns: 16, rows: 4)
        let templates = DashboardLayoutTemplateCatalog.templates(for: canvasSize)
        let large = try XCTUnwrap(templates.first { $0.id == "16x4-large" })
        let showcase = try XCTUnwrap(templates.first { $0.id == "16x4-showcase" })

        XCTAssertEqual(large.slots.count, 4)
        XCTAssertTrue(large.slots.allSatisfy { $0.size == .fourByFour })
        XCTAssertEqual(showcase.slots.filter { $0.size == .fourByThree }.count, 4)
        XCTAssertEqual(showcase.slots.filter { $0.size == .fourByOne }.count, 4)
    }

    func testSelectedTemplateLocksWidgetSizesAndPlacementsToSlots() throws {
        let template = try XCTUnwrap(DashboardLayoutTemplateCatalog.template(id: "16x4-large"))
        let widgets: [DashboardWidgetID] = [.legacy("calendar"), .legacy("nowPlaying"), .legacy("systemHealth"), .legacy("screenshots")]
        let settings = AppSettings.sanitized(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: widgets,
            widgetSizes: Dictionary(uniqueKeysWithValues: widgets.map { ($0, .oneByOne) }),
            widgetPlacements: [:],
            canvasSize: template.canvasSize,
            dashboardTemplateID: template.id
        )

        XCTAssertEqual(settings.dashboardTemplateID, template.id)
        XCTAssertEqual(settings.visibleWidgets, widgets)
        for (widget, slot) in zip(widgets, template.slots) {
            XCTAssertEqual(settings.widgetSizes[widget], slot.size)
            XCTAssertEqual(settings.widgetPlacements[widget], slot.placement)
        }
    }
}
