import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class PackageWidgetStorageTests: XCTestCase {
    private let widget = DashboardWidgetID.package(WidgetPackageID(rawValue: "com.example.storage"))
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("PackageWidgetStorage-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var date = Date(timeIntervalSince1970: 1_000_000)
        var now: Date { lock.lock(); defer { lock.unlock() }; return date }
        func advance(_ seconds: TimeInterval) { lock.lock(); date = date.addingTimeInterval(seconds); lock.unlock() }
    }

    private func value(_ n: Double) -> JSONValue { .object(["n": .number(n)]) }

    private func files() -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.pathExtension == "json" }
    }

    func testFirstWriteIsImmediateAndLaterWritesWaitInMemory() throws {
        let clock = Clock()
        let storage = PackageWidgetStorage(directory: directory, writeInterval: 3_600) { clock.now }
        let id = WidgetInstanceID(pageID: UUID(), widget: widget)

        try storage.save(value(1), for: id)
        XCTAssertEqual(PackageWidgetStorage(directory: directory).load(for: id), value(1))

        clock.advance(1)
        try storage.save(value(2), for: id)
        try storage.save(value(3), for: id)
        XCTAssertEqual(storage.load(for: id), value(3), "reads return the latest in-memory value")
        XCTAssertEqual(PackageWidgetStorage(directory: directory).load(for: id), value(1), "disk still holds the first write")

        storage.flushAll()
        XCTAssertEqual(PackageWidgetStorage(directory: directory).load(for: id), value(3))
    }

    func testTrailingWriteHappensAfterTheInterval() async throws {
        let storage = PackageWidgetStorage(directory: directory, writeInterval: 0.3)
        let id = WidgetInstanceID(pageID: UUID(), widget: widget)
        try storage.save(value(1), for: id)
        try storage.save(value(2), for: id)
        XCTAssertEqual(PackageWidgetStorage(directory: directory).load(for: id), value(1))

        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertEqual(PackageWidgetStorage(directory: directory).load(for: id), value(2))
    }

    func testFlushForInstanceWritesPendingValue() async throws {
        let clock = Clock()
        let storage = PackageWidgetStorage(directory: directory, writeInterval: 3_600) { clock.now }
        let id = WidgetInstanceID(pageID: UUID(), widget: widget)
        try storage.save(value(1), for: id)
        try storage.save(value(2), for: id)

        storage.flush(for: id)
        storage.flushAll() // drains the serial write queue
        XCTAssertEqual(PackageWidgetStorage(directory: directory).load(for: id), value(2))
    }

    func testNullDeletesTheFileAndDropsPendingValue() throws {
        let clock = Clock()
        let storage = PackageWidgetStorage(directory: directory, writeInterval: 3_600) { clock.now }
        let id = WidgetInstanceID(pageID: UUID(), widget: widget)
        try storage.save(value(1), for: id)
        XCTAssertEqual(files().count, 1)
        try storage.save(value(2), for: id)

        try storage.save(.null, for: id)
        storage.flushAll()
        XCTAssertEqual(files().count, 0)
        XCTAssertEqual(storage.load(for: id), .null)
    }

    func testStorageFilesArePrivate() throws {
        let storage = PackageWidgetStorage(directory: directory)
        let id = WidgetInstanceID(pageID: UUID(), widget: widget)
        try storage.save(value(1), for: id)

        let file = try XCTUnwrap(files().first)
        let fileMode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        let directoryMode = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int
        XCTAssertEqual(fileMode, 0o600)
        XCTAssertEqual(directoryMode, 0o700)
    }
}
