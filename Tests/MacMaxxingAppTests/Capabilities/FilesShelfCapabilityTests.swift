import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

@MainActor
private final class FakeShelfService: FileShelfServing {
    var shelf: [FileShelfItem] = []
    private(set) var addedURLs: [[URL]] = []
    private(set) var addedTexts: [String] = []
    private(set) var removed: [String] = []
    private(set) var cleared = 0
    private(set) var actions: [String] = []

    func items() -> [FileShelfItem] { shelf }

    func add(urls: [URL]) {
        addedURLs.append(urls)
        shelf += urls.map { FileShelfItem(name: $0.lastPathComponent, path: $0.path) }
    }

    func add(text: String) {
        addedTexts.append(text)
        shelf.append(FileShelfItem(name: text, path: text, kind: .text))
    }

    func open(_ item: FileShelfItem) -> Bool { actions.append("open \(item.name)"); return true }
    func reveal(_ item: FileShelfItem) -> Bool { actions.append("reveal \(item.name)"); return true }
    func copyFile(_ item: FileShelfItem) -> Bool { actions.append("copyFile \(item.name)"); return true }
    func copyPath(_ item: FileShelfItem) -> Bool { actions.append("copyPath \(item.name)"); return true }
    func quickLook(_ item: FileShelfItem) -> Bool { actions.append("quickLook \(item.name)"); return true }

    func remove(_ item: FileShelfItem) -> Bool {
        removed.append(item.path)
        shelf.removeAll { $0.path == item.path }
        return true
    }

    func clear() { cleared += 1; shelf = [] }
}

@MainActor
final class FilesShelfCapabilityTests: XCTestCase {
    private let packageID = WidgetPackageID(rawValue: "app.macmaxxing.file-shelf")

    private func makeCapability(_ service: FakeShelfService) -> (FilesShelfCapability, WidgetContentStore) {
        let content = WidgetContentStore()
        return (FilesShelfCapability(service: service, content: content), content)
    }

    private func bind(_ registry: WidgetCapabilityRegistry) async throws -> WidgetInstanceID {
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        let name = FilesShelfCapability.name
        await registry.bind(
            instance,
            declared: [WidgetCapabilityRequirement(name: name, version: 1)],
            grant: WidgetPackageGrant(packageID: packageID, version: "2.0.0", capabilities: [name], networkHosts: [], grantedAt: Date())
        )
        try await registry.acquire(name, for: instance)
        return instance
    }

    func testTopBarDropStillFillsShelfWithoutWidget() async throws {
        let service = FakeShelfService()
        let (capability, _) = makeCapability(service)
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let name = FilesShelfCapability.name
        // No widget is placed: the top bar drop and the command palette hold the capability.
        try await registry.acquire(name, forHostFeature: FamilyTwoCapabilities.topBarDropFeature)
        try await registry.acquire(name, forHostFeature: FamilyTwoCapabilities.commandPaletteFeature)
        var rendered = 0
        capability.onChange = { rendered += 1 }

        let dropped = URL(fileURLWithPath: "/Users/tester/Desktop/Rapor.pdf")
        capability.hostAdd(urls: [dropped])
        capability.hostAdd(text: "https://example.com/a")

        XCTAssertEqual(service.addedURLs, [[dropped]])
        XCTAssertEqual(service.addedTexts, ["https://example.com/a"])
        XCTAssertEqual(service.shelf.map(\.name), ["Rapor.pdf", "https://example.com/a"])
        XCTAssertEqual(rendered, 2, "the host re-renders after each add")

        // Both features can leave; the shelf's data stays with the host.
        await registry.release(name, forHostFeature: FamilyTwoCapabilities.topBarDropFeature)
        await registry.release(name, forHostFeature: FamilyTwoCapabilities.commandPaletteFeature)
        let listing = try await capability.invoke(method: "list", arguments: .null)
        guard case .array(let items)? = listing["items"] else { return XCTFail("no items") }
        XCTAssertEqual(items.count, 2)
    }

    func testDroppedHandlesAreAddedAsFiles() async throws {
        let service = FakeShelfService()
        let (capability, content) = makeCapability(service)
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        let other = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        let file = URL(fileURLWithPath: "/Users/tester/Desktop/Sunum.key")
        let fileHandle = content.register(.file(file), owner: .instance(instance))
        let textHandle = content.register(.text("https://example.com/doc"), owner: .instance(instance))
        let imageHandle = content.register(.text("not a shelf item"), owner: .instance(instance))
        let foreignHandle = content.register(.file(URL(fileURLWithPath: "/Users/tester/secret.txt")), owner: .instance(other))

        let added = try await capability.invoke(method: "add", arguments: .object(["items": .array([
            .object(["kind": .string("file"), "handle": .string(fileHandle), "name": .string("Sunum.key")]),
            .object(["kind": .string("url"), "handle": .string(textHandle)]),
            .object(["kind": .string("image"), "handle": .string(imageHandle)]),
            .object(["kind": .string("file"), "handle": .string(foreignHandle)]),
            .object(["kind": .string("file"), "handle": .string("h_unknown")])
        ])]), from: instance)

        XCTAssertEqual(added, .number(2), "only the instance's own file and url handles were added")
        XCTAssertEqual(service.addedURLs, [[file]])
        XCTAssertEqual(service.addedTexts, ["https://example.com/doc"])
        XCTAssertFalse(service.shelf.contains { $0.path.contains("secret") }, "another instance's handle is not honored")
        do {
            _ = try await capability.invoke(method: "add", arguments: .object(["items": .array([])]))
            XCTFail("add needs the calling instance")
        } catch {
            XCTAssertTrue(error is FilesShelfCapabilityError)
        }
    }

    func testRemoveFromTimerIsRejected() async throws {
        let service = FakeShelfService()
        service.shelf = [FileShelfItem(name: "Rapor.pdf", path: "/Users/tester/Desktop/Rapor.pdf")]
        let (capability, _) = makeCapability(service)
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let instance = try await bind(registry)
        let name = FilesShelfCapability.name
        let listing = try await registry.invoke(name, method: "list", arguments: .null, from: instance)
        guard case .array(let items)? = listing["items"], let id = items.first?["id"] else { return XCTFail("no items") }

        for method in ["remove", "clear", "open", "copyFile", "copyPath", "quickLook"] {
            let gated = await registry.requiresUserAction(name, method: method)
            XCTAssertTrue(gated, method)
            do {
                _ = try await registry.invoke(name, method: method, arguments: .object(["id": id]), from: instance)
                XCTFail("\(method) must not run from a timer")
            } catch {
                XCTAssertEqual(error as? WidgetCapabilityError, .requiresUserAction, method)
            }
        }
        XCTAssertTrue(service.removed.isEmpty)
        XCTAssertEqual(FilesShelfCapability.userActionMethods, [
            "clear", "remove", "open", "copyFile", "copyPath", "quickLook",
            "zip", "convertImage", "resizeImage", "removeBackground", "compressVideo", "mergePDF", "airDrop",
            "cancelJob", "dismissJobs",
            "extractAudio", "toWAV", "makeGIF", "trim", "convertMP4", "compressToSize", "stripMetadata", "splitPDF",
            "extractText"
        ])
        XCTAssertEqual(service.cleared, 0)

        let removed = try await registry.invoke(name, method: "remove", arguments: .object(["id": id]), from: instance, userInitiated: true)
        XCTAssertEqual(removed, .bool(true))
        XCTAssertEqual(service.removed, ["/Users/tester/Desktop/Rapor.pdf"])
        _ = try await registry.invoke(name, method: "clear", arguments: .null, from: instance, userInitiated: true)
        XCTAssertEqual(service.cleared, 1)
    }

    func testListUsesHandlesNotPathsAndActionsResolveIds() async throws {
        let service = FakeShelfService()
        service.shelf = [
            FileShelfItem(name: "Rapor.pdf", path: "/Users/tester/Desktop/Rapor.pdf"),
            FileShelfItem(name: "appnor.io", path: "https://appnor.io/private?token=1", kind: .link),
            FileShelfItem(name: "Not", path: "gizli not metni", kind: .text)
        ]
        let (capability, content) = makeCapability(service)

        let listing = try await capability.invoke(method: "list", arguments: .null)

        let text = String(decoding: try JSONEncoder().encode(listing), as: UTF8.self)
        XCTAssertFalse(text.contains("/Users/tester"), "a path reached the package")
        XCTAssertFalse(text.contains("token=1"))
        XCTAssertFalse(text.contains("gizli not metni"))
        guard case .array(let items)? = listing["items"] else { return XCTFail("no items") }
        XCTAssertEqual(items.compactMap { $0["kind"]?.stringValue }, ["file", "link", "text"])
        let fileHandle = try XCTUnwrap(items[0]["file"]?.stringValue)
        XCTAssertEqual(content.fileURL(for: fileHandle)?.lastPathComponent, "Rapor.pdf")
        XCTAssertTrue(items[0]["icon"]?.stringValue?.hasPrefix("h_") == true)
        XCTAssertEqual(items[1]["file"], .string(""), "links and text have no file handle")

        let id = try XCTUnwrap(items[0]["id"])
        for method in ["open", "reveal", "quickLook", "copyFile", "copyPath"] {
            _ = try await capability.invoke(method: method, arguments: .object(["id": id]))
        }
        XCTAssertEqual(service.actions, [
            "open Rapor.pdf", "reveal Rapor.pdf", "quickLook Rapor.pdf", "copyFile Rapor.pdf", "copyPath Rapor.pdf"
        ])
        do {
            _ = try await capability.invoke(method: "open", arguments: .object(["id": .string("f_unknown")]))
            XCTFail("unknown ids are rejected")
        } catch {
            XCTAssertEqual(error as? FilesShelfCapabilityError, .unknownItem)
        }
    }

    // MARK: Tray actions

    private func listedID(_ capability: FilesShelfCapability, name: String) async throws -> String {
        let listing = try await capability.invoke(method: "list", arguments: .null)
        guard case .array(let items)? = listing["items"],
              let entry = items.first(where: { $0["name"]?.stringValue == name }),
              let id = entry["id"]?.stringValue else { throw FilesShelfCapabilityError.unknownItem }
        return id
    }

    func testZipJobAddsArchiveToShelfAndReportsDone() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("fileshelf-cap-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appendingPathComponent("note.txt")
        try Data("hi".utf8).write(to: file)
        let service = FakeShelfService()
        service.shelf = [FileShelfItem(name: "note.txt", path: file.path)]
        let (capability, _) = makeCapability(service)
        let id = try await listedID(capability, name: "note.txt")

        let started = try await capability.invoke(method: "zip", arguments: .object(["ids": .array([.string(id)])]))
        XCTAssertNotNil(started["jobId"]?.stringValue)
        await capability.waitForJobs()

        XCTAssertEqual(service.shelf.map(\.name), ["note.txt", "note.zip"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: directory.appendingPathComponent("note.zip").path))
        let jobs = try await capability.invoke(method: "jobs", arguments: .null)
        guard case .array(let list)? = jobs["jobs"] else { return XCTFail("no jobs") }
        XCTAssertEqual(list.first?["state"]?.stringValue, "done")
        XCTAssertEqual(list.first?["progress"], .number(1))
    }

    func testTrayActionsRejectUnsuitableFilesAndUnknownIDs() async throws {
        let service = FakeShelfService()
        service.shelf = [FileShelfItem(name: "a.txt", path: "/nonexistent/a.txt")]
        let (capability, _) = makeCapability(service)
        let id = try await listedID(capability, name: "a.txt")
        for method in ["zip", "convertImage", "compressVideo", "mergePDF"] {
            do {
                _ = try await capability.invoke(method: method, arguments: .object(["ids": .array([.string(id)])]))
                XCTFail("\(method) should reject a file that does not exist")
            } catch {
                XCTAssertTrue(error is FilesShelfCapabilityError)
            }
        }
        do {
            _ = try await capability.invoke(method: "zip", arguments: .object(["ids": .array([.string("f_unknown")])]))
            XCTFail("unknown id")
        } catch {
            XCTAssertEqual(error as? FilesShelfCapabilityError, .unknownItem)
        }
        XCTAssertTrue(FilesShelfCapability.userActionMethods.isSuperset(of: ["zip", "convertImage", "compressVideo", "mergePDF", "airDrop"]))
    }

    func testAirDropHandsExistingFilesToTheSender() async throws {
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("airdrop-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let service = FakeShelfService()
        service.shelf = [FileShelfItem(name: file.lastPathComponent, path: file.path)]
        var sent: [URL] = []
        let capability = FilesShelfCapability(service: service, content: WidgetContentStore(), airDropSender: { urls in
            sent = urls
            return true
        })
        let id = try await listedID(capability, name: file.lastPathComponent)
        let result = try await capability.invoke(method: "airDrop", arguments: .object(["ids": .array([.string(id)])]))
        XCTAssertEqual(result, .bool(true))
        XCTAssertEqual(sent.map(\.path), [file.path])
    }

    func testCancelJobMarksItCancelled() async throws {
        let service = FakeShelfService()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("cancel-\(UUID().uuidString).txt")
        try Data("x".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        service.shelf = [FileShelfItem(name: file.lastPathComponent, path: file.path)]
        let (capability, _) = makeCapability(service)
        let id = try await listedID(capability, name: file.lastPathComponent)
        let started = try await capability.invoke(method: "zip", arguments: .object(["ids": .array([.string(id)])]))
        let jobID = try XCTUnwrap(started["jobId"]?.stringValue)
        let cancelled = try await capability.invoke(method: "cancelJob", arguments: .object(["jobId": .string(jobID)]))
        await capability.waitForJobs()
        XCTAssertEqual(cancelled, .bool(true))
        XCTAssertEqual(capability.detailJobs().first?.state, .cancelled)
        let zip = file.deletingPathExtension().appendingPathExtension("zip")
        try? FileManager.default.removeItem(at: zip)
    }
}
