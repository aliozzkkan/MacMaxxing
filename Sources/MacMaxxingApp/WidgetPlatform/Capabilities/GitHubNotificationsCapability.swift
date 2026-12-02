import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// `github.notifications` — unread GitHub notifications through the user's own `gh` login.
///
/// The `gh` CLI and its stored session stay behind this capability: the package only receives
/// notification titles and links, never a token or the command.
///
/// Methods:
/// - `snapshot()` → `{status: "ok" | "ghMissing" | "signedOut" | "failed", unread, reasons:
///   [{reason: "review" | "mention" | "ci" | "other", label, count}], items: [{id, title, repo, reason,
///   reasonLabel, url}], capped}` (at most 50 items; `reason` is GitHub's own; `unread` counts up
///   to `unreadCap` and `capped` says more exist). The status is an answer, never an error:
///   `ghMissing` when no `gh` is installed, `signedOut` when the notifications call failed and
///   `gh auth token --hostname github.com` finds no login, `failed` when the notifications call
///   or its JSON failed otherwise. Results are cached for `cacheTTL` seconds.
/// - `open({id})` → `{opened}`: opens the notification's github.com page (`userActionMethods`).
final class GitHubNotificationsCapability: WidgetCapability, @unchecked Sendable { // Mutable `links` is guarded by `lock`.
    static let name = "github.notifications"
    static let version = 1
    static let permission: WidgetPackageCapability? = .accountCredentials
    static let runsOnlyWhileDashboardVisible = true
    static let userActionMethods: Set<String> = ["open"]
    static let maximumItems = 50
    static let unreadCap = 200
    static let pageSize = 100
    static let cacheTTL: TimeInterval = 30
    static let ghLocations = ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]

    /// Candidate `gh` paths, most common first. `home` is the user's home directory.
    static func candidateLocations(home: String) -> [String] {
        ghLocations + [
            "/opt/local/bin/gh",
            "/run/current-system/sw/bin/gh",
            "/nix/var/nix/profiles/default/bin/gh",
            "\(home)/.nix-profile/bin/gh",
            "\(home)/.local/bin/gh",
            "\(home)/bin/gh",
            "\(home)/.local/share/mise/shims/gh",
            "\(home)/.asdf/shims/gh"
        ]
    }

    /// Fixed locations first; a login shell's `command -v gh` only as a last resort.
    static func resolveExecutable(
        home: String,
        isExecutable: (String) -> Bool,
        loginShellLookup: () -> String?
    ) -> String? {
        if let found = candidateLocations(home: home).first(where: isExecutable) { return found }
        guard let line = loginShellLookup()?
            .split(whereSeparator: \.isNewline).last.map({ $0.trimmingCharacters(in: .whitespaces) }),
              line.hasPrefix("/"), isExecutable(line) else { return nil }
        return line
    }

    /// `nil` = not asked yet; `.some(nil)` = asked, no `gh` found.
    private static let loginShellResult = LockedValue<String??>(nil)

    /// Process-wide: the login shell is asked at most once, and only when no fixed location has `gh`.
    static func systemExecutable() -> String? {
        resolveExecutable(
            home: NSHomeDirectory(),
            isExecutable: { FileManager.default.isExecutableFile(atPath: $0) },
            loginShellLookup: {
                loginShellResult.withLock { result in
                    if let cached = result { return cached }
                    let output = ProcessCommandRunner.run(
                        executablePath: "/bin/zsh", arguments: ["-l", "-c", "command -v gh"], timeoutSeconds: 3
                    )
                    result = .some(output)
                    return output
                }
            }
        )
    }

    private let runner: any ProcessRunning
    private let executable: @Sendable () -> String?
    private let opener: any ExternalURLOpening
    private let lock = NSLock()
    private var links: [String: URL] = [:]

    init(
        runner: any ProcessRunning = SystemProcessRunner(),
        executable: @escaping @Sendable () -> String? = { GitHubNotificationsCapability.systemExecutable() },
        opener: any ExternalURLOpening = WorkspaceURLOpener(),
        cacheTTL: TimeInterval = GitHubNotificationsCapability.cacheTTL,
        now: @escaping @Sendable () -> Date = { Date() }
    ) {
        self.runner = runner
        self.executable = executable
        self.opener = opener
        self.cacheTTL = cacheTTL
        self.now = now
    }

    private let cacheTTL: TimeInterval
    private let now: @Sendable () -> Date
    private var cached: (at: Date, snapshot: Snapshot)?
    private var inFlight: Task<Snapshot, Never>?

    func start() async {}
    func stop() async {}

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "snapshot":
            return await snapshot()
        case "open":
            let id = try OfficialStatusJSON.requiredString(arguments, key: "id")
            guard let url = lock.withLock({ links[id] }), Self.isGitHubPage(url) else {
                throw OfficialStatusCapabilityError.unknownItem
            }
            return .object(["opened": .bool(await opener.open(url))])
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    /// The typed answer behind `snapshot`, for the host-side native detail. Never exposed through
    /// the capability bridge.
    struct Snapshot: Equatable {
        let status: String
        let notifications: [Notification]
        /// More unread notifications exist than `unreadCap` fetched.
        var capped = false

        /// Notification counts per group key ("review", "mention", "ci", "other").
        func count(ofGroup key: String) -> Int {
            notifications.filter { GitHubNotificationsCapability.group(of: $0.reason).key == key }.count
        }
    }

    /// Cached for `cacheTTL`; concurrent callers (several cards, the detail panel) share one fetch.
    func latestSnapshot() async -> Snapshot {
        let task: Task<Snapshot, Never> = lock.withLock {
            if let cached, now().timeIntervalSince(cached.at) < cacheTTL {
                return Task { cached.snapshot }
            }
            if let inFlight { return inFlight }
            let created = Task { [self] in
                let fresh = await fetchSnapshot()
                lock.withLock {
                    inFlight = nil
                    if fresh.status != "ghMissing" { cached = (now(), fresh) }
                }
                return fresh
            }
            inFlight = created
            return created
        }
        return await task.value
    }

    private func fetchSnapshot() async -> Snapshot {
        guard let gh = executable() else { return Snapshot(status: "ghMissing", notifications: []) }
        var notifications: [Notification] = []
        var capped = false
        var page = 1
        while true {
            guard let output = await runner.run(gh, arguments: Self.pageArguments(page), timeout: 8) else {
                if page > 1 { break }
                return Snapshot(status: await hasLogin(gh) ? "failed" : "signedOut", notifications: [])
            }
            guard let batch = Self.parse(Data(output.utf8)) else {
                if page > 1 { break }
                return Snapshot(status: "failed", notifications: [])
            }
            notifications += batch
            if batch.count < Self.pageSize { break }
            if notifications.count >= Self.unreadCap { capped = true; break }
            page += 1
        }
        if notifications.count > Self.unreadCap { notifications = Array(notifications.prefix(Self.unreadCap)) }
        lock.withLock {
            links = Dictionary(
                notifications.compactMap { item in item.url.map { (item.id, $0) } },
                uniquingKeysWith: { first, _ in first }
            )
        }
        return Snapshot(status: "ok", notifications: notifications, capped: capped)
    }

    static func pageArguments(_ page: Int) -> [String] {
        ["api", "notifications", "--method", "GET", "-f", "all=false", "-f", "participating=false",
         "-f", "per_page=\(pageSize)", "-f", "page=\(page)"]
    }

    /// Local check (no network, no other configured host involved): is there a github.com login?
    /// Only runs after the notifications call failed, so a healthy poll spawns one process.
    private func hasLogin(_ gh: String) async -> Bool {
        let token = await runner.run(gh, arguments: ["auth", "token", "--hostname", "github.com"], timeout: 5)
        return !(token?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true)
    }

    private func snapshot() async -> JSONValue {
        let result = await latestSnapshot()
        guard result.status == "ok" else { return Self.answer(result.status) }
        let notifications = result.notifications
        var counts: [String: Int] = [:]
        for item in notifications { counts[Self.group(of: item.reason).key, default: 0] += 1 }
        return .object([
            "status": .string("ok"),
            "unread": .number(Double(notifications.count)),
            "capped": .bool(result.capped),
            "reasons": .array(counts.sorted { ($1.value, $0.key) < ($0.value, $1.key) }.map {
                .object([
                    "reason": .string($0.key),
                    "label": .string(Self.groupLabel($0.key)),
                    "count": .number(Double($0.value))
                ])
            }),
            "items": .array(notifications.prefix(Self.maximumItems).map { item in
                .object([
                    "id": .string(item.id),
                    "title": .string(item.title),
                    "repo": .string(item.repo),
                    "reason": .string(item.reason),
                    "reasonLabel": .string(Self.group(of: item.reason).label),
                    "url": .string(item.url?.absoluteString ?? "")
                ])
            })
        ])
    }

    /// The four groups the old card counted: review requests, mentions and assignments, CI, the rest.
    static func group(of reason: String) -> (key: String, label: String) {
        switch reason {
        case "review_requested": return ("review", L10n.tr("İnceleme"))
        case "mention", "team_mention", "assign": return ("mention", L10n.tr("Mention/Atama"))
        case "ci_activity": return ("ci", L10n.tr("CI etkinliği"))
        default: return ("other", L10n.tr("Diğer"))
        }
    }

    static func groupLabel(_ key: String) -> String {
        switch key {
        case "review": return L10n.tr("İnceleme")
        case "mention": return L10n.tr("Mention/Atama")
        case "ci": return L10n.tr("CI etkinliği")
        default: return L10n.tr("Diğer")
        }
    }

    private static func answer(_ status: String) -> JSONValue {
        .object(["status": .string(status), "unread": .number(0), "reasons": .array([]), "items": .array([])])
    }

    // MARK: Parsing

    struct Notification: Equatable {
        let id: String
        let title: String
        let repo: String
        let reason: String
        let url: URL?
    }

    private struct Raw: Decodable {
        struct Subject: Decodable {
            let title: String?
            let url: String?
        }
        struct Repository: Decodable {
            let full_name: String?
        }
        let id: String
        let reason: String?
        let subject: Subject?
        let repository: Repository?
    }

    static func parse(_ data: Data) -> [Notification]? {
        guard let raw = try? JSONDecoder().decode([Raw].self, from: data) else { return nil }
        return raw.map { item in
            let repo = item.repository?.full_name ?? ""
            return Notification(
                id: item.id,
                title: item.subject?.title ?? "",
                repo: repo,
                reason: item.reason ?? "",
                url: pageURL(apiURL: item.subject?.url, repo: repo)
            )
        }
    }

    /// `https://api.github.com/repos/o/r/pulls/12` → `https://github.com/o/r/pull/12`; anything
    /// unrecognised falls back to the repository page.
    static func pageURL(apiURL: String?, repo: String) -> URL? {
        let fallback = repo.isEmpty ? nil : URL(string: "https://github.com/\(repo)")
        guard let apiURL, let url = URL(string: apiURL), url.host == "api.github.com" else { return fallback }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 5, parts[0] == "repos" else { return fallback }
        let owner = parts[1], name = parts[2], kind = parts[3], reference = parts[4]
        let page: String
        switch kind {
        case "pulls": page = "pull/\(reference)"
        case "issues": page = "issues/\(reference)"
        case "commits": page = "commit/\(reference)"
        case "releases": page = "releases"
        default: return URL(string: "https://github.com/\(owner)/\(name)")
        }
        return URL(string: "https://github.com/\(owner)/\(name)/\(page)")
    }

    static func isGitHubPage(_ url: URL) -> Bool {
        url.scheme == "https" && url.host == "github.com"
    }
}
