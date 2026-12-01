import XCTest
@testable import MacMaxxingCore

final class WidgetCatalogIndexTests: XCTestCase {
    private let base = URL(string: "https://example.github.io/widgets/")!

    private func entry(path: String) -> WidgetCatalogEntry {
        WidgetCatalogEntry(
            id: WidgetPackageID(rawValue: "com.example.clock"), version: "1.0.0", packagePath: path,
            sha256: "00", byteCount: 1, minimumHostVersion: "1.2.0", title: "T", summary: "S", category: "c",
            systemImageName: "clock", author: WidgetPackageAuthor(name: "A"), githubLogin: "a", isOfficial: false,
            sourceURL: URL(string: "https://github.com/a/b")!, capabilities: [], networkHosts: [], releaseNotes: [:],
            previewPaths: [:], publishedAt: Date(timeIntervalSince1970: 0))
    }

    func testEntryURLResolvesUnderBase() throws {
        let url = try entry(path: "packages/com.example.clock/1.0.0.mxwidget").packageURL(base: base)
        XCTAssertEqual(url.absoluteString, "https://example.github.io/widgets/packages/com.example.clock/1.0.0.mxwidget")
    }

    func testEntryURLRejectsOtherHost() {
        XCTAssertThrowsError(try entry(path: "https://evil.example/packages/a.mxwidget").packageURL(base: base)) {
            XCTAssertEqual($0 as? CatalogError, .entryOutsideBase)
        }
        XCTAssertThrowsError(try entry(path: "//evil.example/packages/a.mxwidget").packageURL(base: base))
    }

    func testEntryURLRejectsHTTP() {
        let http = URL(string: "http://example.github.io/widgets/")!
        XCTAssertThrowsError(try entry(path: "packages/a/1.mxwidget").packageURL(base: http)) {
            XCTAssertEqual($0 as? CatalogError, .entryOutsideBase)
        }
    }

    func testEntryURLRejectsDotDot() {
        XCTAssertThrowsError(try entry(path: "packages/../secret.json").packageURL(base: base)) {
            XCTAssertEqual($0 as? CatalogError, .entryOutsideBase)
        }
    }

    func testEntryURLRejectsPathOutsidePackages() {
        XCTAssertThrowsError(try entry(path: "index.json").packageURL(base: base)) {
            XCTAssertEqual($0 as? CatalogError, .entryOutsideBase)
        }
    }

    private func list() -> WidgetRevocationList {
        let date = Date(timeIntervalSince1970: 0)
        return WidgetRevocationList(sequence: 1, generatedAt: date, keyID: "k", revoked: [
            WidgetRevocation(id: WidgetPackageID(rawValue: "com.a.all"), versions: ["*"], reason: ["en": "bad"], revokedAt: date),
            WidgetRevocation(id: WidgetPackageID(rawValue: "com.a.one"), versions: ["1.0.1"], reason: [:], revokedAt: date)
        ])
    }

    func testRevocationWildcardMatchesAnyVersion() {
        XCTAssertNotNil(list().revocation(for: WidgetPackageID(rawValue: "com.a.all"), version: "9.9.9"))
    }

    func testRevocationListedVersionMatchesOnlyThatVersion() {
        let id = WidgetPackageID(rawValue: "com.a.one")
        XCTAssertNotNil(list().revocation(for: id, version: "1.0.1"))
        XCTAssertNil(list().revocation(for: id, version: "1.0.2"))
        XCTAssertNil(list().revocation(for: WidgetPackageID(rawValue: "com.a.none"), version: "1.0.1"))
    }
}
