import AppKit
import Foundation
import MacMaxxingCore

/// What the status line says about a finished command.
enum TerminalRunStatus {
    struct Summary: Equatable {
        var text: String
        var succeeded: Bool
    }

    static func describe(_ exit: PTYProcess.Exit, userStopped: Bool) -> Summary {
        let time = duration(exit.duration)
        if let code = exit.code {
            return code == 0
                ? Summary(text: String(format: L10n.tr("Tamamlandı · çıkış 0 · %@"), time), succeeded: true)
                : Summary(text: String(format: L10n.tr("Başarısız · çıkış %d · %@"), Int(code), time), succeeded: false)
        }
        if let signal = exit.signal {
            let name = signalName(signal)
            return userStopped
                ? Summary(text: String(format: L10n.tr("Durduruldu · %@ · %@"), name, time), succeeded: false)
                : Summary(text: String(format: L10n.tr("Sonlandı · %@ · %@"), name, time), succeeded: false)
        }
        return Summary(text: String(format: L10n.tr("Durum alınamadı · %@"), time), succeeded: false)
    }

    static func duration(_ seconds: TimeInterval) -> String {
        seconds < 60 ? String(format: "%.1f %@", max(0, seconds), L10n.tr("sn")) : XcodeBuildFormat.clock(seconds)
    }

    static func signalName(_ signal: Int32) -> String {
        switch signal {
        case SIGINT: return "SIGINT"
        case SIGTERM: return "SIGTERM"
        case SIGKILL: return "SIGKILL"
        case SIGHUP: return "SIGHUP"
        case SIGSEGV: return "SIGSEGV"
        case SIGABRT: return "SIGABRT"
        default: return "SIG\(signal)"
        }
    }
}

/// Collects output from the PTY queue until the main actor flushes it; keeps only the newest bytes
/// if the main actor falls far behind (the transcript shows the last 5 000 lines anyway).
final class TerminalOutputBuffer: @unchecked Sendable {
    static let capacity = 4 * 1024 * 1024
    private let lock = NSLock()
    private var data = Data()
    private var flushScheduled = false

    /// Returns true when the caller must schedule a flush.
    func append(_ chunk: Data) -> Bool {
        lock.lock(); defer { lock.unlock() }
        data.append(chunk)
        if data.count > Self.capacity { data = data.suffix(Self.capacity) }
        if flushScheduled { return false }
        flushScheduled = true
        return true
    }

    func take(limit: Int) -> (Data, more: Bool) {
        lock.lock(); defer { lock.unlock() }
        let piece = data.prefix(limit)
        data = Data(data.dropFirst(piece.count))
        if data.isEmpty { flushScheduled = false }
        return (Data(piece), !data.isEmpty)
    }

    var isEmpty: Bool {
        lock.lock(); defer { lock.unlock() }
        return data.isEmpty
    }
}

/// State and actions of the quick terminal. Commands start only from `run`, which the UI calls from
/// the Return key or from the user's own saved chip.
@MainActor
final class QuickTerminalSession: ObservableObject {
    static let historyKey = "history"
    static let quickCommandsKey = "quickCommands"
    static let directoryKey = "directory"
    static let recentDirectoriesKey = "recentDirectories"

    struct RunSummary: Equatable {
        var command: String
        var status: TerminalRunStatus.Summary
    }

    @Published private(set) var transcript = TerminalTranscript()
    @Published private(set) var isRunning = false
    @Published private(set) var runningCommand: String?
    @Published private(set) var runStartedAt: Date?
    @Published private(set) var lastRun: RunSummary?
    @Published private(set) var quickCommands: [QuickCommand] = []
    @Published private(set) var recentDirectories: [String] = []
    @Published var workingDirectory: String
    @Published var input = ""
    @Published private(set) var launchError: String?

    private(set) var history: TerminalHistory
    private let store: FeatureDefaults
    private let output = TerminalOutputBuffer()
    private var process: PTYProcess?
    private var userStopped = false
    private var alternateScreenHandled = false
    private var runToken = 0
    /// Replaceable so tests can run any executable instead of the login shell.
    var launcher: (_ command: String, _ directory: String, _ onOutput: @escaping @Sendable (Data) -> Void,
                   _ onExit: @escaping @Sendable (PTYProcess.Exit) -> Void) throws -> PTYProcess = { command, directory, onOutput, onExit in
        let (shell, arguments) = TerminalShell.invocation(command: command)
        return try PTYProcess.start(executable: shell, arguments: arguments, directory: directory, columns: 84,
                                    onOutput: onOutput, onExit: onExit)
    }

    init(store: FeatureDefaults) {
        self.store = store
        history = store.value(Self.historyKey, as: TerminalHistory.self) ?? TerminalHistory()
        let saved = store.string(Self.directoryKey)
        workingDirectory = Self.usableDirectory(saved) ?? NSHomeDirectory()
        reload()
    }

    /// Re-reads what the settings page may have changed.
    func reload() {
        quickCommands = Array((store.value(Self.quickCommandsKey, as: [QuickCommand].self) ?? []).prefix(QuickCommandRules.maxCommands))
        recentDirectories = (store.value(Self.recentDirectoriesKey, as: [String].self) ?? []).filter { Self.usableDirectory($0) != nil }
    }

    private static func usableDirectory(_ path: String?) -> String? {
        guard let path, path.hasPrefix("/") else { return nil }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory) && isDirectory.boolValue ? path : nil
    }

    // MARK: Running

    func submit() {
        let command = input
        guard !command.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, !isRunning else { return }
        input = ""
        run(command)
    }

    func run(_ rawCommand: String, directory: String? = nil) {
        let command = rawCommand.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !command.isEmpty, !isRunning else { return }
        let directory = Self.usableDirectory(directory) ?? workingDirectory
        history.add(command)
        store.setValue(history, for: Self.historyKey)

        launchError = nil
        lastRun = nil
        alternateScreenHandled = false
        userStopped = false
        transcript.appendNotice(TerminalDirectories.display(directory) + " ❯ " + command, style: Self.echoStyle)
        runToken += 1
        let token = runToken
        let buffer = output
        do {
            process = try launcher(command, directory, { [weak self] data in
                if buffer.append(data) {
                    Task { @MainActor [weak self] in self?.flush(token: token) }
                }
            }, { [weak self] exit in
                Task { @MainActor [weak self] in self?.finish(exit, command: command, token: token) }
            })
            isRunning = true
            runningCommand = command
            runStartedAt = Date()
        } catch {
            process = nil
            launchError = L10n.tr("Komut başlatılamadı.")
            transcript.appendNotice(L10n.tr("Komut başlatılamadı."), style: Self.errorStyle)
        }
    }

    static let echoStyle = TerminalStyle(foreground: nil, background: nil, bold: true, dim: true)
    static let errorStyle = TerminalStyle(foreground: .ansi(1), background: nil)

    /// SIGINT, then SIGTERM and SIGKILL if the command ignores it.
    func stop() {
        guard isRunning, let process else { return }
        userStopped = true
        process.stop()
    }

    /// Feature shutdown / app quit: the child runs in its own session (SETSID) and gets no SIGHUP, so end it explicitly.
    /// SIGINT first, SIGTERM right after (the app may exit before the grace timers of `stop()` fire).
    func shutdown() {
        guard isRunning, let process else { return }
        userStopped = true
        process.stop(grace: 0.5)
        process.send(SIGTERM)
    }

    func clear() {
        transcript.clear()
        lastRun = nil
    }

    private func flush(token: Int) {
        guard token == runToken else { _ = output.take(limit: .max); return }
        let (data, more) = output.take(limit: 256 * 1024)
        if !data.isEmpty { transcript.append(data) }
        if transcript.sawAlternateScreen, !alternateScreenHandled {
            alternateScreenHandled = true
            transcript.appendNotice(L10n.tr("Tam ekran programlar desteklenmez; komut durduruldu."), style: Self.errorStyle)
            process?.stop(grace: 1)
        }
        if more { Task { @MainActor [weak self] in self?.flush(token: token) } }
    }

    private func finish(_ exit: PTYProcess.Exit, command: String, token: Int) {
        guard token == runToken else { return }
        // Drain what is still queued so the last lines are never lost.
        while !output.isEmpty {
            let (data, _) = output.take(limit: 256 * 1024)
            transcript.append(data)
        }
        process = nil
        isRunning = false
        runningCommand = nil
        runStartedAt = nil
        lastRun = RunSummary(command: command, status: TerminalRunStatus.describe(exit, userStopped: userStopped))
    }

    /// Fills the panel without running anything (previews and render tests).
    func showStatic(transcript: TerminalTranscript, lastRun: RunSummary? = nil) {
        self.transcript = transcript
        self.lastRun = lastRun
    }

    // MARK: History

    func historyUp() {
        if let value = history.previous(current: input) { input = value }
    }

    func historyDown() {
        if let value = history.next() { input = value }
    }

    func clearHistory() {
        history.clear()
        store.setValue(history, for: Self.historyKey)
    }

    // MARK: Directories

    func setDirectory(_ path: String) {
        guard let usable = Self.usableDirectory(path) else { return }
        workingDirectory = usable
        store.set(usable, for: Self.directoryKey)
        let recents = TerminalDirectories.remembering(usable, in: recentDirectories)
        recentDirectories = recents
        store.setValue(recents, for: Self.recentDirectoriesKey)
    }

    // MARK: Output

    var outputText: String { transcript.plainText }

    func copyOutput() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(outputText, forType: .string)
    }
}
