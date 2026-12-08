import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

/// A history that lives in memory; nothing touches the real pasteboard.
@MainActor
private final class FakeClipboardService: ClipboardHistoryServing {
    var items: [ClipboardHistoryEntry] = []
    var images: [String: Data] = [:]
    var texts: [String: String] = [:]
    private(set) var pollCount = 0
    private(set) var copied: [String] = []
    private(set) var copiedTexts: [String] = []
    private(set) var pinned: [String] = []
    private(set) var cleared = 0
    private(set) var configs: [ClipboardCaptureConfig] = []

    func entries() -> [ClipboardHistoryEntry] { items }
    func imageData(id: String) -> Data? { images[id] }
    func text(id: String) -> String? { texts[id] }
    func poll() -> Bool { pollCount += 1; return false }
    func copy(id: String) -> Bool { copied.append(id); return items.contains { $0.id == id } }
    func copyLatest() -> Bool { items.first.map { copied.append($0.id) } != nil }
    func copyText(_ text: String) -> Bool { copiedTexts.append(text); return true }
    func paste(id: String) -> Bool { copy(id: id) }
    func togglePin(id: String) { pinned.append(id) }
    func clear() { cleared += 1; items = [] }
    func configure(_ config: ClipboardCaptureConfig) { configs.append(config) }
}

@MainActor
final class ClipboardHistoryCapabilityTests: XCTestCase {
    private let packageID = WidgetPackageID(rawValue: "app.macmaxxing.clipboard-history")

    private func entry(_ index: Int, kind: String = "text", title: String? = nil, detail: String? = nil, concealed: Bool = false) -> ClipboardHistoryEntry {
        ClipboardHistoryEntry(
            id: "item-\(index)", kind: kind, title: title ?? "Item \(index)", detail: detail,
            copiedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)), pinned: index == 0, isConcealed: concealed
        )
    }

    private func makeCapability(
        _ service: FakeClipboardService,
        defaults: UserDefaults? = nil,
        interval: Duration = .milliseconds(10)
    ) -> (ClipboardHistoryCapability, WidgetContentStore, CapabilityConfigStore) {
        let content = WidgetContentStore()
        let store = CapabilityConfigStore(defaults: defaults ?? InMemoryTestDefaults(suiteName: UUID().uuidString)!)
        return (ClipboardHistoryCapability(service: service, content: content, configStore: store, pollInterval: interval), content, store)
    }

    private func boundInstance(_ registry: WidgetCapabilityRegistry) async throws -> WidgetInstanceID {
        let instance = WidgetInstanceID(pageID: UUID(), widget: .package(packageID))
        let name = ClipboardHistoryCapability.name
        await registry.bind(
            instance,
            declared: [WidgetCapabilityRequirement(name: name, version: 1)],
            grant: WidgetPackageGrant(packageID: packageID, version: "2.0.0", capabilities: [name], networkHosts: [], grantedAt: Date())
        )
        try await registry.acquire(name, for: instance)
        return instance
    }

    func testRemovingClipboardWidgetKeepsCaptureForCommandPalette() async throws {
        let service = FakeClipboardService()
        let (capability, _, _) = makeCapability(service)
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let name = ClipboardHistoryCapability.name
        let instance = try await boundInstance(registry)
        try await registry.acquire(name, forHostFeature: FamilyTwoCapabilities.commandPaletteFeature)
        XCTAssertTrue(capability.isPolling)

        await registry.unbind(instance)  // the last Clipboard History widget was removed
        let before = service.pollCount
        // Wait for a poll rather than a fixed 150 ms: a busy CI runner can go longer without one.
        let deadline = Date().addingTimeInterval(5)
        while service.pollCount <= before, Date() < deadline {
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        XCTAssertTrue(capability.isPolling, "the command palette still needs capture")
        XCTAssertGreaterThan(service.pollCount, before, "capture keeps polling after the widget is gone")

        await registry.release(name, forHostFeature: FamilyTwoCapabilities.commandPaletteFeature)
        XCTAssertFalse(capability.isPolling, "the last consumer is gone")
    }

    func testClipboardStateStaysUnderStateCapWith500Items() async throws {
        let service = FakeClipboardService()
        let pixels = NSImage(size: NSSize(width: 4, height: 4), flipped: false) { rect in
            NSColor.red.setFill()
            rect.fill()
            return true
        }
        let tiff = try XCTUnwrap(pixels.tiffRepresentation)
        let longTitle = String(repeating: "t", count: 600)
        let longDetail = String(repeating: "d", count: 500)
        for index in 0..<500 {
            let kind = index % 5 == 0 ? "image" : "text"
            service.items.append(entry(index, kind: kind, title: longTitle, detail: longDetail))
            if kind == "image" { service.images["item-\(index)"] = tiff }
        }
        let (capability, _, _) = makeCapability(service)

        let result = try await capability.invoke(method: "list", arguments: .object(["limit": .number(500)]))

        guard case .array(let items)? = result["items"] else { return XCTFail("no items") }
        XCTAssertLessThanOrEqual(items.count, ClipboardHistoryCapability.maximumItems)
        XCTAssertTrue(items.allSatisfy { ($0["title"]?.stringValue?.count ?? 0) <= 200 })
        let encoded = try JSONEncoder().encode(result)
        XCTAssertLessThan(encoded.count, 256 * 1_024)
        let images = items.compactMap { $0["image"]?.stringValue }
        XCTAssertFalse(images.isEmpty, "images are handles")
        XCTAssertTrue(images.allSatisfy { $0.hasPrefix("h_") })
    }

    func testConcealedItemsNeverReachList() async throws {
        let service = FakeClipboardService()
        service.items = [entry(1), entry(2, title: "hunter2", concealed: true), entry(3)]
        let (capability, _, _) = makeCapability(service)

        let result = try await capability.invoke(method: "list", arguments: .object([:]))

        guard case .array(let items)? = result["items"] else { return XCTFail("no items") }
        XCTAssertEqual(items.compactMap { $0["id"]?.stringValue }, ["item-1", "item-3"])
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(result), as: UTF8.self).contains("hunter2"))
    }

    func testEverySideEffectNeedsAUserAction() async throws {
        XCTAssertEqual(
            ClipboardHistoryCapability.userActionMethods,
            ["clear", "paste", "copy", "copyLatest", "copyCleanLink", "togglePin", "setTags", "configure"]
        )
        let service = FakeClipboardService()
        service.items = [entry(1)]
        let (capability, _, _) = makeCapability(service)
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let instance = try await boundInstance(registry)
        for method in ["paste", "copy", "copyLatest", "copyCleanLink", "togglePin", "configure"] {
            do {
                _ = try await registry.invoke(ClipboardHistoryCapability.name, method: method, arguments: .object([:]), from: instance)
                XCTFail("\(method) must not run from a timer")
            } catch {
                XCTAssertEqual(error as? WidgetCapabilityError, .requiresUserAction, method)
            }
        }
    }

    func testUnseededCaptureConfigMatchesTheBuiltInDefaults() {
        // Before the platform the app always captured with these (WidgetCatalog's clipboardHistory defaults).
        let config = ClipboardCaptureConfig()
        XCTAssertTrue(config.captureText && config.captureFiles && config.captureImages && config.ignoreConcealed)
        XCTAssertEqual(config.retentionHours, 0)
        XCTAssertEqual(config.autoClearMinutes, 0)
        XCTAssertEqual(config.ignoredApps, [])
        XCTAssertEqual(config.capacity, ClipboardHistoryStore.defaultPreferences.maximumRows)
        XCTAssertEqual(config.capacity, 20)
    }

    func testClearFromTimerIsRejected() async throws {
        let service = FakeClipboardService()
        service.items = [entry(1)]
        let (capability, _, _) = makeCapability(service)
        let registry = WidgetCapabilityRegistry()
        await registry.register(capability)
        let instance = try await boundInstance(registry)
        let name = ClipboardHistoryCapability.name

        let requiresUserAction = await registry.requiresUserAction(name, method: "clear")
        XCTAssertTrue(requiresUserAction)
        do {
            _ = try await registry.invoke(name, method: "clear", arguments: .null, from: instance)
            XCTFail("a timer must not clear the history")
        } catch {
            XCTAssertEqual(error as? WidgetCapabilityError, .requiresUserAction)
        }
        XCTAssertEqual(service.cleared, 0)

        _ = try await registry.invoke(name, method: "clear", arguments: .null, from: instance, userInitiated: true)
        XCTAssertEqual(service.cleared, 1)
    }

    func testCopyCleanLinkRemovesTrackingParameters() async throws {
        let service = FakeClipboardService()
        service.items = [entry(1, kind: "link", title: "https://example.com/a")]
        service.texts["item-1"] = "https://example.com/a?utm_source=x&id=7"
        let (capability, _, _) = makeCapability(service)

        let copied = try await capability.invoke(method: "copyCleanLink", arguments: .object(["id": .string("item-1")]))

        XCTAssertEqual(copied, .bool(true))
        XCTAssertEqual(service.copiedTexts, ["https://example.com/a?id=7"])
    }

    func testConfigureIsStoredValidatedAndAppliedOnStart() async throws {
        let defaults = InMemoryTestDefaults(suiteName: UUID().uuidString)!
        let service = FakeClipboardService()
        let (capability, _, store) = makeCapability(service, defaults: defaults)

        _ = try await capability.invoke(method: "configure", arguments: .object([
            "captureImages": .bool(false),
            "retentionHours": .number(24),
            "autoClearMinutes": .number(5),
            "ignoredApps": .array([.string("com.example.vault"), .string("com.example.vault")])
        ]))
        XCTAssertEqual(service.configs.last?.captureImages, false)
        XCTAssertEqual(service.configs.last?.ignoredApps, ["com.example.vault"])
        XCTAssertEqual(store.config(for: ClipboardHistoryCapability.configName)?["retentionHours"], .number(24))

        for invalid in [["retentionHours": JSONValue.number(7)], ["autoClearMinutes": .number(2)], ["captureText": .string("yes")]] {
            do {
                _ = try await capability.invoke(method: "configure", arguments: .object(invalid))
                XCTFail("\(invalid) must be rejected")
            } catch {
                XCTAssertTrue(error is ClipboardHistoryCapabilityError)
            }
        }

        // A new capability instance (a relaunch) starts from the stored config.
        let relaunched = FakeClipboardService()
        let (second, _, _) = makeCapability(relaunched, defaults: defaults)
        await second.start()
        XCTAssertEqual(relaunched.configs.first?.retentionHours, 24)
        XCTAssertEqual(relaunched.configs.first?.captureImages, false)
        await second.stop()
    }

    func testMethodsNeedAnId() async throws {
        let (capability, _, _) = makeCapability(FakeClipboardService())
        do {
            _ = try await capability.invoke(method: "copy", arguments: .object([:]))
            XCTFail("copy needs an id")
        } catch {
            XCTAssertTrue(error is ClipboardHistoryCapabilityError)
        }
        do {
            _ = try await capability.invoke(method: "nope", arguments: .null)
            XCTFail("unknown method")
        } catch {
            XCTAssertEqual(error as? WidgetCapabilityError, .unknownMethod("nope"))
        }
    }
}
