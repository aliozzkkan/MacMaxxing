import AppKit
import CryptoKit
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class AuditRegressionTests: XCTestCase {
    @MainActor
    func testRepeatedSettingsSaveDoesNotRewritePreferencesAndChangesStillPersist() throws {
        let suite = "MacMaxxing.Audit.Settings.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(CountingDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = SettingsStore(defaults: defaults)
        store.save(.default)
        defaults.writes = 0
        store.save(.default)
        XCTAssertEqual(defaults.writes, 0)
        let changed = AppSettings.sanitized(refreshIntervalSeconds: 5, showsTopBarHandle: true, theme: .light)
        store.save(changed)
        XCTAssertGreaterThan(defaults.writes, 0)
        XCTAssertEqual(store.load().theme, .light)
        defaults.writes = 0
        store.save(changed)
        XCTAssertEqual(defaults.writes, 0)
    }

    @MainActor
    func testVaultCopiesNeverEnterHistoryAndLockPreservesNewClipboard() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let board = NSPasteboard(name: .init("MacMaxxing.Audit.\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        let historyDisk = HistoryPersistenceStore(fileURL: root.appendingPathComponent("history.json"))
        let history = ClipboardHistoryStore(pasteboard: board, persistenceStore: historyDisk, frontmostAppID: { nil })
        let vault = SecureShelfStore(directory: root.appendingPathComponent("vault"), observeSystem: false, pasteboard: board)
        let key = SymmetricKey(size: .bits256)
        try vault.openForTesting(key: key)
        let id = try XCTUnwrap(vault.saveNote(text: "private audit note"))
        for ignoreConcealed in [true, false] {
            var preferences = LegacyTestDefaults.clipboardHistory
            preferences.booleanOptions["ignoreConcealed"] = ignoreConcealed
            history.updatePreferences(preferences)
            vault.copyNote(id: id)
            XCTAssertEqual(board.string(forType: .string), "private audit note")
            XCTAssertTrue(board.types?.contains(.init("org.nspasteboard.ConcealedType")) == true)
            XCTAssertFalse(history.poll())
            XCTAssertTrue(history.snapshot().items.isEmpty)
            _ = await history.flush()
            XCTAssertTrue(historyDisk.load().clipboardEntries.isEmpty)
        }
        vault.lock()
        XCTAssertNil(board.string(forType: .string))
        try vault.openForTesting(key: key)
        vault.copyNote(id: id)
        board.clearContents()
        board.setString("ordinary next copy", forType: .string)
        vault.lock()
        XCTAssertEqual(board.string(forType: .string), "ordinary next copy")
        XCTAssertTrue(history.poll())
        _ = await history.flush()
    }

    func testHistoryAndExistingVaultUsePrivatePermissions() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let historyURL = root.appendingPathComponent("history.json")
        let history = HistoryPersistenceStore(fileURL: historyURL)
        XCTAssertTrue(history.save(.empty))
        try FileManager.default.setAttributes([.posixPermissions: 0o644], ofItemAtPath: historyURL.path)
        XCTAssertEqual(history.load(), .empty)
        XCTAssertEqual(try permissions(historyURL), 0o600)
        let vaultURL = root.appendingPathComponent("vault")
        try FileManager.default.createDirectory(at: vaultURL, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o755])
        let disk = SecureShelfStorage(directory: vaultURL)
        try disk.prepare(key: SymmetricKey(size: .bits256))
        XCTAssertEqual(try permissions(vaultURL), 0o700)
        XCTAssertEqual(try permissions(disk.marker), 0o600)
    }

    @MainActor
    func testSlowScreenshotScanDoesNotBlockMainActorOrOverlapAndStopDiscardsResult() async throws {
        let started = expectation(description: "background scan started")
        let completed = expectation(description: "background scan completed")
        let delivered = expectation(description: "stopped scan must not deliver")
        delivered.isInverted = true
        let gate = DispatchSemaphore(value: 0)
        let poller = ScreenshotHistoryPoller {
            XCTAssertFalse(Thread.isMainThread)
            started.fulfill()
            _ = gate.wait(timeout: .now() + 3)
            completed.fulfill()
            return ScreenshotHistorySnapshot(items: [])
        }
        poller.start { _, _ in delivered.fulfill() }
        await fulfillment(of: [started], timeout: 2)
        // These calls execute while the directory read is still blocked.
        for _ in 0..<20 { poller.poll() }
        poller.stop()
        gate.signal()
        await fulfillment(of: [completed, delivered], timeout: 0.2)
    }

    @MainActor
    func testScreenshotPollingDeliversInitialThenUpdatesAfterRestart() async {
        let first = expectation(description: "initial snapshot")
        let update = expectation(description: "updated snapshot")
        let restarted = expectation(description: "restart initial snapshot")
        let poller = ScreenshotHistoryPoller { ScreenshotHistorySnapshot(items: []) }
        var deliveries = 0
        poller.start { _, initial in
            deliveries += 1
            if deliveries == 1 { XCTAssertTrue(initial); first.fulfill() }
            else { XCTAssertFalse(initial); update.fulfill() }
        }
        await fulfillment(of: [first], timeout: 2)
        poller.poll()
        await fulfillment(of: [update], timeout: 2)
        poller.start { _, initial in XCTAssertTrue(initial); restarted.fulfill() }
        await fulfillment(of: [restarted], timeout: 2)
        poller.stop()
    }

    private func permissions(_ url: URL) throws -> Int {
        (try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? NSNumber)?.intValue ?? -1
    }
}

private final class CountingDefaults: InMemoryTestDefaults, @unchecked Sendable {
    var writes = 0
    override func set(_ value: Any?, forKey defaultName: String) {
        writes += 1
        super.set(value, forKey: defaultName)
    }
    override func removeObject(forKey defaultName: String) {
        writes += 1
        super.removeObject(forKey: defaultName)
    }
}
