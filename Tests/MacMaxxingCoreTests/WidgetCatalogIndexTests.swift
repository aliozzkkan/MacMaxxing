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

    // MARK: localizedText

    /// An entry as indexes written before `localizedText` carry it.
    private let legacyEntryJSON = """
    {"author":{"name":"A"},"byteCount":1,"capabilities":[],"category":"c","githubLogin":"a",\
    "id":"com.example.clock","isOfficial":false,"minimumHostVersion":"1.2.0","networkHosts":[],\
    "packagePath":"packages/com.example.clock/1.0.0.mxwidget","previewPaths":{},\
    "publishedAt":"1970-01-01T00:00:00Z","releaseNotes":{},"sha256":"00",\
    "sourceURL":"https://github.com/a/b","summary":"S","systemImageName":"clock","title":"T","version":"1.0.0"}
    """

    func testEntryWithoutLocalizedTextDecodesFromAnOlderIndex() throws {
        let decoded = try CatalogCoding.decoder.decode(WidgetCatalogEntry.self, from: Data(legacyEntryJSON.utf8))
        XCTAssertNil(decoded.localizedText)
        XCTAssertEqual(decoded, entry(path: "packages/com.example.clock/1.0.0.mxwidget"))
    }

    func testEntryWithoutLocalizedTextEncodesWithoutTheKey() throws {
        let data = try CatalogCoding.encoder.encode(entry(path: "packages/com.example.clock/1.0.0.mxwidget"))
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertNil(object["localizedText"], "an entry without translations keeps the bytes an older builder wrote")
        XCTAssertEqual(data, try CatalogCoding.encoder.encode(
            CatalogCoding.decoder.decode(WidgetCatalogEntry.self, from: Data(legacyEntryJSON.utf8))
        ))
    }

    func testLocalizedTextRoundTrips() throws {
        let plain = entry(path: "packages/com.example.clock/1.0.0.mxwidget")
        let translated = WidgetCatalogEntry(
            id: plain.id, version: plain.version, packagePath: plain.packagePath, sha256: plain.sha256,
            byteCount: plain.byteCount, minimumHostVersion: plain.minimumHostVersion, title: plain.title,
            summary: plain.summary, category: plain.category, systemImageName: plain.systemImageName,
            author: plain.author, githubLogin: plain.githubLogin, isOfficial: plain.isOfficial,
            sourceURL: plain.sourceURL, capabilities: plain.capabilities, networkHosts: plain.networkHosts,
            releaseNotes: plain.releaseNotes, previewPaths: plain.previewPaths, publishedAt: plain.publishedAt,
            localizedText: [
                "tr": WidgetCatalogLocalizedText(title: "Saat", summary: "Saati gösterir."),
                "de": WidgetCatalogLocalizedText(title: "Uhr", summary: nil)
            ]
        )
        let data = try CatalogCoding.encoder.encode(translated)
        XCTAssertEqual(try CatalogCoding.decoder.decode(WidgetCatalogEntry.self, from: data), translated)

        // An older app's entry type has no `localizedText`; its synthesized decoder ignores the key.
        struct OlderEntry: Decodable { let id: WidgetPackageID; let title: String; let summary: String }
        let older = try CatalogCoding.decoder.decode(OlderEntry.self, from: data)
        XCTAssertEqual(older.title, "T")
    }
}
