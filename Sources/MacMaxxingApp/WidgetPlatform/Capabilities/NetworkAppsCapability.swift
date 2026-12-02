import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingNetworkGuardShared
import MacMaxxingWidgetRuntime

// MARK: - nettop parsing (pure)

/// One data line of `nettop -P -x -d -J bytes_in,bytes_out`: `17:06:58.147164,Google Chrome He.4123,3978,2570,`.
struct NettopRow: Equatable, Sendable {
    let name: String
    let pid: Int32
    let bytesIn: UInt64
    let bytesOut: UInt64
}

enum NettopLine: Equatable, Sendable {
    /// A `time,…` header: a new sample begins.
    case header
    case row(NettopRow)
    /// Empty, malformed or unrelated; skipped.
    case ignored
}

enum NettopLineParser {
    /// Never throws: a line that does not fit the format is `.ignored`, so a changed `nettop`
    /// output shows an empty list instead of crashing.
    static func parse(_ line: String) -> NettopLine {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty { return .ignored }
        if trimmed.hasPrefix("time,") { return .header }
        var fields = trimmed.split(separator: ",", omittingEmptySubsequences: false).map(String.init)
        if fields.last?.isEmpty == true { fields.removeLast() }
        // time, name.pid, bytes_in, bytes_out; names may contain commas, so count from the end.
        guard fields.count >= 4,
              let bytesOut = UInt64(fields[fields.count - 1].trimmingCharacters(in: .whitespaces)),
              let bytesIn = UInt64(fields[fields.count - 2].trimmingCharacters(in: .whitespaces))
        else { return .ignored }
        let nameAndPid = fields[1..<(fields.count - 2)].joined(separator: ",")
        guard let dot = nameAndPid.lastIndex(of: "."),
              let pid = Int32(nameAndPid[nameAndPid.index(after: dot)...]), pid > 0
        else { return .ignored }
        let name = String(nameAndPid[..<dot])
        return .row(NettopRow(name: name.isEmpty ? "pid \(pid)" : name, pid: pid, bytesIn: bytesIn, bytesOut: bytesOut))
    }
}

// MARK: - Aggregation (pure)

/// One app's traffic: the sum over its processes.
struct NetworkAppTraffic: Equatable, Sendable {
    let id: String
    let name: String
    let bundleURL: URL?
    let downBps: Double
    let upBps: Double
    let totalIn: UInt64
    let totalOut: UInt64
}

/// Turns `nettop` samples into per-app rates and totals. The first sample after (re)start holds
/// each process's cumulative bytes; later samples hold the bytes of the interval between two
/// sample headers. Fed line by line with the time each header arrived.
struct NetworkTrafficAggregator {
    static let defaultInterval: TimeInterval = 3
    /// Processes missing from this many samples in a row are forgotten.
    static let missingSamplesBeforeDrop = 30

    private struct ProcessEntry {
        var identity: NetworkAppIdentity
        var totalIn: UInt64 = 0
        var totalOut: UInt64 = 0
        var downBps: Double = 0
        var upBps: Double = 0
        var lastSeenSample: Int
    }

    typealias IdentityResolver = (_ pid: Int32, _ name: String) -> NetworkAppIdentity

    private let resolve: IdentityResolver
    private var processes: [Int32: ProcessEntry] = [:]
    private var sampleIndex = 0
    private var lastHeaderAt: Date?
    private var interval = NetworkTrafficAggregator.defaultInterval
    private var isFirstSample = true

    init(resolve: @escaping IdentityResolver = { NetworkAppIdentity.resolve(pid: $0, processName: $1) }) {
        self.resolve = resolve
    }

    /// True once a header was seen, so `apps()` reflects a real sample.
    private(set) var hasSample = false

    /// `nettop` (re)started: the next sample is cumulative again.
    mutating func reset() {
        processes.removeAll()
        sampleIndex = 0
        lastHeaderAt = nil
        interval = Self.defaultInterval
        isFirstSample = true
        hasSample = false
    }

    mutating func feed(line: String, at date: Date) {
        switch NettopLineParser.parse(line) {
        case .header: beginSample(at: date)
        case .row(let row): add(row)
        case .ignored: break
        }
    }

    mutating func beginSample(at date: Date) {
        if hasSample { isFirstSample = false }
        if let previous = lastHeaderAt {
            let measured = date.timeIntervalSince(previous)
            interval = (0.5...30).contains(measured) ? measured : Self.defaultInterval
        }
        lastHeaderAt = date
        hasSample = true
        sampleIndex += 1
        let cutoff = sampleIndex - Self.missingSamplesBeforeDrop
        if cutoff > 0 { processes = processes.filter { $0.value.lastSeenSample > cutoff } }
    }

    mutating func add(_ row: NettopRow) {
        guard hasSample else { return }
        var entry = processes[row.pid] ?? ProcessEntry(
            identity: resolve(row.pid, row.name), lastSeenSample: sampleIndex
        )
        entry.lastSeenSample = sampleIndex
        if isFirstSample {
            entry.totalIn = row.bytesIn
            entry.totalOut = row.bytesOut
            entry.downBps = 0
            entry.upBps = 0
        } else {
            entry.totalIn &+= row.bytesIn
            entry.totalOut &+= row.bytesOut
            entry.downBps = Double(row.bytesIn) / interval
            entry.upBps = Double(row.bytesOut) / interval
        }
        processes[row.pid] = entry
    }

    /// Per-app sums. A process missing from the newest sample has a rate of zero.
    func apps() -> [NetworkAppTraffic] {
        var byApp: [String: (identity: NetworkAppIdentity, down: Double, up: Double, totalIn: UInt64, totalOut: UInt64)] = [:]
        for entry in processes.values {
            let current = entry.lastSeenSample == sampleIndex
            var sum = byApp[entry.identity.id] ?? (entry.identity, 0, 0, 0, 0)
            sum.down += current ? entry.downBps : 0
            sum.up += current ? entry.upBps : 0
            sum.totalIn &+= entry.totalIn
            sum.totalOut &+= entry.totalOut
            byApp[entry.identity.id] = sum
        }
        return byApp.values.map {
            NetworkAppTraffic(
                id: $0.identity.id, name: $0.identity.name, bundleURL: $0.identity.bundleURL,
                downBps: $0.down, upBps: $0.up, totalIn: $0.totalIn, totalOut: $0.totalOut
            )
        }
    }
}

// MARK: - Sampler

protocol NetworkTrafficSampling: Sendable {
    func start()
    func stop()
    /// The apps of the newest sample; `nil` before the first sample.
    func snapshot() -> [NetworkAppTraffic]?
}

/// Runs `nettop` as one long-lived process while started and feeds its output to the aggregator.
///
/// `nettop` block-buffers its output into a pipe (a sample can sit unread for many seconds), so its
/// stdout is a pseudo-terminal, where it flushes every line. The terminal end is read with `read(2)`
/// from a dispatch source: `FileHandle.availableData` raises an exception on the EIO a pty returns
/// once the child exits.
final class NettopTrafficSampler: NetworkTrafficSampling, @unchecked Sendable {
    static let executable = "/usr/bin/nettop"
    static let arguments = ["-P", "-x", "-d", "-t", "external", "-J", "bytes_in,bytes_out", "-L", "0", "-s", "3"]

    private let lock = NSLock()
    private var aggregator: NetworkTrafficAggregator
    private var process: Process?
    private var reader: DispatchSourceRead?
    private var started = false
    private var generation = 0
    private var buffer = Data()
    private var backoff: TimeInterval = 1
    private var restartWork: DispatchWorkItem?
    private let queue = DispatchQueue(label: "com.local.MacMaxxing.nettop", qos: .utility)
    private var suspended = false
    private var gateObservation: SystemActivityGate.Observation?

    init(aggregator: NetworkTrafficAggregator = NetworkTrafficAggregator(), gate: SystemActivityGate = .shared) {
        self.aggregator = aggregator
        suspended = !gate.isActive
        gateObservation = gate.addObserver { [weak self] active in self?.activityChanged(active: active) }
    }

    /// Ekran/oturum uykudayken `nettop` durur; uyanınca (başlatılmışsa) yeniden başlar.
    private func activityChanged(active: Bool) {
        lock.withLock {
            suspended = !active
            guard started else { return }
            if active {
                backoff = 1
                launchLocked()
            } else {
                generation += 1
                restartWork?.cancel()
                restartWork = nil
                terminateLocked()
                aggregator.reset()
            }
        }
    }

    /// Our `nettop` left behind by a crash or forced quit: parent gone (ppid 1), same arguments.
    /// `nettop` shows its `-J` list with a space, so only the part before it is compared.
    static func orphanProcessIDs(psOutput: String) -> [pid_t] {
        let prefix = "\(executable) -P -x -d -t external -J bytes_in"
        return psOutput.split(separator: "\n").compactMap { line in
            let fields = line.split(separator: " ", maxSplits: 2, omittingEmptySubsequences: true)
            guard fields.count == 3, fields[1] == "1", fields[2].hasPrefix(prefix) else { return nil }
            return pid_t(fields[0])
        }
    }

    /// An orphan keeps spinning on its closed terminal and burns a full core, so each launch ends them.
    static func terminateOrphans() {
        let ps = Process()
        ps.executableURL = URL(fileURLWithPath: "/bin/ps")
        ps.arguments = ["-x", "-o", "pid=,ppid=,command="]
        let pipe = Pipe()
        ps.standardOutput = pipe
        ps.standardError = FileHandle.nullDevice
        guard (try? ps.run()) != nil else { return }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        ps.waitUntilExit()
        for pid in orphanProcessIDs(psOutput: String(decoding: data, as: UTF8.self)) {
            kill(pid, SIGTERM)
        }
    }

    deinit {
        process?.terminate()
        reader?.cancel()
    }

    func start() {
        lock.withLock {
            guard !started else { return }
            started = true
            backoff = 1
            if !suspended { launchLocked() }
        }
    }

    func stop() {
        lock.withLock {
            started = false
            generation += 1
            restartWork?.cancel()
            restartWork = nil
            terminateLocked()
            aggregator.reset()
        }
    }

    func snapshot() -> [NetworkAppTraffic]? {
        lock.withLock { aggregator.hasSample ? aggregator.apps() : nil }
    }

    private func terminateLocked() {
        if let process {
            process.terminationHandler = nil
            if process.isRunning { process.terminate() }
        }
        process = nil
        reader?.cancel()
        reader = nil
        buffer.removeAll()
    }

    /// Caller holds `lock`.
    private func launchLocked() {
        terminateLocked()
        aggregator.reset()
        let task = Process()
        task.executableURL = URL(fileURLWithPath: Self.executable)
        task.arguments = Self.arguments
        var primary: Int32 = -1
        var secondary: Int32 = -1
        guard openpty(&primary, &secondary, nil, nil, nil) == 0 else {
            scheduleRestartLocked()
            return
        }
        let terminal = FileHandle(fileDescriptor: secondary, closeOnDealloc: false)
        task.standardOutput = terminal
        task.standardError = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        generation += 1
        let mine = generation
        task.terminationHandler = { [weak self] _ in
            self?.exited(generation: mine)
        }
        do {
            try task.run()
        } catch {
            close(secondary)
            close(primary)
            scheduleRestartLocked()
            return
        }
        // The child holds its own copy; ours would keep the pty open after it exits.
        close(secondary)
        process = task
        let source = DispatchSource.makeReadSource(fileDescriptor: primary, queue: queue)
        source.setEventHandler { [weak self, weak source] in
            var chunk = [UInt8](repeating: 0, count: 65_536)
            let count = read(primary, &chunk, chunk.count)
            guard count > 0, let self else {
                source?.cancel()
                return
            }
            self.receive(Data(chunk.prefix(count)), generation: mine)
        }
        source.setCancelHandler { close(primary) }
        reader = source
        source.resume()
    }

    private func receive(_ data: Data, generation mine: Int) {
        let now = Date()
        lock.withLock {
            guard mine == generation, started else { return }
            buffer.append(data)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let lineData = buffer[buffer.startIndex..<newline]
                buffer.removeSubrange(buffer.startIndex...newline)
                // The terminal turns each newline into CR LF.
                var line = String(decoding: lineData, as: UTF8.self)
                if line.hasSuffix("\r") { line.removeLast() }
                if line.hasPrefix("time,") { backoff = 1 }
                aggregator.feed(line: line, at: now)
            }
            // A runaway line without a newline must not grow without bound.
            if buffer.count > 1_048_576 { buffer.removeAll() }
        }
    }

    private func exited(generation mine: Int) {
        lock.withLock {
            guard mine == generation, started else { return }
            process = nil
            scheduleRestartLocked()
        }
    }

    /// Caller holds `lock`.
    private func scheduleRestartLocked() {
        let delay = backoff
        backoff = min(backoff * 2, 30)
        let expected = generation
        let work = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.lock.withLock {
                guard self.started, self.generation == expected else { return }
                self.launchLocked()
            }
        }
        restartWork = work
        queue.asyncAfter(deadline: .now() + delay, execute: work)
    }
}

// MARK: - Icons

/// Icons for app bundles, handed to scripts as content handles.
protocol BundleIconProviding: Sendable {
    /// Icon handles by bundle path; bundles without an icon are missing from the result.
    @MainActor func icons(for bundleURLs: [URL]) -> [String: String]
    @MainActor func revokeAll()
}

final class WorkspaceBundleIcons: BundleIconProviding, @unchecked Sendable {
    static let iconPoints: CGFloat = 32

    private let register: @MainActor @Sendable (NSImage) -> String
    private let revoke: @MainActor @Sendable () -> Void
    @MainActor private var cache: [String: String] = [:]

    init(
        register: @escaping @MainActor @Sendable (NSImage) -> String,
        revoke: @escaping @MainActor @Sendable () -> Void
    ) {
        self.register = register
        self.revoke = revoke
    }

    @MainActor func icons(for bundleURLs: [URL]) -> [String: String] {
        var result: [String: String] = [:]
        for url in bundleURLs {
            let path = url.path
            if let cached = cache[path] {
                result[path] = cached
                continue
            }
            guard let icon = NSWorkspace.shared.icon(forFile: path).copy() as? NSImage else { continue }
            icon.size = NSSize(width: Self.iconPoints, height: Self.iconPoints)
            let handle = register(icon)
            cache[path] = handle
            result[path] = handle
        }
        return result
    }

    @MainActor func revokeAll() {
        cache.removeAll()
        revoke()
    }
}

// MARK: - Capability

/// `network.apps` — which apps use the most internet right now and since they started.
///
/// `top({limit?, sort?})` → `{items: [{id, name, bundleID?, icon?, downBps, upBps, totalIn, totalOut}],
/// totalDownBps, totalUpBps}`. `id` is the app's bundle id (or the process name for a process
/// outside any app bundle); `icon` is a content handle. Data comes from one long-lived `nettop`
/// process, so the capability only runs while the dashboard is visible. Before the first sample
/// the list is empty.
final class NetworkAppsCapability: WidgetCapability, @unchecked Sendable {
    static let name = "network.apps"
    static let version = 1
    static let permission: WidgetPackageCapability? = .processRead
    static let runsOnlyWhileDashboardVisible = true
    static let defaultLimit = 6
    static let maximumLimit = 20

    enum Sort: String {
        case total, down, up
    }

    private let sampler: any NetworkTrafficSampling
    private let icons: any BundleIconProviding

    init(sampler: any NetworkTrafficSampling = NettopTrafficSampler(), icons: any BundleIconProviding) {
        self.sampler = sampler
        self.icons = icons
    }

    func start() async {
        sampler.start()
    }

    func stop() async {
        sampler.stop()
        let icons = icons
        await MainActor.run { icons.revokeAll() }
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        guard method == "top" else { throw WidgetCapabilityError.unknownMethod(method) }
        let limit = try Self.limit(arguments)
        let sort = try Self.sort(arguments)
        let apps = Self.active(sampler.snapshot() ?? [])
        let totalDown = apps.reduce(0) { $0 + $1.downBps }
        let totalUp = apps.reduce(0) { $0 + $1.upBps }
        let top = Array(Self.sorted(apps, by: sort).prefix(limit))
        let urls = top.compactMap(\.bundleURL)
        let icons = icons
        let handles = urls.isEmpty ? [:] : await MainActor.run { icons.icons(for: urls) }
        return Self.value(top: top, totalDown: totalDown, totalUp: totalUp, handles: handles)
    }

    static func limit(_ arguments: JSONValue) throws -> Int {
        guard let raw = arguments["limit"], raw != .null else { return defaultLimit }
        guard let number = raw.doubleValue, number.isFinite, number == number.rounded() else {
            throw NetworkAppsCapabilityError.invalidArguments
        }
        return min(max(Int(number), 1), maximumLimit)
    }

    static func sort(_ arguments: JSONValue) throws -> Sort {
        guard let raw = arguments["sort"], raw != .null else { return .total }
        guard let text = raw.stringValue, let sort = Sort(rawValue: text) else {
            throw NetworkAppsCapabilityError.invalidArguments
        }
        return sort
    }

    /// Apps with some traffic: zero total and zero rate are left out.
    static func active(_ apps: [NetworkAppTraffic]) -> [NetworkAppTraffic] {
        apps.filter { $0.totalIn + $0.totalOut > 0 || $0.downBps > 0 || $0.upBps > 0 }
    }

    static func sorted(_ apps: [NetworkAppTraffic], by sort: Sort) -> [NetworkAppTraffic] {
        func key(_ app: NetworkAppTraffic) -> (Double, Double) {
            switch sort {
            case .total: return (app.downBps + app.upBps, Double(app.totalIn) + Double(app.totalOut))
            case .down: return (app.downBps, Double(app.totalIn))
            case .up: return (app.upBps, Double(app.totalOut))
            }
        }
        return apps.sorted { lhs, rhs in
            let (l, r) = (key(lhs), key(rhs))
            if l.0 != r.0 { return l.0 > r.0 }
            if l.1 != r.1 { return l.1 > r.1 }
            return lhs.name.localizedCaseInsensitiveCompare(rhs.name) == .orderedAscending
        }
    }

    static func value(top: [NetworkAppTraffic], totalDown: Double, totalUp: Double, handles: [String: String]) -> JSONValue {
        let items = top.map { app -> JSONValue in
            var item: [String: JSONValue] = [
                "id": .string(app.id),
                "name": .string(app.name),
                "downBps": .number(app.downBps),
                "upBps": .number(app.upBps),
                "totalIn": .number(Double(app.totalIn)),
                "totalOut": .number(Double(app.totalOut))
            ]
            if let url = app.bundleURL {
                item["bundleID"] = .string(app.id)
                if let handle = handles[url.path] { item["icon"] = .string(handle) }
            }
            return .object(item)
        }
        return .object([
            "items": .array(items),
            "totalDownBps": .number(totalDown),
            "totalUpBps": .number(totalUp)
        ])
    }
}

enum NetworkAppsCapabilityError: Error, Equatable, LocalizedError {
    case invalidArguments

    var errorDescription: String? { "top needs {limit?: whole number, sort?: \"total\"|\"down\"|\"up\"}" }
}
