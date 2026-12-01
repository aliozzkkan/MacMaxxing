import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// A Keep Awake session as the app currently holds it.
struct AwakeSessionStatus: Equatable, Sendable {
    var isActive: Bool
    /// `timed`, `indefinite` or `automatic` (started by a rule).
    var mode: String
    var remainingSeconds: Int?
    var endsAt: Date?

    static let inactive = AwakeSessionStatus(isActive: false, mode: "off", remainingSeconds: nil, endsAt: nil)
}

/// The app's Keep Awake machinery (power assertion, expiry timers, low-battery stop, the
/// automatic-rules engine). The capability asks it to start and stop sessions; the app reads the
/// capability's options (`SystemAwakeCapability.options`) when it does.
protocol AwakeSessionControlling: Sendable {
    @MainActor func status() -> AwakeSessionStatus
    /// `minutes` nil with `indefinite` true: until stopped. The options come from the capability's config.
    @MainActor func activate(minutes: Int?, indefinite: Bool)
    @MainActor func deactivate()
    /// The options or rules changed: apply them to a running session and re-evaluate the rules.
    @MainActor func optionsChanged()
}

/// The app's implementation: one closure per request.
struct AwakeSessionClosures: AwakeSessionControlling {
    let onStatus: @MainActor @Sendable () -> AwakeSessionStatus
    let onActivate: @MainActor @Sendable (Int?, Bool) -> Void
    let onDeactivate: @MainActor @Sendable () -> Void
    let onOptionsChanged: @MainActor @Sendable () -> Void

    @MainActor func status() -> AwakeSessionStatus { onStatus() }
    @MainActor func activate(minutes: Int?, indefinite: Bool) { onActivate(minutes, indefinite) }
    @MainActor func deactivate() { onDeactivate() }
    @MainActor func optionsChanged() { onOptionsChanged() }
}

/// The service settings Keep Awake keeps beyond any widget (plan decision 8), stored in
/// `capability.system.awake.config`. Key names are the old widget preference keys, so the
/// migration copies them one to one.
struct AwakeOptions: Equatable, Sendable {
    var allowsDisplaySleep = AwakeWidgetPreferences.defaultAllowsDisplaySleep
    var lidClosed = AwakeWidgetPreferences.defaultKeepsAwakeWithLidClosed
    var lowBatteryProtection = AwakeWidgetPreferences.defaultLowBatteryProtection
    var lowBatteryThreshold = AwakeWidgetPreferences.defaultLowBatteryThreshold
    var notifications = AwakeWidgetPreferences.defaultNotificationsEnabled
    var onPower = false
    var onExternalDisplay = false
    var apps: [String] = []

    var hasRules: Bool { onPower || onExternalDisplay || !apps.isEmpty }

    init() {}

    init(config: JSONValue?) {
        func flag(_ key: String) -> Bool? {
            if case .bool(let value)? = config?[key] { return value }
            return nil
        }
        allowsDisplaySleep = flag(AwakeWidgetPreferences.allowsDisplaySleepKey) ?? allowsDisplaySleep
        lidClosed = flag(AwakeWidgetPreferences.keepsAwakeWithLidClosedKey) ?? lidClosed
        lowBatteryProtection = flag(AwakeWidgetPreferences.lowBatteryProtectionKey) ?? lowBatteryProtection
        notifications = flag(AwakeWidgetPreferences.notificationsEnabledKey) ?? notifications
        if let threshold = config?[AwakeWidgetPreferences.lowBatteryThresholdKey]?.doubleValue, threshold.isFinite {
            lowBatteryThreshold = Self.clampedThreshold(Int(threshold.rounded()))
        }
        onPower = flag(ProductivityPreferences.awakePower) ?? false
        onExternalDisplay = flag(ProductivityPreferences.awakeDisplay) ?? false
        if case .array(let items)? = config?[ProductivityPreferences.awakeApps] {
            apps = items.compactMap(\.stringValue).filter { !$0.isEmpty }
        }
    }

    static func clampedThreshold(_ value: Int) -> Int {
        let range = AwakeWidgetPreferences.allowedLowBatteryThresholdRange
        let snapped = (Double(value) / 5).rounded() * 5
        return min(max(Int(snapped), range.lowerBound), range.upperBound)
    }

    var config: JSONValue {
        .object([
            AwakeWidgetPreferences.allowsDisplaySleepKey: .bool(allowsDisplaySleep),
            AwakeWidgetPreferences.keepsAwakeWithLidClosedKey: .bool(lidClosed),
            AwakeWidgetPreferences.lowBatteryProtectionKey: .bool(lowBatteryProtection),
            AwakeWidgetPreferences.lowBatteryThresholdKey: .number(Double(lowBatteryThreshold)),
            AwakeWidgetPreferences.notificationsEnabledKey: .bool(notifications),
            ProductivityPreferences.awakePower: .bool(onPower),
            ProductivityPreferences.awakeDisplay: .bool(onExternalDisplay),
            ProductivityPreferences.awakeApps: .array(apps.sorted().map(JSONValue.string))
        ])
    }

    /// The old preference shape the app's Keep Awake code reads.
    var preferences: WidgetPreferences {
        WidgetPreferences(
            booleanOptions: [
                AwakeWidgetPreferences.allowsDisplaySleepKey: allowsDisplaySleep,
                AwakeWidgetPreferences.keepsAwakeWithLidClosedKey: lidClosed,
                AwakeWidgetPreferences.lowBatteryProtectionKey: lowBatteryProtection,
                AwakeWidgetPreferences.notificationsEnabledKey: notifications,
                ProductivityPreferences.awakePower: onPower,
                ProductivityPreferences.awakeDisplay: onExternalDisplay
            ],
            integerOptions: [AwakeWidgetPreferences.lowBatteryThresholdKey: lowBatteryThreshold],
            textOptions: [ProductivityPreferences.awakeApps: apps.sorted().joined(separator: ",")]
        )
    }
}

/// `system.awake` — Keep Awake sessions and their options.
///
/// - `status()` → `{active, mode: "timed"|"indefinite"|"automatic", remainingSeconds, endsAt,
///   options: {allowsDisplaySleep, lidClosed, lowBatteryProtection, lowBatteryThreshold, notifications},
///   rules: {onPower, onExternalDisplay, apps: [bundleID]}}`; `mode`, `remainingSeconds` and `endsAt`
///   (epoch seconds) are `null` while inactive.
/// - `activate({minutes?, indefinite?, allowsDisplaySleep?, lidClosed?})`: `minutes` 1…1440 or
///   `indefinite: true`; the two options are saved first. Returns the new status.
/// - `deactivate()` → status.
/// - `configure({lowBatteryProtection?, lowBatteryThreshold?, notifications?, allowsDisplaySleep?,
///   lidClosed?, rules?: {onPower, onExternalDisplay, apps}})`: saved in the capability's config
///   (it outlives the widget); the threshold is clamped to 5…50 in steps of 5. Returns the status.
/// - Event `changed` (status payload) whenever a session starts, ends or changes.
///
/// While any automatic rule is enabled the capability holds itself as the host feature
/// `"awakeRules"`, so the rules engine keeps running when no Keep Awake widget is placed.
final class SystemAwakeCapability: WidgetCapability, @unchecked Sendable {
    static let name = "system.awake"
    static let version = 1
    static let permission: WidgetPackageCapability? = .appControl
    static let userActionMethods: Set<String> = ["activate", "deactivate", "configure"]
    static let hostFeature = "awakeRules"
    static let maximumMinutes = 24 * 60

    private let controller: any AwakeSessionControlling
    private let configs: CapabilityConfigStore
    private let holdRules: @Sendable (Bool) async -> Void
    private let lock = NSLock()
    private var events: (any WidgetCapabilityEventSink)?
    private var isHolding = false
    private var running = false

    init(
        controller: any AwakeSessionControlling,
        configs: CapabilityConfigStore,
        holdRules: @escaping @Sendable (Bool) async -> Void
    ) {
        self.controller = controller
        self.configs = configs
        self.holdRules = holdRules
    }

    /// The saved options and rules (defaults for anything never saved).
    var options: AwakeOptions { AwakeOptions(config: configs.config(for: Self.name)) }

    func attach(events: any WidgetCapabilityEventSink) {
        lock.withLock { self.events = events }
    }

    /// The session as the app holds it right now, for the host's native official detail
    /// (typed, host-side only: scripts keep using `status`).
    @MainActor func latestStatus() -> AwakeSessionStatus { controller.status() }

    /// True between `start()` and `stop()` (a consumer, such as the rules hold, is present).
    var isRunning: Bool { lock.withLock { running } }

    func start() async { lock.withLock { running = true } }
    func stop() async { lock.withLock { running = false } }

    /// Re-establishes the rules hold at launch, after the config was seeded by the migration.
    func restoreRuleHold() async {
        await syncHold(options.hasRules)
    }

    /// The app calls this when a session starts, ends or changes (also for rule-driven ones).
    func notifyChanged() {
        let sink = lock.withLock { events }
        guard let sink else { return }
        let controller = controller
        Task { @MainActor [weak self] in
            guard let self else { return }
            sink.emit(Self.name, event: "changed", payload: Self.status(controller.status(), options: self.options))
        }
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "status":
            return await currentStatus()
        case "activate":
            var options = self.options
            if case .bool(let value)? = arguments["allowsDisplaySleep"] { options.allowsDisplaySleep = value }
            if case .bool(let value)? = arguments["lidClosed"] { options.lidClosed = value }
            let indefinite: Bool
            if case .bool(let value)? = arguments["indefinite"] { indefinite = value } else { indefinite = false }
            var minutes: Int?
            if let raw = arguments["minutes"], raw != .null {
                guard let number = raw.doubleValue, number.isFinite, number >= 1 else { throw SystemAwakeCapabilityError.invalidArguments }
                minutes = min(Int(number.rounded(.up)), Self.maximumMinutes)
            }
            guard indefinite || minutes != nil else { throw SystemAwakeCapabilityError.invalidArguments }
            configs.setConfig(options.config, for: Self.name)
            let controller = controller
            let indefiniteRequest = indefinite && minutes == nil
            await MainActor.run { controller.activate(minutes: indefiniteRequest ? nil : minutes, indefinite: indefiniteRequest) }
            return await currentStatus()
        case "deactivate":
            let controller = controller
            await MainActor.run { controller.deactivate() }
            return await currentStatus()
        case "configure":
            try await configure(arguments)
            return await currentStatus()
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    private func configure(_ arguments: JSONValue) async throws {
        var options = self.options
        func flag(_ key: String) throws -> Bool? {
            guard let value = arguments[key], value != .null else { return nil }
            guard case .bool(let flag) = value else { throw SystemAwakeCapabilityError.invalidArguments }
            return flag
        }
        options.lowBatteryProtection = try flag("lowBatteryProtection") ?? options.lowBatteryProtection
        options.notifications = try flag("notifications") ?? options.notifications
        options.allowsDisplaySleep = try flag("allowsDisplaySleep") ?? options.allowsDisplaySleep
        options.lidClosed = try flag("lidClosed") ?? options.lidClosed
        if let raw = arguments["lowBatteryThreshold"], raw != .null {
            guard let number = raw.doubleValue, number.isFinite else { throw SystemAwakeCapabilityError.invalidArguments }
            options.lowBatteryThreshold = AwakeOptions.clampedThreshold(Int(number.rounded()))
        }
        if let rules = arguments["rules"], rules != .null {
            guard case .object = rules else { throw SystemAwakeCapabilityError.invalidArguments }
            if case .bool(let value)? = rules["onPower"] { options.onPower = value }
            if case .bool(let value)? = rules["onExternalDisplay"] { options.onExternalDisplay = value }
            if let apps = rules["apps"], apps != .null {
                guard case .array(let items) = apps else { throw SystemAwakeCapabilityError.invalidArguments }
                let ids = items.compactMap(\.stringValue)
                guard ids.count == items.count else { throw SystemAwakeCapabilityError.invalidArguments }
                options.apps = Array(Set(ids.filter { !$0.isEmpty })).sorted()
            }
        }
        configs.setConfig(options.config, for: Self.name)
        await syncHold(options.hasRules)
        let controller = controller
        await MainActor.run { controller.optionsChanged() }
    }

    private func syncHold(_ wanted: Bool) async {
        let changed = lock.withLock { () -> Bool in
            guard isHolding != wanted else { return false }
            isHolding = wanted
            return true
        }
        if changed { await holdRules(wanted) }
    }

    private func currentStatus() async -> JSONValue {
        let controller = controller
        let status = await MainActor.run { controller.status() }
        return Self.status(status, options: options)
    }

    static func status(_ status: AwakeSessionStatus, options: AwakeOptions) -> JSONValue {
        .object([
            "active": .bool(status.isActive),
            "mode": status.isActive ? .string(status.mode) : .null,
            "remainingSeconds": status.remainingSeconds.map { .number(Double($0)) } ?? .null,
            "endsAt": status.endsAt.map { .number($0.timeIntervalSince1970.rounded()) } ?? .null,
            "options": .object([
                "allowsDisplaySleep": .bool(options.allowsDisplaySleep),
                "lidClosed": .bool(options.lidClosed),
                "lowBatteryProtection": .bool(options.lowBatteryProtection),
                "lowBatteryThreshold": .number(Double(options.lowBatteryThreshold)),
                "notifications": .bool(options.notifications)
            ]),
            "rules": .object([
                "onPower": .bool(options.onPower),
                "onExternalDisplay": .bool(options.onExternalDisplay),
                "apps": .array(options.apps.sorted().map(JSONValue.string))
            ])
        ])
    }
}

enum SystemAwakeCapabilityError: Error, Equatable, LocalizedError {
    case invalidArguments

    var errorDescription: String? { "Invalid Keep Awake arguments" }
}

/// Keep Awake option keys and defaults (the same names the `system.awake` config and the legacy preferences use).
enum AwakeWidgetPreferences {
    static let allowsDisplaySleepKey = "allowsDisplaySleep"
    static let keepsAwakeWithLidClosedKey = "keepsAwakeWithLidClosed"
    static let lowBatteryProtectionKey = "lowBatteryProtection"
    static let notificationsEnabledKey = "notificationsEnabled"
    static let lowBatteryThresholdKey = "lowBatteryThreshold"

    static let defaultAllowsDisplaySleep = false
    static let defaultKeepsAwakeWithLidClosed = false
    static let defaultLowBatteryProtection = true
    static let defaultNotificationsEnabled = true
    static let defaultLowBatteryThreshold = 20
    static let allowedLowBatteryThresholdRange = 5...50
}
