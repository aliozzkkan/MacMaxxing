import AppKit
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import XCTest
@testable import MacMaxxingApp

/// Clipboard labels: validation, the store's side dictionary and cleanup, the capability and the filters.
@MainActor
final class ClipboardTagTests: LocalizedTestCase {
    // MARK: Policy

    func testNormalizeTrimsCollapsesAndCuts() {
        XCTAssertEqual(ClipboardTagPolicy.normalize(["  iş   işi  ", "", "   "]), ["iş işi"])
        let long = String(repeating: "a", count: 40)
        XCTAssertEqual(ClipboardTagPolicy.normalize([long]), [String(repeating: "a", count: 24)])
        XCTAssertEqual(ClipboardTagPolicy.cleaned("line\none"), "line one")
    }

    func testNormalizeIsCaseInsensitiveUniqueAndCapped() {
        XCTAssertEqual(ClipboardTagPolicy.normalize(["Work", "work", "WORK", "Home"]), ["Work", "Home"])
        XCTAssertEqual(ClipboardTagPolicy.normalize(["a", "b", "c", "d", "e", "f", "g"]), ["a", "b", "c", "d", "e"])
        XCTAssertEqual(ClipboardTagPolicy.normalize(["résumé", "RESUME"]), ["résumé"], "diacritics fold too")
    }

    func testToggleRespectsTheCap() {
        XCTAssertEqual(ClipboardTagPolicy.toggled(["a"], "b"), ["a", "b"])
        XCTAssertEqual(ClipboardTagPolicy.toggled(["a", "b"], "A"), ["b"])
        let full = ["a", "b", "c", "d", "e"]
        XCTAssertEqual(ClipboardTagPolicy.toggled(full, "f"), full)
    }

    func testDistinctSortsAlphabetically() {
        XCTAssertEqual(ClipboardTagPolicy.distinct([["b", "a"], ["B", "c"]]), ["a", "b", "c"])
    }

    // MARK: Store

    private func withStore(_ body: @MainActor (ClipboardHistoryStore, NSPasteboard, UserDefaults) async throws -> Void) async throws {
        let name = "clipboard-tags-" + UUID().uuidString
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: name))
        let board = NSPasteboard(name: .init(name))
        let worker = HistoryPersistenceCoordinator(store: HistoryPersistenceStore(fileURL: root.appendingPathComponent("history.json")))
        let store = ClipboardHistoryStore(pasteboard: board, persistenceCoordinator: worker, pinDefaults: defaults,
                                          frontmostAppID: { nil })
        defer { defaults.removePersistentDomain(forName: name); board.releaseGlobally(); try? FileManager.default.removeItem(at: root) }
        do { try await body(store, board, defaults) } catch { _ = await store.flush(); throw error }
        await store.drainImageCaptures()
        _ = await store.flush()
    }

    private func copy(_ text: String, _ board: NSPasteboard, _ store: ClipboardHistoryStore) {
        board.clearContents()
        XCTAssertTrue(board.setString(text, forType: .string))
        XCTAssertTrue(store.poll())
    }

    func testStoreNormalizesPersistsAndListsTags() async throws {
        try await withStore { store, board, defaults in
            copy("alpha", board, store)
            copy("beta", board, store)
            let alpha = try XCTUnwrap(store.snapshot().items.first { $0.title == "alpha" })
            let beta = try XCTUnwrap(store.snapshot().items.first { $0.title == "beta" })
            XCTAssertTrue(store.tags(for: alpha.id).isEmpty)

            store.setTags(["Work", "work", "  Fatura ", String(repeating: "x", count: 30)], for: alpha.id)
            XCTAssertEqual(store.tags(for: alpha.id), ["Work", "Fatura", String(repeating: "x", count: 24)])
            store.setTags(["Fatura", "Ev"], for: beta.id)
            XCTAssertEqual(store.allTags, ["Ev", "Fatura", "Work", String(repeating: "x", count: 24)])

            let stored = defaults.dictionary(forKey: "clipboardTags.v1") as? [String: [String]]
            XCTAssertEqual(stored?[ClipboardKeyHash.hashed(alpha.deduplicationKey)]?.first, "Work", "stored by the hash of the deduplication key")
            XCTAssertNil(stored?[alpha.deduplicationKey], "the copied text never reaches preferences")
            XCTAssertNil(stored?[alpha.id])

            store.setTags([], for: beta.id)
            XCTAssertTrue(store.tags(for: beta.id).isEmpty)
            store.setTags(["x"], for: "no-such-id")
            XCTAssertEqual(store.allTags.count, 3)
        }
    }

    func testDeletingAndClearingRemoveTags() async throws {
        try await withStore { store, board, defaults in
            copy("one", board, store)
            copy("two", board, store)
            let one = try XCTUnwrap(store.snapshot().items.first { $0.title == "one" })
            let two = try XCTUnwrap(store.snapshot().items.first { $0.title == "two" })
            store.setTags(["a"], for: one.id)
            store.setTags(["b"], for: two.id)

            store.deleteItem(id: one.id)
            XCTAssertEqual(store.allTags, ["b"])
            let stored = defaults.dictionary(forKey: "clipboardTags.v1") as? [String: [String]]
            XCTAssertEqual(stored?.keys.sorted(), [ClipboardKeyHash.hashed(two.deduplicationKey)])

            store.clear()
            XCTAssertTrue(store.allTags.isEmpty)
            XCTAssertNil(defaults.object(forKey: "clipboardTags.v1"))
        }
    }

    func testTagsOutliveRecopyingTheSameText() async throws {
        try await withStore { store, board, _ in
            copy("same", board, store)
            let first = try XCTUnwrap(store.snapshot().items.first)
            store.setTags(["keep"], for: first.id)
            copy("other", board, store)
            copy("same", board, store)
            let again = try XCTUnwrap(store.snapshot().items.first { $0.title == "same" })
            XCTAssertEqual(store.tags(for: again.id), ["keep"], "same deduplication key keeps its labels")
        }
    }

    // MARK: Filter logic

    private func entry(_ id: String, kind: String = "text", title: String, tags: [String] = []) -> ClipboardHistoryEntry {
        ClipboardHistoryEntry(id: id, kind: kind, title: title, detail: nil, copiedAt: Date(timeIntervalSince1970: 1), pinned: false, tags: tags)
    }

    func testFilterCombinesTypeTagAndSearch() {
        let entries = [
            entry("1", title: "Toplantı notu", tags: ["İş"]),
            entry("2", kind: "link", title: "https://apple.com", tags: ["iş", "Okuma"]),
            entry("3", kind: "image", title: "Ekran görüntüsü"),
            entry("4", kind: "file", title: "rapor.pdf", tags: ["Okuma"])
        ]
        func ids(_ filter: ClipboardListFilter) -> [String] {
            entries.filter { filter.matches($0, kindLabel: $0.kind) }.map(\.id)
        }
        XCTAssertEqual(ids(ClipboardListFilter()), ["1", "2", "3", "4"])
        XCTAssertEqual(ids(ClipboardListFilter(type: .link)), ["2"])
        XCTAssertEqual(ids(ClipboardListFilter(type: .all, tag: "okuma")), ["2", "4"], "tag match ignores case")
        XCTAssertEqual(ids(ClipboardListFilter(type: .file, tag: "Okuma")), ["4"])
        XCTAssertEqual(ids(ClipboardListFilter(type: .text, tag: "Okuma")), [])
        XCTAssertEqual(ids(ClipboardListFilter(query: "okum")), ["2", "4"], "search matches tags")
        XCTAssertEqual(ids(ClipboardListFilter(query: "toplantı")), ["1"])
        XCTAssertEqual(ids(ClipboardListFilter(type: .link, tag: "İş", query: "apple")), ["2"])
        XCTAssertEqual(ids(ClipboardListFilter(query: "   ")), ["1", "2", "3", "4"])
        XCTAssertFalse(ClipboardListFilter().isActive)
        XCTAssertTrue(ClipboardListFilter(tag: "x").isActive)
    }

    func testTypeFilterTitlesAreTheFiveChips() {
        XCTAssertEqual(ClipboardTypeFilter.allCases.count, 5)
        XCTAssertEqual(ClipboardTypeFilter.allCases.first, .all)
    }

    // MARK: Capability

    @MainActor
    private final class Service: ClipboardHistoryServing {
        var items: [ClipboardHistoryEntry]
        init(_ items: [ClipboardHistoryEntry]) { self.items = items }
        func entries() -> [ClipboardHistoryEntry] { items }
        func imageData(id: String) -> Data? { nil }
        func text(id: String) -> String? { nil }
        func poll() -> Bool { false }
        func copy(id: String) -> Bool { true }
        func copyLatest() -> Bool { true }
        func copyText(_ text: String) -> Bool { true }
        func paste(id: String) -> Bool { true }
        func togglePin(id: String) {}
        func setTags(_ tags: [String], id: String) {
            guard let index = items.firstIndex(where: { $0.id == id }) else { return }
            items[index].tags = tags
        }
        func clear() {}
        func configure(_ config: ClipboardCaptureConfig) {}
    }

    private func makeCapability(_ items: [ClipboardHistoryEntry]) -> (ClipboardHistoryCapability, Service) {
        let service = Service(items)
        let store = CapabilityConfigStore(defaults: InMemoryTestDefaults(suiteName: UUID().uuidString)!)
        return (ClipboardHistoryCapability(service: service, content: WidgetContentStore(), configStore: store), service)
    }

    func testCapabilityListsTagsAndSearchesThem() async throws {
        let (capability, _) = makeCapability([
            entry("a", title: "Fatura", tags: ["Muhasebe"]), entry("b", title: "Not")
        ])
        let all = try await capability.invoke(method: "list", arguments: .object([:]))
        guard case .array(let items)? = all["items"] else { return XCTFail("no items") }
        XCTAssertEqual(items.first?["tags"], .array([.string("Muhasebe")]))
        XCTAssertEqual(items.last?["tags"], .array([]))

        let found = try await capability.invoke(method: "list", arguments: .object(["query": .string("muhase")]))
        guard case .array(let hits)? = found["items"] else { return XCTFail("no items") }
        XCTAssertEqual(hits.compactMap { $0["id"]?.stringValue }, ["a"])
    }

    func testCapabilitySetTagsNormalizesAndValidates() async throws {
        let (capability, service) = makeCapability([entry("a", title: "Fatura")])
        let result = try await capability.invoke(method: "setTags", arguments: .object([
            "id": .string("a"), "tags": .array([.string("A"), .string("a"), .string(" b "), .string("")])
        ]))
        XCTAssertEqual(result["tags"], .array([.string("A"), .string("b")]))
        XCTAssertEqual(service.items.first?.tags, ["A", "b"])

        do {
            _ = try await capability.invoke(method: "setTags", arguments: .object(["id": .string("a"), "tags": .string("x")]))
            XCTFail("tags must be an array")
        } catch {
            XCTAssertTrue(error is ClipboardHistoryCapabilityError)
        }
        do {
            _ = try await capability.invoke(method: "setTags", arguments: .object(["tags": .array([])]))
            XCTFail("id is required")
        } catch {
            XCTAssertTrue(error is ClipboardHistoryCapabilityError)
        }
    }
}
