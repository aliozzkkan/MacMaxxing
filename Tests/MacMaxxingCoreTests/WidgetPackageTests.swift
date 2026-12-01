import Foundation
import MacMaxxingCore
import XCTest

final class WidgetPackageTests: LocalizedTestCase {
    func testManifestRoundTripsThroughJSON() throws {
        let manifest = makeManifest()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601

        let data = try encoder.encode(manifest)
        let decoded = try decoder.decode(WidgetPackageManifest.self, from: data)

        XCTAssertEqual(decoded, manifest)
    }

    func testValidHTTPSWidgetPassesValidation() throws {
        XCTAssertNoThrow(try WidgetPackageValidator.validate(makeManifest()))
    }

    func testHTTPWidgetIsRejected() {
        let manifest = makeManifest(url: URL(string: "http://example.com/widget.json")!)

        XCTAssertThrowsError(try WidgetPackageValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? WidgetPackageValidationError, .insecureNetworkURL)
        }
    }

    func testUndeclaredHostIsRejected() {
        let manifest = makeManifest(
            url: URL(string: "https://api.example.net/widget.json")!,
            allowedNetworkHosts: ["example.com"]
        )

        XCTAssertThrowsError(try WidgetPackageValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? WidgetPackageValidationError, .undeclaredNetworkHost)
        }
    }

    func testCommandRequiresExplicitCapability() {
        let manifest = WidgetPackageManifest(
            id: WidgetPackageID(rawValue: "dev.example.command"),
            version: "1.0.0",
            author: WidgetPackageAuthor(name: "Example"),
            presentation: makePresentation(),
            source: .commandJSON(executable: "/usr/bin/true", arguments: []),
            capabilities: []
        )

        XCTAssertThrowsError(try WidgetPackageValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? WidgetPackageValidationError, .missingCapability(.shellCommand))
        }
    }

    func testReverseDNSIdentifierIsRequired() {
        let manifest = WidgetPackageManifest(
            id: WidgetPackageID(rawValue: "weather"),
            version: "1.0.0",
            author: WidgetPackageAuthor(name: "Example"),
            presentation: makePresentation(),
            source: .staticSnapshot(WidgetSnapshotPayload(primaryText: "21°"))
        )

        XCTAssertThrowsError(try WidgetPackageValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? WidgetPackageValidationError, .invalidIdentifier)
        }
    }

    func testProductRulesRejectOverlongTitle() {
        let manifest = makeStaticManifest(
            presentation: makePresentation(title: String(repeating: "A", count: 33))
        )

        XCTAssertThrowsError(try WidgetPackageValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? WidgetPackageValidationError, .invalidPresentation)
        }
    }

    func testProductRulesRejectUnknownSystemImage() {
        let manifest = makeStaticManifest(
            presentation: makePresentation(systemImageName: "not.a.real.symbol")
        )

        XCTAssertThrowsError(
            try WidgetPackageValidator.validate(manifest, systemImageExists: { _ in false })
        ) { error in
            XCTAssertEqual(error as? WidgetPackageValidationError, .invalidSystemImage)
        }
    }

    func testProductRulesRejectMalformedAccentColor() {
        let manifest = makeStaticManifest(
            presentation: makePresentation(accentHex: "green")
        )

        XCTAssertThrowsError(try WidgetPackageValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? WidgetPackageValidationError, .invalidAccentColor)
        }
    }

    func testProductRulesRejectDuplicateSizes() {
        let manifest = makeStaticManifest(
            presentation: makePresentation(allowedSizes: [.twoByOne, .twoByOne])
        )

        XCTAssertThrowsError(try WidgetPackageValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? WidgetPackageValidationError, .duplicateAllowedSize)
        }
    }

    func testProductRulesRejectOversizedSnapshotContent() {
        let manifest = makeStaticManifest(
            snapshot: WidgetSnapshotPayload(primaryText: String(repeating: "9", count: 49))
        )

        XCTAssertThrowsError(try WidgetPackageValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? WidgetPackageValidationError, .invalidSnapshot)
        }
    }

    func testProductRulesRejectDuplicateSnapshotRows() {
        let row = WidgetSnapshotRowPayload(id: "same", title: "Ping", value: "24 ms")
        let manifest = makeStaticManifest(
            snapshot: WidgetSnapshotPayload(primaryText: "24 ms", rows: [row, row])
        )

        XCTAssertThrowsError(try WidgetPackageValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? WidgetPackageValidationError, .invalidSnapshot)
        }
    }

    func testProductRulesRejectWildcardNetworkHost() {
        let manifest = makeManifest(allowedNetworkHosts: ["*.example.com"])

        XCTAssertThrowsError(try WidgetPackageValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? WidgetPackageValidationError, .invalidNetworkHost)
        }
    }

    func testProductRulesRejectUnusedExtraNetworkHost() {
        let manifest = makeManifest(allowedNetworkHosts: ["example.com", "unused.example.com"])

        XCTAssertThrowsError(try WidgetPackageValidator.validate(manifest)) { error in
            XCTAssertEqual(error as? WidgetPackageValidationError, .excessiveNetworkHosts)
        }
    }

    func testDashboardWidgetIDKeepsNamespacesSeparate() throws {
        let builtIn = DashboardWidgetID.legacy("calendar")
        let package = DashboardWidgetID.package(WidgetPackageID(rawValue: "community.example.calendar"))

        XCTAssertEqual(builtIn.storedValue, "builtin:calendar")
        XCTAssertEqual(package.storedValue, "package:community.example.calendar")
        XCTAssertEqual(DashboardWidgetID(storedValue: "calendar"), builtIn)

        let data = try JSONEncoder().encode(package)
        XCTAssertEqual(try JSONDecoder().decode(DashboardWidgetID.self, from: data), package)
    }

    private func makeManifest(
        url: URL = URL(string: "https://example.com/widget.json")!,
        allowedNetworkHosts: [String] = ["example.com"]
    ) -> WidgetPackageManifest {
        WidgetPackageManifest(
            id: WidgetPackageID(rawValue: "community.example.network-health"),
            version: "1.0.0",
            author: WidgetPackageAuthor(name: "Example"),
            presentation: makePresentation(),
            source: .httpJSON(url: url),
            capabilities: [.network],
            allowedNetworkHosts: allowedNetworkHosts,
            refreshIntervalSeconds: 60
        )
    }

    private func makeStaticManifest(
        presentation: WidgetPackagePresentation? = nil,
        snapshot: WidgetSnapshotPayload = WidgetSnapshotPayload(primaryText: "21°")
    ) -> WidgetPackageManifest {
        WidgetPackageManifest(
            id: WidgetPackageID(rawValue: "community.example.static-widget"),
            version: "1.0.0",
            author: WidgetPackageAuthor(name: "Example"),
            presentation: presentation ?? makePresentation(),
            source: .staticSnapshot(snapshot)
        )
    }

    private func makePresentation(
        title: String = "Ağ Sağlığı",
        systemImageName: String = "network",
        allowedSizes: [AppWidgetSize] = [.twoByOne, .threeByOne],
        accentHex: String? = nil
    ) -> WidgetPackagePresentation {
        WidgetPackagePresentation(
            title: title,
            summary: "Bağlantı durumunu gösterir.",
            category: "Sistem",
            systemImageName: systemImageName,
            defaultSize: .twoByOne,
            allowedSizes: allowedSizes,
            accentHex: accentHex
        )
    }
}
