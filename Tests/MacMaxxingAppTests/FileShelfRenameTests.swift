import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class FileShelfRenameTests: LocalizedTestCase {
    private func makeDirectory() throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacMaxxingRenameTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    func testValidationRules() throws {
        XCTAssertThrowsError(try FileShelfRenameService.validatedName("   ", originalName: "a.txt")) {
            XCTAssertEqual($0 as? FileShelfRenameError, .emptyName)
        }
        XCTAssertThrowsError(try FileShelfRenameService.validatedName("a/b", originalName: "a.txt")) {
            XCTAssertEqual($0 as? FileShelfRenameError, .invalidCharacters)
        }
        XCTAssertThrowsError(try FileShelfRenameService.validatedName("a:b", originalName: "a.txt")) {
            XCTAssertEqual($0 as? FileShelfRenameError, .invalidCharacters)
        }
        XCTAssertThrowsError(try FileShelfRenameService.validatedName(String(repeating: "x", count: 300), originalName: "a")) {
            XCTAssertEqual($0 as? FileShelfRenameError, .tooLong)
        }
        XCTAssertEqual(try FileShelfRenameService.validatedName("rapor", originalName: "taslak.pdf"), "rapor.pdf")
        XCTAssertEqual(try FileShelfRenameService.validatedName("rapor.docx", originalName: "taslak.pdf"), "rapor.docx")
        XCTAssertEqual(try FileShelfRenameService.validatedName("  not  ", originalName: "klasor"), "not")
    }

    func testRenameOnDiskKeepsExtensionAndRefusesToOverwrite() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let source = directory.appendingPathComponent("eski.txt")
        let other = directory.appendingPathComponent("var.txt")
        try Data("a".utf8).write(to: source)
        try Data("b".utf8).write(to: other)

        XCTAssertThrowsError(try FileShelfRenameService.rename(path: source.path, to: "var")) {
            XCTAssertEqual($0 as? FileShelfRenameError, .alreadyExists("var.txt"))
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try String(contentsOf: other, encoding: .utf8), "b")

        let renamed = try FileShelfRenameService.rename(path: source.path, to: "yeni")
        XCTAssertEqual(renamed.lastPathComponent, "yeni.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: source.path))
        XCTAssertEqual(try String(contentsOf: renamed, encoding: .utf8), "a")

        XCTAssertThrowsError(try FileShelfRenameService.rename(path: directory.appendingPathComponent("yok.txt").path, to: "x")) {
            XCTAssertEqual($0 as? FileShelfRenameError, .missingSource)
        }
    }

    @MainActor
    func testShelfEntryIsReplacedInPlace() throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let suite = "MacMaxxingRenameShelf-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let urls = ["bir.txt", "iki.txt", "uc.txt"].map { directory.appendingPathComponent($0) }
        for url in urls { try Data("x".utf8).write(to: url) }
        let store = FileShelfStore(defaults: defaults)
        store.add(urls: urls)
        store.add(text: "Not metni")

        let middle = try XCTUnwrap(store.item(path: urls[1].path))
        let updated = try FileShelfRenameService.rename(item: middle, to: "ikinci", in: store)
        XCTAssertEqual(updated.name, "ikinci.txt")
        XCTAssertEqual(store.items.map(\.name), ["bir.txt", "ikinci.txt", "uc.txt", "Not metni"])
        XCTAssertNil(store.item(path: urls[1].path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("ikinci.txt").path))

        // Persisted in the same order.
        XCTAssertEqual(FileShelfStore(defaults: defaults).items.map(\.name), ["bir.txt", "ikinci.txt", "uc.txt", "Not metni"])

        // Text renames only the label.
        let text = try XCTUnwrap(store.items.last)
        let relabelled = try FileShelfRenameService.rename(item: text, to: "Toplantı notu", in: store)
        XCTAssertEqual(relabelled.name, "Toplantı notu")
        XCTAssertEqual(relabelled.path, "Not metni")
        XCTAssertEqual(store.items.count, 4)
        XCTAssertThrowsError(try FileShelfRenameService.rename(item: relabelled, to: " ", in: store))
    }
}
