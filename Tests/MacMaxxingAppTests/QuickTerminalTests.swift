import AppKit
import MacMaxxingCore
import SwiftUI
import XCTest
@testable import MacMaxxingApp

private final class ProcessCollector: @unchecked Sendable {
    private let lock = NSLock()
    private var chunks: [(Date, Data)] = []
    private var exitValue: PTYProcess.Exit?
    private var exitDate: Date?
    let finished = XCTestExpectation(description: "process exited")

    func output(_ data: Data) { lock.lock(); chunks.append((Date(), data)); lock.unlock() }
    func exited(_ exit: PTYProcess.Exit) { lock.lock(); exitValue = exit; exitDate = Date(); lock.unlock(); finished.fulfill() }

    var text: String { lock.lock(); defer { lock.unlock() }; return String(decoding: chunks.reduce(Data()) { $0 + $1.1 }, as: UTF8.self) }
    var exit: PTYProcess.Exit? { lock.lock(); defer { lock.unlock() }; return exitValue }
    var firstChunkDate: Date? { lock.lock(); defer { lock.unlock() }; return chunks.first?.0 }
    var exitedAt: Date? { lock.lock(); defer { lock.unlock() }; return exitDate }
}

final class QuickTerminalTests: LocalizedTestCase {
    // MARK: ANSI parser

    private func transcript(_ text: String) -> TerminalTranscript {
        var transcript = TerminalTranscript()
        transcript.append(text)
        return transcript
    }

    func testPlainTextAndNewlines() {
        let t = transcript("one\ntwo\r\nthree")
        XCTAssertEqual(t.plainText, "one\ntwo\nthree")
        XCTAssertEqual(t.lines.count, 3)
    }

    func testColoursBoldAndReset() {
        let t = transcript("\u{1B}[31mred\u{1B}[0m plain \u{1B}[1;32mbold green\u{1B}[0m")
        let runs = TerminalTranscript.runs(of: t.lines[0])
        XCTAssertEqual(runs.map(\.text), ["red", " plain ", "bold green"])
        XCTAssertEqual(runs[0].style.foreground, .ansi(1))
        XCTAssertEqual(runs[1].style, .plain)
        XCTAssertEqual(runs[2].style.foreground, .ansi(2))
        XCTAssertTrue(runs[2].style.bold)
    }

    func testBrightBackgroundAndExtendedColours() {
        var parser = TerminalANSIParser()
        let events = parser.feed("\u{1B}[91;44mA\u{1B}[38;5;196mB\u{1B}[38;2;1;2;3mC\u{1B}[39;49mD")
        XCTAssertEqual(events, [
            .text("A", TerminalStyle(foreground: .ansi(9), background: .ansi(4))),
            .text("B", TerminalStyle(foreground: .rgb(255, 0, 0), background: .ansi(4))),
            .text("C", TerminalStyle(foreground: .rgb(1, 2, 3), background: .ansi(4))),
            .text("D", .plain)
        ])
    }

    func testOtherEscapesAreStripped() {
        let t = transcript("a\u{1B}[2Jb\u{1B}[10;5Hc\u{1B}[?25ld\u{1B}]0;title\u{07}e\u{1B}]8;;http://x\u{1B}\\f\u{1B}(Bg\u{1B}7h\u{07}i")
        XCTAssertEqual(t.plainText, "abcdefghi")
        XCTAssertFalse(t.sawAlternateScreen)
    }

    func testEscapeSplitAcrossChunks() {
        var parser = TerminalANSIParser()
        var events = parser.feed("x\u{1B}")
        events += parser.feed("[3")
        events += parser.feed("1mred\u{1B}[0")
        events += parser.feed("m!")
        XCTAssertEqual(events, [.text("x", .plain), .text("red", TerminalStyle(foreground: .ansi(1))), .text("!", .plain)])
    }

    func testAlternateScreenDetection() {
        var t = transcript("before\u{1B}[?1049h")
        XCTAssertTrue(t.sawAlternateScreen)
        t.append("ignored")
        XCTAssertEqual(t.plainText, "before")
        XCTAssertTrue(transcript("\u{1B}[?47h").sawAlternateScreen)
        XCTAssertFalse(transcript("\u{1B}[?25h").sawAlternateScreen)
        // The switch may arrive split.
        var parser = TerminalANSIParser()
        XCTAssertEqual(parser.feed("\u{1B}[?10"), [])
        XCTAssertEqual(parser.feed("49h"), [.alternateScreen])
    }

    func testCarriageReturnOverwritesAndEraseLine() {
        let t = transcript("progress 10%\rprogress 90%\nabc\r\u{1B}[Kdone")
        XCTAssertEqual(t.plainText, "progress 90%\ndone")
        XCTAssertEqual(transcript("hello\r\u{1B}[2Kx").plainText, "x")
        XCTAssertEqual(transcript("hello\u{08}\u{08}XY").plainText, "helXY")
    }

    func testUTF8SplitAcrossReads() {
        let bytes = Array("çğ😀".utf8)
        var t = TerminalTranscript()
        for byte in bytes { t.append(Data([byte])) }
        XCTAssertEqual(t.plainText, "çğ😀")
    }

    func testBufferIsCappedToLastLines() {
        var t = TerminalTranscript()
        t.append((1...6_000).map { "line \($0)" }.joined(separator: "\n"))
        XCTAssertEqual(t.lines.count, TerminalTranscript.maxLines)
        XCTAssertEqual(t.droppedLines, 1_000)
        XCTAssertTrue(t.plainText.hasPrefix("line 1001\n"))
        XCTAssertTrue(t.plainText.hasSuffix("line 6000"))
    }

    func testVeryLongLineIsBounded() {
        let t = transcript(String(repeating: "x", count: TerminalTranscript.maxLineLength * 3))
        XCTAssertEqual(t.lines[0].count, TerminalTranscript.maxLineLength)
    }

    func testNoticeStartsOnFreshLine() {
        var t = transcript("partial")
        t.appendNotice("note", style: .plain)
        XCTAssertEqual(t.plainText, "partial\nnote")
    }

    // MARK: History

    func testHistoryRules() {
        var history = TerminalHistory()
        history.add("ls")
        history.add("  ")
        history.add("")
        history.add("pwd")
        history.add("ls")
        XCTAssertEqual(history.entries, ["pwd", "ls"])
        for index in 0..<300 { history.add("cmd \(index)") }
        XCTAssertEqual(history.entries.count, TerminalHistory.limit)
        XCTAssertEqual(history.entries.last, "cmd 299")
        XCTAssertEqual(history.entries.first, "cmd 100")
    }

    func testHistoryNavigationKeepsDraft() {
        var history = TerminalHistory(entries: ["a", "b", "c"])
        XCTAssertEqual(history.previous(current: "draft"), "c")
        XCTAssertEqual(history.previous(current: "c"), "b")
        XCTAssertEqual(history.previous(current: "b"), "a")
        XCTAssertEqual(history.previous(current: "a"), "a")
        XCTAssertEqual(history.next(), "b")
        XCTAssertEqual(history.next(), "c")
        XCTAssertEqual(history.next(), "draft")
        XCTAssertNil(history.next())
        var empty = TerminalHistory()
        XCTAssertNil(empty.previous(current: "x"))
    }

    func testHistoryCodableRoundTripAndTrimsOnLoad() throws {
        let history = TerminalHistory(entries: ["a", "b"])
        let data = try JSONEncoder().encode(history)
        XCTAssertEqual(try JSONDecoder().decode(TerminalHistory.self, from: data).entries, ["a", "b"])
        let raw = try JSONEncoder().encode(["x", "x", " ", "y"])
        let wrapped = Data("{\"entries\":".utf8) + raw + Data("}".utf8)
        XCTAssertEqual(try JSONDecoder().decode(TerminalHistory.self, from: wrapped).entries, ["x", "y"])
    }

    // MARK: Quick commands

    func testQuickCommandValidation() {
        func check(_ name: String, _ command: String, _ directory: String? = nil, existing: [QuickCommand] = []) -> Result<QuickCommand, QuickCommandRules.Problem> {
            QuickCommandRules.validate(QuickCommand(name: name, command: command, directory: directory), existing: existing,
                                       directoryExists: { $0 == "/exists" })
        }
        XCTAssertEqual(try? check(" Derle ", " swift build ").get().name, "Derle")
        XCTAssertEqual(try? check("A", "ls", "/exists").get().directory, "/exists")
        XCTAssertEqual(try? check("A", "ls", "  ").get().directory, nil)
        XCTAssertEqual(check("", "ls"), .failure(.emptyName))
        XCTAssertEqual(check(String(repeating: "x", count: 25), "ls"), .failure(.nameTooLong))
        XCTAssertEqual(check("A", "  "), .failure(.emptyCommand))
        XCTAssertEqual(check("A", String(repeating: "x", count: 2_001)), .failure(.commandTooLong))
        XCTAssertEqual(check("A", "ls\nrm x"), .failure(.multiline))
        XCTAssertEqual(check("A", "ls", "relative"), .failure(.relativeDirectory))
        XCTAssertEqual(check("A", "ls", "/missing"), .failure(.missingDirectory))
        let existing = [QuickCommand(name: "Derle", command: "make")]
        XCTAssertEqual(check("derle", "ls", existing: existing), .failure(.duplicateName))
        var edited = existing[0]
        edited.command = "make all"
        XCTAssertNoThrow(try QuickCommandRules.validate(edited, existing: existing).get(), "editing an entry must not clash with itself")
    }

    func testQuickCommandLimit() {
        let twelve = (0..<12).map { QuickCommand(name: "c\($0)", command: "echo \($0)") }
        XCTAssertEqual(QuickCommandRules.validate(QuickCommand(name: "extra", command: "ls"), existing: twelve), .failure(.limitReached))
        XCTAssertNoThrow(try QuickCommandRules.validate(twelve[3], existing: twelve).get())
        XCTAssertNoThrow(try QuickCommandRules.validate(QuickCommand(name: "extra", command: "ls"), existing: Array(twelve.prefix(11))).get())
    }

    func testRecentDirectories() {
        var recents: [String] = []
        for index in 0..<12 { recents = TerminalDirectories.remembering("/d\(index)", in: recents) }
        XCTAssertEqual(recents.count, TerminalDirectories.recentLimit)
        XCTAssertEqual(recents.first, "/d11")
        recents = TerminalDirectories.remembering("/d8", in: recents)
        XCTAssertEqual(recents.first, "/d8")
        XCTAssertEqual(recents.filter { $0 == "/d8" }.count, 1)
        XCTAssertEqual(TerminalDirectories.display("/Users/a/Projects", home: "/Users/a"), "~/Projects")
        XCTAssertEqual(TerminalDirectories.display("/Users/a", home: "/Users/a"), "~")
        XCTAssertEqual(TerminalDirectories.display("/Users/ab", home: "/Users/a"), "/Users/ab")
    }

    func testShellResolution() {
        XCTAssertEqual(TerminalShell.resolve(environment: ["SHELL": "/bin/bash"], isExecutable: { _ in true }), "/bin/bash")
        XCTAssertEqual(TerminalShell.resolve(environment: ["SHELL": "/nope/fish"], isExecutable: { _ in false }), "/bin/zsh")
        XCTAssertEqual(TerminalShell.resolve(environment: [:], isExecutable: { _ in true }), "/bin/zsh")
        XCTAssertEqual(TerminalShell.resolve(environment: ["SHELL": "relative"], isExecutable: { _ in true }), "/bin/zsh")
        let invocation = TerminalShell.invocation(command: "ls -la", shell: "/bin/zsh")
        XCTAssertEqual(invocation.arguments, ["-lc", "ls -la"])
    }

    func testRunStatusText() {
        XCTAssertTrue(TerminalRunStatus.describe(.init(code: 0, signal: nil, duration: 1.24), userStopped: false).succeeded)
        let failed = TerminalRunStatus.describe(.init(code: 3, signal: nil, duration: 0.4), userStopped: false)
        XCTAssertFalse(failed.succeeded)
        XCTAssertTrue(failed.text.contains("3"))
        let stopped = TerminalRunStatus.describe(.init(code: nil, signal: SIGINT, duration: 2), userStopped: true)
        XCTAssertTrue(stopped.text.contains("SIGINT"))
    }

    // MARK: Runner (real child processes)

    private func run(_ executable: String, _ arguments: [String], directory: String = "/tmp") throws -> (PTYProcess, ProcessCollector) {
        let collector = ProcessCollector()
        let process = try PTYProcess.start(executable: executable, arguments: arguments, directory: directory,
                                           onOutput: { collector.output($0) }, onExit: { collector.exited($0) })
        return (process, collector)
    }

    func testRunnerEcho() throws {
        let (_, collector) = try run("/bin/echo", ["merhaba dünya"])
        wait(for: [collector.finished], timeout: 10)
        XCTAssertEqual(collector.exit?.code, 0)
        XCTAssertEqual(collector.text.trimmingCharacters(in: .whitespacesAndNewlines), "merhaba dünya")
    }

    func testRunnerColoursSurviveBecauseOutputIsATTY() throws {
        let (_, collector) = try run("/usr/bin/printf", ["\\033[31mred\\033[0m\\n"])
        wait(for: [collector.finished], timeout: 10)
        var t = TerminalTranscript()
        t.append(collector.text)
        XCTAssertEqual(t.plainText, "red")
        XCTAssertEqual(TerminalTranscript.runs(of: t.lines[0]).first?.style.foreground, .ansi(1))

        let (_, tty) = try run("/bin/sh", ["-c", "test -t 1 && test -t 2 && echo is-a-tty"])
        wait(for: [tty.finished], timeout: 10)
        XCTAssertTrue(tty.text.contains("is-a-tty"))
    }

    func testRunnerExitCode() throws {
        let (_, collector) = try run("/bin/sh", ["-c", "exit 3"])
        wait(for: [collector.finished], timeout: 10)
        XCTAssertEqual(collector.exit?.code, 3)
        XCTAssertNil(collector.exit?.signal)
    }

    func testRunnerWorkingDirectory() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("qt-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let (_, collector) = try run("/bin/pwd", [], directory: directory.path)
        wait(for: [collector.finished], timeout: 10)
        XCTAssertTrue(collector.text.contains(directory.lastPathComponent), collector.text)
    }

    func testRunnerStreamsIncrementally() throws {
        let (_, collector) = try run("/bin/sh", ["-c", "echo first; sleep 0.8; echo second"])
        wait(for: [collector.finished], timeout: 10)
        let first = try XCTUnwrap(collector.firstChunkDate)
        let last = try XCTUnwrap(collector.exitedAt)
        XCTAssertGreaterThan(last.timeIntervalSince(first), 0.5, "first output must arrive before the command ends")
        XCTAssertEqual(collector.text.split(whereSeparator: \.isNewline).map(String.init), ["first", "second"])
    }

    func testRunnerStopSendsInterrupt() throws {
        let (process, collector) = try run("/bin/sleep", ["5"])
        Thread.sleep(forTimeInterval: 0.3)
        XCTAssertTrue(process.isRunning)
        process.stop(grace: 1)
        wait(for: [collector.finished], timeout: 4)
        XCTAssertEqual(collector.exit?.signal, SIGINT)
        XCTAssertLessThan(collector.exit?.duration ?? 99, 3)
    }

    func testRunnerStopEscalatesToTerminate() throws {
        let (process, collector) = try run("/bin/sh", ["-c", "trap '' INT; sleep 5"])
        Thread.sleep(forTimeInterval: 0.5)
        process.stop(grace: 0.4)
        wait(for: [collector.finished], timeout: 5)
        XCTAssertEqual(collector.exit?.signal, SIGTERM)
        XCTAssertLessThan(collector.exit?.duration ?? 99, 3)
    }

    func testRunnerReportsStartFailure() {
        XCTAssertThrowsError(try PTYProcess.start(executable: "/definitely/not/here", arguments: [], directory: "/tmp",
                                                  onOutput: { _ in }, onExit: { _ in }))
    }

    // MARK: Session

    @MainActor
    private func makeSession() throws -> QuickTerminalSession {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "QuickTerminalTests.\(UUID().uuidString)"))
        let session = QuickTerminalSession(store: FeatureDefaults(featureID: QuickTerminalFeature.featureID, defaults: defaults))
        session.launcher = { command, directory, onOutput, onExit in
            try PTYProcess.start(executable: "/bin/sh", arguments: ["-c", command], directory: directory,
                                 onOutput: onOutput, onExit: onExit)
        }
        return session
    }

    @MainActor
    private func waitUntilIdle(_ session: QuickTerminalSession) async {
        for _ in 0..<200 where session.isRunning || session.lastRun == nil { try? await Task.sleep(for: .milliseconds(50)) }
    }

    @MainActor
    func testSessionRunsCommandAndRecordsHistory() async throws {
        let session = try makeSession()
        session.input = "echo ahoy; exit 2"
        session.submit()
        XCTAssertTrue(session.isRunning)
        XCTAssertEqual(session.input, "")
        await waitUntilIdle(session)
        XCTAssertFalse(session.isRunning)
        XCTAssertTrue(session.transcript.plainText.contains("ahoy"))
        XCTAssertTrue(session.transcript.plainText.contains("echo ahoy; exit 2"), "the command is echoed")
        XCTAssertEqual(session.lastRun?.status.succeeded, false)
        XCTAssertEqual(session.history.entries, ["echo ahoy; exit 2"])
        session.input = "partial"
        session.historyUp()
        XCTAssertEqual(session.input, "echo ahoy; exit 2")
        session.historyDown()
        XCTAssertEqual(session.input, "partial")
    }

    @MainActor
    func testSessionNeverRunsBlankOrWhileBusy() async throws {
        let session = try makeSession()
        session.input = "   "
        session.submit()
        XCTAssertFalse(session.isRunning)
        session.run("sleep 5")
        XCTAssertTrue(session.isRunning)
        session.run("echo second")
        XCTAssertEqual(session.runningCommand, "sleep 5")
        session.stop()
        await waitUntilIdle(session)
        XCTAssertFalse(session.isRunning)
        XCTAssertTrue(session.lastRun?.status.text.contains("SIGINT") ?? false, session.lastRun?.status.text ?? "")
        session.clear()
        XCTAssertTrue(session.transcript.isEmpty)
    }

    @MainActor
    func testSessionStopsFullScreenPrograms() async throws {
        let session = try makeSession()
        session.run("printf '\\033[?1049h'; sleep 5")
        await waitUntilIdle(session)
        XCTAssertTrue(session.transcript.sawAlternateScreen)
        XCTAssertTrue(session.transcript.plainText.contains(L10n.tr("Tam ekran programlar desteklenmez; komut durduruldu.")))
        XCTAssertFalse(session.isRunning)
    }

    @MainActor
    func testSessionReadsSavedChipsAndDirectory() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "QuickTerminalTests.\(UUID().uuidString)"))
        let store = FeatureDefaults(featureID: QuickTerminalFeature.featureID, defaults: defaults)
        store.setValue((0..<20).map { QuickCommand(name: "c\($0)", command: "echo") }, for: QuickTerminalSession.quickCommandsKey)
        let session = QuickTerminalSession(store: store)
        XCTAssertEqual(session.quickCommands.count, 12)
        XCTAssertEqual(session.workingDirectory, NSHomeDirectory())
        session.setDirectory("/tmp")
        session.setDirectory("/definitely/missing")
        XCTAssertEqual(session.workingDirectory, "/tmp")
        XCTAssertEqual(QuickTerminalSession(store: store).workingDirectory, "/tmp")
        XCTAssertEqual(session.recentDirectories, ["/tmp"])
    }

    @MainActor
    func testFeatureHotkeyDefaultsAndClearing() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "QuickTerminalTests.\(UUID().uuidString)"))
        let store = FeatureDefaults(featureID: QuickTerminalFeature.featureID, defaults: defaults)
        XCTAssertEqual(QuickTerminalFeature.hotkey(in: store), QuickTerminalFeature.defaultHotkey)
        XCTAssertEqual(QuickTerminalFeature.defaultHotkey.displayString, "⌃⌥T")
        store.set(true, for: QuickTerminalFeature.hotkeyClearedKey)
        XCTAssertNil(QuickTerminalFeature.hotkey(in: store))
        let feature = QuickTerminalFeature()
        XCTAssertEqual(feature.id, "quick-terminal")
        XCTAssertFalse(feature.defaultEnabled)
        XCTAssertEqual(feature.category, .developer)
        XCTAssertTrue(FeatureRegistry.makeAll().contains { $0.id == "quick-terminal" })
        XCTAssertEqual(feature.paletteCommands().map(\.id), ["quick-terminal.toggle"])
    }

    func testPlacementSitsUnderMenuBarCentered() {
        let visible = CGRect(x: 0, y: 0, width: 1512, height: 944)
        let frame = QuickTerminalPlacement.frame(visibleFrame: visible)
        XCTAssertEqual(frame.maxY, visible.maxY)
        XCTAssertEqual(frame.midX, visible.midX)
        XCTAssertEqual(frame.size, CGSize(width: 620, height: 360))
        XCTAssertEqual(QuickTerminalPlacement.slideStart(frame).minY, frame.maxY)
        let small = QuickTerminalPlacement.frame(visibleFrame: CGRect(x: 0, y: 0, width: 400, height: 300))
        XCTAssertLessThanOrEqual(small.width, 400)
        XCTAssertLessThanOrEqual(small.height, 300)
    }

    // MARK: Rendering

    private let margin: CGFloat = 24

    @MainActor
    private func paintedOutside(_ transcript: TerminalTranscript, lastRun: QuickTerminalSession.RunSummary? = nil, chips: Bool = false,
                                name: String) throws -> (outside: Int, inside: Int) {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "QuickTerminalTests.\(UUID().uuidString)"))
        let store = FeatureDefaults(featureID: QuickTerminalFeature.featureID, defaults: defaults)
        if chips {
            store.setValue((0..<12).map { QuickCommand(name: "Hızlı komut numarası \($0)", command: "echo \($0)") }, for: QuickTerminalSession.quickCommandsKey)
        }
        let session = QuickTerminalSession(store: store)
        session.showStatic(transcript: transcript, lastRun: lastRun)
        let panel = QuickTerminalView.size
        let size = NSSize(width: panel.width + margin * 2, height: panel.height + margin * 2)
        let view = QuickTerminalView(session: session, appearance: .default)
            .padding(margin)
        let bitmap = try renderTestBitmap(AnyView(view), size: size, scale: 2, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2)
        if let dir = ProcessInfo.processInfo.environment["MACMAXXING_ISLAND_PREVIEW_DIR"],
           let png = bitmap.representation(using: .png, properties: [:]) {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
        let scale = CGFloat(bitmap.pixelsWide) / size.width
        let inner = CGRect(x: margin * scale, y: margin * scale, width: panel.width * scale, height: panel.height * scale)
        var outside = 0
        var inside = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                guard (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.01 else { continue }
                if inner.contains(CGPoint(x: x, y: y)) { inside += 1 } else { outside += 1 }
            }
        }
        return (outside, inside)
    }

    @MainActor
    func testPanelRendersInsideItsBoundsInEveryState() throws {
        let empty = TerminalTranscript()
        var long = TerminalTranscript()
        long.append((1...400).map { "\u{1B}[3\($0 % 7 + 1)mline \($0)\u{1B}[0m some output text that goes on" }.joined(separator: "\n"))
        var wide = TerminalTranscript()
        wide.append("\u{1B}[1;31m" + String(repeating: "çok-uzun-satır-", count: 80) + "\u{1B}[0m")
        var failure = TerminalTranscript()
        failure.appendNotice("~/Projects ❯ swift build", style: QuickTerminalSession.echoStyle)
        failure.append("\u{1B}[31merror:\u{1B}[0m something failed\n")
        let failed = QuickTerminalSession.RunSummary(
            command: "swift build",
            status: TerminalRunStatus.describe(.init(code: 3, signal: nil, duration: 12.3), userStopped: false))

        let cases: [(String, TerminalTranscript, QuickTerminalSession.RunSummary?, Bool)] = [
            ("terminal-bos", empty, nil, false), ("terminal-uzun-cikti", long, nil, true),
            ("terminal-tek-uzun-satir", wide, nil, false), ("terminal-hata", failure, failed, true)
        ]
        for (name, transcript, run, chips) in cases {
            let result = try paintedOutside(transcript, lastRun: run, chips: chips, name: name)
            XCTAssertEqual(result.outside, 0, "\(name) paints outside the 620x360 panel")
            XCTAssertGreaterThan(result.inside, 5_000, "\(name) rendered nothing")
        }
    }
}
