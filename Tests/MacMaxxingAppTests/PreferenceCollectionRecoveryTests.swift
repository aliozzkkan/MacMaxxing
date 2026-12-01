import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class PreferenceCollectionRecoveryTests: LocalizedTestCase {
    @MainActor
    private func fixture(_ test: (UserDefaults, URL) throws -> Void) throws {
        let suite = "preference-recovery-" + UUID().uuidString
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
        try test(defaults, root)
    }

    @MainActor
    func testFileShelfKeepsGoodSiblingsAndOriginalBytesWhenAddingNewText() throws {
        try fixture { defaults, root in
            let original = Data("""
            [{"name":"old file","path":"/fixture/original.txt"},
             {"name":"broken","path":17},
             {"name":"old note","path":"remember this","kind":"text"}]
            """.utf8)
            defaults.set(original, forKey: "fileShelfItems")
            var backups: [URL] = []
            let store = FileShelfStore(defaults: defaults, recoveryDirectory: root) { url, error in
                XCTAssertNil(error)
                if let url { backups.append(url) }
            }
            XCTAssertEqual(store.items.map(\.path), ["/fixture/original.txt", "remember this"])
            XCTAssertEqual(defaults.data(forKey: "fileShelfItems"), original)
            store.add(text: "new note")
            XCTAssertEqual(FileShelfStore(defaults: defaults).items.map(\.path), ["/fixture/original.txt", "remember this", "new note"])
            let backup = try XCTUnwrap(backups.first)
            XCTAssertEqual(backups.count, 1)
            XCTAssertEqual(try Data(contentsOf: backup), original)
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: backup.path)[.posixPermissions] as? Int, 0o600)
            XCTAssertEqual(try FileManager.default.attributesOfItem(atPath: root.path)[.posixPermissions] as? Int, 0o700)
            XCTAssertFalse(FileManager.default.fileExists(atPath: "/fixture/original.txt"))
        }
    }

    @MainActor
    func testMalformedWholeDocumentSurvivesClearAndDoesNotRequireGoodSiblings() throws {
        try fixture { defaults, root in
            let original = Data("{not valid JSON".utf8)
            defaults.set(original, forKey: "fileShelfItems")
            var backup: URL?
            let store = FileShelfStore(defaults: defaults, recoveryDirectory: root) { backup = $0; XCTAssertNil($1) }
            XCTAssertTrue(store.items.isEmpty)
            store.clear()
            XCTAssertNil(defaults.object(forKey: "fileShelfItems"))
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backup)), original)
        }
    }

    @MainActor
    func testRecoveryFailurePreventsShelfAddAndClearFromOverwritingOriginalAndCanRetry() throws {
        try fixture { defaults, root in
            let original = Data("broken original".utf8)
            defaults.set(original, forKey: "fileShelfItems")
            try FileManager.default.createDirectory(at: root.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("directory blocker".utf8).write(to: root)
            var errors = 0
            let store = FileShelfStore(defaults: defaults, recoveryDirectory: root) { _, error in if error != nil { errors += 1 } }
            store.add(text: "new note")
            store.clear()
            XCTAssertEqual(defaults.data(forKey: "fileShelfItems"), original)
            XCTAssertEqual(store.items.map(\.path), ["new note"])
            XCTAssertEqual(errors, 2, "One load warning and one save warning, without repeated modal errors")
            try FileManager.default.removeItem(at: root)
            store.add(text: "new note")
            XCTAssertEqual(FileShelfStore(defaults: defaults).items.map(\.path), ["new note"])
            let backups = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            XCTAssertEqual(backups.count, 1)
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.first)), original)
        }
    }

    @MainActor
    func testWrongPreferenceTypeIsPreservedAsPropertyListBeforeReplacement() throws {
        try fixture { defaults, root in
            defaults.set(["unexpected": ["original", "value"]], forKey: "notes")
            var backup: URL?
            let store = PreferenceCollectionStore<ScratchpadPage>(key: "notes", title: "Notes", defaults: defaults,
                recoveryDirectory: root, report: { if case .damaged(let url, _) = $0 { backup = url } })
            XCTAssertTrue(store.load().isEmpty)
            XCTAssertTrue(store.save([.init(id: UUID(), title: "new", text: "new content")]))
            let bytes = try Data(contentsOf: XCTUnwrap(backup))
            let recovered = try XCTUnwrap(PropertyListSerialization.propertyList(from: bytes, format: nil) as? [String: Any])
            XCTAssertEqual(recovered["key"] as? String, "notes")
            XCTAssertEqual((recovered["value"] as? [String: [String]])?["unexpected"], ["original", "value"])
        }
    }

    @MainActor
    func testDuplicateNoteIDsKeepBothContentsStableAndBackUpOriginalBeforeEdit() throws {
        try fixture { defaults, root in
            let id = UUID()
            let pages = [ScratchpadPage(id: id, title: "first", text: "first text"), .init(id: id, title: "second", text: "second text")]
            let original = try JSONEncoder().encode(pages)
            defaults.set(original, forKey: "notes")
            var backup: URL?
            let store = PreferenceCollectionStore<ScratchpadPage>(key: "notes", title: "Notes", defaults: defaults,
                recoveryDirectory: root, normalize: preservingUniquePreferenceIDs,
                report: { if case .damaged(let url, _) = $0 { backup = url } })
            var restored = store.load()
            XCTAssertEqual(restored.map(\.text), ["first text", "second text"])
            XCTAssertEqual(Set(restored.map(\.id)).count, 2)
            XCTAssertEqual(store.load(), restored, "Opening again must not change repaired IDs")
            XCTAssertEqual(defaults.data(forKey: "notes"), original)
            restored[1].text += " edited"
            XCTAssertTrue(store.save(restored))
            XCTAssertEqual(try JSONDecoder().decode([ScratchpadPage].self, from: XCTUnwrap(defaults.data(forKey: "notes"))), restored)
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backup)), original)
        }
    }

    @MainActor
    func testSnippetSiblingsAndDuplicateIDsAreRecoveredWithoutDroppingReadableText() throws {
        try fixture { defaults, root in
            let id = UUID().uuidString
            let original = Data("""
            [{"id":"\(id)","title":"first","text":"first content"},
             {"id":"bad-id","title":"bad","text":"bad content"},
             {"id":"\(id)","title":"second","text":"second content"}]
            """.utf8)
            defaults.set(original, forKey: "snippets")
            let store = PreferenceCollectionStore<SavedSnippet>(key: "snippets", title: "Snippets", defaults: defaults,
                recoveryDirectory: root, normalize: preservingUniquePreferenceIDs, report: { _ in })
            let restored = store.load()
            XCTAssertEqual(restored.map(\.text), ["first content", "second content"])
            XCTAssertEqual(Set(restored.map(\.id)).count, 2)
            XCTAssertTrue(store.save(restored + [.init(id: UUID(), title: "third", text: "third content")]))
            let backups = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.first)), original)
            XCTAssertEqual(store.load().count, 3)
        }
    }

    @MainActor
    func testMissingBackupIsRecreatedBeforeWritingOrClearingDamagedPreference() throws {
        try fixture { defaults, root in
            let original = Data("damaged note".utf8)
            defaults.set(original, forKey: "notes")
            var backups: [URL] = []
            let store = PreferenceCollectionStore<ScratchpadPage>(key: "notes", title: "Notes", defaults: defaults,
                recoveryDirectory: root, report: { if case .damaged(let url?, _) = $0 { backups.append(url) } })
            _ = store.load()
            try FileManager.default.removeItem(at: XCTUnwrap(backups.first))
            XCTAssertTrue(store.clear())
            XCTAssertEqual(backups.count, 2)
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.last)), original)
        }
    }

    @MainActor
    func testOrdinaryEmptyAndValidDataDoNotCreateRecoveryCopies() throws {
        try fixture { defaults, root in
            let store = PreferenceCollectionStore<SavedSnippet>(key: "snippets", title: "Snippets", defaults: defaults,
                recoveryDirectory: root, report: { _ in XCTFail("Valid data must not warn") })
            XCTAssertTrue(store.load().isEmpty)
            XCTAssertTrue(store.save([]))
            XCTAssertTrue(store.load().isEmpty)
            XCTAssertTrue(store.save([.init(id: UUID(), title: "title", text: "text")]))
            XCTAssertEqual(store.load().count, 1)
            XCTAssertTrue(store.clear())
            XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        }
    }

    @MainActor
    func testRealNoteAndSnippetEditorsDoNotAutosaveRecoveredLoadAndPersistUserEdits() async throws {
        _ = NSApplication.shared
        for isNote in [true, false] {
            let suite = "preference-editor-recovery-" + UUID().uuidString
            let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(suite)
            defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: root) }
            let original = Data("""
            [{"id":"\(UUID().uuidString)","title":"Read me","text":"readable original"},
             {"id":"\(UUID().uuidString)","title":42,"text":"damaged sibling"}]
            """.utf8)
            defaults.set(original, forKey: "editor")
            var backup: URL?
            let content: AnyView
            if isNote {
                let store = PreferenceCollectionStore<ScratchpadPage>(key: "editor", title: "Notes", defaults: defaults,
                    recoveryDirectory: root, normalize: preservingUniquePreferenceIDs,
                    report: { if case .damaged(let url, _) = $0 { backup = url } })
                content = AnyView(ScratchpadView(storageKey: "editor", persistence: store))
            } else {
                let store = PreferenceCollectionStore<SavedSnippet>(key: "editor", title: "Snippets", defaults: defaults,
                    recoveryDirectory: root, normalize: preservingUniquePreferenceIDs,
                    report: { if case .damaged(let url, _) = $0 { backup = url } })
                content = AnyView(SnippetEditor(key: "editor", persistence: store))
            }
            let host = NSHostingView(rootView: content)
            let window = NSPanel(contentRect: .init(x: 0, y: 0, width: 660, height: 470),
                                 styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFront(nil)
            defer { window.close() }
            var editor: NSTextView?
            for _ in 0..<50 {
                host.layoutSubtreeIfNeeded()
                if let text = Self.textEditor(in: host), text.string == "readable original" { editor = text; break }
                try await Task.sleep(for: .milliseconds(20))
            }
            let text = try XCTUnwrap(editor, isNote ? "Note editor must show recovered content" : "Snippet editor must show recovered content")
            XCTAssertEqual(defaults.data(forKey: "editor"), original, "Loading a recovered editor must not overwrite it")
            text.insertText(" edited", replacementRange: NSRange(location: text.string.utf16.count, length: 0))
            var changed = false
            for _ in 0..<50 {
                if defaults.data(forKey: "editor") != original { changed = true; break }
                try await Task.sleep(for: .milliseconds(20))
            }
            XCTAssertTrue(changed, "Normal editing must still autosave")
            let saved = try XCTUnwrap(defaults.data(forKey: "editor"))
            let values = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [[String: Any]])
            XCTAssertEqual(values.count, 1)
            XCTAssertEqual(values.first?["text"] as? String, "readable original edited")
            XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backup)), original)
        }
    }

    @MainActor
    private static func textEditor(in view: NSView) -> NSTextView? {
        if let text = view as? NSTextView { return text }
        for child in view.subviews { if let text = textEditor(in: child) { return text } }
        return nil
    }
}
