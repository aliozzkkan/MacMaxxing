import Foundation
@testable import MacMaxxingApp
import XCTest

final class ArchiveExtractorLimitsTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("macmaxxing-archive-limits-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("payload"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("out"), withIntermediateDirectories: true)
        try Data(repeating: 0x41, count: 4_096).write(to: root.appendingPathComponent("payload/big.txt"))
        try "x".write(to: root.appendingPathComponent("payload/small.txt"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    private func makeTar() throws -> URL {
        let archive = root.appendingPathComponent("data.tar")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/bsdtar")
        process.arguments = ["-cf", archive.path, "payload"]
        process.currentDirectoryURL = root
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        XCTAssertEqual(process.terminationStatus, 0)
        return archive
    }

    func testListingSizesAreSummed() {
        let listing = """
        drwxr-xr-x  0 501    20          0 Nov  3 10:00 payload/
        -rw-r--r--  0 501    20       4096 Nov  3 10:00 payload/big file.txt
        -rw-r--r--  0 501    20          1 Nov  3 10:00 payload/small.txt
        lrwxr-xr-x  0 501    20          0 Nov  3 10:00 payload/link -> small.txt
        """
        XCTAssertEqual(ArchiveExtractor.totalSize(inListing: listing), 4_097)
        XCTAssertEqual(ArchiveExtractor.totalSize(inListing: "garbage\n\n"), 0)
    }

    func testVerifySizeRefusesOversizedAndUnfittingArchives() {
        XCTAssertNoThrow(try ArchiveExtractor.verifySize(100, limit: 100, availableSpace: 100))
        XCTAssertThrowsError(try ArchiveExtractor.verifySize(101, limit: 100, availableSpace: nil)) {
            XCTAssertEqual($0 as? ArchiveExtractionError, .failed("archive too large"))
        }
        XCTAssertThrowsError(try ArchiveExtractor.verifySize(50, limit: 100, availableSpace: 10)) {
            XCTAssertEqual($0 as? ArchiveExtractionError, .failed("not enough space"))
        }
    }

    func testExtractionAboveTheCapIsRefusedBeforeAnythingIsWritten() async throws {
        let archive = try makeTar()
        let output = root.appendingPathComponent("out")
        do {
            _ = try await ArchiveExtractor.extract(archive, outputDirectory: output, maximumBytes: 1_000)
            XCTFail("expected a refusal")
        } catch {
            XCTAssertEqual(error as? ArchiveExtractionError, .failed("archive too large"))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), [], "no staging folder was created")
    }

    func testExtractionUnderTheCapStillWorks() async throws {
        let archive = try makeTar()
        let output = root.appendingPathComponent("out")
        let result = try await ArchiveExtractor.extract(archive, outputDirectory: output, maximumBytes: 1_000_000)
        XCTAssertEqual(result.folder.lastPathComponent, "data")
        let names = try FileManager.default.contentsOfDirectory(atPath: result.folder.path).sorted()
        XCTAssertEqual(names, ["big.txt", "small.txt"])
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), ["data"])
    }
}
