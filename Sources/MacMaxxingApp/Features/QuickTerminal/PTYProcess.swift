import Darwin
import Foundation

enum TerminalShell {
    /// The user's login shell (`$SHELL`), falling back to zsh.
    static func resolve(environment: [String: String] = ProcessInfo.processInfo.environment,
                        isExecutable: (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) -> String {
        if let shell = environment["SHELL"], shell.hasPrefix("/"), isExecutable(shell) { return shell }
        return "/bin/zsh"
    }

    static func invocation(command: String, shell: String = resolve()) -> (executable: String, arguments: [String]) {
        (shell, ["-lc", command])
    }
}

/// A child process attached to a pseudo-terminal, so tools see a TTY and print colours.
/// The child leads its own session, which makes its process group the target of every signal.
/// Callbacks arrive on a private serial queue: output chunks in order, then exactly one exit.
final class PTYProcess: @unchecked Sendable {
    struct Exit: Equatable, Sendable {
        var code: Int32?
        var signal: Int32?
        var duration: TimeInterval

        var succeeded: Bool { code == 0 }
    }

    enum StartError: Error { case pty, spawn(Int32) }

    private let queue = DispatchQueue(label: "MacMaxxing.PTYProcess")
    private let lock = NSLock()
    private var master: Int32 = -1
    private var pid: pid_t = 0
    private var readSource: DispatchSourceRead?
    private var exitSource: DispatchSourceProcess?
    private var finished = false
    private var outputClosed = false
    private let started = Date()
    private let onOutput: @Sendable (Data) -> Void
    private let onExit: @Sendable (Exit) -> Void

    private init(onOutput: @escaping @Sendable (Data) -> Void, onExit: @escaping @Sendable (Exit) -> Void) {
        self.onOutput = onOutput
        self.onExit = onExit
    }

    var processID: pid_t { pid }

    var isRunning: Bool {
        lock.lock(); defer { lock.unlock() }
        return !finished
    }

    static func start(executable: String, arguments: [String], directory: String,
                      environment: [String: String] = ProcessInfo.processInfo.environment,
                      columns: UInt16 = 80, rows: UInt16 = 24,
                      onOutput: @escaping @Sendable (Data) -> Void,
                      onExit: @escaping @Sendable (Exit) -> Void) throws -> PTYProcess {
        var master: Int32 = -1
        var slave: Int32 = -1
        var size = winsize(ws_row: rows, ws_col: columns, ws_xpixel: 0, ws_ypixel: 0)
        guard openpty(&master, &slave, nil, nil, &size) == 0, let slaveName = ttyname(slave) else {
            if master >= 0 { close(master) }
            if slave >= 0 { close(slave) }
            throw StartError.pty
        }
        let slavePath = String(cString: slaveName)
        _ = fcntl(master, F_SETFD, FD_CLOEXEC)
        _ = fcntl(slave, F_SETFD, FD_CLOEXEC)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        // O_NOCTTY: a session leader that owns its terminal makes the kernel hang the terminal up when it
        // exits, which throws away output the app has not read yet.
        posix_spawn_file_actions_addopen(&actions, 0, slavePath, O_RDWR | O_NOCTTY, 0)
        posix_spawn_file_actions_adddup2(&actions, 0, 1)
        posix_spawn_file_actions_adddup2(&actions, 0, 2)
        posix_spawn_file_actions_addchdir_np(&actions, directory)

        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }
        // POSIX_SPAWN_SETSID (new session) | POSIX_SPAWN_CLOEXEC_DEFAULT (close every other descriptor).
        posix_spawnattr_setflags(&attributes, Int16(truncatingIfNeeded: 0x0400 | 0x4000))

        var env = environment
        env["TERM"] = "xterm-256color"
        env["COLUMNS"] = String(columns)
        env["LINES"] = String(rows)
        let envStrings = env.map { "\($0.key)=\($0.value)" }.sorted()

        var childPID: pid_t = 0
        let status = withCStrings([executable] + arguments) { argv in
            withCStrings(envStrings) { envp in
                posix_spawn(&childPID, executable, &actions, &attributes, argv, envp)
            }
        }
        close(slave)
        guard status == 0 else {
            close(master)
            throw StartError.spawn(status)
        }

        let process = PTYProcess(onOutput: onOutput, onExit: onExit)
        process.master = master
        process.pid = childPID
        _ = fcntl(master, F_SETFL, fcntl(master, F_GETFL) | O_NONBLOCK)
        process.beginWatching()
        return process
    }

    // MARK: Signals

    /// SIGINT now; SIGTERM if it is still alive after `grace`; SIGKILL after another `grace`.
    func stop(grace: TimeInterval = 1.5) {
        send(SIGINT)
        queue.asyncAfter(deadline: .now() + grace) { [weak self] in
            guard let self, self.isRunning else { return }
            self.send(SIGTERM)
            self.queue.asyncAfter(deadline: .now() + grace) { [weak self] in
                guard let self, self.isRunning else { return }
                self.send(SIGKILL)
            }
        }
    }

    func send(_ signal: Int32) {
        lock.lock(); defer { lock.unlock() }
        guard !finished, pid > 0 else { return }
        if killpg(pid, signal) != 0 { kill(pid, signal) }
    }

    // MARK: Watching

    /// The sources retain `self` until the child has exited, so a caller may drop its reference.
    private func beginWatching() {
        let read = DispatchSource.makeReadSource(fileDescriptor: master, queue: queue)
        read.setEventHandler { self.drain() }
        readSource = read
        read.resume()

        let exit = DispatchSource.makeProcessSource(identifier: pid, eventMask: .exit, queue: queue)
        exit.setEventHandler { self.childExited() }
        exitSource = exit
        exit.resume()
    }

    /// Reads whatever is available. Returns when the descriptor would block or the terminal closed.
    private func drain() {
        guard !outputClosed else { return }
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = read(master, &buffer, buffer.count)
            if count > 0 {
                onOutput(Data(buffer[0..<count]))
                continue
            }
            if count < 0, errno == EINTR { continue }
            if count < 0, errno == EAGAIN { return }
            outputClosed = true // EOF, or EIO once the last slave descriptor is gone
            readSource?.cancel()
            readSource = nil
            return
        }
    }

    private func childExited() {
        var status: Int32 = 0
        var result: pid_t
        repeat { result = waitpid(pid, &status, 0) } while result < 0 && errno == EINTR
        lock.lock()
        finished = true
        lock.unlock()
        drain()
        readSource?.cancel()
        readSource = nil
        exitSource?.cancel()
        exitSource = nil
        close(master)
        let duration = Date().timeIntervalSince(started)
        let exit: Exit
        if result > 0, status & 0x7F == 0 {
            exit = Exit(code: (status >> 8) & 0xFF, signal: nil, duration: duration)
        } else if result > 0 {
            exit = Exit(code: nil, signal: status & 0x7F, duration: duration)
        } else {
            exit = Exit(code: nil, signal: nil, duration: duration)
        }
        onExit(exit)
    }
}

private func withCStrings<R>(_ strings: [String], _ body: ([UnsafeMutablePointer<CChar>?]) -> R) -> R {
    var pointers: [UnsafeMutablePointer<CChar>?] = strings.map { strdup($0) }
    pointers.append(nil)
    defer { for pointer in pointers { free(pointer) } }
    return body(pointers)
}
