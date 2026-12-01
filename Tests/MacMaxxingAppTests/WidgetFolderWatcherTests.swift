import Foundation
@testable import MacMaxxingApp
import XCTest

final class WidgetFolderWatcherTests: XCTestCase {
    private final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var count = 0
        func bump() { lock.lock(); count += 1; lock.unlock() }
        var value: Int { lock.lock(); defer { lock.unlock() }; return count }
    }

    private var folder: URL!

    override func setUpWithError() throws {
        try super.setUpWithError()
        folder = FileManager.default.temporaryDirectory
            .appendingPathComponent("WidgetFolderWatcher-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
        try super.tearDownWithError()
    }

    /// FSEvents may still deliver the creation of `folder` (made just before `start()`) a moment after the
    /// stream starts. Waits for that and returns the count it produced; tests assert on the change after it.
    private func settle(_ counter: Counter) async throws -> Int {
        try await Task.sleep(nanoseconds: 1_500_000_000)
        return counter.value
    }

    private func write(_ index: Int) throws {
        try "x\(index)".write(to: folder.appendingPathComponent("file.txt"), atomically: false, encoding: .utf8)
    }

    func testFolderChangeIsDebouncedToOneReload() async throws {
        let counter = Counter()
        let watcher = WidgetFolderWatcher(url: folder, debounce: .milliseconds(300)) { counter.bump() }
        watcher.start()
        defer { watcher.stop() }
        let baseline = try await settle(counter)

        for index in 0..<5 {
            try write(index)
            try await Task.sleep(nanoseconds: 20_000_000)
        }
        try await Task.sleep(nanoseconds: 1_500_000_000)

        XCTAssertEqual(counter.value - baseline, 1)
    }

    func testWatcherIgnoresChangesAfterStop() async throws {
        let counter = Counter()
        let watcher = WidgetFolderWatcher(url: folder, debounce: .milliseconds(100)) { counter.bump() }
        watcher.start()
        let baseline = try await settle(counter)

        watcher.stop()
        try write(1)
        try await Task.sleep(nanoseconds: 800_000_000)

        XCTAssertEqual(counter.value - baseline, 0)
    }
}
