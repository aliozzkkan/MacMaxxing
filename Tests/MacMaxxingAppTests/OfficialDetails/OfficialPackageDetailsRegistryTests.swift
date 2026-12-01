import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import MacMaxxingWidgetRuntime
import SwiftUI
import XCTest

/// The registry answers only for trusted official records, and the detail panel content (native or
/// recipe) lets the window be dragged from its background like the old built-in details.
@MainActor
final class OfficialPackageDetailsRegistryTests: LocalizedTestCase {
    private static let pageID = UUID(uuidString: "00000000-0000-0000-0000-0000000000E1")!
    private static let healthID = LegacyPackageMapping.systemHealthPackageID
    private static let instance = WidgetInstanceID(pageID: pageID, widget: .package(healthID))

    nonisolated(unsafe) private var storageDirectory: URL!

    override func setUp() {
        super.setUp()
        storageDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("OfficialDetailsRegistry-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: storageDirectory)
        super.tearDown()
    }

    private func record(_ origin: WidgetInstallationOrigin) throws -> InstalledPackageRecord {
        let envelope = try SystemHealthPackageMigrationTests.pilotEnvelope()
        return InstalledPackageRecord(envelope: envelope, origin: origin, installedAt: Date(), previousVersion: nil)
    }

    func testTrustedOfficialRecordsResolveToTheNativeDetail() throws {
        XCTAssertNotNil(OfficialPackageDetails.entry(for: try record(.bundled)))
        XCTAssertNotNil(OfficialPackageDetails.entry(for: try record(.official)))
    }

    func testCommunityAndDeveloperRecordsWithTheSameIDKeepTheRecipeDetail() throws {
        XCTAssertNil(OfficialPackageDetails.entry(for: try record(.community)))
        XCTAssertNil(OfficialPackageDetails.entry(for: try record(.developer)))
        XCTAssertNil(OfficialPackageDetails.entry(for: nil))
    }

    func testEveryRegisteredPackageIsOfficialAndHasADistinctID() {
        XCTAssertGreaterThanOrEqual(OfficialPackageDetails.entries.count, 3)
        for id in OfficialPackageDetails.entries.keys {
            XCTAssertTrue(id.isOfficial, "\(id.rawValue) must carry the official prefix")
        }
    }

    func testOnlyAnInstalledOfficialStoreRecordCanOwnAnOfficialID() async throws {
        let envelopeURL = SystemHealthPackageMigrationTests.repositoryRoot
            .appendingPathComponent("Resources/BundledWidgets/app.macmaxxing.system-health.mxwidget")
        let data = try Data(contentsOf: envelopeURL)
        let store = WidgetPackageStore(
            rootURL: storageDirectory,
            supportsCapability: { _ in true },
            hostVersion: "99.0.0"
        )
        do {
            _ = try await store.installEnvelope(data: data, origin: .community, expectedSHA256: nil)
            XCTFail("a community install must not take an official id")
        } catch {
            XCTAssertEqual(error as? WidgetPackageStoreError, .reservedIdentifier)
        }
    }

    func testHostResolvesInstancesByTheirInstalledRecord() async throws {
        for (origin, expectsNative) in [(WidgetInstallationOrigin.bundled, true), (.developer, false)] {
            let host = PackageWidgetHost(
                registry: WidgetCapabilityRegistry(),
                permissions: WidgetPermissionStore(defaults: InMemoryTestDefaults()),
                storage: PackageWidgetStorage(directory: storageDirectory),
                languages: { ["tr"] }
            )
            host.sync(
                pages: [PackageWidgetTestFixture.page(id: Self.pageID, widgets: [Self.instance.widget])],
                records: [try record(origin)],
                settings: [:]
            )
            let deadline = Date().addingTimeInterval(5)
            while host.tiles[Self.instance] == nil, Date() < deadline { try await Task.sleep(nanoseconds: 20_000_000) }
            XCTAssertEqual(OfficialPackageDetails.entry(for: Self.instance, in: host) != nil, expectsNative, "\(origin)")
            host.stopAll()
            await host.waitForLifecycle()
        }
    }

    // MARK: Dragging

    /// A press on the empty parts of the detail content must reach a view that lets the window move,
    /// exactly like the Teleprompter and the old built-in details.
    private func assertDraggableBackground(_ content: AnyView, name: String, file: StaticString = #filePath, line: UInt = #line) {
        let size = NSSize(width: 600, height: CGFloat(NotchPanelLayout.dashboardPopupHeight))
        let hosting = AppWindowHostingView(rootView: AnyView(
            content.frame(width: size.width, height: size.height).background(AppWindowDragArea())
        ))
        let window = NSPanel(contentRect: NSRect(origin: NSPoint(x: -20_000, y: -20_000), size: size),
                             styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.isMovableByWindowBackground = true
        window.contentView = hosting
        window.orderFront(nil)
        defer { window.orderOut(nil) }
        hosting.layoutSubtreeIfNeeded()

        // Title row gap, left and right padding, bottom padding.
        for point in [NSPoint(x: 330, y: 40), NSPoint(x: 6, y: 210), NSPoint(x: 594, y: 210), NSPoint(x: 300, y: 414)] {
            let hit = hosting.hitTest(point)
            XCTAssertNotNil(hit, "\(name) \(point)", file: file, line: line)
            XCTAssertTrue(hit?.mouseDownCanMoveWindow ?? false, "\(name): \(String(describing: hit)) at \(point) blocks window dragging", file: file, line: line)
        }
    }

    func testNativeDetailsAreDraggableFromTheirBackground() {
        let health = OfficialDetailEntry(make: { _ in AnyView(EmptyView()) })
        assertDraggableBackground(AnyView(OfficialDetailSurface(
            entry: health,
            content: AnyView(SystemHealthDetailView(rows: [], onClose: {}))
        )), name: "health")
        assertDraggableBackground(AnyView(OfficialDetailSurface(
            entry: OfficialDetailEntry(contentInset: 0, make: { _ in AnyView(EmptyView()) }),
            content: AnyView(AwakeControlDetailView(status: .inactive, options: AwakeOptions(), onClose: {}, onActivate: { _, _ in }, onDeactivate: {}, onConfigure: { _ in }))
        )), name: "awake")
        assertDraggableBackground(AnyView(OfficialDetailSurface(
            entry: OfficialDetailEntry(accent: .pink, make: { _ in AnyView(EmptyView()) }),
            content: AnyView(NowPlayingDetailView(snapshot: nil, actions: WidgetDetailMediaActions(), onClose: {}))
        )), name: "media")
        let standard = OfficialDetailEntry(make: { _ in AnyView(EmptyView()) })
        assertDraggableBackground(AnyView(OfficialDetailSurface(
            entry: standard,
            content: AnyView(AIUsageCenterDetailView(groups: [], statusText: "Boş", accent: .blue, onClose: {}))
        )), name: "ai-usage")
        assertDraggableBackground(AnyView(OfficialDetailSurface(
            entry: standard,
            content: AnyView(CalendarDetailView(state: .empty, rows: [], now: Date(), onRequestPermission: nil, onClose: {}))
        )), name: "calendar")
        assertDraggableBackground(AnyView(OfficialDetailSurface(
            entry: standard,
            content: AnyView(RemindersDetailView(state: .empty, items: [], onRequestPermission: nil, onClose: {}))
        )), name: "reminders")
        assertDraggableBackground(AnyView(OfficialDetailSurface(
            entry: standard,
            content: AnyView(NextMeetingDetailView(state: .empty, primaryText: "Toplantı yok", secondaryText: nil, rows: [], onJoin: nil, onClose: {}))
        )), name: "next-meeting")
        assertDraggableBackground(AnyView(OfficialDetailSurface(
            entry: standard,
            content: AnyView(GitHubCenterDetailView(state: .empty, primaryText: "GitHub", secondaryText: nil, rows: [], onOpenFailingRun: nil, onClose: {}))
        )), name: "github-center")
        assertDraggableBackground(AnyView(OfficialDetailSurface(
            entry: OfficialDetailEntry(make: { _ in AnyView(EmptyView()) }),
            content: AnyView(FileShelfDetailView(entries: [], onOpen: { _ in }, onClose: {}))
        )), name: "file-shelf")
        assertDraggableBackground(AnyView(OfficialDetailSurface(
            entry: OfficialDetailEntry(make: { _ in AnyView(EmptyView()) }),
            content: AnyView(CameraDetailView(state: .available, onOpenCamera: {}, onClose: {}))
        )), name: "camera")
    }

    func testRecipeDetailIsDraggableFromItsBackground() throws {
        let envelope = try SystemHealthPackageMigrationTests.pilotEnvelope()
        let model = PackageTileModel(
            title: "Paket", symbol: "puzzlepiece", accent: .action, envelope: envelope,
            state: .object([:]), status: .starting, locale: [:]
        )
        assertDraggableBackground(AnyView(PackageWidgetTile(
            model: model, size: .fourByFour, surface: .detail, onAction: { _, _ in }, onOpenDetails: {}, onClose: {}
        )), name: "recipe")
    }
}
