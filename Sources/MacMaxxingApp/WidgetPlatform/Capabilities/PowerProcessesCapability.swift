import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// Icons for process names, handed to scripts as content handles (never as images).
protocol ProcessIconProviding: Sendable {
    /// The bundle id and icon handle of the running app named `name`, per name; names that match
    /// no running app are missing from the result.
    @MainActor func icons(for names: [String]) -> [String: ProcessIconInfo]
    /// Revokes every handle this provider issued (the capability stopped).
    @MainActor func revokeAll()
}

struct ProcessIconInfo: Equatable, Sendable {
    let bundleID: String?
    let handle: String?
}

/// The live provider: running apps' `NSWorkspace` icons, registered in the host's content store
/// under the capability, so only the widgets using `power.processes` can show them.
final class WorkspaceProcessIcons: ProcessIconProviding, @unchecked Sendable {
    static let iconPoints: CGFloat = 32

    private let register: @MainActor @Sendable (NSImage) -> String
    private let revoke: @MainActor @Sendable () -> Void
    private let applications: @MainActor @Sendable () -> [NSRunningApplication]
    /// Handles by app name; the store owns the images (64 MiB budget), so a handle can go stale
    /// only after `revokeAll`, which also clears this cache.
    @MainActor private var cache: [String: ProcessIconInfo] = [:]

    init(
        register: @escaping @MainActor @Sendable (NSImage) -> String,
        revoke: @escaping @MainActor @Sendable () -> Void,
        applications: @escaping @MainActor @Sendable () -> [NSRunningApplication] = { NSWorkspace.shared.runningApplications }
    ) {
        self.register = register
        self.revoke = revoke
        self.applications = applications
    }

    @MainActor func icons(for names: [String]) -> [String: ProcessIconInfo] {
        var result: [String: ProcessIconInfo] = [:]
        var running: [NSRunningApplication]?
        for name in names {
            if let cached = cache[name] {
                result[name] = cached
                continue
            }
            let apps = running ?? applications()
            running = apps
            guard let app = apps.first(where: { Self.matches($0, name: name) }) else { continue }
            var handle: String?
            if let icon = app.icon?.copy() as? NSImage {
                icon.size = NSSize(width: Self.iconPoints, height: Self.iconPoints)
                handle = register(icon)
            }
            let info = ProcessIconInfo(bundleID: app.bundleIdentifier, handle: handle)
            cache[name] = info
            result[name] = info
        }
        return result
    }

    @MainActor func revokeAll() {
        cache.removeAll()
        revoke()
    }

    @MainActor private static func matches(_ app: NSRunningApplication, name: String) -> Bool {
        if app.localizedName == name { return true }
        return app.bundleURL?.deletingPathExtension().lastPathComponent == name
    }
}

/// `power.processes` — which apps use the most power (an estimate from CPU load).
///
/// `top({limit})` → `{items: [{name, bundleID?, watts, share, icon?}], totalW}`; `icon` is a content
/// handle (`h_…`), never image data; `share` is the item's part of `totalW` (0…1). The estimate
/// spreads the Mac's current load over the apps by CPU share, so it needs the host's last power
/// sample; without one the list is empty. Reading runs `ps`, so the result is reused for
/// `minimumInterval` and the capability only runs while the dashboard is visible.
final class PowerProcessesCapability: WidgetCapability, @unchecked Sendable {
    static let name = "power.processes"
    static let version = 1
    static let permission: WidgetPackageCapability? = .processRead
    static let runsOnlyWhileDashboardVisible = true
    static let maximumLimit = 10
    static let defaultLimit = 5

    typealias Reader = @Sendable (_ totalWatts: Double?, _ limit: Int) -> [ProcessPowerEstimate]

    private let samples: HostPowerSamples
    private let read: Reader
    private let icons: any ProcessIconProviding
    private let clock: @Sendable () -> Date
    private let minimumInterval: TimeInterval
    private let lock = NSLock()
    private var cached: (at: Date, limit: Int, estimates: [ProcessPowerEstimate], totalW: Double?)?

    init(
        samples: HostPowerSamples,
        icons: any ProcessIconProviding,
        read: @escaping Reader = { totalWatts, limit in SystemProcessPowerReader.read(totalWatts: totalWatts, limit: limit) },
        minimumInterval: TimeInterval = 2,
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        self.samples = samples
        self.icons = icons
        self.read = read
        self.minimumInterval = minimumInterval
        self.clock = clock
    }

    func start() async {}

    func stop() async {
        lock.withLock { cached = nil }
        let icons = icons
        await MainActor.run { icons.revokeAll() }
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        guard method == "top" else { throw WidgetCapabilityError.unknownMethod(method) }
        let limit = try Self.limit(arguments)
        let (estimates, totalW) = await estimates(limit: limit)
        let names = estimates.map(\.name)
        let icons = icons
        let found = await MainActor.run { icons.icons(for: names) }
        return Self.value(estimates: estimates, totalW: totalW, icons: found)
    }

    /// The newest estimates for the host's native official detail (typed, host-side only: scripts
    /// keep using `top`). It shares the `minimumInterval` cache with `top`.
    func latestEstimates(limit: Int = PowerProcessesCapability.defaultLimit) async -> [ProcessPowerEstimate] {
        await estimates(limit: min(max(limit, 1), Self.maximumLimit)).0
    }

    static func limit(_ arguments: JSONValue) throws -> Int {
        guard let raw = arguments["limit"], raw != .null else { return defaultLimit }
        guard let number = raw.doubleValue, number.isFinite, number == number.rounded() else {
            throw PowerProcessesCapabilityError.invalidArguments
        }
        return min(max(Int(number), 1), maximumLimit)
    }

    static func value(estimates: [ProcessPowerEstimate], totalW: Double?, icons: [String: ProcessIconInfo]) -> JSONValue {
        let total = max(totalW ?? 0, 0)
        let items = estimates.map { estimate -> JSONValue in
            var item: [String: JSONValue] = [
                "name": .string(estimate.name),
                "watts": .number(estimate.estimatedWatts),
                "share": .number(total > 0 ? min(estimate.estimatedWatts / total, 1) : 0)
            ]
            if let info = icons[estimate.name] {
                if let bundleID = info.bundleID { item["bundleID"] = .string(bundleID) }
                if let handle = info.handle { item["icon"] = .string(handle) }
            }
            return .object(item)
        }
        return .object(["items": .array(items), "totalW": .number(total)])
    }

    /// Estimates for `limit` apps: a recent reading that already covers `limit` is reused. Reading
    /// runs off the caller's executor because `ps` can take up to its own timeout.
    private func estimates(limit: Int) async -> ([ProcessPowerEstimate], Double?) {
        let now = clock()
        let total = samples.state.metrics?.systemLoadWatts
        if let hit = lock.withLock({ cached }), hit.limit >= limit, now.timeIntervalSince(hit.at) < minimumInterval {
            return (Array(hit.estimates.prefix(limit)), hit.totalW)
        }
        let read = read
        let fresh = await Task.detached { read(total, limit) }.value
        lock.withLock { cached = (now, limit, fresh, total) }
        return (fresh, total)
    }
}

enum PowerProcessesCapabilityError: Error, Equatable, LocalizedError {
    case invalidArguments

    var errorDescription: String? { "top needs {limit?: whole number}" }
}
