import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class PackageInstanceRelocationTests: XCTestCase {
    private let package = DashboardWidgetID.package(WidgetPackageID(rawValue: "app.macmaxxing.system-health"))
    private let other = DashboardWidgetID.package(WidgetPackageID(rawValue: "com.example.other"))
    private let pageA = UUID(uuidString: "00000000-0000-0000-0000-0000000000A1")!
    private let pageB = UUID(uuidString: "00000000-0000-0000-0000-0000000000B2")!
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PackageInstanceRelocation-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    func testMovingInstanceToAnotherPageCarriesSettingsAndStorage() throws {
        let storage = PackageWidgetStorage(directory: directory)
        let from = WidgetInstanceID(pageID: pageA, widget: package)
        let to = WidgetInstanceID(pageID: pageB, widget: package)
        let untouched = WidgetInstanceID(pageID: pageA, widget: other)
        var settings: [String: [String: JSONValue]] = [
            from.storageKey: ["alerts": .bool(true)],
            untouched.storageKey: ["mode": .string("b")]
        ]
        try storage.save(.object(["notes": .string("kept")]), for: from)
        try storage.save(.object(["n": .number(1)]), for: untouched)

        try PackageInstanceRelocation.relocate(from: from, to: to, settings: &settings, storage: storage)

        XCTAssertEqual(settings[to.storageKey], ["alerts": .bool(true)])
        XCTAssertNil(settings[from.storageKey], "no orphan settings under the old key")
        XCTAssertEqual(storage.load(for: to), .object(["notes": .string("kept")]))
        XCTAssertEqual(storage.load(for: from), .null, "no orphan storage under the old key")
        XCTAssertEqual(settings[untouched.storageKey], ["mode": .string("b")])
        XCTAssertEqual(storage.load(for: untouched), .object(["n": .number(1)]))
        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path)
        XCTAssertEqual(files.count, 2, "one file per remaining instance: \(files)")
    }

    func testRelocationWithoutStorageRemovesAStaleFileAtTheNewKey() throws {
        let storage = PackageWidgetStorage(directory: directory)
        let from = WidgetInstanceID(pageID: pageA, widget: package)
        let to = WidgetInstanceID(pageID: pageB, widget: package)
        try storage.save(.object(["old": .bool(true)]), for: to)
        var settings: [String: [String: JSONValue]] = [from.storageKey: [:]]
        try PackageInstanceRelocation.relocate(from: from, to: to, settings: &settings, storage: storage)
        XCTAssertEqual(storage.load(for: to), .null)
        XCTAssertEqual(settings[to.storageKey], [:])
    }

    func testPageMoveFindsTheInstanceThatLeftAnotherPage() {
        let from = WidgetInstanceID(pageID: pageA, widget: package)
        let to = WidgetInstanceID(pageID: pageB, widget: package)
        let before = [page(pageA, [package, other]), page(pageB, [])]
        let after = [page(pageA, [other]), page(pageB, [package])]
        XCTAssertEqual(
            PackageInstanceRelocation.moves(previous: before, next: after, settings: [from.storageKey: [:]]).map { [$0.from, $0.to] },
            [[from, to]]
        )
        // Removed in one save and placed on another page later: its orphaned settings follow.
        let removed = [page(pageA, [other]), page(pageB, [])]
        XCTAssertEqual(
            PackageInstanceRelocation.moves(previous: removed, next: after, settings: [from.storageKey: ["a": .bool(true)]]).map { [$0.from, $0.to] },
            [[from, to]]
        )
        // A new instance that already has settings, or a plain add with nothing to carry, is left alone.
        XCTAssertTrue(PackageInstanceRelocation.moves(previous: before, next: after, settings: [to.storageKey: [:]]).isEmpty)
        XCTAssertTrue(PackageInstanceRelocation.moves(previous: removed, next: after, settings: [:]).isEmpty)
        // Built-in widgets keep their global settings and are never relocated.
        let builtIn = DashboardWidgetID.legacy("calendar")
        XCTAssertTrue(PackageInstanceRelocation.moves(
            previous: [page(pageA, [builtIn]), page(pageB, [])],
            next: [page(pageA, []), page(pageB, [builtIn])],
            settings: [:]
        ).isEmpty)
    }

    private func page(_ id: UUID, _ widgets: [DashboardWidgetID]) -> DashboardPage {
        PackageWidgetTestFixture.page(id: id, widgets: widgets)
    }
}
