import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// `system.timeMachine` — Time Machine backup state, read with `tmutil`.
///
/// Methods:
/// - `snapshot()` → `{status: "running" | "ok" | "noBackup", summary, caption, lastBackup?,
///   nextBackup?, destination?, progress?}`. `lastBackup` is epoch seconds of the newest backup,
///   `progress` a 0...100 percent while a backup runs, `destination` the backup disk's name.
///   `summary` and `caption` are the same localized lines the old built-in card showed;
///   `statusText` ("Devam ediyor" / "Hazır") and `lastBackupText` (medium date and time) are
///   ready-to-show texts.
///   `nextBackup` is present only when `tmutil` reports one.
final class TimeMachineCapability: WidgetCapability, @unchecked Sendable {
    static let name = "system.timeMachine"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    static let runsOnlyWhileDashboardVisible = true

    private let runner: any ProcessRunning
    private let clock: @Sendable () -> Date

    init(runner: any ProcessRunning = SystemProcessRunner(), clock: @escaping @Sendable () -> Date = Date.init) {
        self.runner = runner
        self.clock = clock
    }

    func start() async {}
    func stop() async {}

    /// The newest backup state for the host's native official detail (typed, host-side only:
    /// scripts keep using `snapshot`), as the old built-in card read it.
    func latestSnapshot() async -> OfficialWidgetSnapshot {
        async let latest = runner.run("/usr/bin/tmutil", arguments: ["latestbackup"], timeout: 4)
        async let status = runner.run("/usr/bin/tmutil", arguments: ["status"], timeout: 4)
        return TimeMachineSnapshotBuilder.make(
            latestBackupPath: await latest?.trimmingCharacters(in: .whitespacesAndNewlines),
            statusOutput: await status,
            now: clock()
        )
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        guard method == "snapshot" else { throw WidgetCapabilityError.unknownMethod(method) }
        async let latest = runner.run("/usr/bin/tmutil", arguments: ["latestbackup"], timeout: 4)
        async let status = runner.run("/usr/bin/tmutil", arguments: ["status"], timeout: 4)
        async let destination = runner.run("/usr/bin/tmutil", arguments: ["destinationinfo"], timeout: 4)
        return Self.value(
            latestBackupPath: await latest?.trimmingCharacters(in: .whitespacesAndNewlines),
            statusOutput: await status,
            destinationOutput: await destination,
            now: clock()
        )
    }

    static func value(
        latestBackupPath: String?, statusOutput: String?, destinationOutput: String?, now: Date
    ) -> JSONValue {
        let snapshot = TimeMachineSnapshotBuilder.make(
            latestBackupPath: latestBackupPath, statusOutput: statusOutput, now: now
        )
        let running = statusOutput?.contains("Running = 1") == true
        let last = latestBackupPath.flatMap(backupDate)
        var fields: [String: JSONValue] = [
            "status": .string(running ? "running" : (last == nil ? "noBackup" : "ok")),
            "summary": .string(snapshot.primaryText),
            "caption": .string(snapshot.secondaryText ?? "")
        ]
        fields["statusText"] = .string(running ? L10n.tr("Devam ediyor") : L10n.tr("Hazır"))
        if let last {
            fields["lastBackup"] = OfficialStatusJSON.number(last)
            fields["lastBackupText"] = .string(dateText(last))
        }
        if let next = nextBackup(in: statusOutput) { fields["nextBackup"] = OfficialStatusJSON.number(next) }
        if running, let progress = progress(in: statusOutput) { fields["progress"] = .number(progress) }
        if let name = destinationName(in: destinationOutput) { fields["destination"] = .string(name) }
        return .object(fields)
    }

    static func dateText(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = L10n.currentLocale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        return formatter.string(from: date)
    }

    static func backupDate(_ path: String) -> Date? {
        guard let match = path.range(of: #"\d{4}-\d{2}-\d{2}-\d{6}"#, options: .regularExpression) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.date(from: String(path[match]))
    }

    /// `Percent = "0.42";` (a fraction) → 42.
    static func progress(in status: String?) -> Double? {
        guard let text = capture(#"Percent\s*=\s*"?([0-9.]+)"?"#, in: status), let fraction = Double(text),
              fraction.isFinite else { return nil }
        return min(max((fraction * 100).rounded(), 0), 100)
    }

    /// `NextBackup = "2026-10-26 14:00:00 +0000";` when `tmutil` states one.
    static func nextBackup(in status: String?) -> Date? {
        guard let text = capture(#"NextBackup\s*=\s*"?([0-9: +-]+)"?"#, in: status) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd HH:mm:ss Z"
        return formatter.date(from: text.trimmingCharacters(in: .whitespaces))
    }

    /// The first `Name : <disk>` line of `tmutil destinationinfo`.
    static func destinationName(in output: String?) -> String? {
        guard let name = capture(#"(?m)^\s*Name\s*:\s*(.+)$"#, in: output) else { return nil }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func capture(_ pattern: String, in text: String?) -> String? {
        guard let text, let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}
