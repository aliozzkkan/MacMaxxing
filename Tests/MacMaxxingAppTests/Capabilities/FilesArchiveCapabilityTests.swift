import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

/// `files.archive` and its extractor. Archives are built at run time with the system tools in a
/// temporary folder that is removed afterwards.
@MainActor
final class FilesArchiveCapabilityTests: XCTestCase {
    private var root: URL!
    private var source: URL!
    private var output: URL!
    private let packageID = WidgetPackageID(rawValue: "app.macmaxxing.archive-extractor")

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("macmaxxing-archive-tests-\(UUID().uuidString)", isDirectory: true)
        source = root.appendingPathComponent("source", isDirectory: true)
        output = root.appendingPathComponent("out", isDirectory: true)
        try FileManager.default.createDirectory(at: source.appendingPathComponent("payload/sub"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        try "hello".write(to: source.appendingPathComponent("payload/hello.txt"), atomically: true, encoding: .utf8)
        try "nested".write(to: source.appendingPathComponent("payload/sub/b.txt"), atomically: true, encoding: .utf8)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: root)
    }

    @discardableResult
    private func run(_ tool: String, _ arguments: [String], in directory: URL? = nil) throws -> Int32 {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: tool)
        process.arguments = arguments
        process.currentDirectoryURL = directory ?? source
        process.environment = ProcessInfo.processInfo.environment.merging(["COPYFILE_DISABLE": "1"]) { _, new in new }
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()
        return process.terminationStatus
    }

    private func names(in folder: URL) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
    }

    // MARK: Extractor

    func testZipExtractsAndUnwrapsTheSingleTopFolder() async throws {
        let archive = root.appendingPathComponent("payload.zip")
        try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", "payload", archive.path])
        let result = try await ArchiveExtractor.extract(archive, outputDirectory: output)

        XCTAssertEqual(result.folder.lastPathComponent, "payload")
        XCTAssertEqual(names(in: result.folder), ["hello.txt", "sub"], "no payload/payload nesting")
        XCTAssertEqual(try String(contentsOf: result.folder.appendingPathComponent("sub/b.txt"), encoding: .utf8), "nested")
        XCTAssertGreaterThanOrEqual(result.itemCount, 3)
        XCTAssertEqual(names(in: output), ["payload"], "the hidden staging folder is gone")
    }

    func testZipWithSeveralTopLevelItemsKeepsThemInANamedFolder() async throws {
        let archive = root.appendingPathComponent("flat.zip")
        try run("/usr/bin/ditto", ["-c", "-k", "payload", archive.path])
        let result = try await ArchiveExtractor.extract(archive, outputDirectory: output)
        XCTAssertEqual(result.folder.lastPathComponent, "flat")
        XCTAssertEqual(names(in: result.folder), ["hello.txt", "sub"])
    }

    func testTarGzExtractsWithBothExtensionsRemovedFromTheName() async throws {
        let archive = root.appendingPathComponent("data.tar.gz")
        try run("/usr/bin/bsdtar", ["-czf", archive.path, "payload"])
        let result = try await ArchiveExtractor.extract(archive, outputDirectory: output)
        XCTAssertEqual(result.folder.lastPathComponent, "data")
        XCTAssertEqual(names(in: result.folder), ["hello.txt", "sub"])
        XCTAssertEqual(ArchiveExtractor.folderName(for: URL(fileURLWithPath: "/x/Yedek.TAR.GZ")), "Yedek")
        XCTAssertEqual(ArchiveExtractor.folderName(for: URL(fileURLWithPath: "/x/a.b.tgz")), "a.b")
    }

    func testExistingFolderGetsANumberedName() async throws {
        let archive = root.appendingPathComponent("payload.zip")
        try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", "payload", archive.path])
        _ = try await ArchiveExtractor.extract(archive, outputDirectory: output)
        let second = try await ArchiveExtractor.extract(archive, outputDirectory: output)
        XCTAssertEqual(second.folder.lastPathComponent, "payload 2")
    }

    func testUnsupportedExtensionIsRejected() async throws {
        let file = root.appendingPathComponent("notes.txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        XCTAssertNil(ArchiveExtractor.kind(of: file))
        XCTAssertEqual(ArchiveExtractor.kind(of: URL(fileURLWithPath: "/x/a.7z")), .bsdtar)
        XCTAssertEqual(ArchiveExtractor.kind(of: URL(fileURLWithPath: "/x/a.zip")), .zip)
        XCTAssertNil(ArchiveExtractor.kind(of: URL(fileURLWithPath: "/x/.zip")), "a bare extension is not an archive name")
        do {
            _ = try await ArchiveExtractor.extract(file, outputDirectory: output)
            XCTFail("expected unsupported")
        } catch {
            XCTAssertEqual(error as? ArchiveExtractionError, .unsupported)
        }
        XCTAssertEqual(names(in: output), [])
    }

    func testTraversalEntriesNeverLeaveTheDestination() async throws {
        let tar = root.appendingPathComponent("evil.tar")
        try run("/usr/bin/bsdtar", ["-cPf", tar.path, "-s", "|^payload/hello.txt|../escaped.txt|", "payload/hello.txt"])
        let zip = root.appendingPathComponent("evil.zip")
        try run("/usr/bin/bsdtar", ["--format", "zip", "-cPf", zip.path, "-s", "|^payload/hello.txt|../escaped.txt|", "payload/hello.txt"])
        for archive in [tar, zip] {
            do {
                _ = try await ArchiveExtractor.extract(archive, outputDirectory: output)
                XCTFail("\(archive.lastPathComponent) must not extract")
            } catch let error as ArchiveExtractionError {
                XCTAssertEqual(error, .unsafe, archive.lastPathComponent)
            }
        }
        XCTAssertEqual(names(in: output), [], "nothing was left behind, staging included")
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appendingPathComponent("escaped.txt").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: output.deletingLastPathComponent().appendingPathComponent("escaped.txt").path))
        XCTAssertTrue(ArchiveExtractor.isUnsafe(entry: "../a"))
        XCTAssertTrue(ArchiveExtractor.isUnsafe(entry: "/etc/passwd"))
        XCTAssertTrue(ArchiveExtractor.isUnsafe(entry: "a/../../b"))
        XCTAssertFalse(ArchiveExtractor.isUnsafe(entry: "a/..b/c"))
        XCTAssertFalse(ArchiveExtractor.isUnsafe(entry: "~$doc.docx"))
    }

    func testSymlinkPointingOutsideIsRemoved() async throws {
        let links = root.appendingPathComponent("links", isDirectory: true)
        try FileManager.default.createDirectory(at: links, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(atPath: links.appendingPathComponent("outside").path, withDestinationPath: "/etc")
        try FileManager.default.createSymbolicLink(atPath: links.appendingPathComponent("up").path, withDestinationPath: "../../..")
        try FileManager.default.createSymbolicLink(atPath: links.appendingPathComponent("inside").path, withDestinationPath: "file.txt")
        try "x".write(to: links.appendingPathComponent("file.txt"), atomically: true, encoding: .utf8)
        let archive = root.appendingPathComponent("links.tar")
        try run("/usr/bin/bsdtar", ["-cf", archive.path, "-C", links.path, "outside", "up", "inside", "file.txt"])

        let result = try await ArchiveExtractor.extract(archive, outputDirectory: output)
        XCTAssertEqual(names(in: result.folder), ["file.txt", "inside"], "escaping links are removed, the harmless one stays")
    }

    func testPasswordProtectedZipFailsAsEncrypted() async throws {
        let archive = root.appendingPathComponent("secret.zip")
        try run("/usr/bin/zip", ["-q", "-P", "pw", archive.path, "payload/hello.txt"])
        do {
            _ = try await ArchiveExtractor.extract(archive, outputDirectory: output)
            XCTFail("expected encrypted")
        } catch {
            XCTAssertEqual(error as? ArchiveExtractionError, .encrypted)
        }
        XCTAssertEqual(names(in: output), [])
    }

    func testCorruptArchiveFailsAndLeavesNothing() async throws {
        let archive = root.appendingPathComponent("broken.tar.gz")
        try "not an archive".write(to: archive, atomically: true, encoding: .utf8)
        do {
            _ = try await ArchiveExtractor.extract(archive, outputDirectory: output)
            XCTFail("expected a failure")
        } catch {
            XCTAssertEqual((error as? ArchiveExtractionError)?.code, "failed")
        }
        XCTAssertEqual(names(in: output), [])
    }

    // MARK: Capability

    private func makeCapability(
        revealed: @escaping @MainActor ([URL]) -> Void = { _ in },
        chosen: [URL] = []
    ) -> (FilesArchiveCapability, WidgetContentStore) {
        let content = WidgetContentStore()
        return (FilesArchiveCapability(content: content, outputDirectory: output, chooser: { chosen }, revealer: revealed, opener: { _ in true }), content)
    }

    private func files(_ handles: [String]) -> JSONValue {
        .array(handles.map { .object(["kind": .string("file"), "handle": .string($0)]) })
    }

    private func jobs(_ capability: FilesArchiveCapability) async throws -> [JSONValue] {
        guard case .array(let list)? = try await capability.invoke(method: "jobs", arguments: .null)["jobs"] else { return [] }
        return list
    }

    func testExtractRunsAJobAndExposesOnlyNames() async throws {
        let archive = root.appendingPathComponent("payload.zip")
        try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", "payload", archive.path])
        var revealed: [URL] = []
        let (capability, content) = makeCapability(revealed: { revealed += $0 })
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        let handle = content.register(.file(archive), owner: .instance(instance))

        let started = try await capability.invoke(
            method: "extract", arguments: .object(["items": files([handle]), "reveal": .bool(true)]), from: instance)
        guard case .array(let ids)? = started["jobIds"] else { return XCTFail("no jobIds") }
        XCTAssertEqual(ids.count, 1)
        await capability.waitForJobs()

        let list = try await jobs(capability)
        XCTAssertEqual(list.count, 1)
        XCTAssertEqual(list[0]["title"]?.stringValue, "payload.zip")
        XCTAssertEqual(list[0]["state"]?.stringValue, "done")
        XCTAssertEqual(list[0]["error"]?.stringValue, "")
        XCTAssertGreaterThanOrEqual(list[0]["itemCount"]?.doubleValue ?? 0, 3)
        let encoded = String(decoding: try JSONEncoder().encode(JSONValue.array(list)), as: UTF8.self)
        XCTAssertFalse(encoded.contains(root.path), "no filesystem path reaches the script")
        XCTAssertEqual(revealed.map(\.lastPathComponent), ["payload"], "reveal was requested")
        XCTAssertEqual(names(in: output), ["payload"])

        let reveal = try await capability.invoke(method: "reveal", arguments: .object(["jobId": ids[0]]))
        XCTAssertEqual(reveal, .bool(true))
        _ = try await capability.invoke(method: "dismissJobs", arguments: .null)
        let remaining = try await jobs(capability)
        XCTAssertTrue(remaining.isEmpty)
    }

    func testUnsupportedFileBecomesAFailedJobWithCode() async throws {
        let file = root.appendingPathComponent("notes.txt")
        try "x".write(to: file, atomically: true, encoding: .utf8)
        let (capability, content) = makeCapability()
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        let handle = content.register(.file(file), owner: .instance(instance))
        _ = try await capability.invoke(method: "extract", arguments: .object(["items": files([handle])]), from: instance)
        await capability.waitForJobs()
        let list = try await jobs(capability)
        XCTAssertEqual(list.first?["state"]?.stringValue, "failed")
        XCTAssertEqual(list.first?["error"]?.stringValue, "unsupported")
    }

    func testForeignAndUnknownHandlesAreRejected() async throws {
        let archive = root.appendingPathComponent("payload.zip")
        try run("/usr/bin/ditto", ["-c", "-k", "--keepParent", "payload", archive.path])
        let (capability, content) = makeCapability()
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        let other = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        let foreign = content.register(.file(archive), owner: .instance(other))
        let text = content.register(.text("hello"), owner: .instance(instance))
        do {
            _ = try await capability.invoke(
                method: "extract", arguments: .object(["items": files([foreign, "h_unknown", text])]), from: instance)
            XCTFail("nothing usable was passed")
        } catch {
            XCTAssertTrue(error is FilesArchiveCapabilityError)
        }
        let list = try await jobs(capability)
        XCTAssertTrue(list.isEmpty, "no job was started for a foreign handle")
        XCTAssertEqual(names(in: output), [])
        do {
            _ = try await capability.invoke(method: "extract", arguments: .object(["items": files([foreign])]))
            XCTFail("extract needs the calling instance")
        } catch {
            XCTAssertTrue(error is FilesArchiveCapabilityError)
        }
    }

    func testChooseExtractsTheChosenArchives() async throws {
        let archive = root.appendingPathComponent("data.tar.gz")
        try run("/usr/bin/bsdtar", ["-czf", archive.path, "payload"])
        let (capability, _) = makeCapability(chosen: [archive])
        let started = try await capability.invoke(method: "choose", arguments: .object([:]))
        guard case .array(let ids)? = started["jobIds"] else { return XCTFail("no jobIds") }
        XCTAssertEqual(ids.count, 1)
        await capability.waitForJobs()
        let list = try await jobs(capability)
        XCTAssertEqual(list.first?["state"]?.stringValue, "done")
        XCTAssertEqual(names(in: output), ["data"])

        let (cancelled, _) = makeCapability(chosen: [])
        let none = try await cancelled.invoke(method: "choose", arguments: .null)
        XCTAssertEqual(none["jobIds"], .array([]))
    }

    func testJobMethodsAreUserActionsAndUnknownMethodsFail() async throws {
        for method in ["extract", "choose", "cancelJob", "reveal", "open", "dismissJobs"] {
            XCTAssertTrue(FilesArchiveCapability.userActionMethods.contains(method), method)
        }
        XCTAssertEqual(FilesArchiveCapability.permission, .fileRead)
        let (capability, _) = makeCapability()
        do {
            _ = try await capability.invoke(method: "nope", arguments: .null)
            XCTFail("unknown method")
        } catch {
            XCTAssertEqual(error as? WidgetCapabilityError, .unknownMethod("nope"))
        }
        let cancelled = try await capability.invoke(method: "cancelJob", arguments: .object(["jobId": .string("a_none")]))
        XCTAssertEqual(cancelled, .bool(false))
    }
}
