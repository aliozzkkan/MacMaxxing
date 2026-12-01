import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

@MainActor
final class NotesScratchpadCapabilityTests: XCTestCase {
    private func makeStore() -> ScratchpadStore {
        let defaults = InMemoryTestDefaults(suiteName: UUID().uuidString)!
        let persistence = PreferenceCollectionStore<ScratchpadPage>(
            key: "test.pages", title: "Notes", defaults: defaults, recoveryDirectory: FileManager.default.temporaryDirectory,
            report: { _ in }
        )
        return ScratchpadStore(storageKey: "test.pages", persistence: persistence)
    }

    private func makeCapability(_ store: ScratchpadStore, opened: @escaping @MainActor (UUID?) -> Void = { _ in })
        -> (NotesScratchpadCapability, WidgetContentStore) {
        let content = WidgetContentStore()
        return (NotesScratchpadCapability(store: { store }, content: content, openWindow: opened), content)
    }

    func testConsentCategoryAndUserActions() {
        XCTAssertEqual(NotesScratchpadCapability.permission, .notes)
        XCTAssertTrue(WidgetPackageCapability.notes.isSensitive)
        XCTAssertTrue(NotesScratchpadCapability.userActionMethods.contains("delete"))
    }

    func testCreateAppendReadUpdateListAndDelete() async throws {
        let store = makeStore()
        let (capability, _) = makeCapability(store)
        let created = try await capability.invoke(method: "create", arguments: .object(["title": .string("Plan"), "text": .string("ilk")]))
        let id = try XCTUnwrap(created["id"]?.stringValue)
        XCTAssertEqual(store.pages.count, 1, "the empty placeholder page is reused")

        let appended = try await capability.invoke(method: "append", arguments: .object(["text": .string("  ikinci  ")]))
        XCTAssertEqual(appended["id"]?.stringValue, id)
        let read = try await capability.invoke(method: "read", arguments: .object(["id": .string(id)]))
        XCTAssertEqual(read["text"]?.stringValue, "ilk\nikinci")
        XCTAssertEqual(read["title"]?.stringValue, "Plan")

        let blank = try await capability.invoke(method: "append", arguments: .object(["text": .string("   ")]))
        XCTAssertEqual(blank["id"], .null)

        let second = try await capability.invoke(method: "create", arguments: .object(["text": .string("üç\ndört\nbeş")]))
        let secondID = try XCTUnwrap(second["id"]?.stringValue)
        _ = try await capability.invoke(method: "update", arguments: .object(["id": .string(secondID), "text": .string("güncel\nsatır\nüçüncü")]))
        let list = try await capability.invoke(method: "list", arguments: .object([:]))
        XCTAssertEqual(list["count"], .number(2))
        guard case .array(let items)? = list["items"] else { return XCTFail("items") }
        XCTAssertEqual(items.first?["id"]?.stringValue, secondID, "newest edit first")
        XCTAssertEqual(items.first?["preview"]?.stringValue, "güncel\nsatır")

        _ = try await capability.invoke(method: "delete", arguments: .object(["id": .string(secondID)]))
        XCTAssertEqual(store.pages.count, 1)
        do {
            _ = try await capability.invoke(method: "read", arguments: .object(["id": .string(secondID)]))
            XCTFail("deleted note")
        } catch OfficialStatusCapabilityError.unknownItem {}
    }

    func testEditsFromTheWindowSideAreVisibleAndOldDataStillDecodes() async throws {
        let store = makeStore()
        let (capability, _) = makeCapability(store)
        store.load()
        store.pages[0].text = "pencereden"
        let list = try await capability.invoke(method: "list", arguments: .object([:]))
        guard case .array(let items)? = list["items"] else { return XCTFail("items") }
        XCTAssertEqual(items.first?["preview"]?.stringValue, "pencereden")
        XCTAssertNotNil(store.pages[0].updatedAt)

        let legacy = Data("{\"id\":\"\(UUID().uuidString)\",\"title\":\"Eski\",\"text\":\"x\"}".utf8)
        let decoded = try JSONDecoder().decode(ScratchpadPage.self, from: legacy)
        XCTAssertNil(decoded.updatedAt)
    }

    func testEditorHandleCommitAndOpen() async throws {
        let store = makeStore()
        var opened: [UUID?] = []
        let (capability, content) = makeCapability(store) { opened.append($0) }
        let created = try await capability.invoke(method: "create", arguments: .object(["text": .string("merhaba")]))
        let id = try XCTUnwrap(created["id"]?.stringValue)
        let editor = try await capability.invoke(method: "editor", arguments: .object(["id": .string(id)]))
        let handle = try XCTUnwrap(editor["handle"]?.stringValue)
        XCTAssertEqual(content.text(for: handle), "merhaba")
        XCTAssertTrue(content.setText("merhaba dünya", for: handle))
        _ = try await capability.invoke(method: "commit", arguments: .object(["id": .string(id), "handle": .string(handle)]))
        XCTAssertEqual(store.pages.first?.text, "merhaba dünya")
        do {
            _ = try await capability.invoke(method: "commit", arguments: .object(["id": .string(id), "handle": .string("h_other")]))
            XCTFail("foreign handle")
        } catch OfficialStatusCapabilityError.invalidArguments {}
        _ = try await capability.invoke(method: "open", arguments: .object(["id": .string(id)]))
        XCTAssertEqual(opened.count, 1)
        XCTAssertEqual(opened.first??.uuidString, id)
    }

    func testChangedEventFiresForEdits() async throws {
        let store = makeStore()
        let (capability, _) = makeCapability(store)
        await capability.start()
        store.load()
        var fired = 0
        let token = store.addObserver { fired += 1 }
        store.pages[0].text = "değişti"
        XCTAssertEqual(fired, 1)
        store.removeObserver(token)
        await capability.stop()
    }
}
