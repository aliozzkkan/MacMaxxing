import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

/// An in-memory vault: no Touch ID, Keychain or disk.
@MainActor
private final class FakeVault: SecureShelfVaulting {
    var isUnlocked = false
    var items: [SecureShelfItem] = [
        SecureShelfItem(id: "note-1", kind: "note", name: "Gizli not", addedAt: Date(timeIntervalSince1970: 100)),
        SecureShelfItem(id: "img-1", kind: "image", name: "foto.png", addedAt: Date(timeIntervalSince1970: 200)),
        SecureShelfItem(id: "file-1", kind: "file", name: "rapor.pdf", addedAt: Date(timeIntervalSince1970: 300))
    ]
    var onLocked: (@MainActor () -> Void)?
    var notes = ["note-1": "parola: kırmızı-zebra-42"]
    private(set) var removed: [String] = []
    private(set) var savedNotes: [String: String] = [:]

    func unlock() async { isUnlocked = true }
    func lock() {
        isUnlocked = false
        onLocked?()
    }
    func addFiles(_ urls: [URL]) async {}
    func pickFiles() {}
    func newNote() -> String? { "note-new" }
    func noteText(id: String) async -> String? { notes[id] }
    func saveNote(id: String, text: String) -> Bool {
        savedNotes[id] = text
        return true
    }
    func copyNote(id: String) {}
    func export(id: String) {}
    func remove(id: String) { removed.append(id) }
    func previewImage(id: String) async -> NSImage? { NSImage(size: NSSize(width: 8, height: 8)) }
}

@MainActor
final class SecureShelfCapabilityTests: LocalizedTestCase {
    private static let packageID = WidgetPackageID(rawValue: "app.macmaxxing.secure-shelf")
    private let capName = SecureShelfCapability.name

    private func makeInstance() -> WidgetInstanceID {
        WidgetInstanceID(pageID: UUID(uuidString: "00000000-0000-0000-0000-0000000000E1")!, widget: .package(Self.packageID))
    }

    private func setUpRegistry(_ vault: FakeVault, content: WidgetContentStore = WidgetContentStore()) async throws
        -> (WidgetCapabilityRegistry, WidgetInstanceID, WidgetContentStore) {
        let capability = SecureShelfCapability(vault: vault, content: content)
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let id = makeInstance()
        let grant = WidgetPackageGrant(packageID: Self.packageID, version: "2.0.0", capabilities: [capName], networkHosts: [], grantedAt: Date())
        await registry.bind(id, declared: [WidgetCapabilityRequirement(name: capName, version: 1)], grant: grant)
        try await registry.acquire(capName, for: id)
        return (registry, id, content)
    }

    // MARK: Vault behaviour

    func testListIsEmptyWhileLocked() async throws {
        let vault = FakeVault()
        let (registry, id, _) = try await setUpRegistry(vault)

        let locked = try await registry.invoke(capName, method: "list", arguments: .object([:]), from: id)
        XCTAssertEqual(locked["items"], .array([]))
        let state = try await registry.invoke(capName, method: "state", arguments: .null, from: id)
        XCTAssertEqual(state["locked"], .bool(true))
        XCTAssertEqual(state["itemCount"], .number(0))

        _ = try await registry.invoke(capName, method: "unlock", arguments: .null, from: id, userInitiated: true)
        let open = try await registry.invoke(capName, method: "list", arguments: .object([:]), from: id)
        guard case .array(let rows)? = open["items"] else { return XCTFail("items") }
        XCTAssertEqual(rows.count, 3)
        let image = try XCTUnwrap(rows.first { $0["kind"] == .string("image") })
        XCTAssertTrue(try XCTUnwrap(image["preview"]?.stringValue).hasPrefix("h_"))

        let filtered = try await registry.invoke(capName, method: "list", arguments: .object(["query": .string("rapor")]), from: id)
        guard case .array(let found)? = filtered["items"] else { return XCTFail("items") }
        XCTAssertEqual(found.compactMap { $0["id"]?.stringValue }, ["file-1"])
    }

    func testLockRevokesNoteAndPreviewHandles() async throws {
        let vault = FakeVault()
        let (registry, id, content) = try await setUpRegistry(vault)
        _ = try await registry.invoke(capName, method: "unlock", arguments: .null, from: id, userInitiated: true)
        let list = try await registry.invoke(capName, method: "list", arguments: .object([:]), from: id)
        guard case .array(let rows)? = list["items"] else { return XCTFail("items") }
        let preview = try XCTUnwrap(rows.first { $0["kind"] == .string("image") }?["preview"]?.stringValue)
        let note = try await registry.invoke(capName, method: "note", arguments: .object(["id": .string("note-1")]), from: id)
        let handle = try XCTUnwrap(note["handle"]?.stringValue)
        XCTAssertNotNil(content.image(for: preview))
        XCTAssertEqual(content.text(for: handle), "parola: kırmızı-zebra-42")

        vault.lock() // an automatic lock: the vault reports it, the capability revokes
        XCTAssertNil(content.image(for: preview))
        XCTAssertNil(content.text(for: handle))

        // The manual path revokes too.
        _ = try await registry.invoke(capName, method: "unlock", arguments: .null, from: id, userInitiated: true)
        let again = try await registry.invoke(capName, method: "note", arguments: .object(["id": .string("note-1")]), from: id)
        let second = try XCTUnwrap(again["handle"]?.stringValue)
        XCTAssertNotNil(content.text(for: second))
        _ = try await registry.invoke(capName, method: "lock", arguments: .null, from: id)
        XCTAssertNil(content.text(for: second))
    }

    func testNoteTextNeverEntersScriptState() async throws {
        let vault = FakeVault()
        let (registry, id, content) = try await setUpRegistry(vault)
        _ = try await registry.invoke(capName, method: "unlock", arguments: .null, from: id, userInitiated: true)
        let note = try await registry.invoke(capName, method: "note", arguments: .object(["id": .string("note-1")]), from: id)

        // What the script receives is exactly one opaque handle.
        guard case .object(let fields) = note else { return XCTFail("object") }
        XCTAssertEqual(Set(fields.keys), ["handle"])
        let handle = try XCTUnwrap(fields["handle"]?.stringValue)
        XCTAssertTrue(handle.hasPrefix("h_"))
        let encoded = String(decoding: try JSONEncoder().encode(note), as: UTF8.self)
        XCTAssertFalse(encoded.contains("kırmızı"), "note text must stay host-side")

        // The host-side editor changes the text behind the handle; saving goes through the handle only.
        XCTAssertTrue(content.setText("yeni metin", for: handle))
        let saved = try await registry.invoke(capName, method: "saveNote", arguments: .object(["handle": .string(handle)]), from: id, userInitiated: true)
        XCTAssertEqual(saved["saved"], .bool(true))
        XCTAssertEqual(vault.savedNotes["note-1"], "yeni metin")
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(saved), as: UTF8.self).contains("yeni metin"))
    }

    func testRemoveFromTimerIsRejected() async throws {
        let vault = FakeVault()
        vault.isUnlocked = true
        let (registry, id, _) = try await setUpRegistry(vault)
        for method in ["remove", "unlock", "export", "copyNote", "pickFiles"] {
            do {
                _ = try await registry.invoke(capName, method: method, arguments: .object(["id": .string("file-1")]), from: id)
                XCTFail("\(method) must need a user action")
            } catch let error as WidgetCapabilityError {
                XCTAssertEqual(error, .requiresUserAction, method)
            }
        }
        XCTAssertTrue(vault.removed.isEmpty)
        _ = try await registry.invoke(capName, method: "remove", arguments: .object(["id": .string("file-1")]), from: id, userInitiated: true)
        XCTAssertEqual(vault.removed, ["file-1"])
    }

    // MARK: Migration (Karar 3). The `fileShelf` table row is written by the migration agent.

    private func settings(with widgets: [DashboardWidgetID]) -> AppSettings {
        let pageID = UUID(uuidString: "00000000-0000-0000-0000-0000000000E2")!
        let sizes = Dictionary(uniqueKeysWithValues: widgets.map { ($0, AppWidgetSize.threeByTwo) })
        let placements = Dictionary(uniqueKeysWithValues: widgets.enumerated().map { ($1, AppWidgetPlacement(column: $0 * 3, row: 1)) })
        let canvas = WidgetCanvasSize(columns: 8, rows: 4)
        return AppSettings(
            refreshIntervalSeconds: 10,
            showsTopBarHandle: true,
            theme: .dark,
            visibleWidgets: widgets,
            widgetSizes: sizes,
            widgetPlacements: placements,
            canvasSize: canvas,
            dashboardPages: [DashboardPage(
                id: pageID, name: "Ana Sayfa", nameKind: .home,
                visibleWidgets: widgets, widgetSizes: sizes, widgetPlacements: placements, canvasSize: canvas
            )],
            activeDashboardPageID: pageID
        )
    }

    func testFileShelfTileMigratesToSecureShelfInPlace() throws {
        let entry = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "fileShelf"), "the fileShelf → secure-shelf row is missing")
        XCTAssertEqual(entry.packageID, Self.packageID)
        guard case .package(_, let bundled) = entry.target else { return XCTFail("target") }
        XCTAssertFalse(bundled, "Secure Shelf comes from the migration set, not the app bundle")

        let before = settings(with: [.legacy("calendar"), .legacy("fileShelf")])
        let after = before.migratingBuiltIns([entry]) { _ in }
        let secure = DashboardWidgetID.package(Self.packageID)
        let page = try XCTUnwrap(after.dashboardPages.first)
        XCTAssertEqual(page.visibleWidgets, [.legacy("calendar"), secure])
        XCTAssertEqual(page.widgetSizes[secure], .threeByTwo)
        XCTAssertEqual(page.widgetPlacements[secure], AppWidgetPlacement(column: 3, row: 1))
        XCTAssertNil(page.widgetSizes[.legacy("fileShelf")])
        // The normal file-shelf package is installed for the user but never placed by this migration.
        XCTAssertFalse(page.visibleWidgets.contains(.package(WidgetPackageID(rawValue: "app.macmaxxing.file-shelf"))))
    }

    func testLegacyProjectionShowsSecureShelfAsFileShelf() throws {
        _ = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: "fileShelf"), "the fileShelf → secure-shelf row is missing")
        let secure = DashboardWidgetID.package(Self.packageID)
        let page = try XCTUnwrap(settings(with: [secure]).dashboardPages.first)
        let legacy = page.legacyProjection
        XCTAssertEqual(legacy.visibleWidgets, [.legacy("fileShelf")])
        XCTAssertEqual(legacy.widgetSizes[.legacy("fileShelf")], .threeByTwo)
        XCTAssertEqual(legacy.widgetPlacements[.legacy("fileShelf")], AppWidgetPlacement(column: 0, row: 1))
    }
}
