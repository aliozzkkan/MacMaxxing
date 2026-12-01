import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

@MainActor
private final class FakeScreenshotService: ScreenshotHistoryServing {
    var shelfEnabled = true
    var current = ScreenshotListing(entries: [], status: .empty)
    var accessGranted = false
    private(set) var refreshCount = 0
    private(set) var trashed: [URL] = []
    private(set) var previewed: [URL] = []
    private(set) var accessRequests = 0
    var reading: (text: String, codes: [String]) = ("", [])

    func listing() -> ScreenshotListing { current }
    func refresh() async { refreshCount += 1 }
    func thumbnail(for url: URL) async -> NSImage? { NSImage(size: NSSize(width: 4, height: 4)) }
    func preview(_ url: URL) { previewed.append(url) }
    func reveal(_ url: URL) {}
    func trash(_ url: URL) async -> Bool { trashed.append(url); return true }
    func readText(_ url: URL) async throws -> (text: String, codes: [String]) { reading }
    func requestFolderAccess() async -> Bool { accessRequests += 1; return accessGranted }
    func openShelfSettings() {}
}

@MainActor
final class ScreenshotsHistoryCapabilityTests: XCTestCase {
    private let packageID = WidgetPackageID(rawValue: "app.macmaxxing.screenshot-shelf")

    private func entries(_ count: Int) -> [ScreenshotEntry] {
        (0..<count).map { index in
            ScreenshotEntry(
                url: URL(fileURLWithPath: "/Users/tester/Desktop/Screenshot \(index).png"),
                name: "Screenshot \(index).png",
                modifiedAt: Date(timeIntervalSince1970: 1_700_000_000 - Double(index) * 60)
            )
        }
    }

    private func makeCapability(_ service: FakeScreenshotService) -> (ScreenshotsHistoryCapability, WidgetContentStore) {
        let content = WidgetContentStore()
        return (ScreenshotsHistoryCapability(service: service, content: content, scanInterval: .milliseconds(10)), content)
    }

    func testScreenshotListUsesHandlesNotPaths() async throws {
        let service = FakeScreenshotService()
        service.current = ScreenshotListing(entries: entries(3), status: .ok)
        let (capability, content) = makeCapability(service)

        let first = try await capability.invoke(method: "list", arguments: .object(["limit": .number(3)]))
        try await Task.sleep(nanoseconds: 100_000_000)  // thumbnails load in the background
        let second = try await capability.invoke(method: "list", arguments: .object(["limit": .number(3)]))

        for result in [first, second] {
            let text = String(decoding: try JSONEncoder().encode(result), as: UTF8.self)
            XCTAssertFalse(text.contains("/Users/tester"), "a path reached the package")
        }
        guard case .array(let items)? = second["items"] else { return XCTFail("no items") }
        XCTAssertEqual(items.count, 3)
        for item in items {
            XCTAssertTrue(item["id"]?.stringValue?.hasPrefix("s_") == true)
            let file = try XCTUnwrap(item["file"]?.stringValue)
            XCTAssertTrue(file.hasPrefix("h_"))
            XCTAssertNotNil(content.fileURL(for: file))
            XCTAssertTrue(item["thumbnail"]?.stringValue?.hasPrefix("h_") == true, "the background load finished")
        }
        XCTAssertEqual(second["scanStatus"], .string("ok"))
        XCTAssertEqual(second["shelfEnabled"], .bool(true))
    }

    func testNeedsAccessStatusWhenBookmarkMissing() async throws {
        let service = FakeScreenshotService()
        service.current = ScreenshotListing(entries: [], status: .needsAccess)
        let (capability, _) = makeCapability(service)

        let result = try await capability.invoke(method: "list", arguments: .object([:]))
        XCTAssertEqual(result["scanStatus"], .string("needsAccess"))
        XCTAssertEqual(result["items"], .array([]))

        service.accessGranted = true
        let granted = try await capability.invoke(method: "requestFolderAccess", arguments: .null)
        XCTAssertEqual(granted, .bool(true))
        XCTAssertEqual(service.accessRequests, 1)
        XCTAssertEqual(service.refreshCount, 1, "a granted folder is scanned right away")
    }

    func testFloatingShelfKeepsPollingWithoutWidget() async throws {
        let service = FakeScreenshotService()
        let (capability, _) = makeCapability(service)
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)

        // No widget instance at all: only the floating shelf needs the capability.
        try await registry.acquire(ScreenshotsHistoryCapability.name, forHostFeature: FamilyTwoCapabilities.screenshotShelfFeature)
        XCTAssertTrue(capability.isScanning)
        let before = service.refreshCount
        await registry.setActive(false)  // the dashboard is hidden; the host feature keeps it running
        try await Task.sleep(nanoseconds: 120_000_000)
        XCTAssertTrue(capability.isScanning)
        XCTAssertGreaterThan(service.refreshCount, before)

        await registry.release(ScreenshotsHistoryCapability.name, forHostFeature: FamilyTwoCapabilities.screenshotShelfFeature)
        XCTAssertFalse(capability.isScanning)
    }

    func testTrashNeedsAUserActionAndForgetsTheItem() async throws {
        let service = FakeScreenshotService()
        service.current = ScreenshotListing(entries: entries(2), status: .ok)
        let (capability, _) = makeCapability(service)
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        let name = ScreenshotsHistoryCapability.name
        await registry.bind(
            instance,
            declared: [WidgetCapabilityRequirement(name: name, version: 1)],
            grant: WidgetPackageGrant(packageID: packageID, version: "2.0.0", capabilities: [name], networkHosts: [], grantedAt: Date())
        )
        try await registry.acquire(name, for: instance)

        let listing = try await registry.invoke(name, method: "list", arguments: .object([:]), from: instance)
        guard case .array(let items)? = listing["items"], let id = items.first?["id"] else { return XCTFail("no items") }
        do {
            _ = try await registry.invoke(name, method: "trash", arguments: .object(["id": id]), from: instance)
            XCTFail("a timer must not trash files")
        } catch {
            XCTAssertEqual(error as? WidgetCapabilityError, .requiresUserAction)
        }
        XCTAssertTrue(service.trashed.isEmpty)

        let trashed = try await registry.invoke(name, method: "trash", arguments: .object(["id": id]), from: instance, userInitiated: true)
        XCTAssertEqual(trashed, .bool(true))
        XCTAssertEqual(service.trashed.map(\.lastPathComponent), ["Screenshot 0.png"])
        do {
            _ = try await capability.invoke(method: "preview", arguments: .object(["id": id]))
            XCTFail("the trashed item is not addressable any more")
        } catch {
            XCTAssertEqual(error as? ScreenshotsHistoryCapabilityError, .unknownItem)
        }
    }

    func testReadTextReturnsTextAndFirstQRCode() async throws {
        let service = FakeScreenshotService()
        service.current = ScreenshotListing(entries: entries(1), status: .ok)
        service.reading = (String(repeating: "x", count: 9_000), ["https://example.com/qr"])
        let (capability, _) = makeCapability(service)
        let listing = try await capability.invoke(method: "list", arguments: .object([:]))
        guard case .array(let items)? = listing["items"], let id = items.first?["id"] else { return XCTFail("no items") }

        let result = try await capability.invoke(method: "readText", arguments: .object(["id": id]))

        XCTAssertEqual(result["text"]?.stringValue?.count, ScreenshotsHistoryCapability.maximumTextLength)
        XCTAssertEqual(result["qr"], .string("https://example.com/qr"))
    }
}
