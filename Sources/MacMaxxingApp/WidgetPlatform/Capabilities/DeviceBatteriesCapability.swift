import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// `devices.batteries` — battery levels of connected Bluetooth devices.
///
/// Methods:
/// - `snapshot()` → `{status: "ok" | "unavailable", summary, caption, devices: [{name, kind, percent,
///   valueText, note?, charging?}]}`, sorted by name. `summary`, `caption`, `valueText` and `note` are
///   the localized lines the old built-in card showed ("3 bağlı cihaz", "%72", "Pil düşük"). `kind` is one of `headphones`, `keyboard`, `mouse`, `trackpad`, `watch`,
///   `phone`, `device`. `charging` is present only when the system reports it. `unavailable`
///   means `system_profiler` did not answer.
final class DeviceBatteriesCapability: WidgetCapability, @unchecked Sendable {
    static let name = "devices.batteries"
    static let version = 1
    static let permission: WidgetPackageCapability? = .bluetooth
    static let runsOnlyWhileDashboardVisible = true
    /// Two cards on one dashboard share one `system_profiler` run.
    static let cacheLifetime: TimeInterval = 10

    private let runner: any ProcessRunning
    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    private var cached: (date: Date, value: JSONValue)?

    init(runner: any ProcessRunning = SystemProcessRunner(), clock: @escaping @Sendable () -> Date = Date.init) {
        self.runner = runner
        self.clock = clock
    }

    func start() async {}
    func stop() async {
        lock.withLock { cached = nil }
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        guard method == "snapshot" else { throw WidgetCapabilityError.unknownMethod(method) }
        let now = clock()
        if let cached = lock.withLock({ cached }), now.timeIntervalSince(cached.date) < Self.cacheLifetime {
            return cached.value
        }
        let value = await read()
        lock.withLock { cached = (now, value) }
        return value
    }

    /// The connected devices for the host's native official detail (typed, host-side only:
    /// scripts keep using `snapshot`); nil when `system_profiler` did not answer.
    func latestSnapshot() async -> OfficialWidgetSnapshot? {
        guard let output = await runner.run(
            "/usr/sbin/system_profiler", arguments: ["SPBluetoothDataType", "-json"], timeout: 6
        ) else { return nil }
        return BluetoothBatterySnapshotParser.parse(Data(output.utf8))
    }

    /// Parça başı pillerle (AirPods sol/sağ/kutu) bağlı cihazlar; canlı aktivite kaynağı için.
    func latestDeviceBatteries() async -> [BluetoothDeviceBattery]? {
        guard let output = await runner.run(
            "/usr/sbin/system_profiler", arguments: ["SPBluetoothDataType", "-json"], timeout: 6
        ) else { return nil }
        return BluetoothBatterySnapshotParser.parseDevices(Data(output.utf8))
    }

    private func read() async -> JSONValue {
        guard let snapshot = await latestSnapshot() else {
            return .object(["status": .string("unavailable"), "devices": .array([])])
        }
        return Self.value(snapshot)
    }

    static func value(_ snapshot: OfficialWidgetSnapshot) -> JSONValue {
        let devices = snapshot.rows.compactMap { row -> JSONValue? in
            guard let percent = row.remainingPercent else { return nil }
            var fields: [String: JSONValue] = [
                "name": .string(row.title),
                "kind": .string(kind(forName: row.title)),
                "percent": .number(Double(min(max(percent, 0), 100))),
                "valueText": .string(row.value)
            ]
            if let note = row.detail { fields["note"] = .string(note) }
            return .object(fields)
        }
        return .object([
            "status": .string("ok"),
            "summary": .string(snapshot.primaryText),
            "caption": .string(snapshot.secondaryText ?? ""),
            "devices": .array(devices)
        ])
    }

    static func kind(forName name: String) -> String {
        let lowered = name.lowercased()
        let table: [(String, [String])] = [
            ("headphones", ["airpods", "buds", "headphone", "beats", "wh-", "wf-", "earbuds", "earphone"]),
            ("keyboard", ["keyboard", "klavye"]),
            ("trackpad", ["trackpad"]),
            ("mouse", ["mouse", "mx master", "mx anywhere", "magic mouse"]),
            ("watch", ["watch"]),
            ("phone", ["iphone", "ipad", "phone"])
        ]
        return table.first { _, words in words.contains { lowered.contains($0) } }?.0 ?? "device"
    }
}
