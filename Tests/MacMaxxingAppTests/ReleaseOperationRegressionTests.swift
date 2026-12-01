import AppKit
import EventKit
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class ReleaseOperationRegressionTests: XCTestCase {
    @MainActor
    func testSystemControlQueueKeepsUIResponsiveAndCoalescesSliderValues() async throws {
        let probe = SystemControlQueueProbe()
        let executor = SystemControlExecutor { operation in probe.execute(operation) }
        await executor.setVolume(10)
        for _ in 0..<100 where !probe.hasStarted { try await Task.sleep(for: .milliseconds(5)) }
        XCTAssertTrue(probe.hasStarted)
        await executor.setVolume(20)
        await executor.setVolume(30)
        // These main-actor assertions run while the simulated system call waits.
        XCTAssertEqual(probe.values, [10])
        let completion = Task { await executor.send(.toggleMute) }
        probe.release.signal()
        let result = await completion.value
        XCTAssertEqual(probe.values, [10, 30, -1])
        XCTAssertEqual(result.volumePercent, 30)
    }

    func testMeetingSourceKeepsLaterAndTomorrowEventsWithoutChangingDailyCard() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let now = try XCTUnwrap(calendar.date(from: .init(year: 2026, month: 9, day: 30, hour: 12)))
        let events = [-4.0, -3.0, -2.0, 1.0, 20.0].enumerated().map { index, hours in
            CalendarEvent(title: "event-\(index)", timeRange: "time", startDate: now.addingTimeInterval(hours * 3600),
                endDate: now.addingTimeInterval((hours + 0.5) * 3600))
        }
        let snapshot = SystemCalendarReader.snapshot(events: events, now: now, calendar: calendar)
        XCTAssertEqual(snapshot.events.map(\.title), ["event-0", "event-1", "event-2"])
        XCTAssertEqual(snapshot.meetingEvents.count, 5)
    }

    func testWriteOnlyCalendarPermissionRequiresReadAccess() {
        XCTAssertEqual(PermissionCenter.level(for: .writeOnly), .needsAction)
        XCTAssertEqual(PermissionCenter.level(for: .fullAccess), .allowed)
        XCTAssertTrue(SystemCalendarReader.needsFullAccessRequest(.writeOnly))
        XCTAssertFalse(SystemCalendarReader.needsFullAccessRequest(.denied))
    }

    func testReminderFailureAndTimeoutAreNotReportedAsEmptySuccess() {
        let failed = SystemReminderReader.fetch { completion in completion(nil); return {} }
        XCTAssertEqual(failed.status, .unavailable)
        let empty = SystemReminderReader.fetch { completion in completion([]); return {} }
        XCTAssertEqual(empty.status, .available)
        var cancelled = false
        var late: (([ReminderItem]?) -> Void)?
        let timedOut = SystemReminderReader.fetch(timeoutSeconds: 0.01) { completion in
            late = completion
            return { cancelled = true }
        }
        XCTAssertTrue(cancelled)
        XCTAssertEqual(timedOut.status, .unavailable)
        late?([.init(title: "late", dueText: nil)])
        XCTAssertTrue(timedOut.items.isEmpty)
    }

    @MainActor
    func testPasteActivationFailurePreservesAllClipboardTypes() {
        withBoard { board in
            let count = board.changeCount
            XCTAssertFalse(PlainTextPasteService.perform(pasteboard: board, activate: { false },
                isTargetCurrent: { true }, schedule: { _, _ in XCTFail("Failed activation must not schedule paste") },
                postPaste: { XCTFail("Must not paste"); return true }))
            XCTAssertEqual(board.changeCount, count)
            XCTAssertEqual(board.data(forType: .rtf), Data("{\\rtf1\\ansi rich-original}".utf8))
        }
    }

    @MainActor
    func testPasteFocusChangeCancelsAndRestoresRichClipboard() {
        withBoard { board in
            var actions: [@MainActor () -> Void] = []
            var target = true
            XCTAssertTrue(PlainTextPasteService.perform(pasteboard: board, activate: { true },
                isTargetCurrent: { target }, schedule: { _, action in actions.append(action) },
                postPaste: { XCTFail("Different foreground app must never receive paste"); return true }))
            target = false
            guard actions.count == 2 else { XCTFail("Paste actions were not scheduled"); return }
            actions[0]()
            actions[1]()
            XCTAssertEqual(board.data(forType: .rtf), Data("{\\rtf1\\ansi rich-original}".utf8))
        }
    }

    @MainActor
    func testPasteSnapshotRefusalPreservesEveryOriginalRepresentation() {
        withBoard { board in
            let changeCount = board.changeCount
            let rich = board.data(forType: .rtf)
            for limits in [(1, 256), (64 * 1_024 * 1_024, 1), (0, 256)] {
                XCTAssertFalse(PlainTextPasteService.perform(pasteboard: board,
                    activate: { XCTFail("Refusal must precede activation"); return true },
                    isTargetCurrent: { true },
                    schedule: { _, _ in XCTFail("Refusal must not schedule a paste") },
                    postPaste: { XCTFail("Refusal must not post keys"); return true },
                    maximumSnapshotBytes: limits.0, maximumRepresentations: limits.1))
                XCTAssertEqual(board.changeCount, changeCount)
                XCTAssertEqual(board.string(forType: .string), "original")
                XCTAssertEqual(board.data(forType: .rtf), rich)
            }
        }
    }

    @MainActor
    func testPasteExactSnapshotLimitRestoresRichClipboard() throws {
        try withBoard { board in
            let originals = try XCTUnwrap(board.pasteboardItems?.first)
            let size = try originals.types.reduce(0) { try $0 + XCTUnwrap(originals.data(forType: $1)).count }
            var actions: [@MainActor () -> Void] = []
            let rich = board.data(forType: .rtf)
            XCTAssertTrue(PlainTextPasteService.perform(pasteboard: board, activate: { true },
                isTargetCurrent: { true }, schedule: { _, action in actions.append(action) },
                postPaste: { true }, maximumSnapshotBytes: size,
                maximumRepresentations: originals.types.count))
            XCTAssertEqual(actions.count, 2)
            actions.forEach { $0() }
            XCTAssertEqual(board.data(forType: .rtf), rich)
            XCTAssertEqual(board.string(forType: .string), "original")
        }
    }

    @MainActor
    func testPastePreservesNewCopyAndIgnoresSupersededRequest() {
        withBoard { board in
            var first: [@MainActor () -> Void] = []
            var second: [@MainActor () -> Void] = []
            var posted = 0
            PlainTextPasteService.perform(pasteboard: board, activate: { true }, isTargetCurrent: { true },
                schedule: { _, action in first.append(action) }, postPaste: { posted += 100; return true })
            PlainTextPasteService.perform(pasteboard: board, activate: { true }, isTargetCurrent: { true },
                schedule: { _, action in second.append(action) }, postPaste: { posted += 1; return true })
            guard first.count == 2, second.count == 2 else { XCTFail("Paste actions were not scheduled"); return }
            first.forEach { $0() }
            second[0]()
            XCTAssertEqual(posted, 1)
            board.clearContents()
            board.setString("new user copy", forType: .string)
            second[1]()
            XCTAssertEqual(board.string(forType: .string), "new user copy")
        }
    }

    func testBoundedFileReadRejectsLargeSparseFileAndReadsExactLimit() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("bounded-\(UUID())")
        defer { try? FileManager.default.removeItem(at: url) }
        try Data(repeating: 42, count: 128).write(to: url)
        XCTAssertEqual(try BoundedFileReader.read(url, maximumBytes: 128).count, 128)
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 1_000_000_000)
        try handle.close()
        XCTAssertThrowsError(try BoundedFileReader.read(url, maximumBytes: 2_000_000)) {
            XCTAssertEqual(($0 as NSError).code, NSFileReadTooLargeError)
        }
    }

    @MainActor
    func testScratchpadExportReportsWriteFailureAndPreservesText() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID())")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let blocker = directory.appendingPathComponent("file")
        try Data("block".utf8).write(to: blocker)
        var reported: Error?
        XCTAssertFalse(ScratchpadExportService.write("note", to: blocker.appendingPathComponent("note.md"), reportError: { reported = $0 }))
        XCTAssertNotNil(reported)
        let output = directory.appendingPathComponent("note.md")
        XCTAssertTrue(ScratchpadExportService.write("note", to: output, reportError: { _ in XCTFail() }))
        XCTAssertEqual(try String(contentsOf: output, encoding: .utf8), "note")
    }

    @MainActor
    func testLocalServerIdentityChangePreventsTermination() async {
        let probe = ServerIdentityProbe()
        let metadata = LocalServerMetadata(pid: 1234, address: "127.0.0.1", port: 3000, commandLine: nil,
            executablePath: nil, workingDirectory: nil, purpose: "test", protocolHint: "http")
        let result = await LocalServerStopService.stop(metadata, identify: { _ in await probe.next() },
            confirm: { _ in true }, terminate: { _ in XCTFail("Changed PID identity must not be terminated"); return true })
        if case .failed = result {} else { XCTFail("Must refuse changed process identity") }
    }

    @MainActor
    private func withBoard(_ work: (NSPasteboard) throws -> Void) rethrows {
        let board = NSPasteboard(name: .init("paste-regression-\(UUID())"))
        defer { board.releaseGlobally() }
        let item = NSPasteboardItem()
        item.setString("original", forType: .string)
        item.setData(Data("{\\rtf1\\ansi rich-original}".utf8), forType: .rtf)
        board.clearContents()
        XCTAssertTrue(board.writeObjects([item]))
        XCTAssertEqual(board.string(forType: .string), "original")
        try work(board)
    }
}

private actor ServerIdentityProbe {
    private var calls = 0
    func next() -> String? { calls += 1; return calls == 1 ? "original" : "replacement" }
}

private final class SystemControlQueueProbe: @unchecked Sendable {
    let release = DispatchSemaphore(value: 0)
    private let lock = NSLock()
    private var recorded: [Int] = []
    var values: [Int] { lock.lock(); defer { lock.unlock() }; return recorded }
    var hasStarted: Bool { !values.isEmpty }
    func execute(_ operation: SystemControlExecutor.Operation) -> SystemControlSnapshot {
        lock.lock()
        let first = recorded.isEmpty
        switch operation {
        case .volume(let value): recorded.append(value)
        case .command: recorded.append(-1)
        }
        lock.unlock()
        if first { _ = release.wait(timeout: .now() + 3) }
        return SystemControlSnapshot(volumePercent: 30, isMuted: true)
    }
}
