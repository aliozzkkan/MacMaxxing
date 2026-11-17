import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

@MainActor
final class AppsPortableCapabilityTests: PortableTestCase {
    private let packageID = WidgetPackageID(rawValue: "app.macmaxxing.portable-apps")
    private var registry: URL { root.appendingPathComponent("registry/portable-apps.json") }

    private func make(
        sources: [URL] = [], destination target: URL? = nil, volumes: [URL] = [],
        launched: @escaping @MainActor (URL) -> Void = { _ in },
        recycled: @escaping @MainActor (URL) -> Void = { _ in },
        confirm: Bool = true, existing: URL? = nil
    ) -> (AppsPortableCapability, WidgetContentStore) {
        let content = WidgetContentStore()
        let chosenDestination = target ?? destination
        return (AppsPortableCapability(
            content: content, builder: builder, registryURL: registry, volumeRoots: { volumes },
            sourceChooser: { sources }, destinationChooser: { chosenDestination }, existingChooser: { existing },
            launcher: { launched($0); return true }, revealer: { _ in },
            confirmRemoval: { _ in confirm }, recycler: { url in recycled(url); try? FileManager.default.removeItem(at: url); return true }), content)
    }

    private func files(_ handles: [String]) -> JSONValue {
        .array(handles.map { .object(["kind": .string("file"), "handle": .string($0)]) })
    }

    private func list(_ capability: AppsPortableCapability) async throws -> (apps: [JSONValue], jobs: [JSONValue]) {
        let result = try await capability.invoke(method: "list", arguments: .null)
        guard case .array(let apps)? = result["apps"], case .array(let jobs)? = result["jobs"] else { XCTFail("bad list shape"); return ([], []) }
        return (apps, jobs)
    }

    func testCreateViaHandleBuildsAJobAndListsTheFolder() async throws {
        let id = newBundleID()
        let app = try PortableFixtures.makeApp(in: work, name: "Demo", bundleID: id, version: "4.2")
        let (capability, content) = make()
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        let handle = content.register(.file(app), owner: .instance(instance))

        let started = try await capability.invoke(method: "create", arguments: .object(["items": files([handle])]), from: instance)
        guard case .array(let ids)? = started["jobIds"] else { return XCTFail("no jobIds") }
        XCTAssertEqual(ids.count, 1)
        await capability.waitForJobs()

        let state = try await list(capability)
        XCTAssertEqual(state.jobs.count, 1)
        XCTAssertEqual(state.jobs[0]["kind"]?.stringValue, "create")
        XCTAssertEqual(state.jobs[0]["state"]?.stringValue, "done")
        XCTAssertEqual(state.jobs[0]["step"]?.stringValue, "")
        XCTAssertEqual(state.jobs[0]["error"]?.stringValue, "")
        XCTAssertEqual(state.apps.count, 1)
        XCTAssertEqual(state.apps[0]["name"]?.stringValue, "Demo")
        XCTAssertEqual(state.apps[0]["version"]?.stringValue, "4.2")
        XCTAssertEqual(state.apps[0]["state"]?.stringValue, "ready")
        XCTAssertEqual(state.apps[0]["warning"]?.stringValue, "")
        XCTAssertEqual(state.apps[0]["location"]?.stringValue, "dest")
        XCTAssertTrue(state.apps[0]["id"]?.stringValue?.hasPrefix("p_") == true)
        let encoded = String(decoding: try JSONEncoder().encode(JSONValue.object(["a": .array(state.apps), "j": .array(state.jobs)])), as: UTF8.self)
        XCTAssertFalse(encoded.contains(root.path), "no filesystem path reaches the script")

        // The registry survives a new capability instance.
        let (again, _) = make()
        let reloaded = try await list(again)
        XCTAssertEqual(reloaded.apps.map { $0["id"]?.stringValue }, state.apps.map { $0["id"]?.stringValue })
    }

    func testForeignAndUnknownHandlesAreRejected() async throws {
        let app = try PortableFixtures.makeApp(in: work, name: "Demo", bundleID: newBundleID())
        let (capability, content) = make()
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        let other = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        let foreign = content.register(.file(app), owner: .instance(other))
        do {
            _ = try await capability.invoke(method: "create", arguments: .object(["items": files([foreign, "h_unknown"])]), from: instance)
            XCTFail("nothing usable was passed")
        } catch {
            XCTAssertTrue(error is AppsPortableCapabilityError)
        }
        do {
            _ = try await capability.invoke(method: "create", arguments: .object(["items": files([foreign])]))
            XCTFail("create needs the calling instance")
        } catch {
            XCTAssertTrue(error is AppsPortableCapabilityError)
        }
        let state = try await list(capability)
        XCTAssertTrue(state.jobs.isEmpty)
        XCTAssertEqual(names(in: destination), [])
    }

    func testFailedJobCarriesTheErrorCode() async throws {
        let text = work.appendingPathComponent("notes.txt")
        try "x".write(to: text, atomically: true, encoding: .utf8)
        let (capability, _) = make(sources: [text])
        _ = try await capability.invoke(method: "choose", arguments: .object([:]))
        await capability.waitForJobs()
        let state = try await list(capability)
        XCTAssertEqual(state.jobs.first?["state"]?.stringValue, "failed")
        XCTAssertEqual(state.jobs.first?["error"]?.stringValue, "noApp")

        let (none, _) = make(sources: [])
        let empty = try await none.invoke(method: "choose", arguments: .null)
        XCTAssertEqual(empty["jobIds"], .array([]))
        _ = try await capability.invoke(method: "dismissJobs", arguments: .null)
        let remaining = try await list(capability)
        XCTAssertTrue(remaining.jobs.isEmpty)
    }

    func testLaunchRevealRemoveAndForget() async throws {
        let app = try PortableFixtures.makeApp(in: work, name: "Demo", bundleID: newBundleID())
        var launched: [URL] = []
        var recycled: [URL] = []
        let (capability, _) = make(sources: [app], launched: { launched.append($0) }, recycled: { recycled.append($0) })
        _ = try await capability.invoke(method: "choose", arguments: .null)
        await capability.waitForJobs()
        let listed = try await list(capability)
        let id = try XCTUnwrap(listed.apps.first?["id"]?.stringValue)
        let idArgument = JSONValue.object(["id": .string(id)])

        let launch = try await capability.invoke(method: "launch", arguments: idArgument)
        XCTAssertEqual(launch, .bool(true))
        XCTAssertEqual(launched.map(\.lastPathComponent), ["Demo Portable.app"])
        let reveal = try await capability.invoke(method: "reveal", arguments: idArgument)
        XCTAssertEqual(reveal, .bool(true))
        let unknown = try await capability.invoke(method: "launch", arguments: .object(["id": .string("p_nope")]))
        XCTAssertEqual(unknown, .bool(false))

        let (declining, _) = make(recycled: { recycled.append($0) }, confirm: false)
        let declined = try await declining.invoke(method: "remove", arguments: idArgument)
        XCTAssertEqual(declined, .bool(false))
        XCTAssertTrue(recycled.isEmpty, "declining keeps the folder")

        let removed = try await capability.invoke(method: "remove", arguments: idArgument)
        XCTAssertEqual(removed, .bool(true))
        XCTAssertEqual(recycled.map(\.lastPathComponent), ["Demo Portable"])
        let afterRemove = try await list(capability)
        XCTAssertTrue(afterRemove.apps.isEmpty)

        // forget keeps the folder on disk but out of the list, even when a volume scan would find it.
        _ = try await capability.invoke(method: "choose", arguments: .null)
        await capability.waitForJobs()
        let (scanning, _) = make(volumes: [destination])
        let found = try await list(scanning)
        XCTAssertEqual(found.apps.count, 1, "found on a mounted volume without being registered by this instance")
        let newID = try XCTUnwrap(found.apps.first?["id"]?.stringValue)
        let forgotten = try await scanning.invoke(method: "forget", arguments: .object(["id": .string(newID)]))
        XCTAssertEqual(forgotten, .bool(true))
        let afterForget = try await list(scanning)
        XCTAssertTrue(afterForget.apps.isEmpty)
        XCTAssertEqual(names(in: destination).count, 1, "the folder itself stays")
    }

    func testVolumeScanAndAddExisting() async throws {
        let app = try PortableFixtures.makeApp(in: work, name: "Demo", bundleID: newBundleID())
        let volume = root.appendingPathComponent("FakeVolume", isDirectory: true)
        let deep = volume.appendingPathComponent("Apps", isDirectory: true)
        try FileManager.default.createDirectory(at: deep, withIntermediateDirectories: true)
        let built = try builder.create(from: app, in: deep)

        let (capability, _) = make(volumes: [volume])
        let state = try await list(capability)
        XCTAssertEqual(state.apps.count, 1)
        XCTAssertEqual(state.apps.first?["location"]?.stringValue, "Apps")

        let (adding, _) = make(existing: built.url)
        let added = try await adding.invoke(method: "addExisting", arguments: .null)
        XCTAssertEqual(added, .bool(true))
        let registered = try await list(adding)
        XCTAssertEqual(registered.apps.count, 1)
        let (nothing, _) = make(existing: destination)
        let notPortable = try await nothing.invoke(method: "addExisting", arguments: .null)
        XCTAssertEqual(notPortable, .bool(false))
    }

    func testUpdateRunsAsAJobAndKeepsData() async throws {
        let id = newBundleID()
        let app = try PortableFixtures.makeApp(in: work, name: "Demo", bundleID: id, version: "1.0")
        let newer = try PortableFixtures.makeApp(in: root.appendingPathComponent("newer", isDirectory: true), name: "Demo", bundleID: id, version: "2.0")
        let first = try builder.create(from: app, in: destination)
        try "mine".write(to: first.url.appendingPathComponent("Data/Home/keep.txt"), atomically: true, encoding: .utf8)
        let (capability, _) = make(sources: [newer], volumes: [destination])
        let listed = try await list(capability)
        let appID = try XCTUnwrap(listed.apps.first?["id"]?.stringValue)
        _ = try await capability.invoke(method: "update", arguments: .object(["id": .string(appID)]))
        await capability.waitForJobs()
        let state = try await list(capability)
        XCTAssertEqual(state.jobs.first?["kind"]?.stringValue, "update")
        XCTAssertEqual(state.jobs.first?["state"]?.stringValue, "done")
        XCTAssertEqual(state.apps.first?["version"]?.stringValue, "2.0")
        XCTAssertEqual(try String(contentsOf: first.url.appendingPathComponent("Data/Home/keep.txt"), encoding: .utf8), "mine")
    }

    func testContractAndUnknownMethods() async throws {
        for method in ["create", "choose", "launch", "reveal", "update", "remove", "forget", "addExisting", "dismissJobs"] {
            XCTAssertTrue(AppsPortableCapability.userActionMethods.contains(method), method)
        }
        XCTAssertFalse(AppsPortableCapability.userActionMethods.contains("list"))
        XCTAssertEqual(AppsPortableCapability.permission, .shellCommand)
        XCTAssertEqual(AppsPortableCapability.name, "apps.portable")
        let (capability, _) = make()
        do {
            _ = try await capability.invoke(method: "nope", arguments: .null)
            XCTFail("unknown method")
        } catch {
            XCTAssertEqual(error as? WidgetCapabilityError, .unknownMethod("nope"))
        }
    }
}
