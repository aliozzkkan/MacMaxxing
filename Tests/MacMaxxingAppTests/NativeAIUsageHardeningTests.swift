import Foundation
@testable import MacMaxxingApp
import XCTest

final class NativeAIUsageHardeningTests: XCTestCase {
    private var temporaryRoot: URL!

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("NativeAIUsageHardening-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryRoot)
    }

    func testHomeContainedPathAcceptsOnlyPathsInsideHome() throws {
        let home = temporaryRoot.appendingPathComponent("home", isDirectory: true)
        let inside = home.appendingPathComponent(".codex", isDirectory: true)
        let outside = temporaryRoot.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: inside, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)

        XCTAssertNotNil(NativeAIUsageDataReader.homeContainedPath(inside.path, homeDirectory: home.path))
        XCTAssertNil(NativeAIUsageDataReader.homeContainedPath(outside.path, homeDirectory: home.path))
        XCTAssertNil(NativeAIUsageDataReader.homeContainedPath(home.path + "/../outside", homeDirectory: home.path))
        XCTAssertNil(NativeAIUsageDataReader.homeContainedPath("", homeDirectory: home.path))
        // Önek benzerliği (home2) ev klasörü sayılmamalı.
        let sibling = temporaryRoot.appendingPathComponent("home2", isDirectory: true)
        try FileManager.default.createDirectory(at: sibling, withIntermediateDirectories: true)
        XCTAssertNil(NativeAIUsageDataReader.homeContainedPath(sibling.path, homeDirectory: home.path))
    }

    func testHomeContainedPathRejectsSymlinkEscapingHome() throws {
        let home = temporaryRoot.appendingPathComponent("home", isDirectory: true)
        let outside = temporaryRoot.appendingPathComponent("outside", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: outside, withIntermediateDirectories: true)
        let link = home.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: outside)
        XCTAssertNil(NativeAIUsageDataReader.homeContainedPath(link.path, homeDirectory: home.path))
    }

    func testFormURLEncodingEscapesReservedCharacters() {
        XCTAssertEqual(NativeAIUsageDataReader.formURLEncoded("a&b+c=d/e"), "a%26b%2Bc%3Dd%2Fe")
        XCTAssertEqual(NativeAIUsageDataReader.formURLEncoded("Az09-._~"), "Az09-._~")
    }

    func testPrivateFileWriterCreatesOwnerOnlyFileAndDirectory() throws {
        let file = temporaryRoot
            .appendingPathComponent("MacMaxxing", isDirectory: true)
            .appendingPathComponent("openusage-widget-cache.json")
        try PrivateFileWriter.write(Data("{}".utf8), to: file)
        try PrivateFileWriter.write(Data("{\"a\":1}".utf8), to: file)

        let fileMode = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? Int
        let dirMode = try FileManager.default.attributesOfItem(atPath: file.deletingLastPathComponent().path)[.posixPermissions] as? Int
        XCTAssertEqual(fileMode, 0o600)
        XCTAssertEqual(dirMode, 0o700)
        XCTAssertEqual(try Data(contentsOf: file), Data("{\"a\":1}".utf8))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: file.deletingLastPathComponent().path),
                       ["openusage-widget-cache.json"])
    }
}
