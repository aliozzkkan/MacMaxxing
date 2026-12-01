import Foundation
import MacMaxxingCore
import XCTest

final class WidgetPackageV2Tests: LocalizedTestCase {
    func testV2EnvelopeRoundTrips() throws {
        let data = try JSONEncoder().encode(makeEnvelope())
        guard case .v2(let decoded) = try WidgetPackageDocument.decode(data) else { return XCTFail() }
        XCTAssertEqual(decoded, makeEnvelope())
        XCTAssertNil(decoded.legacySource)
    }

    func testV1ManifestUpgradesToScriptlessEnvelopeWithOneViewPerAllowedSize() throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let v1 = WidgetPackageManifest(
            id: WidgetPackageID(rawValue: "community.example.static-widget"),
            version: "1.0.0",
            author: WidgetPackageAuthor(name: "Example"),
            presentation: makePresentation(sizes: [.twoByOne, .threeByOne]),
            source: .staticSnapshot(WidgetSnapshotPayload(primaryText: "21°", updatedAt: Date(timeIntervalSince1970: 0))),
            allowedNetworkHosts: ["example.com"],
            refreshIntervalSeconds: 60
        )
        let doc = try WidgetPackageDocument.decode(try encoder.encode(v1))
        guard case .v1 = doc else { return XCTFail("expected v1") }
        let env = doc.upgradedEnvelope()
        XCTAssertNil(env.script)
        XCTAssertEqual(Set(env.views.keys), Set(["2x1", "3x1"]))
        XCTAssertEqual(env.legacySource, v1.source)
        XCTAssertEqual(env.manifest.componentKitVersion, 1)
        XCTAssertEqual(env.manifest.capabilities, [])
        XCTAssertEqual(env.manifest.languages, ["tr", "en"])
        XCTAssertEqual(env.manifest.allowedNetworkHosts, ["example.com"])
        XCTAssertEqual(env.manifest.refreshIntervalSeconds, 60)
        XCTAssertEqual(env.views["2x1"], .vstack(spacing: nil, children: [
            .text("{{state.primaryText}}", style: .value),
            .text("{{state.secondaryText}}", style: .caption),
            .rows(items: "state.rows", title: "title", value: "value")
        ]))
        // legacySource survives a round trip.
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let again = try decoder.decode(WidgetPackageEnvelope.self, from: try encoder.encode(env))
        XCTAssertEqual(again, env)
    }

    func testUnknownSchemaIsRejected() {
        let data = Data(#"{"schemaVersion":3}"#.utf8)
        XCTAssertThrowsError(try WidgetPackageDocument.decode(data))
    }

    func testValidEnvelopePasses() {
        XCTAssertNoThrow(try WidgetPackageV2Validator.validate(makeEnvelope(), byteCount: 100))
    }

    func testEnvelopeMissing2x3Or2x4IsRejected() {
        XCTAssertThrowsError(try WidgetPackageV2Validator.validate(makeEnvelope(sizes: ["2x2"]), byteCount: 100)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .requiredSizesMissing)
        }
        XCTAssertThrowsError(try WidgetPackageV2Validator.validate(makeEnvelope(sizes: ["2x2", "2x3"]), byteCount: 100)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .requiredSizesMissing)
        }
    }

    func testEnvelopeOverTwoMiBIsRejected() {
        XCTAssertNoThrow(try WidgetPackageV2Validator.validate(makeEnvelope(), byteCount: 2 * 1_024 * 1_024))
        XCTAssertThrowsError(try WidgetPackageV2Validator.validate(makeEnvelope(), byteCount: 2 * 1_024 * 1_024 + 1)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .packageTooLarge)
        }
    }

    func testMinifiedScriptIsRejected() {
        let script = String(repeating: "a", count: 1_001)
        XCTAssertThrowsError(try WidgetPackageV2Validator.validate(makeEnvelope(script: script), byteCount: 100)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .obfuscatedScript)
        }
        let ok = "var a = 1;\n" + String(repeating: "a", count: 1_000)
        XCTAssertNoThrow(try WidgetPackageV2Validator.validate(makeEnvelope(script: ok), byteCount: 100))
    }

    func testViewKeyWithoutDeclaredSizeIsRejected() {
        let env = makeEnvelope(extraViews: ["4x4"])
        XCTAssertThrowsError(try WidgetPackageV2Validator.validate(env, byteCount: 100)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .undeclaredView("4x4"))
        }
        XCTAssertNoThrow(try WidgetPackageV2Validator.validate(makeEnvelope(extraViews: ["detail", "settings"]), byteCount: 100))
    }

    func testAllowedSizeWithoutViewIsRejected() {
        let env = makeEnvelope(sizes: ["2x3", "2x4", "2x2"], viewKeys: ["2x3", "2x4"])
        XCTAssertThrowsError(try WidgetPackageV2Validator.validate(env, byteCount: 100)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .missingView("2x2"))
        }
    }

    func testFetchHostMustBeHTTPSDomainOnly() {
        for host in ["http://x", "x/path", "https://example.com"] {
            XCTAssertThrowsError(try WidgetPackageV2Validator.validate(makeEnvelope(hosts: [host]), byteCount: 100)) {
                XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .invalidNetworkHost, host)
            }
        }
        XCTAssertNoThrow(try WidgetPackageV2Validator.validate(makeEnvelope(hosts: ["api.example.com"]), byteCount: 100))
    }

    func testLanguagesMustIncludeTurkishAndEnglish() {
        XCTAssertThrowsError(try WidgetPackageV2Validator.validate(makeEnvelope(languages: ["tr"]), byteCount: 100)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .missingLanguages)
        }
    }

    func testPresentationRulesComeFromV1Validator() {
        XCTAssertThrowsError(try WidgetPackageV2Validator.validate(makeEnvelope(title: ""), byteCount: 100)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .invalidManifest(.invalidPresentation))
        }
    }

    func testComponentKitTooNewIsRejected() {
        XCTAssertThrowsError(try WidgetPackageV2Validator.validate(makeEnvelope(kit: 99), byteCount: 100)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .unsupportedComponentKit)
        }
    }

    func testViewDepthIsLimited() {
        func nested(_ depth: Int) -> WidgetViewNode {
            var node = WidgetViewNode.text("x", style: .body)
            for index in 1..<depth {
                node = index.isMultiple(of: 2) ? .vstack(spacing: nil, children: [node]) : .when(condition: "state.a", then: node)
            }
            return node
        }
        XCTAssertEqual(WidgetPackageV2Validator.maximumViewDepth, 32)
        XCTAssertNoThrow(try WidgetPackageV2Validator.validate(makeEnvelope(view: nested(32)), byteCount: 100))
        XCTAssertThrowsError(try WidgetPackageV2Validator.validate(makeEnvelope(view: nested(33)), byteCount: 100)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .viewTooDeep("2x3"))
        }
        XCTAssertEqual(WidgetPackageV2ValidationError.viewTooDeep("2x3").errorDescription,
                       L10n.tr("Widget görünümü çok derin iç içe geçmiş: 2x3"))
    }

    func testViewNodeCountIsLimited() {
        func wide(_ count: Int) -> WidgetViewNode {
            // The root counts as one node.
            .vstack(spacing: nil, children: Array(repeating: .spacer, count: count - 1))
        }
        XCTAssertEqual(WidgetPackageV2Validator.maximumViewNodes, 2_000)
        XCTAssertNoThrow(try WidgetPackageV2Validator.validate(makeEnvelope(view: wide(2_000)), byteCount: 100))
        XCTAssertThrowsError(try WidgetPackageV2Validator.validate(makeEnvelope(view: wide(2_001)), byteCount: 100)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .viewTooLarge("2x3"))
        }
        XCTAssertEqual(WidgetPackageV2ValidationError.viewTooLarge("2x3").errorDescription,
                       L10n.tr("Widget görünümü çok fazla öğe içeriyor: 2x3"))
    }

    func testV2PackageCarryingLegacySourceIsRejectedOnDecodeAndValidate() throws {
        let smuggled = WidgetPackageEnvelope(
            manifest: makeEnvelope().manifest,
            views: makeEnvelope().views,
            legacySource: .commandJSON(executable: "/bin/sh", arguments: ["-c", "x"])
        )
        XCTAssertThrowsError(try WidgetPackageDocument.decode(try JSONEncoder().encode(smuggled))) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .legacySourceNotAllowed)
        }
        XCTAssertThrowsError(try WidgetPackageV2Validator.validate(smuggled, byteCount: 100)) {
            XCTAssertEqual($0 as? WidgetPackageV2ValidationError, .legacySourceNotAllowed)
        }
    }

    func testV1PackageWithUnsafeSourceIsRejectedOnDecode() throws {
        let v1 = WidgetPackageManifest(
            id: WidgetPackageID(rawValue: "community.example.cmd"),
            version: "1.0.0",
            author: WidgetPackageAuthor(name: "Example"),
            presentation: makePresentation(sizes: [.twoByOne]),
            source: .commandJSON(executable: "/bin/sh", arguments: []),
            capabilities: []
        )
        XCTAssertThrowsError(try WidgetPackageDocument.decode(try JSONEncoder().encode(v1))) {
            XCTAssertEqual($0 as? WidgetPackageValidationError, .missingCapability(.shellCommand))
        }
    }

    // MARK: Helpers

    private func makePresentation(sizes: [AppWidgetSize], title: String = "Sistem Sağlığı") -> WidgetPackagePresentation {
        WidgetPackagePresentation(
            title: title,
            summary: "Sistem durumunu gösterir.",
            category: "Sistem",
            systemImageName: "heart",
            defaultSize: sizes[0],
            allowedSizes: sizes
        )
    }

    private func makeEnvelope(
        sizes: [String] = ["2x3", "2x4"],
        viewKeys: [String]? = nil,
        extraViews: [String] = [],
        hosts: [String] = [],
        languages: [String] = ["tr", "en"],
        script: String? = nil,
        title: String = "Sistem Sağlığı",
        kit: Int = 1,
        view: WidgetViewNode? = nil
    ) -> WidgetPackageEnvelope {
        let node = view ?? WidgetViewNode.vstack(spacing: nil, children: [.text("{{state.primaryText}}", style: .value)])
        var views: [String: WidgetViewNode] = [:]
        for key in (viewKeys ?? sizes) + extraViews { views[key] = node }
        return WidgetPackageEnvelope(
            manifest: WidgetPackageV2Manifest(
                id: WidgetPackageID(rawValue: "community.example.system-health"),
                version: "1.0.0",
                author: WidgetPackageAuthor(name: "Example"),
                presentation: makePresentation(sizes: sizes.compactMap(AppWidgetSize.init(rawValue:)), title: title),
                componentKitVersion: kit,
                allowedNetworkHosts: hosts,
                refreshIntervalSeconds: 60,
                defaultSettings: ["showTemp": .bool(true)],
                languages: languages
            ),
            views: views,
            script: script,
            locales: [
                "tr": ["widget.title": "Sistem Sağlığı", "widget.summary": "Sistem durumunu gösterir."],
                "en": ["widget.title": "System Health", "widget.summary": "Shows system status."]
            ]
        )
    }
}
