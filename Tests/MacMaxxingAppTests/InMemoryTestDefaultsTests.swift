import Foundation
import XCTest

final class InMemoryTestDefaultsTests: XCTestCase {
    func testSuiteSharesValuesWithoutWritingPreferenceFilesAndClearsOnCleanup() throws {
        let suite = "MacMaxxingAppTests.NoDisk.\(UUID().uuidString)"
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Preferences/\(suite).plist")
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: "enabled")
        defaults.set(5, forKey: "count")
        defaults.set(1.5, forKey: "speed")
        defaults.set("test", forKey: "title")
        defaults.set(Data([1, 2]), forKey: "data")
        defaults.set(["one", "two"], forKey: "items")
        defaults.set(["key": "value"], forKey: "mapping")
        defaults.register(defaults: ["fallback": "registered"])
        XCTAssertTrue(defaults.synchronize())
        let reloaded = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        XCTAssertTrue(reloaded.bool(forKey: "enabled"))
        XCTAssertEqual(reloaded.integer(forKey: "count"), 5)
        XCTAssertEqual(reloaded.double(forKey: "speed"), 1.5)
        XCTAssertEqual(reloaded.string(forKey: "title"), "test")
        XCTAssertEqual(reloaded.data(forKey: "data"), Data([1, 2]))
        XCTAssertEqual(reloaded.stringArray(forKey: "items"), ["one", "two"])
        XCTAssertEqual(reloaded.dictionary(forKey: "mapping") as? [String: String], ["key": "value"])
        XCTAssertEqual(defaults.string(forKey: "fallback"), "registered")
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        defaults.removePersistentDomain(forName: suite)
        XCTAssertTrue(reloaded.dictionaryRepresentation().isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
    }

    func testApplicationTestFixturesCannotCreateDiskBackedDefaults() throws {
        let folder = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        let forbidden = try NSRegularExpression(pattern: #"\bUserDefaults\s*\(\s*suiteName\s*:|\bclass\s+\w+\s*:\s*UserDefaults\b"#)
        for file in try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            where file.pathExtension == "swift" && file.lastPathComponent != "InMemoryTestDefaults.swift" {
            let source = try String(contentsOf: file, encoding: .utf8)
            XCTAssertNil(forbidden.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
                         "Use InMemoryTestDefaults in \(file.lastPathComponent); disk integration tests need an isolated temporary environment.")
        }
    }
}
