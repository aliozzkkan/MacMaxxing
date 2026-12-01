import Foundation
import XCTest
@testable import MacMaxxingCore

final class LanguageAndPageNameTests: LocalizedTestCase {
    override func tearDown() {
        L10n.setLanguageOverride(nil)
        super.tearDown()
    }

    func testLiveLanguageOverrideAndSystemFallback() {
        L10n.setLanguageOverride("en")
        XCTAssertEqual(L10n.text(.settingsTitle), "Settings")
        XCTAssertEqual(L10n.tr("Açık tema"), "Light")
        L10n.setLanguageOverride("tr")
        XCTAssertEqual(L10n.text(.settingsTitle), "Ayarlar")
        L10n.setLanguageOverride("invalid")
        XCTAssertNil(L10n.languageOverride)
        XCTAssertEqual(L10n.text(.settingsTitle), "Ayarlar")
    }

    func testGeneratedNamesFollowLanguageAndCustomNamesSurviveRoundTrip() throws {
        var home = AppSettings.default.dashboardPages[0]
        home.nameKind = .home
        var numbered = home
        numbered.nameKind = .numbered(2)
        var custom = home
        custom.name = "Ana Sayfa"
        custom.nameKind = .custom
        let pages = try JSONDecoder().decode([DashboardPage].self, from: JSONEncoder().encode([home, numbered, custom]))
        L10n.setLanguageOverride("en")
        XCTAssertEqual(pages.map(\.displayName), ["Home", "Page 2", "Ana Sayfa"])
        L10n.setLanguageOverride("tr")
        XCTAssertEqual(pages.map(\.displayName), ["Ana Sayfa", "Sayfa 2", "Ana Sayfa"])
    }

    func testLegacyDefaultMigratesWithoutChangingCustomNamesOrLayout() throws {
        for (name, expected) in [("Ana Sayfa", "Home"), ("Çalışma alanım", "Çalışma alanım")] {
            var page = AppSettings.default.dashboardPages[0]
            page.name = name
            var json = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(page)) as? [String: Any])
            json.removeValue(forKey: "nameKind")
            let decoded = try JSONDecoder().decode(DashboardPage.self, from: JSONSerialization.data(withJSONObject: json))
            L10n.setLanguageOverride("en")
            XCTAssertEqual(decoded.displayName, expected)
            XCTAssertEqual(decoded.id, page.id)
            XCTAssertEqual(decoded.visibleWidgets, page.visibleWidgets)
            XCTAssertEqual(decoded.widgetPlacements, page.widgetPlacements)
        }
    }

    func testSanitizingPreservesNameOriginForActiveAndInactivePages() {
        let settings = AppSettings.default
        var second = DashboardPage(name: "Sayfa 2", nameKind: .numbered(2), visibleWidgets: [],
                                   widgetSizes: [:], widgetPlacements: [:], canvasSize: settings.canvasSize)
        let result = AppSettings.sanitized(refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .system, dashboardPages: settings.dashboardPages + [second])
        XCTAssertEqual(result.dashboardPages.map(\.nameKind), [.home, .numbered(2)])
        second.nameKind = .custom
        second.name = "Benim sayfam"
        let active = AppSettings.sanitized(refreshIntervalSeconds: 10, showsTopBarHandle: true, theme: .system, dashboardPages: settings.dashboardPages + [second], activeDashboardPageID: second.id)
        XCTAssertEqual(active.dashboardPages.last?.displayName, "Benim sayfam")
    }
}
