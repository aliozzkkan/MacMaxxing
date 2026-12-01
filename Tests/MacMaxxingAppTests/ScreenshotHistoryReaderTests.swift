import Foundation
@testable import MacMaxxingApp
import XCTest

final class ScreenshotHistoryReaderTests: LocalizedTestCase {
    func testPermissionDeniedScreenshotKeepsRecoveryActionPath() {
        let path = "/Desktop/Screenshot.png"
        let result = ScreenshotHistoryReader.actionablePath(for: path) { path in
            ScreenshotHistoryReader.availability(of: path, inspect: { _ in
                throw CocoaError(.fileReadNoPermission)
            }, directoryNames: { _ in
                XCTFail("Permission denial must not be treated as a missing file")
                return []
            })
        }
        XCTAssertEqual(result, path)
    }

    func testConfirmedMissingScreenshotHidesActionsButOfflineParentKeepsThem() {
        let path = "/Volumes/Offline/Screenshot.png"
        let missing = ScreenshotHistoryReader.actionablePath(for: path) { path in
            ScreenshotHistoryReader.availability(of: path, inspect: { _ in
                throw CocoaError(.fileReadNoSuchFile)
            }, directoryNames: { _ in [] })
        }
        XCTAssertNil(missing)
        let offline = ScreenshotHistoryReader.actionablePath(for: path) { path in
            ScreenshotHistoryReader.availability(of: path, inspect: { _ in
                throw CocoaError(.fileReadNoSuchFile)
            }, directoryNames: { _ in throw CocoaError(.fileReadNoSuchFile) })
        }
        XCTAssertEqual(offline, path)
    }

    func testReadKeepsOnlyScreenshotImagesAndOrdersNewestFirst() throws {
        let directory = try makeTemporaryDirectory(prefix: "ScreenshotReaderFiltering")
        defer { try? FileManager.default.removeItem(at: directory) }
        let (defaults, suiteName) = makeDefaults(location: directory)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let older = directory.appendingPathComponent("Screen Shot older.png")
        let newer = directory.appendingPathComponent("Ekran Görüntüsü newer.jpg")
        let ordinaryImage = directory.appendingPathComponent("holiday.png")
        let misleadingText = directory.appendingPathComponent("Screenshot notes.txt")
        try writeFile(older, modifiedAt: Date(timeIntervalSince1970: 100))
        try writeFile(newer, modifiedAt: Date(timeIntervalSince1970: 200))
        try writeFile(ordinaryImage, modifiedAt: Date(timeIntervalSince1970: 300))
        try writeFile(misleadingText, modifiedAt: Date(timeIntervalSince1970: 400))

        let snapshot = ScreenshotHistoryReader.read(defaults: defaults)

        XCTAssertEqual(snapshot.items.map(\.name), [newer.lastPathComponent, older.lastPathComponent])
    }

    func testReadLimitsHistoryToTwentyNewestScreenshots() throws {
        let directory = try makeTemporaryDirectory(prefix: "ScreenshotReaderLimit")
        defer { try? FileManager.default.removeItem(at: directory) }
        let (defaults, suiteName) = makeDefaults(location: directory)
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let files = try (0..<22).map { index -> URL in
            let url = directory.appendingPathComponent("Screenshot \(index).png")
            try writeFile(url, modifiedAt: Date(timeIntervalSince1970: TimeInterval(index)))
            return url
        }

        let snapshot = ScreenshotHistoryReader.read(defaults: defaults)

        XCTAssertEqual(snapshot.items.count, 20)
        XCTAssertEqual(snapshot.items.first?.name, files[21].lastPathComponent)
        XCTAssertEqual(snapshot.items.last?.name, files[2].lastPathComponent)
    }

    private func makeDefaults(location: URL) -> (defaults: UserDefaults, suiteName: String) {
        let suiteName = "MacMaxxingAppTests.ScreenshotHistoryReader.\(UUID().uuidString)"
        let defaults = InMemoryTestDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
        defaults.set(location.path, forKey: "location")
        return (defaults, suiteName)
    }

    private func makeTemporaryDirectory(prefix: String) throws -> URL {
        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacMaxxing\(prefix)-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        return directory
    }

    private func writeFile(_ url: URL, modifiedAt: Date) throws {
        try Data("test".utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: modifiedAt], ofItemAtPath: url.path)
    }
}
