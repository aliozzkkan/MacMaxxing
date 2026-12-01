import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class WidgetReportURLTests: XCTestCase {
    func testReportURLCarriesOnlyIDAndVersion() throws {
        let url = WidgetReportURL.make(id: WidgetPackageID(rawValue: "com.example.widget"), version: "1.2.3")
        let components = try XCTUnwrap(URLComponents(url: url, resolvingAgainstBaseURL: false))
        XCTAssertEqual(components.host, "github.com")
        XCTAssertEqual(components.path, "/aliozzkkan/macmaxxing-widgets/issues/new")
        let items = Dictionary(uniqueKeysWithValues: (components.queryItems ?? []).map { ($0.name, $0.value) })
        XCTAssertEqual(Set(items.keys), ["template", "package", "version"])
        XCTAssertEqual(items["template"], "report.yml")
        XCTAssertEqual(items["package"], "com.example.widget")
        XCTAssertEqual(items["version"], "1.2.3")
    }
}
