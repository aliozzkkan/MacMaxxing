import CryptoKit
import MacMaxxingCore
import XCTest
@testable import MacMaxxingWidgetTooling

final class CatalogSiteBuilderTests: LocalizedTestCase {
    private let base = URL(string: "https://example.github.io/widgets/")!
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func registry(official: Bool = false, owner: String = "alice") -> [String: WidgetRegistryEntry] {
        ["community.example.clock": WidgetRegistryEntry(owner: owner, official: official, bundled: false)]
    }

    private func makePackages(_ edit: (URL) throws -> Void = { _ in }) throws -> URL {
        let root = ToolingFixture.temporaryDirectory()
        _ = try ToolingFixture.copy(to: root, name: "clock", edit)
        return root
    }

    private func build(
        packages: URL, registry: [String: WidgetRegistryEntry]? = nil, previous: URL? = nil,
        key: Curve25519.Signing.PrivateKey, now: Date? = nil
    ) throws -> URL {
        try CatalogSiteBuilder.build(
            packagesDirectory: packages, registry: registry ?? self.registry(), previousSite: previous,
            baseURL: base, signingKey: key, now: now ?? self.now
        )
    }

    private func index(of site: URL) throws -> WidgetCatalogIndex {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(WidgetCatalogIndex.self, from: Data(contentsOf: site.appendingPathComponent("index.json")))
    }

    func testSiteBuilderIsDeterministicForSameInputsAndClock() throws {
        let key = Curve25519.Signing.PrivateKey()
        let packages = try makePackages()
        let first = try build(packages: packages, key: key)
        let second = try build(packages: packages, key: key)
        for file in ["index.json", "packages/community.example.clock/1.0.0.mxwidget"] {
            XCTAssertEqual(
                try Data(contentsOf: first.appendingPathComponent(file)),
                try Data(contentsOf: second.appendingPathComponent(file)),
                file
            )
        }
        // CryptoKit's Ed25519 signatures are randomized, so the .sig bytes legitimately differ between
        // builds; what must hold is that each one verifies against the same index bytes.
        for site in [first, second] {
            let payload = try Data(contentsOf: site.appendingPathComponent("index.json"))
            let encoded = try String(contentsOf: site.appendingPathComponent("index.json.sig"), encoding: .utf8)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            let signature = try XCTUnwrap(Data(base64Encoded: encoded))
            XCTAssertTrue(CatalogSignature.verify(payload, signature: signature, publicKey: key.publicKey.rawRepresentation))
        }
    }

    func testSiteBuilderIncrementsSequence() throws {
        let key = Curve25519.Signing.PrivateKey()
        let packages = try makePackages()
        let first = try build(packages: packages, key: key)
        XCTAssertEqual(try index(of: first).sequence, 1)
        let second = try build(packages: packages, previous: first, key: key)
        XCTAssertEqual(try index(of: second).sequence, 2)
    }

    func testSiteBuilderRejectsChangedBytesForPublishedVersion() throws {
        let key = Curve25519.Signing.PrivateKey()
        let first = try build(packages: try makePackages(), key: key)
        let changed = try makePackages { directory in
            try ToolingFixture.editManifest(directory) { object in
                var presentation = object["presentation"] as? [String: Any] ?? [:]
                presentation["title"] = "Başka"
                object["presentation"] = presentation
            }
        }
        XCTAssertThrowsError(try build(packages: changed, previous: first, key: key)) { error in
            XCTAssertEqual(
                error as? CatalogSiteError,
                .publishedVersionChanged(id: "community.example.clock", version: "1.0.0")
            )
        }
    }

    func testSiteBuilderKeepsAllPublishedVersionFiles() throws {
        let key = Curve25519.Signing.PrivateKey()
        let first = try build(packages: try makePackages(), key: key)
        let newer = try makePackages { try ToolingFixture.editManifest($0) { $0["version"] = "1.1.0" } }
        let second = try build(packages: newer, previous: first, key: key)
        let fileManager = FileManager.default
        XCTAssertTrue(fileManager.fileExists(atPath: second.appendingPathComponent("packages/community.example.clock/1.0.0.mxwidget").path))
        XCTAssertTrue(fileManager.fileExists(atPath: second.appendingPathComponent("packages/community.example.clock/1.1.0.mxwidget").path))
        XCTAssertEqual(try index(of: second).packages.map(\.version), ["1.1.0"])
    }

    func testSiteBuilderMarksOfficialOnlyWhenRegistryAndPrefixAgree() throws {
        let key = Curve25519.Signing.PrivateKey()
        // Registry says official but the id lacks the official prefix.
        let notPrefixed = try build(packages: try makePackages(), registry: registry(official: true), key: key)
        XCTAssertFalse(try index(of: notPrefixed).packages[0].isOfficial)

        // Prefix matches but the registry does not say official.
        let id = "app.macmaxxing.clock"
        let packages = try makePackages { try ToolingFixture.editManifest($0) { $0["id"] = id } }
        let notRegistered = try build(
            packages: packages, registry: [id: WidgetRegistryEntry(owner: "aliozzkkan", official: false, bundled: false)], key: key
        )
        XCTAssertFalse(try index(of: notRegistered).packages[0].isOfficial)

        let both = try build(
            packages: packages, registry: [id: WidgetRegistryEntry(owner: "aliozzkkan", official: true, bundled: true)], key: key
        )
        XCTAssertTrue(try index(of: both).packages[0].isOfficial)
    }

    func testSiteIndexVerifiesWithCatalogVerifier() throws {
        let key = Curve25519.Signing.PrivateKey()
        let site = try build(packages: try makePackages(), key: key)
        let publicKey = key.publicKey.rawRepresentation
        let verifier = CatalogVerifier(trusted: [CatalogTrust.keyID(for: publicKey): publicKey], lastSequence: 0)
        let verified = try verifier.verifiedIndex(
            data: Data(contentsOf: site.appendingPathComponent("index.json")),
            signatureBase64: Data(contentsOf: site.appendingPathComponent("index.json.sig"))
        )
        let entry = try XCTUnwrap(verified.packages.first)
        XCTAssertEqual(entry.githubLogin, "alice")
        XCTAssertEqual(entry.releaseNotes["tr"]?.isEmpty, false)
        XCTAssertEqual(entry.sha256.count, 64)
        let bytes = try Data(contentsOf: site.appendingPathComponent(entry.packagePath))
        XCTAssertEqual(bytes.count, entry.byteCount)
        XCTAssertEqual(WidgetValidationPipeline.sha256Hex(bytes), entry.sha256)
    }

    func testRevocationsAreSignedAndVerify() throws {
        let key = Curve25519.Signing.PrivateKey()
        let root = ToolingFixture.temporaryDirectory()
        let source = root.appendingPathComponent("revoked-source.json")
        try """
        {"sequence": 3, "revoked": [{"id": "community.example.clock", "versions": ["*"], "reason": {"en": "bad"}, "revokedAt": "2026-10-26T10:00:00Z"}]}
        """.write(to: source, atomically: true, encoding: .utf8)
        let out = try CatalogSiteBuilder.buildRevocations(
            source: source, signingKey: key, now: now, outputDirectory: root.appendingPathComponent("out")
        )
        let publicKey = key.publicKey.rawRepresentation
        let verifier = CatalogVerifier(trusted: [CatalogTrust.keyID(for: publicKey): publicKey], lastSequence: 0)
        let list = try verifier.verifiedRevocations(
            data: Data(contentsOf: out.appendingPathComponent("revoked.json")),
            signatureBase64: Data(contentsOf: out.appendingPathComponent("revoked.json.sig"))
        )
        XCTAssertEqual(list.sequence, 3)
        XCTAssertNotNil(list.revocation(for: WidgetPackageID(rawValue: "community.example.clock"), version: "1.0.0"))
    }

    // MARK: localizedText

    func testSiteIndexCarriesThePackageTitleAndSummaryTranslations() throws {
        let key = Curve25519.Signing.PrivateKey()
        let packages = try makePackages { directory in
            let locales = directory.appendingPathComponent("locales")
            try #"{ "widget.title": "Uhr", "widget.summary": "  " }"#
                .write(to: locales.appendingPathComponent("de.json"), atomically: true, encoding: .utf8)
            try #"{ "other.key": "x" }"#
                .write(to: locales.appendingPathComponent("fr.json"), atomically: true, encoding: .utf8)
        }
        let site = try build(packages: packages, key: key)
        let publicKey = key.publicKey.rawRepresentation
        let verifier = CatalogVerifier(trusted: [CatalogTrust.keyID(for: publicKey): publicKey], lastSequence: 0)
        let verified = try verifier.verifiedIndex(
            data: Data(contentsOf: site.appendingPathComponent("index.json")),
            signatureBase64: Data(contentsOf: site.appendingPathComponent("index.json.sig"))
        )
        let text = try XCTUnwrap(verified.packages.first?.localizedText)
        XCTAssertEqual(text["en"], WidgetCatalogLocalizedText(title: "Clock", summary: "Shows the time."))
        XCTAssertEqual(text["tr"], WidgetCatalogLocalizedText(title: "Saat", summary: "Saati gösterir."))
        XCTAssertEqual(text["de"], WidgetCatalogLocalizedText(title: "Uhr", summary: nil), "a blank value is left out")
        XCTAssertNil(text["fr"], "a language that translates neither key is skipped")
    }

    func testSiteIndexOmitsLocalizedTextWhenThePackageTranslatesNothing() throws {
        let packages = try makePackages { directory in
            let locales = directory.appendingPathComponent("locales")
            for language in ["en", "tr"] {
                try #"{ "other.key": "x" }"#
                    .write(to: locales.appendingPathComponent("\(language).json"), atomically: true, encoding: .utf8)
            }
        }
        let site = try build(packages: packages, key: Curve25519.Signing.PrivateKey())
        let raw = try String(contentsOf: site.appendingPathComponent("index.json"), encoding: .utf8)
        XCTAssertFalse(raw.contains("localizedText"), "no key: the index bytes match what an older builder wrote")
        XCTAssertNil(try index(of: site).packages.first?.localizedText)
    }

    func testLocalizedTextReadsOnlyTheTitleAndSummaryKeys() {
        XCTAssertNil(CatalogSiteBuilder.localizedText(from: [:]))
        XCTAssertEqual(
            CatalogSiteBuilder.localizedText(from: ["ja": ["widget.summary": " 時刻を表示 ", "label.x": "y"]]),
            ["ja": WidgetCatalogLocalizedText(title: nil, summary: "時刻を表示")]
        )
    }
}
