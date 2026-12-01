import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class PercentAndGaugeRenderingTests: LocalizedTestCase {
    override func tearDown() {
        L10n.setLanguageOverride(nil)
        super.tearDown()
    }

    func testSystemHealthMetricsUseStructuredValuesNotDisplayText() {
        func value(_ row: OfficialWidgetRow) -> JSONValue? {
            let snapshot = OfficialWidgetSnapshot(primaryText: "", rows: [row])
            return SystemHealthCapability.value(for: snapshot, history: [])[row.id]?["value"]
        }
        for (language, text) in [("en", "67%"), ("de", "67 %"), ("ja", "67%"), ("tr", "%67")] {
            L10n.setLanguageOverride(language)
            XCTAssertEqual(value(OfficialWidgetRow(id: "cpu", title: "CPU", value: text, utilizationPercent: 67)), .number(67), language)
        }
        XCTAssertNil(value(OfficialWidgetRow(id: "cpu", title: "CPU", value: "%67")))
        XCTAssertEqual(value(OfficialWidgetRow(id: "disk", title: "Disk", value: "x", utilizationPercent: 140)), .number(100))
    }

}
