import Foundation

public struct OfficialWidgetRow: Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let value: String
    public let detail: String?
    public let localServer: LocalServerMetadata?
    public let remainingPercent: Int?
    /// Structured used/utilization percentage (0...100) for detail views; never parse `value`.
    public let utilizationPercent: Int?
    public let resetAfterSeconds: Double?
    public let aiUsageProviderID: String?
    public let metricTitle: String?

    public init(
        id: String? = nil,
        title: String,
        value: String,
        detail: String? = nil,
        localServer: LocalServerMetadata? = nil,
        remainingPercent: Int? = nil,
        utilizationPercent: Int? = nil,
        resetAfterSeconds: Double? = nil,
        aiUsageProviderID: String? = nil,
        metricTitle: String? = nil
    ) {
        self.id = id ?? "\(title)-\(value)-\(detail ?? "")"
        self.title = title
        self.value = value
        self.detail = detail
        self.localServer = localServer
        self.remainingPercent = remainingPercent
        self.utilizationPercent = utilizationPercent
        self.resetAfterSeconds = resetAfterSeconds
        self.aiUsageProviderID = aiUsageProviderID
        self.metricTitle = metricTitle
    }
}

public struct LocalServerMetadata: Equatable, Sendable {
    public let pid: Int
    public let address: String
    public let port: Int
    public let commandLine: String?
    public let executablePath: String?
    public let workingDirectory: String?
    public let purpose: String
    public let protocolHint: String

    public init(
        pid: Int,
        address: String,
        port: Int,
        commandLine: String?,
        executablePath: String?,
        workingDirectory: String?,
        purpose: String,
        protocolHint: String
    ) {
        self.pid = pid
        self.address = address
        self.port = port
        self.commandLine = commandLine
        self.executablePath = executablePath
        self.workingDirectory = workingDirectory
        self.purpose = purpose
        self.protocolHint = protocolHint
    }
}

public struct OfficialWidgetSnapshot: Equatable, Sendable {
    public let primaryText: String
    public let secondaryText: String?
    public let rows: [OfficialWidgetRow]
    public let actionURL: URL?

    public init(
        primaryText: String,
        secondaryText: String? = nil,
        rows: [OfficialWidgetRow] = [],
        actionURL: URL? = nil
    ) {
        self.primaryText = primaryText
        self.secondaryText = secondaryText
        self.rows = rows
        self.actionURL = actionURL
    }
}

public enum LocalServersSnapshotBuilder {
    private struct Endpoint: Hashable {
        let pid: Int
        let command: String
        let address: String
        let port: Int

        var identity: String { "\(pid)-\(port)" }
        var isLoopback: Bool {
            address == "127.0.0.1" || address == "::1" || address == "localhost"
        }
        var scopeText: String {
            if isLoopback { return L10n.tr("Yalnızca bu Mac") }
            if address == "*" || address == "0.0.0.0" || address == "::" { return L10n.tr("Tüm ağ arayüzleri") }
            return address
        }
    }

    /// `lsof -nP -iTCP -sTCP:LISTEN -Fpcn` çıktısını kullanıcıya gösterilecek
    /// sunucu satırlarına dönüştürür. Aynı sürecin IPv4/IPv6 tekrarları tek satır olur.
    public static func make(
        fromLsofOutput output: String,
        processOutput: String = "",
        workingDirectoriesOutput: String = "",
        maximumRows: Int = 8
    ) -> OfficialWidgetSnapshot {
        var currentPID: Int?
        var currentCommand = L10n.tr("Bilinmeyen işlem")
        var endpoints: [Endpoint] = []

        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard let field = line.first else { continue }
            let value = String(line.dropFirst())
            switch field {
            case "p":
                currentPID = Int(value)
                currentCommand = L10n.tr("Bilinmeyen işlem")
            case "c":
                currentCommand = value.isEmpty ? L10n.tr("Bilinmeyen işlem") : value
            case "n":
                guard let pid = currentPID, let endpoint = parseEndpoint(value) else { continue }
                endpoints.append(Endpoint(pid: pid, command: currentCommand, address: endpoint.address, port: endpoint.port))
            default:
                continue
            }
        }

        var seen: Set<String> = []
        let unique = endpoints
            .sorted { lhs, rhs in
                if lhs.port != rhs.port { return lhs.port < rhs.port }
                return lhs.command.localizedCaseInsensitiveCompare(rhs.command) == .orderedAscending
            }
            .filter { seen.insert($0.identity).inserted }

        let processCommands = parseProcessCommands(processOutput)
        let workingDirectories = parseWorkingDirectories(workingDirectoriesOutput)
        let visible = unique.prefix(max(1, maximumRows))
        let rows = visible.map { endpoint in
            let commandLine = processCommands[endpoint.pid]
            let workingDirectory = workingDirectories[endpoint.pid]
            return OfficialWidgetRow(
                id: endpoint.identity,
                title: displayName(endpoint.command),
                value: ":\(endpoint.port)",
                detail: "\(endpoint.scopeText) · PID \(endpoint.pid)",
                localServer: LocalServerMetadata(
                    pid: endpoint.pid,
                    address: endpoint.address,
                    port: endpoint.port,
                    commandLine: commandLine,
                    executablePath: executablePath(from: commandLine),
                    workingDirectory: workingDirectory,
                    purpose: purpose(
                        command: endpoint.command,
                        commandLine: commandLine,
                        workingDirectory: workingDirectory,
                        port: endpoint.port
                    ),
                    protocolHint: protocolHint(
                        command: endpoint.command,
                        commandLine: commandLine,
                        port: endpoint.port
                    )
                )
            )
        }

        guard !unique.isEmpty else {
            return OfficialWidgetSnapshot(
                primaryText: L10n.tr("Açık sunucu yok"),
                secondaryText: L10n.tr("Bağlantı bekleyen TCP portu bulunamadı")
            )
        }

        let processCount = Set(unique.map(\.pid)).count
        let hiddenCount = max(0, unique.count - rows.count)
        return OfficialWidgetSnapshot(
            primaryText: L10n.tr("\(count: unique.count) açık port"),
            secondaryText: hiddenCount > 0
                ? L10n.tr("\(count: processCount) işlem · \(count: hiddenCount) port daha")
                : L10n.tr("\(count: processCount) işlem bağlantı bekliyor"),
            rows: rows
        )
    }

    private static func parseEndpoint(_ value: String) -> (address: String, port: Int)? {
        let cleaned = value.replacingOccurrences(of: " (LISTEN)", with: "")
        guard let separator = cleaned.lastIndex(of: ":"),
              let port = Int(cleaned[cleaned.index(after: separator)...]) else { return nil }
        var address = String(cleaned[..<separator])
        if address.hasPrefix("[") && address.hasSuffix("]") {
            address.removeFirst()
            address.removeLast()
        }
        return (address.isEmpty ? "*" : address, port)
    }

    private static func displayName(_ command: String) -> String {
        switch command.lowercased() {
        case "node": return "Node.js"
        case "python", "python3", "cpython", "cpython3", "cpython3.11", "cpython3.12": return "Python"
        case "postgres": return "PostgreSQL"
        default: return command
        }
    }

    private static func parseProcessCommands(_ output: String) -> [Int: String] {
        var commands: [Int: String] = [:]
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.drop(while: \.isWhitespace)
            guard let separator = line.firstIndex(where: \.isWhitespace),
                  let pid = Int(line[..<separator]) else { continue }
            let command = line[separator...].drop(while: \.isWhitespace)
            if !command.isEmpty { commands[pid] = String(command) }
        }
        return commands
    }

    private static func parseWorkingDirectories(_ output: String) -> [Int: String] {
        var directories: [Int: String] = [:]
        var currentPID: Int?
        var isCurrentWorkingDirectory = false
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = String(rawLine)
            guard let field = line.first else { continue }
            let value = String(line.dropFirst())
            switch field {
            case "p":
                currentPID = Int(value)
                isCurrentWorkingDirectory = false
            case "f":
                isCurrentWorkingDirectory = value == "cwd"
            case "n":
                if isCurrentWorkingDirectory, let currentPID {
                    directories[currentPID] = value
                }
            default:
                continue
            }
        }
        return directories
    }

    private static func executablePath(from commandLine: String?) -> String? {
        guard let first = commandLine?.split(whereSeparator: \.isWhitespace).first else { return nil }
        let value = String(first)
        return value.hasPrefix("/") ? value : nil
    }

    private static func purpose(
        command: String,
        commandLine: String?,
        workingDirectory: String?,
        port: Int
    ) -> String {
        let haystack = "\(command) \(commandLine ?? "")".lowercased()
        if haystack.contains("lghub_agent") || haystack.contains("/lghub.app/") {
            return L10n.tr("Logitech G HUB’ın mouse, klavye ve diğer Logitech cihazlarıyla yerel iletişim kurmak için kullandığı yardımcı servis.")
        }
        if command.lowercased() == "controlcenter", port == 5000 || port == 7000 {
            return L10n.tr("macOS Denetim Merkezi’nin AirPlay ve yerel paylaşım özellikleri için kullandığı sistem servisi.")
        }
        if command.lowercased() == "rapportd" {
            return L10n.tr("Apple cihazlarının birbirini yakında bulması, Handoff ve benzeri devamlılık özellikleri için çalışan macOS servisi.")
        }
        if haystack.contains("python") {
            return projectPurpose(language: "Python", commandLine: commandLine, workingDirectory: workingDirectory)
        }
        if haystack.contains("node") || haystack.contains("npm ") || haystack.contains("vite") {
            return projectPurpose(language: "Node.js", commandLine: commandLine, workingDirectory: workingDirectory)
        }
        if haystack.contains("postgres") {
            return L10n.tr("Uygulamaların veri saklamak için bağlandığı yerel PostgreSQL veritabanı servisi.")
        }
        return L10n.tr("\(displayName(command)) uygulamasının bağlantı bekleyen yerel TCP servisi. Kesin işlevi çalıştırma komutu ve proje klasöründen anlaşılabilir.")
    }

    private static func projectPurpose(language: String, commandLine: String?, workingDirectory: String?) -> String {
        let project = projectName(commandLine: commandLine, workingDirectory: workingDirectory)
        let script = commandLine?
            .split(whereSeparator: \.isWhitespace)
            .map(String.init)
            .first(where: { $0.hasSuffix(".py") || $0.hasSuffix(".js") || $0.hasSuffix(".ts") })
            .map { URL(fileURLWithPath: $0).lastPathComponent }
        if let project, let script {
            return L10n.tr("\(project) projesinde \(script) dosyasının çalıştırdığı \(language) yerel geliştirme servisi.")
        }
        if let project {
            return L10n.tr("\(project) projesinde çalışan \(language) yerel geliştirme servisi.")
        }
        return L10n.tr("\(language) ile çalışan yerel geliştirme servisi.")
    }

    private static func projectName(commandLine: String?, workingDirectory: String?) -> String? {
        let ignored = Set(["", "/", "usr", "bin", "sbin", "opt", "private", "var"])
        if let workingDirectory {
            let name = URL(fileURLWithPath: workingDirectory).lastPathComponent
            if !ignored.contains(name.lowercased()) { return name }
        }
        guard let commandLine else { return nil }
        for component in commandLine.split(whereSeparator: \.isWhitespace).map(String.init) where component.hasPrefix("/") {
            let parts = URL(fileURLWithPath: component).pathComponents
            if let usersIndex = parts.firstIndex(of: "Users"), parts.count > usersIndex + 2 {
                let candidate = parts[usersIndex + 2]
                if !ignored.contains(candidate.lowercased()) { return candidate }
            }
        }
        return nil
    }

    private static func protocolHint(command: String, commandLine: String?, port: Int) -> String {
        let haystack = "\(command) \(commandLine ?? "")".lowercased()
        if haystack.contains("lghub_agent") || port == 9010 { return L10n.tr("Yerel WebSocket") }
        if haystack.contains("postgres") || port == 5432 { return "PostgreSQL" }
        if port == 80 || port == 3000 || port == 5000 || port == 7000 || port == 8000 || port == 8080 || port == 8766 {
            return L10n.tr("HTTP / web servisi olabilir")
        }
        return "TCP"
    }
}

public struct InternetSpeedMeasurement: Codable, Equatable, Sendable {
    public let timestamp: Date
    public let downloadMbps: Double
    public let source: String
    public let bytesDownloaded: Int
    public let durationSeconds: TimeInterval

    public init(
        timestamp: Date = Date(),
        downloadMbps: Double,
        source: String,
        bytesDownloaded: Int,
        durationSeconds: TimeInterval
    ) {
        self.timestamp = timestamp
        self.downloadMbps = downloadMbps
        self.source = source
        self.bytesDownloaded = bytesDownloaded
        self.durationSeconds = durationSeconds
    }
}

/// Codex ve Claude'un kendi kullanım cevaplarını MacMaxxing widget modeline dönüştürür.
/// Kimlik bilgileri bu katmana gelmez; yalnızca sağlayıcının kullanım JSON'u işlenir.
public struct NativeAIUsageProviderSnapshot: Equatable, Sendable {
    public let id: String
    public let displayName: String
    public let plan: String?
    public let rows: [OfficialWidgetRow]

    public init(id: String, displayName: String, plan: String? = nil, rows: [OfficialWidgetRow]) {
        self.id = id
        self.displayName = displayName
        self.plan = plan
        self.rows = rows
    }
}

public enum NativeAIUsageSnapshotBuilder {
    public static let claudeSignInRequiredRowID = "claude-sign-in-required"

    /// Claude Code hesabı var ama oturumu dolmuş ve yenilenemiyor; kota yerine yapılacak adım gösterilir.
    public static func claudeSignInRequired() -> NativeAIUsageProviderSnapshot {
        NativeAIUsageProviderSnapshot(
            id: "claude",
            displayName: L10n.tr("Claude"),
            rows: [OfficialWidgetRow(
                id: claudeSignInRequiredRowID,
                title: L10n.tr("Claude · Giriş gerekli"),
                value: L10n.tr("Giriş gerekli"),
                detail: L10n.tr("Terminalde claude ile giriş yapın"),
                aiUsageProviderID: "claude",
                metricTitle: L10n.tr("Giriş gerekli")
            )]
        )
    }

    public static func make(
        codexData: Data?,
        codexResetCreditsData: Data? = nil,
        claudeData: Data?,
        additionalProviders: [NativeAIUsageProviderSnapshot] = [],
        now: Date = Date(),
        staleProviders: Set<String> = []
    ) -> OfficialWidgetSnapshot? {
        let parsedCodexRows = codexData.map {
            codexRows(
                from: $0,
                resetCreditsData: codexResetCreditsData,
                now: now,
                isStale: staleProviders.contains("codex")
            )
        } ?? []
        let parsedClaudeRows = claudeData.map {
            claudeRows(from: $0, now: now, isStale: staleProviders.contains("claude"))
        } ?? []
        let availableAdditionalProviders = additionalProviders.filter { !$0.rows.isEmpty }
        let rows = parsedCodexRows + parsedClaudeRows + availableAdditionalProviders.flatMap(\.rows)

        guard !rows.isEmpty else { return nil }
        let lowestRemaining = rows.compactMap(\.remainingPercent).min()

        let providerCount = [!parsedCodexRows.isEmpty, !parsedClaudeRows.isEmpty].filter { $0 }.count
            + availableAdditionalProviders.count
        let codexPlan = codexData.flatMap(jsonObject).flatMap { formatCodexPlan($0["plan_type"]) }
        let secondary = [
            codexPlan.map { "Codex \($0)" },
            availableAdditionalProviders.compactMap { provider in
                provider.plan.map { "\(provider.displayName) \($0)" }
            }.joined(separator: " · ").nilIfEmpty,
            L10n.tr("\(count: providerCount) AI hesabı")
        ].compactMap { $0 }.joined(separator: " · ")
        return OfficialWidgetSnapshot(
            primaryText: lowestRemaining.map { L10n.tr("En az %\($0) kaldı") } ?? L10n.tr("\(count: rows.count) sağlayıcı"),
            secondaryText: secondary,
            rows: rows
        )
    }

    private struct UsageWindow {
        let utilization: Double
        let resetDate: Date?
    }

    private static func codexRows(
        from data: Data,
        resetCreditsData: Data?,
        now: Date,
        isStale: Bool
    ) -> [OfficialWidgetRow] {
        guard let root = jsonObject(data),
              let rateLimit = root["rate_limit"] as? [String: Any] else { return [] }

        var rows = classifiedCodexRows(
            rateLimit: rateLimit,
            idPrefix: "codex",
            titlePrefix: "Codex",
            now: now,
            isStale: isStale
        )

        if let entries = root["additional_rate_limits"] as? [Any],
           let spark = entries.compactMap({ $0 as? [String: Any] }).first(where: isSparkEntry),
           let sparkRateLimit = spark["rate_limit"] as? [String: Any] {
            rows.append(contentsOf: classifiedCodexRows(
                rateLimit: sparkRateLimit,
                idPrefix: "codex-spark",
                titlePrefix: "Codex · Spark",
                now: now,
                isStale: isStale
            ))
        }

        if let resetSource = resetCreditsSource(root: root, dedicatedData: resetCreditsData),
           let count = number(resetSource["available_count"]), count >= 0 {
            let expiries = (resetSource["credits"] as? [[String: Any]] ?? [])
                .filter { ($0["status"] as? String).map { $0 == "available" } ?? true }
                .compactMap { resetDateValue($0["expires_at"]) }
                .sorted()
            let detail = [
                isStale ? L10n.tr("Eski veri") : nil,
                expiries.first.map { L10n.tr("İlk hak \(relativeReset($0, now: now)) sona eriyor") }
            ].compactMap { $0 }.joined(separator: " · ")
            rows.append(OfficialWidgetRow(
                id: "codex-rate-limit-resets",
                title: L10n.tr("Codex · Limit sıfırlama hakkı"),
                value: L10n.tr("\(count: Int(count.rounded(.down))) adet"),
                detail: detail.nilIfEmpty,
                aiUsageProviderID: "codex",
                metricTitle: L10n.tr("Limit sıfırlama hakkı")
            ))
        }

        if let credits = root["credits"] as? [String: Any] {
            let remaining = number(credits["balance"]) ?? (credits["has_credits"] as? Bool == false ? 0 : nil)
            if let remaining {
                let count = max(0, Int(remaining.rounded(.down)))
                let value = L10n.tr("$\(Double(count) * 0.04, specifier: "%.2f") · \(count: count) kredi")
                rows.append(OfficialWidgetRow(
                    id: "codex-credits",
                    title: L10n.tr("Codex · Krediler"),
                    value: value,
                    detail: isStale ? L10n.tr("\(value) · Eski veri") : value,
                    aiUsageProviderID: "codex",
                    metricTitle: L10n.tr("Krediler")
                ))
            }
        }

        return rows
    }

    private static func classifiedCodexRows(
        rateLimit: [String: Any],
        idPrefix: String,
        titlePrefix: String,
        now: Date,
        isStale: Bool
    ) -> [OfficialWidgetRow] {
        let candidates: [(fallback: WindowKind, window: [String: Any])] = [
            (.session, rateLimit["primary_window"] as? [String: Any]),
            (.weekly, rateLimit["secondary_window"] as? [String: Any])
        ].compactMap { fallback, window in window.map { (fallback, $0) } }

        return [WindowKind.session, .weekly].compactMap { kind in
            let exact = candidates.first { classifiedKind(for: $0.window) == kind }
            let fallback = candidates.first { classifiedKind(for: $0.window) == nil && $0.fallback == kind }
            guard let candidate = exact ?? fallback,
                  let used = number(candidate.window["used_percent"]) else { return nil }
            return usageRow(
                id: "\(idPrefix)-\(kind.id)",
                title: L10n.tr("\(titlePrefix) · \(kind.title)"),
                metricTitle: idPrefix == "codex-spark" ? L10n.tr("Spark · \(kind.title)") : kind.title,
                window: UsageWindow(
                    utilization: normalizedPercent(used),
                    resetDate: resetDate(candidate.window, now: now)
                ),
                now: now,
                isStale: isStale
            )
        }
    }

    private static func isSparkEntry(_ entry: [String: Any]) -> Bool {
        [entry["limit_name"], entry["metered_feature"]]
            .compactMap { ($0 as? String)?.lowercased() }
            .contains { $0.contains("spark") }
    }

    private static func resetCreditsSource(
        root: [String: Any],
        dedicatedData: Data?
    ) -> [String: Any]? {
        if let dedicatedData,
           let dedicated = jsonObject(dedicatedData),
           number(dedicated["available_count"]) != nil {
            return dedicated
        }
        return root["rate_limit_reset_credits"] as? [String: Any]
    }

    private static func claudeRows(from data: Data, now: Date, isStale: Bool) -> [OfficialWidgetRow] {
        guard let root = jsonObject(data) else { return [] }
        let definitions = [
            ("five_hour", "session", L10n.tr("Claude · Oturum"), L10n.tr("Oturum")),
            ("seven_day", "weekly", L10n.tr("Claude · Haftalık"), L10n.tr("Haftalık")),
            ("seven_day_sonnet", "sonnet", L10n.tr("Claude · Sonnet"), "Sonnet")
        ]
        var rows: [OfficialWidgetRow] = definitions.compactMap { key, id, title, metricTitle -> OfficialWidgetRow? in
            guard let window = root[key] as? [String: Any],
                  let used = number(window["utilization"]) else { return nil }
            return usageRow(
                id: "claude-\(id)",
                title: title,
                metricTitle: metricTitle,
                window: UsageWindow(
                    utilization: normalizedPercent(used),
                    resetDate: resetDate(window, now: now)
                ),
                now: now,
                isStale: isStale
            )
        }

        if let limits = root["limits"] as? [Any] {
            for entry in limits.compactMap({ $0 as? [String: Any] }) {
                guard entry["kind"] as? String == "weekly_scoped",
                      let scope = entry["scope"] as? [String: Any],
                      let model = scope["model"] as? [String: Any],
                      let modelName = model["display_name"] as? String,
                      let percent = number(entry["percent"]) else { continue }
                rows.append(usageRow(
                    id: "claude-\(modelName.lowercased())",
                    title: L10n.tr("Claude · \(modelName)"),
                    metricTitle: modelName,
                    window: UsageWindow(
                        utilization: normalizedPercent(percent),
                        resetDate: resetDateValue(entry["resets_at"])
                    ),
                    now: now,
                    isStale: isStale
                ))
            }
        }

        if let extra = root["extra_usage"] as? [String: Any],
           extra["is_enabled"] as? Bool == true,
           let usedCents = number(extra["used_credits"]) {
            let used = usedCents / 100
            let value: String
            if let limitCents = number(extra["monthly_limit"]), limitCents > 0 {
                value = String(format: "$%.2f / $%.2f", used, limitCents / 100)
            } else {
                value = String(format: "$%.2f", used)
            }
            rows.append(OfficialWidgetRow(
                id: "claude-extra-usage",
                title: L10n.tr("Claude · Ek kullanım"),
                value: value,
                detail: isStale ? L10n.tr("\(value) · Eski veri") : value,
                aiUsageProviderID: "claude",
                metricTitle: L10n.tr("Ek kullanım")
            ))
        }

        return rows
    }

    private static func usageRow(
        id: String,
        title: String,
        metricTitle: String,
        window: UsageWindow,
        now: Date,
        isStale: Bool
    ) -> OfficialWidgetRow {
        let remaining = Int(((1 - min(max(0, window.utilization), 1)) * 100).rounded())
        let value = L10n.tr("%\(remaining) kaldı")
        let detail = [
            isStale ? L10n.tr("Eski veri") : nil,
            window.resetDate.map { L10n.tr("Sıfırlanma: \(relativeReset($0, now: now))") }
        ].compactMap { $0 }.joined(separator: " · ")
        return OfficialWidgetRow(
            id: id,
            title: title,
            value: value,
            detail: detail,
            remainingPercent: remaining,
            resetAfterSeconds: window.resetDate.map { max(0, $0.timeIntervalSince(now)) },
            aiUsageProviderID: id.hasPrefix("codex-") ? "codex" : "claude",
            metricTitle: metricTitle
        )
    }

    private enum WindowKind: Equatable {
        case session
        case weekly

        var id: String { self == .session ? "session" : "weekly" }
        var title: String { self == .session ? L10n.tr("Oturum") : L10n.tr("Haftalık") }
    }

    private static func classifiedKind(for window: [String: Any]) -> WindowKind? {
        guard let seconds = number(window["limit_window_seconds"]) else { return nil }
        if abs(seconds - 18_000) < 1 { return .session }
        if abs(seconds - 604_800) < 1 { return .weekly }
        return nil
    }

    private static func resetDate(_ window: [String: Any], now: Date) -> Date? {
        if let timestamp = number(window["reset_at"] ?? window["resets_at"]) {
            let seconds = abs(timestamp) > 10_000_000_000 ? timestamp / 1_000 : timestamp
            return Date(timeIntervalSince1970: seconds)
        }
        if let raw = window["resets_at"] as? String, let date = isoDate(raw) {
            return date
        }
        if let after = number(window["reset_after_seconds"]) {
            return now.addingTimeInterval(after)
        }
        return nil
    }

    private static func resetDateValue(_ value: Any?) -> Date? {
        if let raw = value as? String { return isoDate(raw) }
        guard let timestamp = number(value), timestamp.isFinite else { return nil }
        let seconds = abs(timestamp) > 10_000_000_000 ? timestamp / 1_000 : timestamp
        return Date(timeIntervalSince1970: seconds)
    }

    private static func jsonObject(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? Double { return value }
        if let value = value as? Int { return Double(value) }
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value.trimmingCharacters(in: .whitespacesAndNewlines)) }
        return nil
    }

    private static func formatCodexPlan(_ value: Any?) -> String? {
        guard let raw = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !raw.isEmpty else { return nil }
        switch raw.lowercased() {
        case "prolite": return "Pro 5x"
        case "pro": return "Pro 20x"
        default: return raw.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    private static func normalizedPercent(_ value: Double) -> Double {
        min(max(0, value / 100), 1)
    }

    private static func isoDate(_ raw: String) -> Date? {
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return fractional.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
    }

    private static func relativeReset(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(now)))
        if seconds < 60 { return L10n.tr("<1 dk sonra") }
        if seconds < 3_600 { return L10n.tr("\(seconds / 60) dk sonra") }
        if seconds < 86_400 { return L10n.tr("\(seconds / 3_600) sa \((seconds % 3_600) / 60) dk sonra") }
        return L10n.tr("\(seconds / 86_400) gün sonra")
    }
}

public enum MeetingURLDetector {
    private static let patterns = [
        #"https://meet\.google\.com/[a-z-]+"#,
        #"https://(?:[a-z0-9.-]+\.)?zoom(?:gov)?\.us/(?:j|my|wc)/[^\s<>]+"#,
        #"https://teams\.microsoft\.com/l/meetup-join/[^\s<>]+"#,
        #"https://teams\.live\.com/meet/[^\s<>]+"#,
        #"https://facetime\.apple\.com/join[^\s<>]*"#,
        #"https://(?:[a-z0-9.-]+\.)?webex\.com/[^\s<>]+"#,
        #"https://discord(?:app)?\.com/channels/[^\s<>]+"#
    ]

    /// Bir toplantıya şimdi katılınabilir mi: başlamasına en çok `leadTime` kala veya sürüyorsa
    /// ve bitmediyse bağlantıyı döndürür.
    public static func joinURL(
        meetingURL: URL?, start: Date?, end: Date?, now: Date, leadTime: TimeInterval = 10 * 60
    ) -> URL? {
        guard let meetingURL, let start else { return nil }
        guard start.timeIntervalSince(now) <= leadTime else { return nil }
        return (end ?? start.addingTimeInterval(3_600)) > now ? meetingURL : nil
    }

    public static func firstURL(in values: [String?]) -> URL? {
        let text = values.compactMap { $0 }.joined(separator: " ")
        for pattern in patterns {
            guard let range = text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) else { continue }
            let raw = String(text[range]).trimmingCharacters(in: CharacterSet(charactersIn: ".,);]"))
            if let url = URL(string: raw) { return url }
        }
        return nil
    }
}

public enum BluetoothBatterySnapshotParser {
    public static func parse(_ data: Data) -> OfficialWidgetSnapshot? {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var found: [String: Int] = [:]
        walk(root, inheritedName: nil, found: &found)
        let sortedLevels = found.sorted { $0.key < $1.key }
        let rows = sortedLevels.map {
            OfficialWidgetRow(id: $0.key, title: $0.key, value: L10n.tr("%\($0.value)"), detail: $0.value <= 20 ? L10n.tr("Pil düşük") : nil, remainingPercent: $0.value)
        }
        return OfficialWidgetSnapshot(
            primaryText: rows.isEmpty ? L10n.tr("Cihaz bulunamadı") : L10n.tr("\(count: rows.count) bağlı cihaz"),
            secondaryText: rows.first(where: { ($0.remainingPercent ?? 100) <= 20 })
                .map { L10n.tr("\($0.title) pili düşük") },
            rows: rows
        )
    }

    private static func walk(_ value: Any, inheritedName: String?, found: inout [String: Int]) {
        if let dictionary = value as? [String: Any] {
            let ownName = string(in: dictionary, keys: ["device_name", "_name", "name"])
            let name = ownName ?? inheritedName
            if let name, let level = batteryLevel(in: dictionary), isConnected(dictionary) {
                found[name] = min(100, max(0, level))
            }
            // A device keyed by its name (`{"AirPods Pro": {…}}`) names its own dictionary; only a
            // dictionary that carries a name itself passes that name down.
            for (key, child) in dictionary { walk(child, inheritedName: ownName ?? key, found: &found) }
        } else if let array = value as? [Any] {
            for child in array { walk(child, inheritedName: inheritedName, found: &found) }
        }
    }

    private static func batteryLevel(in dictionary: [String: Any]) -> Int? {
        for (key, value) in dictionary where key.lowercased().contains("battery") {
            if let number = value as? NSNumber { return number.intValue }
            if let text = value as? String,
               let match = text.range(of: #"\d+"#, options: .regularExpression) {
                return Int(text[match])
            }
        }
        return nil
    }

    private static func isConnected(_ dictionary: [String: Any]) -> Bool {
        guard let value = dictionary.first(where: { $0.key.lowercased().contains("connected") })?.value else { return true }
        if let bool = value as? Bool { return bool }
        return String(describing: value).localizedCaseInsensitiveContains("yes")
    }

    private static func string(in dictionary: [String: Any], keys: [String]) -> String? {
        for key in keys {
            if let value = dictionary[key] as? String, !value.isEmpty { return value }
        }
        return nil
    }
}

/// Bir Bluetooth cihazının parça başı pil değerleri (AirPods: sol/sağ kulaklık ve kutu).
public struct BluetoothDeviceBattery: Equatable, Sendable {
    public var name: String
    /// Tek pilli cihazlar için (`device_batteryLevelMain` ya da yalın pil alanı).
    public var main: Int?
    public var left: Int?
    public var right: Int?
    public var caseLevel: Int?

    public init(name: String, main: Int? = nil, left: Int? = nil, right: Int? = nil, caseLevel: Int? = nil) {
        self.name = name
        self.main = main
        self.left = left
        self.right = right
        self.caseLevel = caseLevel
    }

    /// Halkada gösterilen değer: varsa kulaklıkların düşüğü, yoksa ana pil, yoksa kutu.
    public var effectivePercent: Int? {
        let buds = [left, right].compactMap { $0 }
        if let lowest = buds.min() { return lowest }
        return main ?? caseLevel
    }
}

extension BluetoothBatterySnapshotParser {
    /// `system_profiler SPBluetoothDataType -json` çıktısındaki bağlı cihazların parça başı pilleri;
    /// ada sıralı. Pil alanı olmayan cihazlar listelenmez. Mevcut `parse` davranışı değişmez.
    public static func parseDevices(_ data: Data) -> [BluetoothDeviceBattery]? {
        guard let root = try? JSONSerialization.jsonObject(with: data) else { return nil }
        var found: [String: BluetoothDeviceBattery] = [:]
        walkDevices(root, inheritedName: nil, found: &found)
        return found.values.sorted { $0.name < $1.name }
    }

    private static func walkDevices(_ value: Any, inheritedName: String?, found: inout [String: BluetoothDeviceBattery]) {
        if let dictionary = value as? [String: Any] {
            let ownName = ["device_name", "_name", "name"].lazy
                .compactMap { dictionary[$0] as? String }.first { !$0.isEmpty }
            let name = ownName ?? inheritedName
            if let name, deviceIsConnected(dictionary) {
                var battery = BluetoothDeviceBattery(name: name)
                for (key, raw) in dictionary where key.lowercased().contains("battery") {
                    guard let level = deviceLevel(raw) else { continue }
                    let clamped = min(100, max(0, level))
                    let lowered = key.lowercased()
                    if lowered.contains("left") { battery.left = clamped }
                    else if lowered.contains("right") { battery.right = clamped }
                    else if lowered.contains("case") { battery.caseLevel = clamped }
                    else if lowered.contains("main") || battery.main == nil { battery.main = clamped }
                }
                if battery.effectivePercent != nil { found[name] = battery }
            }
            for (key, child) in dictionary { walkDevices(child, inheritedName: ownName ?? key, found: &found) }
        } else if let array = value as? [Any] {
            for child in array { walkDevices(child, inheritedName: inheritedName, found: &found) }
        }
    }

    private static func deviceLevel(_ value: Any) -> Int? {
        if let number = value as? NSNumber { return number.intValue }
        if let text = value as? String, let match = text.range(of: #"\d+"#, options: .regularExpression) {
            return Int(text[match])
        }
        return nil
    }

    private static func deviceIsConnected(_ dictionary: [String: Any]) -> Bool {
        guard let value = dictionary.first(where: { $0.key.lowercased().contains("connected") })?.value else { return true }
        if let bool = value as? Bool { return bool }
        return String(describing: value).localizedCaseInsensitiveContains("yes")
    }
}

public enum TimeMachineSnapshotBuilder {
    public static func make(latestBackupPath: String?, statusOutput: String?, now: Date = Date()) -> OfficialWidgetSnapshot {
        let running = statusOutput?.contains("Running = 1") == true
        let latestDate = latestBackupPath.flatMap(backupDate)
        let primary: String
        if running { primary = L10n.tr("Yedekleniyor") }
        else if let latestDate { primary = relativeAge(latestDate, now: now) }
        else { primary = L10n.tr("Yedekleme bulunamadı") }
        return OfficialWidgetSnapshot(
            primaryText: primary,
            secondaryText: running ? L10n.tr("Time Machine çalışıyor") : L10n.tr("Son başarılı yedekleme"),
            rows: [OfficialWidgetRow(title: L10n.tr("Durum"), value: running ? L10n.tr("Devam ediyor") : L10n.tr("Hazır"), detail: latestBackupPath)]
        )
    }

    private static func backupDate(_ path: String) -> Date? {
        guard let match = path.range(of: #"\d{4}-\d{2}-\d{2}-\d{6}"#, options: .regularExpression) else { return nil }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd-HHmmss"
        return formatter.date(from: String(path[match]))
    }

    private static func relativeAge(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 3_600 { return L10n.tr("\(max(1, seconds / 60)) dk önce") }
        if seconds < 86_400 { return L10n.tr("\(seconds / 3_600) saat önce") }
        return L10n.tr("\(seconds / 86_400) gün önce")
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}
