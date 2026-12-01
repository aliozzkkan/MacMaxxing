import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime
@testable import MacMaxxingApp
import XCTest

final class WidgetPackageStoreV2Tests: LocalizedTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        root = FileManager.default.temporaryDirectory.appendingPathComponent("WidgetStoreV2-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
        try super.tearDownWithError()
    }

    private func makeStore(supports: @escaping @Sendable (WidgetCapabilityRequirement) async -> Bool = { _ in true }) -> WidgetPackageStore {
        WidgetPackageStore(rootURL: root.appendingPathComponent("Widgets"), supportsCapability: supports)
    }

    private func envelopeData(
        id: String = "community.example.system-health",
        version: String,
        capabilities: [WidgetCapabilityRequirement] = []
    ) throws -> Data {
        let node = WidgetViewNode.vstack(spacing: nil, children: [.text("{{state.primaryText}}", style: .value)])
        let envelope = WidgetPackageEnvelope(
            manifest: WidgetPackageV2Manifest(
                id: WidgetPackageID(rawValue: id),
                version: version,
                author: WidgetPackageAuthor(name: "Example"),
                presentation: WidgetPackagePresentation(
                    title: "Sistem Sağlığı",
                    summary: "Sistem durumunu gösterir.",
                    category: "Sistem",
                    systemImageName: "heart",
                    defaultSize: .twoByThree,
                    allowedSizes: [.twoByThree, .twoByFour]
                ),
                capabilities: capabilities
            ),
            views: ["2x3": node, "2x4": node]
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(envelope)
    }

    func testInstallingNewVersionKeepsPreviousForRollback() async throws {
        let store = makeStore()
        let id = WidgetPackageID(rawValue: "community.example.system-health")
        try await store.installEnvelope(data: envelopeData(version: "1.0.0"), origin: .community, expectedSHA256: nil)
        let updated = try await store.installEnvelope(data: envelopeData(version: "1.1.0"), origin: .community, expectedSHA256: nil)
        XCTAssertEqual(updated.previousVersion, "1.0.0")
        let installed = try await store.installedEnvelopes()
        XCTAssertEqual(installed.map(\.envelope.manifest.version), ["1.1.0"])

        let restored = try await store.rollback(id: id)
        XCTAssertEqual(restored.envelope.manifest.version, "1.0.0")
        let afterRollback = try await store.installedEnvelopes()
        XCTAssertEqual(afterRollback.map(\.envelope.manifest.version), ["1.0.0"])

        do {
            _ = try await store.rollback(id: id)
            XCTFail("second rollback must fail")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .noPreviousVersion)
        }
    }

    func testOnlyOnePreviousVersionIsKept() async throws {
        let store = makeStore()
        for version in ["1.0.0", "1.1.0", "1.2.0"] {
            try await store.installEnvelope(data: envelopeData(version: version), origin: .community, expectedSHA256: nil)
        }
        let restored = try await store.rollback(id: WidgetPackageID(rawValue: "community.example.system-health"))
        XCTAssertEqual(restored.envelope.manifest.version, "1.1.0")
    }

    func testDigestMismatchRejectsEnvelope() async throws {
        let store = makeStore()
        let data = try envelopeData(version: "1.0.0")
        do {
            _ = try await store.installEnvelope(data: data, origin: .community, expectedSHA256: String(repeating: "0", count: 64))
            XCTFail("expected digest mismatch")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .digestMismatch)
        }
        _ = try await store.installEnvelope(data: data, origin: .community, expectedSHA256: WidgetPackageStore.sha256(data).uppercased())
    }

    func testPackageNeedingUnsupportedCapabilityIsRejected() async throws {
        let store = makeStore(supports: { _ in false })
        let data = try envelopeData(version: "1.0.0", capabilities: [WidgetCapabilityRequirement(name: "x.y", version: 1)])
        do {
            _ = try await store.installEnvelope(data: data, origin: .community, expectedSHA256: nil)
            XCTFail("expected hostUpdateRequired")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .hostUpdateRequired(["x.y"]))
        }
        let installed = try await store.installedEnvelopes()
        XCTAssertTrue(installed.isEmpty)
    }

    func testBundledInstallSkipsUserRemovedAndNewerInstalled() async throws {
        let bundled = root.appendingPathComponent("Bundled", isDirectory: true)
        try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
        try envelopeData(id: "app.macmaxxing.fresh", version: "1.0.0").write(to: bundled.appendingPathComponent("fresh.mxwidget"))
        try envelopeData(id: "app.macmaxxing.removed", version: "1.0.0").write(to: bundled.appendingPathComponent("removed.mxwidget"))
        try envelopeData(id: "app.macmaxxing.newer", version: "1.0.0").write(to: bundled.appendingPathComponent("newer.mxwidget"))
        try envelopeData(id: "app.macmaxxing.older", version: "2.0.0").write(to: bundled.appendingPathComponent("older.mxwidget"))

        let store = makeStore()
        try await store.installEnvelope(data: envelopeData(id: "app.macmaxxing.newer", version: "1.5.0"), origin: .bundled, expectedSHA256: nil)
        try await store.installEnvelope(data: envelopeData(id: "app.macmaxxing.older", version: "1.0.0"), origin: .bundled, expectedSHA256: nil)

        let installedIDs = await BundledWidgetPackages.installMissing(
            store: store,
            removedByUser: [WidgetPackageID(rawValue: "app.macmaxxing.removed")],
            directory: bundled
        )
        XCTAssertEqual(Set(installedIDs.map(\.rawValue)), ["app.macmaxxing.fresh", "app.macmaxxing.older"])
        let versions = Dictionary(uniqueKeysWithValues: try await store.installedEnvelopes().map {
            ($0.envelope.manifest.id.rawValue, $0.envelope.manifest.version)
        })
        XCTAssertEqual(versions["app.macmaxxing.fresh"], "1.0.0")
        XCTAssertNil(versions["app.macmaxxing.removed"])
        XCTAssertEqual(versions["app.macmaxxing.newer"], "1.5.0")
        XCTAssertEqual(versions["app.macmaxxing.older"], "2.0.0")
    }

    func testBundledPackagesComeApprovedOnlyOnTheirFirstInstall() async throws {
        let bundled = root.appendingPathComponent("BundledGrants", isDirectory: true)
        try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
        let awake = [WidgetCapabilityRequirement(name: "system.awake", version: 1)]
        try envelopeData(id: "app.macmaxxing.fresh", version: "1.0.0", capabilities: awake)
            .write(to: bundled.appendingPathComponent("fresh.mxwidget"))
        try envelopeData(id: "app.macmaxxing.updated", version: "2.0.0", capabilities: awake)
            .write(to: bundled.appendingPathComponent("updated.mxwidget"))
        let store = makeStore()
        try await store.installEnvelope(data: envelopeData(id: "app.macmaxxing.updated", version: "1.0.0"),
                                        origin: .bundled, expectedSHA256: nil)
        let domain = "BundledGrantTests.\(UUID().uuidString)"
        let defaults = InMemoryTestDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        let grants = WidgetPermissionStore(defaults: defaults)

        _ = await BundledWidgetPackages.installMissing(store: store, removedByUser: [], directory: bundled,
                                                       approvingFirstInstallsIn: grants)

        let fresh = try XCTUnwrap(grants.grant(for: WidgetPackageID(rawValue: "app.macmaxxing.fresh")))
        XCTAssertEqual(fresh.capabilities, ["system.awake"], "a newly installed bundled package is approved")
        XCTAssertNil(grants.grant(for: WidgetPackageID(rawValue: "app.macmaxxing.updated")),
                     "an update of an installed package still asks for what is new")
    }

    func testBundledUpdateReachesRemovedPackageThatIsPlacedAgain() async throws {
        let bundled = root.appendingPathComponent("Bundled", isDirectory: true)
        try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
        let id = WidgetPackageID(rawValue: "app.macmaxxing.system-health")
        let store = makeStore()
        try await store.installEnvelope(data: envelopeData(id: id.rawValue, version: "1.0.0"), origin: .bundled, expectedSHA256: nil)
        try envelopeData(id: id.rawValue, version: "1.1.0").write(to: bundled.appendingPathComponent("a.mxwidget"))

        let skipped = await BundledWidgetPackages.installMissing(store: store, removedByUser: [id], directory: bundled)
        XCTAssertTrue(skipped.isEmpty, "Removed and not placed: not reinstalled")

        let updated = await BundledWidgetPackages.installMissing(
            store: store, removedByUser: [id], placedPackages: [id], directory: bundled
        )
        XCTAssertEqual(updated, [id], "A placed package is not treated as removed")
        let versions = try await store.installedEnvelopes().map(\.envelope.manifest.version)
        XCTAssertEqual(versions, ["1.1.0"])
    }

    func testOfficialPrefixIsReservedForBundledPackages() async throws {
        let store = makeStore()
        let official = try envelopeData(id: "app.macmaxxing.system-health", version: "9.0.0")
        var origins: [WidgetInstallationOrigin] = [.community]
        #if !DEBUG
        origins.append(.developer)
        #endif
        for origin in origins {
            do {
                _ = try await store.installEnvelope(data: official, origin: origin, expectedSHA256: nil)
                XCTFail("\(origin) must not install an app.macmaxxing. package")
            } catch {
                XCTAssertEqual(error as? WidgetPackageStoreError, .reservedIdentifier)
            }
        }
        XCTAssertEqual(WidgetPackageStoreError.reservedIdentifier.errorDescription,
                       L10n.tr("Bu widget kimliği yalnızca MacMaxxing ile gelen paketlere ayrılmıştır."))
        let installed = try await store.installedEnvelopes()
        XCTAssertTrue(installed.isEmpty)
        _ = try await store.installEnvelope(data: official, origin: .bundled, expectedSHA256: nil)
        let bundled = try await store.installedEnvelopes()
        XCTAssertEqual(bundled.map(\.origin), [.bundled])

        #if !DEBUG
        // The v1 developer path follows the same rule, developer mode or not.
        let manifest = WidgetPackageManifest(
            id: WidgetPackageID(rawValue: "app.macmaxxing.static-widget"),
            version: "1.0.0",
            author: WidgetPackageAuthor(name: "Example"),
            presentation: WidgetPackagePresentation(
                title: "Statik", summary: "Sabit değer.", category: "Sistem", systemImageName: "heart",
                defaultSize: .twoByOne, allowedSizes: [.twoByOne]
            ),
            source: .staticSnapshot(WidgetSnapshotPayload(primaryText: "21°", updatedAt: Date(timeIntervalSince1970: 0))),
            refreshIntervalSeconds: 60
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        do {
            _ = try await store.installDeveloperManifest(data: encoder.encode(manifest), developerModeEnabled: true)
            XCTFail("A developer v1 manifest must not take an app.macmaxxing. id")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .reservedIdentifier)
        }
        #endif
    }

    func testLegacyTopLevelV1FileStillLoads() async throws {
        let widgets = root.appendingPathComponent("Widgets", isDirectory: true)
        try FileManager.default.createDirectory(at: widgets, withIntermediateDirectories: true)
        let manifest = WidgetPackageManifest(
            id: WidgetPackageID(rawValue: "community.example.static-widget"),
            version: "1.0.0",
            author: WidgetPackageAuthor(name: "Example"),
            presentation: WidgetPackagePresentation(
                title: "Statik",
                summary: "Sabit değer.",
                category: "Sistem",
                systemImageName: "heart",
                defaultSize: .twoByOne,
                allowedSizes: [.twoByOne]
            ),
            source: .staticSnapshot(WidgetSnapshotPayload(primaryText: "21°", updatedAt: Date(timeIntervalSince1970: 0))),
            refreshIntervalSeconds: 60
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let package = InstalledWidgetPackage(manifest: manifest, origin: .community, installedAt: Date(), grantedCapabilities: [])
        try encoder.encode(package).write(to: widgets.appendingPathComponent("community.example.static-widget.mxwidget"))

        let records = try await makeStore().installedEnvelopes()
        XCTAssertEqual(records.count, 1)
        XCTAssertEqual(records[0].envelope.manifest.id, manifest.id)
        XCTAssertEqual(records[0].envelope.legacySource, manifest.source)
        XCTAssertEqual(records[0].origin, .community)
    }

    func testFirstLaunchOfflineInstallsBundledPackages() async throws {
        // installMissing only reads local files; no URLSession is involved anywhere in the call.
        let bundled = root.appendingPathComponent("Bundled", isDirectory: true)
        try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
        try envelopeData(id: "app.macmaxxing.system-health", version: "1.0.0").write(to: bundled.appendingPathComponent("system-health.mxwidget"))
        let store = makeStore()
        let ids = await BundledWidgetPackages.installMissing(store: store, removedByUser: [], directory: bundled)
        XCTAssertEqual(ids.map(\.rawValue), ["app.macmaxxing.system-health"])
        let records = try await store.installedEnvelopes()
        XCTAssertEqual(records.map(\.origin), [.bundled])
    }

    func testRollbackOfBundledPackageSurvivesNextInstallMissing() async throws {
        let bundled = root.appendingPathComponent("Bundled", isDirectory: true)
        try FileManager.default.createDirectory(at: bundled, withIntermediateDirectories: true)
        let id = "app.macmaxxing.system-health"
        try envelopeData(id: id, version: "1.0.0").write(to: bundled.appendingPathComponent("a.mxwidget"))
        let store = makeStore()
        _ = await BundledWidgetPackages.installMissing(store: store, removedByUser: [], directory: bundled)
        try envelopeData(id: id, version: "1.1.0").write(to: bundled.appendingPathComponent("a.mxwidget"))
        _ = await BundledWidgetPackages.installMissing(store: store, removedByUser: [], directory: bundled)
        _ = try await store.rollback(id: WidgetPackageID(rawValue: id))

        let again = await BundledWidgetPackages.installMissing(store: store, removedByUser: [], directory: bundled)
        XCTAssertTrue(again.isEmpty)
        var versions = try await store.installedEnvelopes().map(\.envelope.manifest.version)
        XCTAssertEqual(versions, ["1.0.0"])

        try envelopeData(id: id, version: "1.2.0").write(to: bundled.appendingPathComponent("a.mxwidget"))
        let newer = await BundledWidgetPackages.installMissing(store: store, removedByUser: [], directory: bundled)
        XCTAssertEqual(newer.map(\.rawValue), [id])
        versions = try await store.installedEnvelopes().map(\.envelope.manifest.version)
        XCTAssertEqual(versions, ["1.2.0"])
    }

    func testUpdatingLegacyV1KeepsItForRollbackAndRemovesLegacyFile() async throws {
        let widgets = root.appendingPathComponent("Widgets", isDirectory: true)
        try FileManager.default.createDirectory(at: widgets, withIntermediateDirectories: true)
        let id = "community.example.system-health"
        let manifest = WidgetPackageManifest(
            id: WidgetPackageID(rawValue: id),
            version: "1.0.0",
            author: WidgetPackageAuthor(name: "Example"),
            presentation: WidgetPackagePresentation(
                title: "Statik", summary: "Sabit değer.", category: "Sistem", systemImageName: "heart",
                defaultSize: .twoByOne, allowedSizes: [.twoByOne]
            ),
            source: .staticSnapshot(WidgetSnapshotPayload(primaryText: "21°", updatedAt: Date(timeIntervalSince1970: 0))),
            refreshIntervalSeconds: 60
        )
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let legacyURL = widgets.appendingPathComponent("\(id).mxwidget")
        try encoder.encode(InstalledWidgetPackage(manifest: manifest, origin: .community, installedAt: Date())).write(to: legacyURL)

        let store = makeStore()
        let updated = try await store.installEnvelope(data: envelopeData(version: "2.0.0"), origin: .community, expectedSHA256: nil)
        XCTAssertEqual(updated.previousVersion, "1.0.0")
        XCTAssertFalse(FileManager.default.fileExists(atPath: legacyURL.path))

        let restored = try await store.rollback(id: WidgetPackageID(rawValue: id))
        XCTAssertEqual(restored.envelope.manifest.version, "1.0.0")
        XCTAssertEqual(restored.envelope.legacySource, manifest.source)
        let installed = try await store.installedEnvelopes()
        XCTAssertEqual(installed.map(\.envelope.manifest.version), ["1.0.0"])
        XCTAssertEqual(installed.first?.envelope.legacySource, manifest.source)
    }

    func testUnsafeIdentifiersNeverTouchTheFilesystem() async throws {
        let store = makeStore()
        try await store.installEnvelope(data: envelopeData(version: "1.0.0"), origin: .community, expectedSHA256: nil)
        for raw in [".", "..", "../x", "a/b"] {
            let id = WidgetPackageID(rawValue: raw)
            do { try await store.remove(id: id); XCTFail("remove \(raw)") } catch {}
            do { _ = try await store.rollback(id: id); XCTFail("rollback \(raw)") } catch {}
        }
        let installed = try await store.installedEnvelopes()
        XCTAssertEqual(installed.count, 1)
    }

    func testRollbackRejectsPreviousWhoseContentDisagreesWithItsRecord() async throws {
        let store = makeStore()
        let id = "community.example.system-health"
        try await store.installEnvelope(data: envelopeData(version: "1.0.0"), origin: .community, expectedSHA256: nil)
        try await store.installEnvelope(data: envelopeData(version: "1.1.0"), origin: .community, expectedSHA256: nil)
        let previous = root.appendingPathComponent("Widgets/\(id)/previous.mxwidget")
        try envelopeData(version: "0.9.0").write(to: previous)
        do {
            _ = try await store.rollback(id: WidgetPackageID(rawValue: id))
            XCTFail("expected inconsistency to be rejected")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .noPreviousVersion)
        }
    }
}
