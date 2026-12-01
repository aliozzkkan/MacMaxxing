import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// `ai.usage` — rate-limit and quota utilization of the AI tools signed in on this Mac.
///
/// Credentials, refresh tokens and every HTTPS call stay host-side (`NativeAIUsageDataReader`);
/// the package declares no network host and receives only numbers and provider names. The
/// snapshot is built from whitelisted fields, never from the reader's free text.
///
/// Methods:
/// - `snapshot({providers: [String]})` → `{providers: [{id, name, metrics: [{title, utilization,
///   remaining?, resetAt?}], error?}]}` in the requested order (default: Codex, GitHub Copilot,
///   Claude, Cursor). `utilization`/`remaining` are 0...100 percent, `resetAt` epoch seconds.
///   A provider without a session has no metrics and an `error` text. A provider whose account
///   exists but whose login expired and could not be refreshed also has `signInRequired: true`.
/// - `refresh()` → `null`: forgets the capability's own 60 s cache so the next snapshot reads again.
final class AIUsageCapability: WidgetCapability, @unchecked Sendable {
    static let name = "ai.usage"
    static let version = 1
    static let permission: WidgetPackageCapability? = .accountCredentials
    static let cacheLifetime: TimeInterval = 60
    static let maximumProviders = 6
    static let maximumTitleLength = 60

    typealias Reader = @Sendable () async -> OfficialWidgetSnapshot

    struct Metric: Equatable, Sendable {
        let title: String
        let utilization: Double
        let remaining: Double?
        let resetAt: Date?
    }

    private let read: Reader
    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    private var cache: (date: Date, providers: [String: [Metric]], snapshot: OfficialWidgetSnapshot)?
    private var inFlight: Task<(providers: [String: [Metric]], snapshot: OfficialWidgetSnapshot), Never>?

    init(
        read: @escaping Reader = AIUsageCapability.liveRead,
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        self.read = read
        self.clock = clock
    }

    static let liveRead: Reader = {
        await Task.detached(priority: .utility) { NativeAIUsageDataReader.read() }.value
    }

    func start() async {}
    func stop() async {}

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "snapshot":
            let requested = try Self.requestedProviders(arguments)
            let loaded = await load()
            return Self.value(requested: requested, metrics: loaded.providers, signInRequired: Self.signInRequired(in: loaded.snapshot))
        case "refresh":
            lock.withLock { cache = nil }
            _ = await load()
            return .null
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    static func requestedProviders(_ arguments: JSONValue) throws -> [AIUsageProviderID] {
        guard let value = arguments["providers"], value != .null else {
            return AIUsageWidgetPreferences.defaultSelectedProviders
        }
        guard case .array(let items) = value, items.count <= maximumProviders else {
            throw OfficialStatusCapabilityError.invalidArguments("providers must be a short list of ids")
        }
        var seen = Set<AIUsageProviderID>()
        var result: [AIUsageProviderID] = []
        for item in items {
            guard let raw = item.stringValue else {
                throw OfficialStatusCapabilityError.invalidArguments("providers must be strings")
            }
            // An id this version does not know (written by a newer app) is skipped.
            if let provider = AIUsageProviderID(rawValue: raw), seen.insert(provider).inserted { result.append(provider) }
        }
        return result
    }

    // MARK: Reading

    /// The reader's full snapshot (rows, plans, credits) for the host-side native detail. It shares
    /// the 60 s cache with `snapshot` and is never exposed through the capability bridge.
    func latestSnapshot() async -> OfficialWidgetSnapshot {
        await load().snapshot
    }

    private func load() async -> (providers: [String: [Metric]], snapshot: OfficialWidgetSnapshot) {
        let now = clock()
        if let cache = lock.withLock({ cache }), now.timeIntervalSince(cache.date) < Self.cacheLifetime {
            return (cache.providers, cache.snapshot)
        }
        let task = lock.withLock { () -> Task<(providers: [String: [Metric]], snapshot: OfficialWidgetSnapshot), Never> in
            if let inFlight { return inFlight }
            let task = Task { [read] in
                let snapshot = await read()
                return (providers: Self.metrics(from: snapshot, now: now), snapshot: snapshot)
            }
            inFlight = task
            return task
        }
        let result = await task.value
        lock.withLock {
            cache = (now, result.providers, result.snapshot)
            inFlight = nil
        }
        return result
    }

    /// Whitelists the numbers of each row; titles are trimmed, nothing else of the row is kept.
    static func metrics(from snapshot: OfficialWidgetSnapshot, now: Date) -> [String: [Metric]] {
        var result: [String: [Metric]] = [:]
        for row in snapshot.rows {
            guard let provider = row.aiUsageProviderID.flatMap(AIUsageProviderID.init(rawValue:))
                ?? AIUsageProviderID.provider(for: row.title) else { continue }
            let utilization: Double
            if let used = row.utilizationPercent {
                utilization = Double(used)
            } else if let remaining = row.remainingPercent {
                utilization = Double(100 - remaining)
            } else {
                continue
            }
            let title = String((row.metricTitle ?? row.title).prefix(maximumTitleLength))
            result[provider.rawValue, default: []].append(Metric(
                title: title,
                utilization: min(max(utilization, 0), 100),
                remaining: row.remainingPercent.map { Double(min(max($0, 0), 100)) },
                resetAt: row.resetAfterSeconds.flatMap { $0.isFinite && $0 >= 0 ? now.addingTimeInterval($0) : nil }
            ))
        }
        return result
    }

    /// Providers whose account exists but whose session is expired and could not be refreshed
    /// (today only Claude Code: the reader adds a quota-less "Giriş gerekli" row).
    static func signInRequired(in snapshot: OfficialWidgetSnapshot) -> Set<AIUsageProviderID> {
        snapshot.rows.contains { $0.id == NativeAIUsageSnapshotBuilder.claudeSignInRequiredRowID } ? [.claude] : []
    }

    static func value(
        requested: [AIUsageProviderID],
        metrics: [String: [Metric]],
        signInRequired: Set<AIUsageProviderID> = []
    ) -> JSONValue {
        .object(["providers": .array(requested.map { provider in
            let list = metrics[provider.rawValue] ?? []
            var fields: [String: JSONValue] = [
                "id": .string(provider.rawValue),
                "name": .string(provider.title),
                "metrics": .array(list.map { metric in
                    var item: [String: JSONValue] = [
                        "title": .string(metric.title),
                        "utilization": .number(metric.utilization)
                    ]
                    if let remaining = metric.remaining { item["remaining"] = .number(remaining) }
                    if let reset = metric.resetAt { item["resetAt"] = OfficialStatusJSON.number(reset) }
                    return .object(item)
                })
            ]
            if list.isEmpty {
                // A known account with an invalid login is shown as "sign-in required", not hidden.
                let needsSignIn = signInRequired.contains(provider)
                fields["error"] = .string(needsSignIn ? L10n.tr("Giriş gerekli") : L10n.tr("AI oturumu bulunamadı"))
                if needsSignIn { fields["signInRequired"] = .bool(true) }
            }
            return .object(fields)
        })])
    }
}

enum AIUsageProviderID: String, Codable, CaseIterable, Equatable, Sendable {
    case codex
    case githubCopilot = "github-copilot"
    case claude
    case cursor
    case windsurf
    case geminiCodeAssist = "gemini-code-assist"

    var title: String {
        switch self {
        case .codex: return L10n.tr("Codex")
        case .githubCopilot: return L10n.tr("GitHub Copilot")
        case .claude: return L10n.tr("Claude")
        case .cursor: return L10n.tr("Cursor")
        case .windsurf: return L10n.tr("Windsurf")
        case .geminiCodeAssist: return L10n.tr("Gemini Code Assist")
        }
    }

    static func provider(for title: String) -> AIUsageProviderID? {
        if title.localizedCaseInsensitiveContains("GitHub Copilot") { return .githubCopilot }
        if title.localizedCaseInsensitiveContains("Codex") { return .codex }
        if title.localizedCaseInsensitiveContains("Claude") { return .claude }
        if title.localizedCaseInsensitiveContains("Cursor") { return .cursor }
        if title.localizedCaseInsensitiveContains("Windsurf") { return .windsurf }
        if title.localizedCaseInsensitiveContains("Gemini") { return .geminiCodeAssist }
        return nil
    }
}

enum AIUsageWidgetPreferences {
    static let selectedProvidersKey = "selectedProviders"
    static let maximumSelectedProviders = 4
    static let defaultSelectedProviders: [AIUsageProviderID] = [
        .codex, .githubCopilot, .claude, .cursor
    ]

    static func selectedProviders(in preferences: WidgetPreferences) -> [AIUsageProviderID] {
        let rawValue = preferences.textOptions[selectedProvidersKey]
        guard let rawValue, !rawValue.isEmpty else {
            return defaultSelectedProviders
        }

        var seen = Set<AIUsageProviderID>()
        let providers = rawValue
            .split(separator: ",")
            .compactMap { AIUsageProviderID(rawValue: String($0)) }
            .filter { seen.insert($0).inserted }
        return Array(providers.prefix(maximumSelectedProviders))
    }

    static func encoded(_ providers: [AIUsageProviderID]) -> String {
        var seen = Set<AIUsageProviderID>()
        return providers
            .filter { seen.insert($0).inserted }
            .prefix(maximumSelectedProviders)
            .map(\.rawValue)
            .joined(separator: ",")
    }

    // MARK: Package setting (`providers`) and the instance size

    /// The package setting the card, the Settings window and the detail's "Widget" button share.
    static let packageSettingKey = "providers"

    /// How many provider rows the card shows side by side at a size (2x2 → 2, 3x3 → 3, 4x4 → 4).
    /// The package's per-size views follow the same table.
    static func providerLimit(for size: AppWidgetSize) -> Int {
        let span = WidgetGridLayout.span(for: size)
        if span.rows >= 4 { return min(4, maximumSelectedProviders) }
        if span.columns == 2 && span.rows == 3 { return 2 }
        if span.rows >= 3 { return 3 }
        return span.rows >= 2 ? 2 : 1
    }

    /// The stored selection of the package setting (the package default when never chosen).
    static func storedProviders(in settings: [String: JSONValue]) -> [AIUsageProviderID] {
        guard case .array(let items)? = settings[packageSettingKey] else { return defaultSelectedProviders }
        var seen = Set<AIUsageProviderID>()
        let providers = items
            .compactMap { $0.stringValue.flatMap(AIUsageProviderID.init(rawValue:)) }
            .filter { seen.insert($0).inserted }
        return providers.isEmpty ? defaultSelectedProviders : Array(providers.prefix(maximumSelectedProviders))
    }

    /// The selection shown at this size. A shrunk widget keeps the stored selection and shows its first ones.
    static func selectedProviders(in settings: [String: JSONValue], size: AppWidgetSize) -> [AIUsageProviderID] {
        Array(storedProviders(in: settings).prefix(providerLimit(for: size)))
    }

    /// The new selection after a toggle, or nil when the limit is full or the last provider would go.
    static func updating(
        _ settings: [String: JSONValue],
        provider: AIUsageProviderID,
        isSelected: Bool,
        size: AppWidgetSize
    ) -> [AIUsageProviderID]? {
        var selection = selectedProviders(in: settings, size: size)
        if isSelected {
            guard !selection.contains(provider), selection.count < providerLimit(for: size) else { return nil }
            selection.append(provider)
        } else {
            guard selection.contains(provider), selection.count > 1 else { return nil }
            selection.removeAll { $0 == provider }
        }
        return selection
    }

    static func toggleIsDisabled(_ provider: AIUsageProviderID, in settings: [String: JSONValue], size: AppWidgetSize) -> Bool {
        let selection = selectedProviders(in: settings, size: size)
        let isSelected = selection.contains(provider)
        return (isSelected && selection.count <= 1)
            || (!isSelected && selection.count >= providerLimit(for: size))
    }
}
