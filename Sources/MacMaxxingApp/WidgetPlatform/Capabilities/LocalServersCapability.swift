import AppKit
import Darwin
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// `system.localServers` — TCP ports this Mac listens on, with the owning process.
///
/// Methods:
/// - `list({limit: 1...50 (default 8)})` → `{status: "ok" | "unavailable", total, summary, caption,
///   items: [{id, port,
///   process, pid, address, scope, purpose, protocolHint, url, cwd?, cwdName?}]}` ordered by port.
///   `id` is `"<pid>-<port>"`. `cwd` is a content handle for the working directory (never the
///   path); `cwdName` its folder name. `total` counts every listening port.
/// - `stop({id})` → `{stopped: Bool, reason?: "changed" | "denied" | "failed"}`. Sends SIGTERM only
///   after the process still is the one that was listed: same owner, still listening on the port,
///   and the same start time. The host-side confirmation is the package button's `confirm`.
/// - `open({id})` → `{opened}`: opens `http://localhost:<port>`.
/// - `reveal({id})` → `{revealed}`: shows the working directory (or the executable) in Finder.
/// `stop`, `open` and `reveal` only run for a user action.
final class LocalServersCapability: WidgetCapability, @unchecked Sendable {
    static let name = "system.localServers"
    static let version = 1
    static let permission: WidgetPackageCapability? = .localProcessControl
    static let runsOnlyWhileDashboardVisible = true
    static let userActionMethods: Set<String> = ["stop", "open", "reveal"]
    static let limitRange = 1...50

    typealias Terminate = @Sendable (Int32) -> Bool
    typealias Reveal = @Sendable (URL) async -> Void
    typealias HandleRegistrar = @Sendable (URL) async -> String?

    private struct Entry {
        let server: LocalServerMetadata
        let startTime: String?
    }

    private let runner: any ProcessRunning
    private let opener: any ExternalURLOpening
    private let terminate: Terminate
    private let reveal: Reveal
    private let registerHandle: HandleRegistrar
    private let currentUID: UInt32
    private let ownPID: Int
    private let lock = NSLock()
    private var entries: [String: Entry] = [:]
    private var handles: [String: String] = [:]
    private let clock: @Sendable () -> Date
    /// Widget yoklamasında iki tarama arasındaki en kısa süre; ayrıntı paneli (kullanıcı açık) daha sık yenileyebilir.
    static let widgetScanInterval: TimeInterval = 30
    static let detailScanInterval: TimeInterval = 5
    private var cachedScan: (snapshot: OfficialWidgetSnapshot, servers: [(OfficialWidgetRow, LocalServerMetadata)], at: Date)?

    init(
        runner: any ProcessRunning = SystemProcessRunner(),
        opener: any ExternalURLOpening = WorkspaceURLOpener(),
        terminate: @escaping Terminate = { kill($0, SIGTERM) == 0 },
        reveal: @escaping Reveal = { url in
            await MainActor.run { NSWorkspace.shared.activateFileViewerSelecting([url]) }
        },
        registerHandle: @escaping HandleRegistrar = { _ in nil },
        currentUID: UInt32 = getuid(),
        ownPID: Int = Int(getpid()),
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        self.clock = clock
        self.runner = runner
        self.opener = opener
        self.terminate = terminate
        self.reveal = reveal
        self.registerHandle = registerHandle
        self.currentUID = currentUID
        self.ownPID = ownPID
    }

    func start() async {}
    func stop() async {}

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "list":
            let limit = try OfficialStatusJSON.clampedInteger(arguments, key: "limit", default: 8, range: Self.limitRange)
            return await list(limit: limit)
        case "stop":
            return await stopServer(try entry(arguments))
        case "open":
            let entry = try entry(arguments)
            guard let url = URL(string: "http://localhost:\(entry.server.port)") else {
                throw OfficialStatusCapabilityError.unknownItem
            }
            return .object(["opened": .bool(await opener.open(url))])
        case "reveal":
            let entry = try entry(arguments)
            guard let url = Self.revealURL(entry.server) else { return .object(["revealed": .bool(false)]) }
            await reveal(url)
            return .object(["revealed": .bool(true)])
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    private func entry(_ arguments: JSONValue) throws -> Entry {
        let id = try OfficialStatusJSON.requiredString(arguments, key: "id")
        guard let entry = lock.withLock({ entries[id] }) else { throw OfficialStatusCapabilityError.unknownItem }
        return entry
    }

    // MARK: List

    /// The listening ports for the host's native official detail (typed, host-side only:
    /// scripts keep using `list`). The ids it returns work with `stop` and `reveal`; nil when
    /// `lsof` did not answer.
    func latestSnapshot(limit: Int = 6) async -> OfficialWidgetSnapshot? {
        guard let scan = await scan(minimumInterval: Self.detailScanInterval) else { return nil }
        return OfficialWidgetSnapshot(
            primaryText: scan.snapshot.primaryText,
            secondaryText: scan.snapshot.secondaryText,
            rows: Array(scan.snapshot.rows.prefix(limit))
        )
    }

    private func list(limit: Int) async -> JSONValue {
        guard let scan = await scan() else {
            return .object(["status": .string("unavailable"), "total": .number(0), "items": .array([])])
        }
        let snapshot = scan.snapshot
        let servers = scan.servers
        var items: [JSONValue] = []
        for (row, server) in servers.prefix(limit) {
            items.append(await item(row: row, server: server))
        }
        return .object([
            "status": .string("ok"),
            "total": .number(Double(servers.count)),
            "summary": .string(snapshot.primaryText),
            "caption": .string(snapshot.secondaryText ?? ""),
            "items": .array(items)
        ])
    }

    private func scan(
        minimumInterval: TimeInterval = LocalServersCapability.widgetScanInterval
    ) async -> (snapshot: OfficialWidgetSnapshot, servers: [(OfficialWidgetRow, LocalServerMetadata)])? {
        let now = clock()
        if let cached = lock.withLock({ cachedScan }), now.timeIntervalSince(cached.at) < minimumInterval {
            return (cached.snapshot, cached.servers)
        }
        let result = await performScan()
        lock.withLock { cachedScan = result.map { ($0.snapshot, $0.servers, now) } }
        return result
    }

    /// `lsof -Fpcn` çıktısındaki dinleyen süreç kimlikleri (`p<pid>` satırları).
    static func listeningPIDs(lsofOutput: String) -> [Int] {
        var seen = Set<Int>()
        var result: [Int] = []
        for line in lsofOutput.split(separator: "\n") where line.hasPrefix("p") {
            if let pid = Int(line.dropFirst()), pid > 0, seen.insert(pid).inserted { result.append(pid) }
        }
        return result
    }

    private func performScan() async -> (snapshot: OfficialWidgetSnapshot, servers: [(OfficialWidgetRow, LocalServerMetadata)])? {
        guard let listening = await runner.run(
            "/usr/sbin/lsof", arguments: ["-nP", "-iTCP", "-sTCP:LISTEN", "-Fpcn"], timeout: 4
        ) else {
            return nil
        }
        async let processes = runner.run("/bin/ps", arguments: ["-axo", "pid=,lstart=,command="], timeout: 2)
        // `cwd` taraması yalnızca dinleyen süreçlere (`-p`) yapılır; tüm süreçleri taramak pahalıdır.
        let pids = Self.listeningPIDs(lsofOutput: listening)
        async let directories: String? = pids.isEmpty ? "" : runner.run(
            "/usr/sbin/lsof",
            arguments: ["-nP", "-a", "-d", "cwd", "-p", pids.map(String.init).joined(separator: ","), "-Fpn"],
            timeout: 3
        )
        let table = Self.processTable(await processes ?? "")
        let snapshot = LocalServersSnapshotBuilder.make(
            fromLsofOutput: listening,
            processOutput: table.commands,
            workingDirectoriesOutput: await directories ?? "",
            maximumRows: 200
        )
        let servers = snapshot.rows.compactMap { row in row.localServer.map { (row, $0) } }
        lock.withLock {
            entries = Dictionary(
                servers.map { row, server in (row.id, Entry(server: server, startTime: table.startTimes[server.pid])) },
                uniquingKeysWith: { first, _ in first }
            )
        }
        return (snapshot, servers)
    }

    private func item(row: OfficialWidgetRow, server: LocalServerMetadata) async -> JSONValue {
        var fields: [String: JSONValue] = [
            "id": .string(row.id),
            "port": .number(Double(server.port)),
            "process": .string(row.title),
            "pid": .number(Double(server.pid)),
            "address": .string(server.address),
            "scope": .string(Self.scope(server.address)),
            "purpose": .string(server.purpose),
            "protocolHint": .string(server.protocolHint),
            "url": .string("http://localhost:\(server.port)")
        ]
        if let directory = server.workingDirectory, directory != "/" {
            fields["cwdName"] = .string(URL(fileURLWithPath: directory).lastPathComponent)
            if let handle = await handle(forDirectory: directory) { fields["cwd"] = .string(handle) }
        }
        return .object(fields)
    }

    private func handle(forDirectory directory: String) async -> String? {
        if let known = lock.withLock({ handles[directory] }) { return known }
        guard let handle = await registerHandle(URL(fileURLWithPath: directory, isDirectory: true)) else { return nil }
        lock.withLock { handles[directory] = handle }
        return handle
    }

    static func scope(_ address: String) -> String {
        if ["127.0.0.1", "::1", "localhost"].contains(address) { return L10n.tr("Yalnızca bu Mac") }
        if ["*", "0.0.0.0", "::"].contains(address) { return L10n.tr("Yerel ağa açık") }
        return address
    }

    static func revealURL(_ server: LocalServerMetadata) -> URL? {
        if let directory = server.workingDirectory, directory != "/" { return URL(fileURLWithPath: directory) }
        return server.executablePath.map { URL(fileURLWithPath: $0) }
    }

    /// `ps -axo pid=,lstart=,command=`: `<pid> <Dow Mon D HH:MM:SS YYYY> <command…>`.
    static func processTable(_ output: String) -> (commands: String, startTimes: [Int: String]) {
        var commands: [String] = []
        var startTimes: [Int: String] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: " ", omittingEmptySubsequences: true)
            guard parts.count >= 6, let pid = Int(parts[0]) else { continue }
            startTimes[pid] = parts[1...5].joined(separator: " ")
            commands.append("\(pid) " + parts.dropFirst(6).joined(separator: " "))
        }
        return (commands.joined(separator: "\n"), startTimes)
    }

    // MARK: Stop

    private func stopServer(_ entry: Entry) async -> JSONValue {
        let server = entry.server
        guard server.pid > 1, server.pid <= Int(Int32.max), server.pid != ownPID,
              (1...65535).contains(server.port) else { return Self.refusal("denied") }
        guard let recorded = entry.startTime else { return Self.refusal("changed") }
        let pid = "\(server.pid)"
        guard await runner.run("/bin/ps", arguments: ["-p", pid, "-o", "uid="], timeout: 2)?
            .trimmingCharacters(in: .whitespacesAndNewlines) == "\(currentUID)" else { return Self.refusal("denied") }
        let listener = await runner.run(
            "/usr/sbin/lsof",
            arguments: ["-nP", "-a", "-p", pid, "-iTCP:\(server.port)", "-sTCP:LISTEN"],
            timeout: 3
        ) ?? ""
        guard listener.contains(":\(server.port)"), listener.contains("LISTEN") else { return Self.refusal("changed") }
        let started = await runner.run("/bin/ps", arguments: ["-p", pid, "-o", "lstart="], timeout: 2)?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard let started, !started.isEmpty, Self.normalized(started) == Self.normalized(recorded) else {
            return Self.refusal("changed")
        }
        guard terminate(Int32(server.pid)) else { return Self.refusal("failed") }
        lock.withLock {
            entries = entries.filter { $0.value.server.pid != server.pid }
            cachedScan = nil
        }
        return .object(["stopped": .bool(true)])
    }

    private static func normalized(_ text: String) -> String {
        text.split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
    }

    private static func refusal(_ reason: String) -> JSONValue {
        .object(["stopped": .bool(false), "reason": .string(reason)])
    }
}
