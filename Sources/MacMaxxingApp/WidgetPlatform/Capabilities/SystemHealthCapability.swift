import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// `system.health` — CPU, memory, GPU, disk, network, thermal and uptime readings.
///
/// It samples every 3 seconds while at least one placed package uses it **and the dashboard is
/// visible** (the registry starts it on the first consumer, stops it with the last, and stops
/// every capability while the panel is hidden). 3 s (native Mach/IOKit reads, no child processes, so a
/// sample is cheap) keeps the live feel and the trend chart dense enough; a hidden dashboard costs nothing — the old built-in also read
/// only while the panel showed. It keeps the latest measurement and a short history of real
/// samples, and drives `SystemHealthAlertMonitor` (so alerts, as before, are evaluated while
/// the dashboard is open). It draws nothing: packages turn its data into their own view state.
///
/// Methods:
/// - `snapshot({shown?: [id]})` → `{cpu, memory, gpu, disk: {value?, label, text, detail?, severity},
///   network: {down, up}, thermal: {title, label, detail?}, uptime: {title, label, detail?},
///   rows: [{id, title, value, detail?}], history: [{t, cpu?, memory?}],
///   summary, secondary, status: "ok" | "warning" | "critical"}`.
///   `value` is a 0–100 percent and is missing when the resource could not be measured.
///   `history` holds only measured samples (empty before the first one). `status` considers
///   only the rows in `shown` (`cpu`, `memory`, `gpu`, `disk`, `thermal`, …) when given.
/// - `setAlerts({enabled: Bool, shown?: [id]})` → `null`; the calling instance's opt-in.
///   Notifications are on while any instance opted in (OR), for the union of their shown rows;
///   a removed instance's opt-in is dropped.
final class SystemHealthCapability: WidgetCapability {
    static let name = "system.health"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    /// Samples for a card, so it pauses while the dashboard is hidden.
    static let runsOnlyWhileDashboardVisible = true
    /// Four and a half minutes of history at the 3 second sampling interval.
    static let historyCapacity = 90
    /// The default sampling interval; the manifest's 5 s is a poll hint for scripts, the shared sampler is the faster one.
    static let defaultInterval: Duration = .seconds(3)

    typealias Reader = @Sendable () async -> OfficialWidgetSnapshot
    typealias AlertSink = @Sendable (OfficialWidgetSnapshot, Bool) async -> Void

    private let sampler: Sampler

    init(
        interval: Duration = SystemHealthCapability.defaultInterval,
        read: @escaping Reader = SystemHealthCapability.liveRead,
        alerts: @escaping AlertSink = SystemHealthCapability.liveAlerts,
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        sampler = Sampler(interval: interval, read: read, alerts: alerts, clock: clock)
    }

    /// True between `start()` and `stop()`.
    var isSampling: Bool {
        get async { await sampler.isSampling }
    }

    func start() async {
        await sampler.start()
    }

    func stop() async {
        await sampler.stop()
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        try await handle(method: method, arguments: arguments, from: nil)
    }

    func invoke(method: String, arguments: JSONValue, from instance: WidgetInstanceID) async throws -> JSONValue {
        try await handle(method: method, arguments: arguments, from: instance)
    }

    func instanceReleased(_ instance: WidgetInstanceID) async {
        await sampler.setAlerts(nil, for: instance)
    }

    /// The newest reading with every row, for the host's native official detail (typed, host-side
    /// only: scripts keep using `snapshot`). Before the first sample finishes it waits for one.
    func latestSnapshot() async -> OfficialWidgetSnapshot? {
        await sampler.latestSnapshot()
    }

    private func handle(method: String, arguments: JSONValue, from instance: WidgetInstanceID?) async throws -> JSONValue {
        let shown = try Self.shownRows(arguments)
        switch method {
        case "snapshot":
            return await sampler.snapshot(shown: shown)
        case "setAlerts":
            guard case .bool(let enabled)? = arguments["enabled"] else {
                throw SystemHealthCapabilityError.invalidArguments
            }
            await sampler.setAlerts(enabled ? (shown ?? Self.allRowIDs) : nil, for: instance)
            return .null
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    static let allRowIDs: Set<String> = ["cpu", "memory", "gpu", "disk", "network", "thermal", "uptime"]

    /// The optional `shown` list of row ids; anything but an array of strings is rejected.
    private static func shownRows(_ arguments: JSONValue) throws -> Set<String>? {
        guard let value = arguments["shown"], value != .null else { return nil }
        guard case .array(let items) = value else { throw SystemHealthCapabilityError.invalidArguments }
        let ids = items.compactMap(\.stringValue)
        guard ids.count == items.count else { throw SystemHealthCapabilityError.invalidArguments }
        return Set(ids)
    }

    /// The snapshot with only the rows in `shown` (nil keeps every row).
    static func filtered(_ snapshot: OfficialWidgetSnapshot, shown: Set<String>?) -> OfficialWidgetSnapshot {
        guard let shown else { return snapshot }
        return OfficialWidgetSnapshot(
            primaryText: snapshot.primaryText,
            secondaryText: snapshot.secondaryText,
            rows: snapshot.rows.filter { shown.contains($0.id) },
            actionURL: snapshot.actionURL
        )
    }

    /// The readings the capability asks for: every metric, the old card's defaults.
    static let defaultPreferences = WidgetPreferences(
        refreshIntervalSeconds: 5,
        maximumRows: 8,
        density: .detailed,
        booleanOptions: [
            "showCPU": true, "showMemory": true, "showGPU": true, "showDisk": true,
            "showNetwork": true, "showThermal": true, "showUptime": true
        ]
    )

    static let liveRead: Reader = {
        await SystemHealthDataReader.shared.read(preferences: SystemHealthCapability.defaultPreferences)
    }

    static let liveAlerts: AlertSink = { snapshot, enabled in
        await MainActor.run {
            SystemHealthAlertMonitor.shared.evaluate(
                snapshot,
                preferences: WidgetPreferences(booleanOptions: [ProductivityPreferences.systemHealthAlerts: enabled])
            )
        }
    }

    // MARK: Snapshot encoding

    struct Sample: Equatable, Sendable {
        let time: Double
        let cpu: Int?
        let memory: Int?
    }

    static func value(for snapshot: OfficialWidgetSnapshot?, history: [Sample], shown: Set<String>? = nil) -> JSONValue {
        let rows = Dictionary((snapshot?.rows ?? []).map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let statusRows = shown.map { ids in rows.filter { ids.contains($0.key) } } ?? rows
        var fields: [String: JSONValue] = [:]
        for id in ["cpu", "memory", "gpu", "disk"] {
            fields[id] = metric(id: id, row: rows[id])
        }
        let network = rows["network"]
        let down = network.map { stripping("↓", from: $0.value) } ?? L10n.tr("Ölçülüyor")
        fields["network"] = .object([
            "down": .string(down),
            "up": .string(network?.detail.map { stripping("↑", from: $0) } ?? down)
        ])
        fields["thermal"] = labelled(rows["thermal"], fallbackTitle: L10n.tr("Termal durum"))
        fields["uptime"] = labelled(rows["uptime"], fallbackTitle: L10n.tr("Çalışma süresi"))
        fields["rows"] = .array((snapshot?.rows ?? []).map { row in
            var item: [String: JSONValue] = [
                "id": .string(row.id),
                "title": .string(row.title),
                "value": .string(row.value)
            ]
            if let detail = row.detail.map(cleanedDetail), !detail.isEmpty { item["detail"] = .string(detail) }
            return .object(item)
        })
        fields["history"] = .array(history.map { sample in
            var point: [String: JSONValue] = ["t": .number(sample.time)]
            if let cpu = sample.cpu { point["cpu"] = .number(Double(cpu)) }
            if let memory = sample.memory { point["memory"] = .number(Double(memory)) }
            return .object(point)
        })
        fields["summary"] = .string(snapshot?.primaryText ?? "")
        fields["secondary"] = .string(snapshot?.secondaryText ?? "")
        fields["status"] = .string(status(rows: statusRows).rawValue)
        return .object(fields)
    }

    enum Status: String {
        case ok, warning, critical
    }

    /// The same thresholds the built-in detail used: any resource at a critical level or a
    /// critical thermal state is critical; an elevated resource or a warm Mac is a warning.
    static func status(rows: [String: OfficialWidgetRow]) -> Status {
        let severities = ["cpu", "memory", "gpu", "disk"].compactMap { id in
            rows[id]?.utilizationPercent.map { severity(id: id, percent: $0) }
        }
        let thermal = rows["thermal"]?.value
        if thermal == L10n.tr("Kritik") || severities.contains(2) { return .critical }
        if thermal == L10n.tr("Yüksek") || thermal == L10n.tr("Ilık") || severities.contains(1) { return .warning }
        return .ok
    }

    static func severity(id: String, percent: Int) -> Int {
        if id == "disk" {
            return percent >= 97 ? 2 : (percent >= 90 ? 1 : 0)
        }
        return percent >= 90 ? 2 : (percent >= 75 ? 1 : 0)
    }

    private static func metric(id: String, row: OfficialWidgetRow?) -> JSONValue {
        var fields: [String: JSONValue] = [
            "label": .string(row?.title ?? id.uppercased()),
            "text": .string(row?.value ?? "--"),
            "severity": .number(0)
        ]
        if let percent = row?.utilizationPercent {
            let clamped = min(max(percent, 0), 100)
            fields["value"] = .number(Double(clamped))
            fields["severity"] = .number(Double(severity(id: id, percent: clamped)))
        }
        if let detail = row?.detail.map(cleanedDetail), !detail.isEmpty {
            fields["detail"] = .string(detail)
        }
        return .object(fields)
    }

    private static func labelled(_ row: OfficialWidgetRow?, fallbackTitle: String) -> JSONValue {
        var fields: [String: JSONValue] = [
            "title": .string(row?.title ?? fallbackTitle),
            "label": .string(row?.value ?? "--")
        ]
        if let detail = row?.detail, !detail.isEmpty { fields["detail"] = .string(detail) }
        return .object(fields)
    }

    private static func stripping(_ arrow: String, from text: String) -> String {
        guard text.hasPrefix(arrow) else { return text }
        return text.dropFirst(arrow.count).trimmingCharacters(in: .whitespaces)
    }

    private static func cleanedDetail(_ detail: String) -> String {
        detail.replacingOccurrences(of: "Load Avg: ", with: L10n.tr("Yük ortalaması "))
    }

    // MARK: Sampling

    private actor Sampler {
        private let interval: Duration
        private let read: Reader
        private let alerts: AlertSink
        private let clock: @Sendable () -> Date

        private var latest: OfficialWidgetSnapshot?
        private var history: [Sample] = []
        /// Each opted-in instance's shown rows. The key `nil` is a caller without an instance (tests).
        private var alertVotes: [WidgetInstanceID?: Set<String>] = [:]
        private var loop: Task<Void, Never>?
        private var inFlight: Task<Void, Never>?

        init(interval: Duration, read: @escaping Reader, alerts: @escaping AlertSink, clock: @escaping @Sendable () -> Date) {
            self.interval = interval
            self.read = read
            self.alerts = alerts
            self.clock = clock
        }

        var isSampling: Bool { loop != nil }

        func start() {
            guard loop == nil else { return }
            let interval = interval
            loop = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.sample()
                    try? await Task.sleepWhileActive(for: interval)
                }
            }
        }

        /// Ends sampling. The latest reading stays for a quick restart; the history is dropped so a
        /// restarted chart never joins samples across the pause.
        func stop() {
            loop?.cancel()
            loop = nil
            history.removeAll()
        }

        /// `rows` nil withdraws the instance's opt-in.
        func setAlerts(_ rows: Set<String>?, for instance: WidgetInstanceID?) {
            alertVotes[instance] = rows
        }

        /// The latest reading; before the first sample finishes it waits for one.
        func snapshot(shown: Set<String>?) async -> JSONValue {
            if latest == nil { await sample() }
            return SystemHealthCapability.value(for: latest, history: history, shown: shown)
        }

        func latestSnapshot() async -> OfficialWidgetSnapshot? {
            if latest == nil { await sample() }
            return latest
        }

        /// One reading at a time: a caller arriving while a reading runs shares it.
        private func sample() async {
            if let inFlight {
                await inFlight.value
                return
            }
            let task = Task { await self.measure() }
            inFlight = task
            await task.value
            inFlight = nil
        }

        private func measure() async {
            let snapshot = await read()
            latest = snapshot
            if loop != nil {
                let rows = Dictionary(snapshot.rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
                let sample = Sample(
                    time: clock().timeIntervalSince1970,
                    cpu: rows["cpu"]?.utilizationPercent,
                    memory: rows["memory"]?.utilizationPercent
                )
                if sample.cpu != nil || sample.memory != nil {
                    history.append(sample)
                    if history.count > SystemHealthCapability.historyCapacity {
                        history.removeFirst(history.count - SystemHealthCapability.historyCapacity)
                    }
                }
            }
            let alertRows = alertVotes.values.reduce(into: Set<String>()) { $0.formUnion($1) }
            await alerts(SystemHealthCapability.filtered(snapshot, shown: alertRows), !alertVotes.isEmpty)
        }
    }
}

enum SystemHealthCapabilityError: Error, Equatable, LocalizedError {
    case invalidArguments

    var errorDescription: String? {
        "setAlerts needs {enabled: Bool}"
    }
}
