import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// The host's last power readings. The app's refresh loop already reads power (the status
/// capsule shows it), so widgets never start their own `ioreg`: the loop calls `record` after
/// every reading and `power.metrics` serves what was recorded.
///
/// History keeps only measured samples (a failed reading adds nothing) in the same
/// `PowerHistory(capacity: 24)` the panel uses, next to each sample's time.
final class HostPowerSamples: @unchecked Sendable {
    static let historyCapacity = 24

    private let lock = NSLock()
    private let clock: @Sendable () -> Date
    private var metrics: PowerMetrics?
    private var power = PowerHistory(capacity: HostPowerSamples.historyCapacity)
    private var times: [Double] = []
    private var observers: [@Sendable () -> Void] = []

    init(clock: @escaping @Sendable () -> Date = Date.init) {
        self.clock = clock
    }

    struct State: Sendable {
        let metrics: PowerMetrics?
        let history: PowerHistory
        let times: [Double]
    }

    var state: State {
        lock.withLock { State(metrics: metrics, history: power, times: times) }
    }

    /// The latest reading, or nil when the last read failed (the old value is not kept as if current).
    func record(_ reading: PowerMetrics?) {
        let callbacks: [@Sendable () -> Void] = lock.withLock {
            metrics = reading
            if let reading, reading.incomingWatts != nil || reading.systemLoadWatts != nil {
                power.add(reading)
                times.append(clock().timeIntervalSince1970)
                if times.count > HostPowerSamples.historyCapacity {
                    times.removeFirst(times.count - HostPowerSamples.historyCapacity)
                }
            }
            return observers
        }
        for callback in callbacks { callback() }
    }

    func observe(_ callback: @escaping @Sendable () -> Void) {
        lock.withLock { observers.append(callback) }
    }
}

/// `power.metrics` — incoming/system power, battery and adapter state with a short history.
///
/// It reads the host's last sample (`HostPowerSamples`); it never reads the system itself, so
/// it costs nothing and keeps serving while the dashboard is hidden (the status capsule holds it
/// as the host feature `"capsule"`). Event `changed` (same payload as `snapshot`) fires on each
/// host sample, coalesced by the platform.
///
/// `snapshot()` → `{incomingW, systemLoadW, batteryWatts, batteryPercent, charging, connected,
///   adapter: {watts, name}, adapterState: "insufficient"|"steady"|"fast", timeRemaining,
///   flow: [{label, value}], history: [{t, in?, load?}], insight: {title, detail, level, trend?}}`.
/// Missing readings are `null`; `history` holds only measured samples.
final class PowerMetricsCapability: WidgetCapability, @unchecked Sendable {
    static let name = "power.metrics"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    static let runsOnlyWhileDashboardVisible = false

    private let samples: HostPowerSamples
    private let lock = NSLock()
    private var events: (any WidgetCapabilityEventSink)?
    private var running = false

    init(samples: HostPowerSamples) {
        self.samples = samples
        samples.observe { [weak self] in self?.emitChanged() }
    }

    var isRunning: Bool { lock.withLock { running } }

    func attach(events: any WidgetCapabilityEventSink) {
        lock.withLock { self.events = events }
    }

    func start() async { lock.withLock { running = true } }
    func stop() async { lock.withLock { running = false } }

    /// The host's last reading and history for the host's native official detail (typed,
    /// host-side only: scripts keep using `snapshot`).
    func latestState() -> HostPowerSamples.State { samples.state }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "snapshot":
            return Self.snapshot(samples.state)
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    private func emitChanged() {
        let sink = lock.withLock { running ? events : nil }
        sink?.emit(Self.name, event: "changed", payload: Self.snapshot(samples.state))
    }

    // MARK: Encoding

    static func snapshot(_ state: HostPowerSamples.State) -> JSONValue {
        var fields: [String: JSONValue] = [:]
        let metrics = state.metrics
        fields["incomingW"] = number(metrics?.incomingWatts)
        fields["systemLoadW"] = number(metrics?.systemLoadWatts)
        fields["batteryWatts"] = number(metrics?.batteryWatts)
        fields["batteryPercent"] = metrics?.batteryPercent.map { .number(Double($0)) } ?? .null
        fields["charging"] = .bool(metrics?.isCharging ?? false)
        fields["connected"] = .bool(metrics?.isConnected ?? false)
        fields["adapter"] = .object([
            "watts": metrics?.adapterWatts.map { .number(Double($0)) } ?? .null,
            "name": .string(metrics?.adapterWatts.map { "\($0) W" } ?? L10n.tr("Yok"))
        ])
        fields["adapterState"] = .string(adapterState(metrics))
        fields["timeRemaining"] = .string(metrics.map(PowerMetricsFormatter.batteryTimeRemaining(for:)) ?? L10n.tr("Süre belirlenemedi"))
        fields["flow"] = .array([
            flowEntry(label: L10n.tr("Giren"), watts: metrics?.incomingWatts),
            flowEntry(label: L10n.tr("Çıkan"), watts: metrics?.systemLoadWatts)
        ])
        fields["history"] = .array(zip(state.history.samples, state.times).map { sample, time in
            var point: [String: JSONValue] = ["t": .number(time)]
            if let incoming = sample.incomingWatts { point["in"] = .number(incoming) }
            if let load = sample.systemLoadWatts { point["load"] = .number(load) }
            return .object(point)
        })
        if let metrics {
            let insight = PowerInsight.make(from: metrics, history: state.history)
            var object: [String: JSONValue] = [
                "title": .string(insight.title),
                "detail": .string(insight.detail),
                "level": .string(insight.level.rawValue)
            ]
            if let trend = insight.trend { object["trend"] = .string(trend) }
            fields["insight"] = .object(object)
        } else {
            fields["insight"] = .null
        }
        return .object(fields)
    }

    /// The adapter rule the old card used: it must deliver at least what the Mac uses.
    static func adapterState(_ metrics: PowerMetrics?) -> String {
        let incoming = abs(metrics?.incomingWatts ?? 0)
        let load = abs(metrics?.systemLoadWatts ?? 0)
        guard incoming > 0.5, incoming >= load * 0.95 else { return "insufficient" }
        return (metrics?.isCharging ?? false) && (metrics?.batteryWatts ?? 0) >= 10 ? "fast" : "steady"
    }

    private static func flowEntry(label: String, watts: Double?) -> JSONValue {
        .object(["label": .string(label), "value": .number(max(watts ?? 0, 0))])
    }

    private static func number(_ value: Double?) -> JSONValue {
        guard let value, value.isFinite else { return .null }
        return .number(value)
    }
}
