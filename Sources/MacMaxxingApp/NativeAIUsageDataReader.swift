import Foundation
import MacMaxxingCore
import OSLog

/// OpenUsage'ın MIT lisanslı sağlayıcı mimarisinden uyarlanmış AI kullanım okuyucusu.
///
/// Önemli davranışlar:
/// - Claude Code ve Codex'in mevcut oturumlarını yeniden kullanır.
/// - Anahtar Zinciri'ni uygulama adına doğrudan açmak yerine Claude/Codex'in de kullandığı
///   macOS `security` aracı üzerinden okur. Böylece reddedilen izin her yenilemede yeniden sorulmaz.
/// - Başarılı cevapları beş dakika önbellekte tutar ve geçici ağ hatasında son geçerli veriyi gösterir.
enum NativeAIUsageDataReader {
    static let maximumResponseBytes = 1_024 * 1_024
    static let maximumCredentialBytes = 1_024 * 1_024
    // Seven bounded provider responses plus base64 and JSON metadata.
    static let maximumCacheBytes = 12 * 1_024 * 1_024
    private static let cacheLifetime: TimeInterval = 5 * 60
    private static let cacheLock = NSLock()
    private static let keychainAvailability = KeychainAvailability()
    // Yalnızca adım ve durum kodu yazılır; token veya kimlik bilgisi içeriği asla kaydedilmez.
    private static let claudeLog = Logger(subsystem: "com.local.MacMaxxing", category: "AIUsageClaude")
    private static let geminiLog = Logger(subsystem: "com.local.MacMaxxing", category: "AIUsageGemini")

    private final class KeychainAvailability: @unchecked Sendable {
        private let lock = NSLock()
        private var unavailableServices = Set<String>()

        func canAttempt(_ service: String) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return !unavailableServices.contains(service)
        }

        func markUnavailable(_ service: String) {
            lock.lock()
            unavailableServices.insert(service)
            lock.unlock()
        }
    }

    struct ProviderCache: Codable, Sendable {
        var fetchedAt: Date
        var data: Data
    }

    private struct CacheEnvelope: Codable {
        var codex: ProviderCache?
        var codexResetCredits: ProviderCache?
        var claude: ProviderCache?
        var cursor: ProviderCache?
        var cursorPlan: ProviderCache?
        var copilot: ProviderCache?
        var gemini: ProviderCache?
    }

    private struct CodexCredentials {
        let accessToken: String
        let accountID: String?
    }

    private struct CursorCredentials {
        let accessToken: String
        let refreshToken: String?
    }

    static func read(now: Date = Date()) -> OfficialWidgetSnapshot {
        var cache = loadCache()

        let codexCredentials = loadCodexCredentials()
        let claudeAuth = loadClaudeAccessToken(now: now)
        let claudeToken = claudeAuth.token
        let cursorCredentials = loadCursorCredentials()
        let copilotToken = loadCopilotAccessToken()
        let geminiCredentials = loadGeminiCredentials()

        let codexResult = providerData(
            provider: .codex,
            cached: cache.codex,
            now: now,
            fetch: codexCredentials.map { credentials in
                {
                    request(
                        url: URL(string: "https://chatgpt.com/backend-api/wham/usage")!,
                        accessToken: credentials.accessToken,
                        headers: credentials.accountID.map { ["ChatGPT-Account-Id": $0] } ?? [:],
                        userAgent: "OpenUsage"
                    )
                }
            }
        )
        if let fresh = codexResult.freshCache { cache.codex = fresh }

        let codexResetCreditsResult = providerData(
            provider: .codexResetCredits,
            cached: cache.codexResetCredits,
            now: now,
            fetch: codexCredentials.map { credentials in
                {
                    request(
                        url: URL(string: "https://chatgpt.com/backend-api/wham/rate-limit-reset-credits")!,
                        accessToken: credentials.accessToken,
                        headers: [
                            "ChatGPT-Account-Id": credentials.accountID,
                            "OpenAI-Beta": "codex-1",
                            "originator": "Codex Desktop"
                        ].compactMapValues { $0 },
                        userAgent: "OpenUsage"
                    )
                }
            }
        )
        if let fresh = codexResetCreditsResult.freshCache { cache.codexResetCredits = fresh }

        let claudeResult = providerData(
            provider: .claude,
            cached: cache.claude,
            now: now,
            fetch: claudeToken.map { token in
                {
                    request(
                        url: URL(string: "https://api.anthropic.com/api/oauth/usage")!,
                        accessToken: token,
                        headers: ["anthropic-beta": "oauth-2025-04-20"],
                        userAgent: "claude-code/2.1.69",
                        diagnosticLabel: "usage"
                    )
                }
            }
        )
        if let fresh = claudeResult.freshCache { cache.claude = fresh }

        let cursorResult = providerData(
            provider: .cursor,
            cached: cache.cursor,
            now: now,
            fetch: cursorCredentials.map { credentials in
                { fetchCursor(path: "GetCurrentPeriodUsage", credentials: credentials) }
            }
        )
        if let fresh = cursorResult.freshCache { cache.cursor = fresh }

        let cursorPlanResult = providerData(
            provider: .cursorPlan,
            cached: cache.cursorPlan,
            now: now,
            fetch: cursorCredentials.map { credentials in
                { fetchCursor(path: "GetPlanInfo", credentials: credentials) }
            }
        )
        if let fresh = cursorPlanResult.freshCache { cache.cursorPlan = fresh }

        let copilotResult = providerData(
            provider: .copilot,
            cached: cache.copilot,
            now: now,
            fetch: copilotToken.map { token in
                {
                    request(
                        url: URL(string: "https://api.github.com/copilot_internal/user")!,
                        accessToken: token,
                        authorizationScheme: "token",
                        headers: [
                            "Editor-Version": "vscode/1.96.2",
                            "Editor-Plugin-Version": "copilot-chat/0.26.7",
                            "X-Github-Api-Version": "2025-04-01"
                        ],
                        userAgent: "GitHubCopilotChat/0.26.7"
                    )
                }
            }
        )
        if let fresh = copilotResult.freshCache { cache.copilot = fresh }

        let geminiResult = providerData(
            provider: .gemini,
            cached: cache.gemini,
            now: now,
            fetch: geminiCredentials.map { credentials in
                { fetchGeminiQuota(credentials: credentials) }
            }
        )
        if let fresh = geminiResult.freshCache { cache.gemini = fresh }
        saveCache(cache)

        let additionalProviders = [
            NativeAIUsageProviderParser.cursor(
                usageData: cursorCredentials == nil ? nil : cursorResult.data,
                planData: cursorCredentials == nil ? nil : cursorPlanResult.data,
                now: now,
                isStale: cursorResult.isStale || cursorPlanResult.isStale
            ),
            claudeAuth.signInRequired ? NativeAIUsageSnapshotBuilder.claudeSignInRequired() : nil,
            loadWindsurfPlanInfo().flatMap {
                NativeAIUsageProviderParser.windsurf(planData: $0, now: now)
            },
            NativeAIUsageProviderParser.copilot(
                data: copilotToken == nil ? nil : copilotResult.data,
                now: now,
                isStale: copilotResult.isStale
            ),
            NativeAIUsageProviderParser.gemini(
                data: geminiCredentials == nil ? nil : geminiResult.data,
                now: now,
                isStale: geminiResult.isStale
            )
        ].compactMap { $0 }

        return NativeAIUsageSnapshotBuilder.make(
            codexData: codexCredentials == nil ? nil : codexResult.data,
            codexResetCreditsData: codexCredentials == nil ? nil : codexResetCreditsResult.data,
            // Giriş geçersizken eski önbellek gerçek kota gibi gösterilmez.
            claudeData: claudeToken == nil || claudeAuth.signInRequired ? nil : claudeResult.data,
            additionalProviders: additionalProviders,
            now: now,
            staleProviders: Set([
                codexResult.isStale ? "codex" : nil,
                claudeResult.isStale ? "claude" : nil
            ].compactMap { $0 })
        ) ?? OfficialWidgetSnapshot(
            primaryText: L10n.tr("AI oturumu bulunamadı"),
            secondaryText: L10n.tr("Desteklenen bir AI aracında hesabınızla giriş yapın")
        )
    }

    enum ProviderKind: CaseIterable, Sendable { case codex, codexResetCredits, claude, cursor, cursorPlan, copilot, gemini }

    struct ProviderResult: Sendable {
        let data: Data?
        let isStale: Bool
        let freshCache: ProviderCache?
    }

    static func providerData(
        provider: ProviderKind,
        cached: ProviderCache?,
        now: Date,
        fetch: (() -> Data?)?
    ) -> ProviderResult {
        let cached = cached.flatMap { isValidResponse($0.data, provider: provider, now: now) ? $0 : nil }
        guard !Task.isCancelled else {
            return ProviderResult(data: cached?.data, isStale: cached != nil, freshCache: nil)
        }
        if let cached, now.timeIntervalSince(cached.fetchedAt) < cacheLifetime {
            return ProviderResult(data: cached.data, isStale: false, freshCache: nil)
        }
        guard let fetch else {
            return ProviderResult(data: nil, isStale: false, freshCache: nil)
        }
        if let data = fetch(), !Task.isCancelled, isValidResponse(data, provider: provider, now: now) {
            let fresh = ProviderCache(fetchedAt: now, data: data)
            return ProviderResult(data: data, isStale: false, freshCache: fresh)
        }
        return ProviderResult(data: cached?.data, isStale: cached != nil, freshCache: nil)
    }

    static func isValidResponse(_ data: Data, provider: ProviderKind, now: Date) -> Bool {
        guard data.count <= maximumResponseBytes,
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              root["error"] == nil || root["error"] is NSNull,
              hasSafeNumbers(root) else { return false }
        switch provider {
        case .codex:
            return NativeAIUsageSnapshotBuilder.make(codexData: data, claudeData: nil, now: now) != nil
        case .codexResetCredits:
            guard let count = numericValue(root["available_count"]) else { return false }
            return count >= 0
        case .claude:
            return NativeAIUsageSnapshotBuilder.make(codexData: nil, claudeData: data, now: now) != nil
        case .cursor:
            return root["enabled"] as? Bool == false
                || NativeAIUsageProviderParser.cursor(usageData: data, planData: nil, now: now, isStale: false) != nil
        case .cursorPlan:
            let plan = root["planInfo"] as? [String: Any]
            return (plan?["planName"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        case .copilot:
            // A genuine unlimited account can intentionally have no meter rows.
            return NativeAIUsageProviderParser.copilot(data: data, now: now, isStale: false) != nil
                || ((root["quota_snapshots"] as? [String: Any])?.values.contains {
                    ($0 as? [String: Any])?["unlimited"] as? Bool == true
                } == true)
        case .gemini:
            // An empty quota list is valid (for example after account changes).
            if let buckets = root["buckets"] as? [Any], buckets.isEmpty { return true }
            return NativeAIUsageProviderParser.gemini(data: data, now: now, isStale: false) != nil
        }
    }

    private static func numericValue(_ value: Any?) -> Double? {
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }

    // Existing formatters convert counts and relative dates to Int. Do not feed
    // them hostile non-finite/astronomical numbers while validating a response.
    private static func hasSafeNumbers(_ value: Any, depth: Int = 0) -> Bool {
        guard depth <= 64 else { return false }
        if let object = value as? [String: Any] {
            return object.values.allSatisfy { hasSafeNumbers($0, depth: depth + 1) }
        }
        if let array = value as? [Any] { return array.allSatisfy { hasSafeNumbers($0, depth: depth + 1) } }
        if let number = numericValue(value) { return number.isFinite && abs(number) < 1e15 }
        return true
    }

    static func readCredentialData(at url: URL) -> Data? {
        try? BoundedFileReader.read(url, maximumBytes: maximumCredentialBytes)
    }

    static func readCacheData(at url: URL) -> Data? {
        try? BoundedFileReader.read(url, maximumBytes: maximumCacheBytes)
    }

    /// Ortam değişkeniyle verilen dizini yalnızca kullanıcının ev klasörü içindeyse (symlink çözülmüş) kabul eder.
    static func homeContainedPath(_ path: String, homeDirectory: String) -> String? {
        guard !path.isEmpty else { return nil }
        let resolvedHome = URL(fileURLWithPath: homeDirectory).standardizedFileURL.resolvingSymlinksInPath().path
        let resolved = URL(fileURLWithPath: path).standardizedFileURL.resolvingSymlinksInPath().path
        guard resolved != resolvedHome, resolved.hasPrefix(resolvedHome.hasSuffix("/") ? resolvedHome : resolvedHome + "/") else {
            return nil
        }
        return resolved
    }

    /// application/x-www-form-urlencoded değer kodlaması (yalnızca alfasayısal ve "-._~" ham kalır).
    static func formURLEncoded(_ value: String) -> String {
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "-._~")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func loadCodexCredentials() -> CodexCredentials? {
        let environment = ProcessInfo.processInfo.environment
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let paths: [String]
        if let configuredHome = environment["CODEX_HOME"], !configuredHome.isEmpty,
           let safeHome = homeContainedPath(configuredHome, homeDirectory: home) {
            paths = [(safeHome as NSString).appendingPathComponent("auth.json")]
        } else {
            paths = [
                (home as NSString).appendingPathComponent(".config/codex/auth.json"),
                (home as NSString).appendingPathComponent(".codex/auth.json")
            ]
        }

        for path in paths {
            if let data = readCredentialData(at: URL(fileURLWithPath: path)),
               let credentials = parseCodexCredentials(data) {
                return credentials
            }
        }
        return keychainText(service: "Codex Auth")
            .flatMap { Data($0.utf8) }
            .flatMap(parseCodexCredentials)
    }

    private static func parseCodexCredentials(_ data: Data) -> CodexCredentials? {
        guard let decoded = decodedCredentialData(data),
              let root = (try? JSONSerialization.jsonObject(with: decoded)) as? [String: Any],
              let tokens = root["tokens"] as? [String: Any],
              let accessToken = tokens["access_token"] as? String,
              !accessToken.isEmpty else { return nil }
        return CodexCredentials(accessToken: accessToken, accountID: tokens["account_id"] as? String)
    }

    private enum ClaudeCredentialSource {
        case file(URL)
        case keychain(account: String?)
    }

    private static let claudeKeychainService = "Claude Code-credentials"
    private static let claudeRefreshLock = NSLock()
    private static let claudeRefreshMargin: TimeInterval = 5 * 60
    // Başarısız yenileme her widget yenilemesinde tekrarlanırsa sunucu 429 ile hız sınırı uygular.
    private static let claudeRefreshBackoff: TimeInterval = 15 * 60
    private static let claudeRefreshFailure = ClaudeRefreshFailure()

    /// Yalnızca `claudeRefreshLock` altında kullanılır. Kayıt değişirse (ör. yeniden giriş) beklemeden denenir.
    private final class ClaudeRefreshFailure: @unchecked Sendable {
        var failedAt: Date?
        var credential: Data?
        /// Yenilenmiş ama diske/Anahtar Zincirine yazılamamış kayıt; `base` yenilemeden önceki kayıttır.
        /// Yenileme token'ı sunucuda döndüğü için bu kayıt kaybolursa Claude Code oturumu kapanır.
        var pending: (base: Data, credential: Data)?
    }
    private static let claudeOAuthClientID = "9d1c250a-e61b-44d9-88ed-5944d1962f5e"
    private static let claudeDefaultScopes = "user:profile user:inference user:sessions:claude_code user:mcp_servers"

    /// Claude Code erişim token'ı birkaç saatte bir dolar ve yalnızca Claude Code çalışırken yenilenir.
    /// Masaüstü uygulaması girişi kendisi yönettiği için Anahtar Zinciri kaydı uzun süre eski kalabilir.
    /// Token dolmak üzereyse Claude Code'un yaptığı gibi yenilenir ve yeni bilgiler aynı kayda geri yazılır;
    /// yenileme token'ı her kullanımda değiştiği için geri yazmadan yenilemek Claude Code oturumunu bozar.
    /// `signInRequired`: Claude Code'da hesap var ama token dolmuş ve yenilenemiyor.
    /// Claude Code hiç kullanılmadıysa satır gösterilmez; yalnızca `token` nil döner.
    private struct ClaudeAuth {
        let token: String?
        let signInRequired: Bool
    }

    private static func loadClaudeAccessToken(now: Date) -> ClaudeAuth {
        claudeRefreshLock.lock()
        defer { claudeRefreshLock.unlock() }
        guard let credential = loadClaudeCredential() else {
            claudeLog.error("kimlik: Claude Code oturumu bulunamadı (dosya ve Anahtar Zinciri)")
            return ClaudeAuth(token: nil, signInRequired: false)
        }
        var (stored, source) = credential
        let failure = claudeRefreshFailure
        if let pending = failure.pending {
            if stored == pending.base || stored == pending.credential {
                // Önceki yenilemenin geri yazması başarısız olmuştu; yeniden yenilemeden tekrar yaz.
                if storeClaudeCredential(pending.credential, source: source) {
                    claudeLog.info("refresh: bekleyen geri yazma tamamlandı")
                    failure.pending = nil
                }
                stored = pending.credential
            } else {
                // Claude Code kaydı kendisi değiştirdi (yenileme veya yeniden giriş); bekleyen kayıt eskidir.
                failure.pending = nil
            }
        }
        claudeLog.info("kimlik: \(describe(source), privacy: .public); kalan dakika: \(remainingMinutes(stored, now: now), privacy: .public)")
        guard claudeTokenNeedsRefresh(stored, now: now) else {
            // Yenileme token'ı olmayan süresi dolmuş kayıt da yeniden giriş ister.
            return claudeAuth(for: stored, now: now)
        }
        // Süresi dolmuş token'la kullanım isteği göndermek yalnızca hız sınırını tüketir.
        if failure.credential == stored, let failedAt = failure.failedAt,
           now.timeIntervalSince(failedAt) < claudeRefreshBackoff {
            return claudeAuth(for: stored, now: now)
        }
        // Kaydın nereye geri yazılacağı bilinmiyorsa yenileme yapılmaz; aksi halde Claude Code'un
        // elindeki yenileme token'ı geçersiz kalırdı.
        guard canStoreClaudeCredential(source) else {
            claudeLog.error("refresh: yapılamadı (yazılabilir: false)")
            failure.failedAt = now
            failure.credential = stored
            return claudeAuth(for: stored, now: now)
        }
        // Claude Code aynı anda yenilemiş olabilir: yenilemeden hemen önce kaydı yeniden oku.
        if let latest = loadClaudeCredential(), latest.0 != stored {
            stored = latest.0
            source = latest.1
            guard claudeTokenNeedsRefresh(stored, now: now) else {
                claudeLog.info("refresh: kayıt bu sırada değişti; yenileme atlandı")
                return claudeAuth(for: stored, now: now)
            }
            guard canStoreClaudeCredential(source) else {
                claudeLog.error("refresh: yapılamadı (yazılabilir: false)")
                failure.failedAt = now
                failure.credential = stored
                return claudeAuth(for: stored, now: now)
            }
        }
        // Yazma yolunu mevcut kayıtla kanıtla; yazılamıyorsa yenileme token'ı döndürülmez.
        guard storeClaudeCredential(stored, source: source),
              let refreshed = refreshClaudeCredential(stored, now: now) else {
            claudeLog.error("refresh: yapılamadı (ön yazma veya yenileme başarısız)")
            failure.failedAt = now
            failure.credential = stored
            return claudeAuth(for: stored, now: now)
        }
        failure.failedAt = nil
        failure.credential = nil
        var written = false
        for attempt in 1...3 {
            if storeClaudeCredential(refreshed.credential, source: source) { written = true; break }
            if attempt < 3 { Thread.sleep(forTimeInterval: 0.5 * Double(attempt)) }
        }
        if written {
            claudeLog.info("refresh: başarılı; geri yazma: true")
        } else {
            claudeLog.error("refresh: başarılı ama geri yazma 3 denemede başarısız; kayıt bellekte tutuluyor")
            failure.pending = (base: stored, credential: refreshed.credential)
        }
        return ClaudeAuth(token: refreshed.accessToken, signInRequired: false)
    }

    private static func claudeAuth(for data: Data, now: Date) -> ClaudeAuth {
        claudeTokenIsExpired(data, now: now)
            ? ClaudeAuth(token: nil, signInRequired: true)
            : ClaudeAuth(token: parseClaudeAccessToken(data), signInRequired: false)
    }

    private static func describe(_ source: ClaudeCredentialSource) -> String {
        switch source {
        case .file: return "dosya"
        case .keychain(let account): return account == nil ? "Anahtar Zinciri (hesap adı yok)" : "Anahtar Zinciri"
        }
    }

    private static func remainingMinutes(_ data: Data, now: Date) -> String {
        guard let expiresAt = claudeOAuthObject(data).flatMap({ numericValue($0["expiresAt"]) }), expiresAt.isFinite else {
            return "bilinmiyor"
        }
        return String(Int((expiresAt / 1_000 - now.timeIntervalSince1970) / 60))
    }

    private static func loadClaudeCredential() -> (Data, ClaudeCredentialSource)? {
        let environment = ProcessInfo.processInfo.environment
        let userHome = FileManager.default.homeDirectoryForCurrentUser.path
        let home = environment["CLAUDE_CONFIG_DIR"].flatMap { homeContainedPath($0, homeDirectory: userHome) }
            ?? (userHome as NSString).appendingPathComponent(".claude")
        let url = URL(fileURLWithPath: (home as NSString).appendingPathComponent(".credentials.json"))
        if let data = readCredentialData(at: url), parseClaudeAccessToken(data) != nil {
            return (data, .file(url))
        }
        guard let entry = keychainEntry(service: claudeKeychainService) else { return nil }
        let data = Data(entry.value.utf8)
        guard parseClaudeAccessToken(data) != nil else { return nil }
        return (data, .keychain(account: entry.account))
    }

    private static func parseClaudeAccessToken(_ data: Data) -> String? {
        guard let oauth = claudeOAuthObject(data),
              let accessToken = oauth["accessToken"] as? String,
              !accessToken.isEmpty else { return nil }
        return accessToken
    }

    private static func claudeCredentialRoot(_ data: Data) -> [String: Any]? {
        guard let decoded = decodedCredentialData(data) else { return nil }
        return (try? JSONSerialization.jsonObject(with: decoded)) as? [String: Any]
    }

    private static func claudeOAuthObject(_ data: Data) -> [String: Any]? {
        claudeCredentialRoot(data)?["claudeAiOauth"] as? [String: Any]
    }

    /// `expiresAt` milisaniye cinsindendir. Alan yoksa token'ın süresiz olduğu varsayılır.
    static func claudeTokenNeedsRefresh(_ data: Data, now: Date) -> Bool {
        guard let oauth = claudeOAuthObject(data),
              let refreshToken = oauth["refreshToken"] as? String, !refreshToken.isEmpty,
              let expiresAt = numericValue(oauth["expiresAt"]), expiresAt.isFinite else { return false }
        return Date(timeIntervalSince1970: expiresAt / 1_000) <= now.addingTimeInterval(claudeRefreshMargin)
    }

    static func claudeTokenIsExpired(_ data: Data, now: Date) -> Bool {
        guard let expiresAt = claudeOAuthObject(data).flatMap({ numericValue($0["expiresAt"]) }),
              expiresAt.isFinite else { return false }
        return Date(timeIntervalSince1970: expiresAt / 1_000) <= now
    }

    /// Kayıttaki diğer alanları koruyarak token yenileme cevabını kimlik bilgisine işler.
    static func refreshedClaudeCredential(
        _ stored: Data,
        response: Data,
        now: Date
    ) -> (accessToken: String, credential: Data)? {
        guard var root = claudeCredentialRoot(stored),
              var oauth = root["claudeAiOauth"] as? [String: Any],
              let body = (try? JSONSerialization.jsonObject(with: response)) as? [String: Any],
              let accessToken = (body["access_token"] as? String).flatMap({
                  nonEmpty($0.trimmingCharacters(in: .whitespacesAndNewlines))
              }) else { return nil }
        oauth["accessToken"] = accessToken
        if let refreshToken = (body["refresh_token"] as? String).flatMap({
            nonEmpty($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }) {
            oauth["refreshToken"] = refreshToken
        }
        if let lifetime = numericValue(body["expires_in"]), lifetime.isFinite, lifetime > 0, lifetime < 1e9 {
            oauth["expiresAt"] = Int64(((now.timeIntervalSince1970 + lifetime) * 1_000).rounded())
        } else {
            oauth.removeValue(forKey: "expiresAt")
        }
        if let scope = body["scope"] as? String, !scope.isEmpty {
            oauth["scopes"] = scope.split(separator: " ").map(String.init)
        }
        root["claudeAiOauth"] = oauth
        guard let credential = try? JSONSerialization.data(withJSONObject: root),
              credential.count <= maximumCredentialBytes else { return nil }
        return (accessToken, credential)
    }

    private static func refreshClaudeCredential(_ stored: Data, now: Date) -> (accessToken: String, credential: Data)? {
        guard let oauth = claudeOAuthObject(stored),
              let refreshToken = oauth["refreshToken"] as? String, !refreshToken.isEmpty else { return nil }
        let scopes = (oauth["scopes"] as? [String]).map { $0.joined(separator: " ") }.flatMap(nonEmpty)
            ?? claudeDefaultScopes
        guard let body = try? JSONSerialization.data(withJSONObject: [
            "grant_type": "refresh_token",
            "refresh_token": refreshToken,
            "client_id": claudeOAuthClientID,
            "scope": scopes
        ]) else { return nil }
        // Güncel Claude Code platform.claude.com'u kullanır; eski uç nokta yalnızca ilk istek
        // hiç cevap alamazsa denenir.
        for endpoint in ["https://platform.claude.com/v1/oauth/token", "https://console.anthropic.com/v1/oauth/token"] {
            guard !Task.isCancelled else { return nil }
            guard let response = requestWithoutAuthorization(
                url: URL(string: endpoint)!,
                method: "POST",
                headers: ["Content-Type": "application/json"],
                userAgent: "claude-code/2.1.69",
                body: body,
                diagnosticLabel: "refresh"
            ) else { continue }
            let refreshed = refreshedClaudeCredential(stored, response: response, now: now)
            if refreshed == nil { claudeLog.error("refresh: cevap token içermiyor") }
            return refreshed
        }
        return nil
    }

    private static func canStoreClaudeCredential(_ source: ClaudeCredentialSource) -> Bool {
        switch source {
        case .file(let url):
            return FileManager.default.isWritableFile(atPath: url.resolvingSymlinksInPath().path)
        case .keychain(let account):
            return account?.isEmpty == false
        }
    }

    private static func storeClaudeCredential(_ credential: Data, source: ClaudeCredentialSource) -> Bool {
        switch source {
        case .file(let url):
            // Nokta dosyası symlink olabilir; bağlantıyı değil hedefini güncelle.
            return (try? PrivateFileWriter.write(credential, to: url.resolvingSymlinksInPath())) != nil
        case .keychain(let account):
            guard let account, !account.isEmpty,
                  let text = String(data: credential, encoding: .utf8),
                  let command = keychainAddCommand(account: account, service: claudeKeychainService, credential: credential)
            else { return false }
            // Parola argv'de görünmesin diye komut `security -i` ile stdin'den verilir. Etkileşimli kip
            // komut başarısız olsa da 0 ile çıkabildiği için hem çıktı denetlenir hem de değer geri okunur.
            guard let output = ProcessCommandRunner.run(
                executablePath: "/usr/bin/security",
                arguments: ["-i"],
                timeoutSeconds: 8,
                standardInput: Data(command.utf8),
                mergeStandardError: true
            ) else { return false }
            let lowered = output.lowercased()
            if ["error", "seckeychain", "security:", "denied", "could not", "usage"].contains(where: { lowered.contains($0) }) {
                return false
            }
            let stored = ProcessCommandRunner.run(
                executablePath: "/usr/bin/security",
                arguments: ["find-generic-password", "-a", account, "-s", claudeKeychainService, "-w"],
                timeoutSeconds: 8
            )?.trimmingCharacters(in: .whitespacesAndNewlines)
            return stored == text.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// `security -i` için tek satırlık komut; parola hex (`-X`) olduğundan tırnak sorunu çıkmaz.
    /// Hesap/servis adında tırnak, ters bölü veya denetim karakteri varsa kaçışlamak yerine reddedilir.
    static func keychainAddCommand(account: String, service: String, credential: Data) -> String? {
        func isSafe(_ value: String) -> Bool {
            !value.isEmpty && !value.unicodeScalars.contains {
                $0 == "\"" || $0 == "\\" || $0 == "'" || $0.value < 0x20 || $0.value == 0x7F
            }
        }
        guard isSafe(account), isSafe(service), !credential.isEmpty else { return nil }
        let hex = credential.map { String(format: "%02x", $0) }.joined()
        let command = "add-generic-password -U -a \"\(account)\" -s \"\(service)\" -X \(hex)\n"
        // `security -i` satırları 4096 baytlık tamponla okur: daha uzun bir satır kesilir ve kesik
        // parola kaydedilir (ölçüldü). Sığmayan kimlik bilgisi hiç yazılmaz; yenileme de yapılmaz.
        guard command.utf8.count <= maximumKeychainCommandBytes else { return nil }
        return command
    }

    static let maximumKeychainCommandBytes = 4000

    private static func loadCursorCredentials() -> CursorCredentials? {
        let database = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Cursor/User/globalStorage/state.vscdb")
        guard FileManager.default.fileExists(atPath: database.path) else { return nil }

        let accessToken = sqliteValue(database: database, key: "cursorAuth/accessToken")
            ?? keychainText(service: "cursor-access-token")
        guard let accessToken, !accessToken.isEmpty else { return nil }
        let refreshToken = sqliteValue(database: database, key: "cursorAuth/refreshToken")
            ?? keychainText(service: "cursor-refresh-token")
        let workingToken: String
        if jwtExpiration(accessToken).map({ $0 <= Date().addingTimeInterval(5 * 60) }) == true,
           let refreshToken,
           let refreshed = refreshCursorAccessToken(refreshToken) {
            workingToken = refreshed
        } else {
            workingToken = accessToken
        }
        return CursorCredentials(
            accessToken: workingToken,
            refreshToken: refreshToken
        )
    }

    private static func jwtExpiration(_ token: String) -> Date? {
        let parts = token.split(separator: ".")
        guard parts.count > 1 else { return nil }
        var payload = String(parts[1]).replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let seconds = (object["exp"] as? NSNumber)?.doubleValue else { return nil }
        return Date(timeIntervalSince1970: seconds)
    }

    private static func loadWindsurfPlanInfo() -> Data? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let candidates = [
            home.appendingPathComponent("Library/Application Support/Windsurf/User/globalStorage/state.vscdb"),
            home.appendingPathComponent(".windsurf/User/globalStorage/state.vscdb")
        ]
        for database in candidates where FileManager.default.fileExists(atPath: database.path) {
            if let value = sqliteValue(database: database, key: "windsurf.settings.cachedPlanInfo") {
                return Data(value.utf8)
            }
        }
        return nil
    }

    private static func sqliteValue(database: URL, key: String) -> String? {
        let escaped = key.replacingOccurrences(of: "'", with: "''")
        return ProcessCommandRunner.run(
            executablePath: "/usr/bin/sqlite3",
            arguments: [database.path, "SELECT value FROM ItemTable WHERE key = '\(escaped)' LIMIT 1;"],
            timeoutSeconds: 4
        ).flatMap { nonEmpty($0.trimmingCharacters(in: .whitespacesAndNewlines)) }
    }

    private static func loadCopilotAccessToken() -> String? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        for name in ["apps.json", "hosts.json"] {
            let url = home.appendingPathComponent(".config/github-copilot/\(name)")
            guard let data = readCredentialData(at: url),
                  let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            for (host, value) in root where host == "github.com" || host.hasPrefix("github.com:") {
                if let token = (value as? [String: Any])?["oauth_token"] as? String,
                   !token.isEmpty { return token }
            }
        }

        let ghConfig = home.appendingPathComponent(".config/gh/hosts.yml")
        if let data = readCredentialData(at: ghConfig), let text = String(data: data, encoding: .utf8),
           let token = yamlValue(text, key: "oauth_token", host: "github.com") {
            return token
        }
        for executable in ["/opt/homebrew/bin/gh", "/usr/local/bin/gh", "/usr/bin/gh"]
        where FileManager.default.isExecutableFile(atPath: executable) {
            if let token = ProcessCommandRunner.run(
                executablePath: executable,
                arguments: ["auth", "token", "--hostname", "github.com"],
                timeoutSeconds: 8
            ).flatMap({ nonEmpty($0.trimmingCharacters(in: .whitespacesAndNewlines)) }) {
                return token
            }
        }
        return keychainText(service: "gh:github.com").flatMap { raw in
            let data = decodedCredentialData(Data(raw.utf8)) ?? Data(raw.utf8)
            return String(data: data, encoding: .utf8).flatMap {
                nonEmpty($0.trimmingCharacters(in: .whitespacesAndNewlines))
            }
        }
    }

    private static func yamlValue(_ text: String, key: String, host: String) -> String? {
        var inHost = false
        for line in text.split(whereSeparator: \.isNewline) {
            if let first = line.first, !first.isWhitespace {
                inHost = line.trimmingCharacters(in: .whitespaces) == "\(host):"
                continue
            }
            guard inHost else { continue }
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard trimmed.hasPrefix("\(key):") else { continue }
            return nonEmpty(String(trimmed.dropFirst(key.count + 1))
                .trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: "\"'")))
            )
        }
        return nil
    }

    private static func nonEmpty(_ value: String) -> String? {
        value.isEmpty ? nil : value
    }

    private struct GeminiCredentials {
        let accessToken: String
        let projectID: String?
    }

    private static func loadGeminiCredentials() -> GeminiCredentials? {
        let home = FileManager.default.homeDirectoryForCurrentUser
        let url = home.appendingPathComponent(".gemini/oauth_creds.json")
        guard let data = readCredentialData(at: url),
              let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        let expiryMilliseconds = (root["expiry_date"] as? NSNumber)?.doubleValue
        let storedToken = root["access_token"] as? String
        let needsRefresh = storedToken?.isEmpty != false
            || expiryMilliseconds.map { Date(timeIntervalSince1970: $0 / 1_000) <= Date().addingTimeInterval(60) } == true
        let token: String?
        if needsRefresh, let refreshToken = root["refresh_token"] as? String {
            token = refreshGeminiAccessToken(refreshToken)
        } else {
            token = storedToken
        }
        guard let token, !token.isEmpty else { return nil }
        let environment = ProcessInfo.processInfo.environment
        let projectID = environment["GOOGLE_CLOUD_PROJECT"]
            ?? environment["GOOGLE_CLOUD_PROJECT_ID"]
            ?? root["quota_project_id"] as? String
        return GeminiCredentials(accessToken: token, projectID: projectID.flatMap(nonEmpty))
    }

    private static func refreshGeminiAccessToken(_ refreshToken: String) -> String? {
        // Gemini oturumu Gemini CLI'ya aittir. Yenileme için gereken "installed app" OAuth istemcisi
        // MacMaxxing kaynağında tutulmaz; kullanıcının kurulu Gemini CLI paketinden okunur. CLI
        // kurulu değilse yenileme yapılmaz ve saklı belirteç süresi dolana kadar kullanılır.
        guard let client = GeminiCLIOAuthClient.installed() else {
            geminiLog.info("refresh: Gemini CLI paketi bulunamadı; yenileme atlandı")
            return nil
        }
        let fields = [
            ("client_id", client.id),
            ("client_secret", client.secret),
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken)
        ].map { "\($0.0)=\(formURLEncoded($0.1))" }.joined(separator: "&")
        guard let data = requestWithoutAuthorization(
            url: URL(string: "https://oauth2.googleapis.com/token")!,
            method: "POST",
            headers: ["Content-Type": "application/x-www-form-urlencoded"],
            userAgent: "gemini-cli",
            body: Data(fields.utf8)
        ), let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return root["access_token"] as? String
    }

    private static func fetchCursor(path: String, credentials: CursorCredentials) -> Data? {
        if let data = cursorRequest(path: path, accessToken: credentials.accessToken) {
            return data
        }
        guard let refreshToken = credentials.refreshToken,
              let refreshed = refreshCursorAccessToken(refreshToken) else { return nil }
        return cursorRequest(path: path, accessToken: refreshed)
    }

    private static func cursorRequest(path: String, accessToken: String) -> Data? {
        request(
            url: URL(string: "https://api2.cursor.sh/aiserver.v1.DashboardService/\(path)")!,
            accessToken: accessToken,
            method: "POST",
            headers: ["Connect-Protocol-Version": "1", "Content-Type": "application/json"],
            userAgent: "MacMaxxing",
            body: Data("{}".utf8)
        )
    }

    private static func refreshCursorAccessToken(_ refreshToken: String) -> String? {
        guard let body = try? JSONSerialization.data(withJSONObject: [
            "grant_type": "refresh_token",
            "client_id": "KbZUR41cY7W6zRSdpSUJ7I7mLYBKOCmB",
            "refresh_token": refreshToken
        ]), let data = requestWithoutAuthorization(
            url: URL(string: "https://api2.cursor.sh/oauth/token")!,
            method: "POST",
            headers: ["Content-Type": "application/json"],
            userAgent: "MacMaxxing",
            body: body
        ), let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return nil }
        return (root["access_token"] as? String).flatMap {
            nonEmpty($0.trimmingCharacters(in: .whitespacesAndNewlines))
        }
    }

    private static func fetchGeminiQuota(credentials: GeminiCredentials) -> Data? {
        var projectID = credentials.projectID
        if projectID == nil {
            let loadBody = try? JSONSerialization.data(withJSONObject: [
                "metadata": [
                    "ideType": "IDE_UNSPECIFIED",
                    "platform": "PLATFORM_UNSPECIFIED",
                    "pluginType": "GEMINI"
                ]
            ])
            if let loadData = request(
                url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:loadCodeAssist")!,
                accessToken: credentials.accessToken,
                method: "POST",
                headers: ["Content-Type": "application/json"],
                userAgent: "gemini-cli",
                body: loadBody
            ), let load = (try? JSONSerialization.jsonObject(with: loadData)) as? [String: Any] {
                projectID = load["cloudaicompanionProject"] as? String
            }
        }
        guard let projectID, !projectID.isEmpty else { return nil }
        let body = try? JSONSerialization.data(withJSONObject: ["project": projectID])
        return request(
            url: URL(string: "https://cloudcode-pa.googleapis.com/v1internal:retrieveUserQuota")!,
            accessToken: credentials.accessToken,
            method: "POST",
            headers: ["Content-Type": "application/json"],
            userAgent: "gemini-cli",
            body: body
        )
    }

    /// OpenUsage ile aynı yöntem: parolayı `/usr/bin/security` üzerinden okur.
    /// Başarısız olan servis aynı uygulama oturumunda tekrar denenmez; böylece kullanıcı "Deny"
    /// seçtiğinde her otomatik yenilemede aynı pencere geri gelmez.
    private static func keychainText(service: String) -> String? {
        keychainEntry(service: service)?.value
    }

    /// Parolayla birlikte kaydın hesap adını da döndürür; geri yazma aynı kaydı güncelleyebilsin diye.
    private static func keychainEntry(service: String) -> (value: String, account: String?)? {
        guard keychainAvailability.canAttempt(service) else {
            if service == claudeKeychainService { claudeLog.error("kimlik: Anahtar Zinciri bu oturumda daha önce başarısız oldu") }
            return nil
        }

        let account = NSUserName()
        let attempts: [([String], String?)] = [
            (["find-generic-password", "-a", account, "-s", service, "-w"], account),
            (["find-generic-password", "-s", service, "-w"], nil)
        ]
        for (arguments, knownAccount) in attempts {
            if let value = ProcessCommandRunner.run(
                executablePath: "/usr/bin/security",
                arguments: arguments,
                timeoutSeconds: 8
            )?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty {
                return (value, knownAccount ?? keychainAccount(service: service))
            }
        }

        if service == claudeKeychainService { claudeLog.error("kimlik: Anahtar Zinciri kaydı okunamadı veya yok") }
        keychainAvailability.markUnavailable(service)
        return nil
    }

    /// `-w` olmadan yalnızca öznitelikler okunur; parola çıktıya yazılmaz.
    private static func keychainAccount(service: String) -> String? {
        ProcessCommandRunner.run(
            executablePath: "/usr/bin/security",
            arguments: ["find-generic-password", "-s", service],
            timeoutSeconds: 8
        ).flatMap(keychainAccountAttribute)
    }

    static func keychainAccountAttribute(_ attributes: String) -> String? {
        for line in attributes.split(whereSeparator: \.isNewline) {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            let prefix = "\"acct\"<blob>=\""
            guard trimmed.hasPrefix(prefix), trimmed.hasSuffix("\""), trimmed.count > prefix.count else { continue }
            return nonEmpty(String(trimmed.dropFirst(prefix.count).dropLast()))
        }
        return nil
    }

    /// Claude Code'un eski sürümleri bazı Anahtar Zinciri değerlerini hex veya go-keyring-base64
    /// biçiminde saklayabiliyor. OpenUsage'ın uyumluluk davranışını burada koruyoruz.
    private static func decodedCredentialData(_ data: Data) -> Data? {
        guard data.count <= maximumCredentialBytes,
              let text = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines) else {
            return nil
        }
        if text.hasPrefix("go-keyring-base64:"),
           let decoded = Data(base64Encoded: String(text.dropFirst("go-keyring-base64:".count))) {
            return decoded
        }
        if text.count.isMultiple(of: 2), text.allSatisfy({ $0.isHexDigit }) {
            var bytes = [UInt8]()
            bytes.reserveCapacity(text.count / 2)
            var index = text.startIndex
            while index < text.endIndex {
                let next = text.index(index, offsetBy: 2)
                guard let byte = UInt8(text[index..<next], radix: 16) else { return data }
                bytes.append(byte)
                index = next
            }
            return Data(bytes)
        }
        return data
    }

    private static func request(
        url: URL,
        accessToken: String,
        method: String = "GET",
        authorizationScheme: String = "Bearer",
        headers: [String: String],
        userAgent: String,
        body: Data? = nil,
        diagnosticLabel: String? = nil
    ) -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.httpMethod = method
        request.httpBody = body
        request.setValue("\(authorizationScheme) \(accessToken.trimmingCharacters(in: .whitespacesAndNewlines))", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }

        return diagnosticLabel.map { performLogged(request, label: $0) } ?? perform(request)
    }

    private static func requestWithoutAuthorization(
        url: URL,
        method: String,
        headers: [String: String],
        userAgent: String,
        body: Data?,
        diagnosticLabel: String? = nil
    ) -> Data? {
        var request = URLRequest(url: url)
        request.timeoutInterval = 10
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        return diagnosticLabel.map { performLogged(request, label: $0) } ?? perform(request)
    }

    static func perform(_ request: URLRequest, configuration: URLSessionConfiguration = .ephemeral) -> Data? {
        try? BoundedHTTPReader.readSynchronously(request, maximumBytes: maximumResponseBytes,
            timeout: 11, configuration: configuration).data
    }

    /// Claude istekleri için durum kodunu kaydeder; yalnızca 2xx cevabın gövdesi döner.
    private static func performLogged(_ request: URLRequest, label: String) -> Data? {
        do {
            let result = try BoundedHTTPReader.readSynchronously(request, maximumBytes: maximumResponseBytes,
                timeout: 11, requireSuccess: false, configuration: .ephemeral)
            let status = result.response.statusCode
            let host = request.url?.host ?? "?"
            if (200..<300).contains(status) {
                claudeLog.info("\(label, privacy: .public): HTTP \(status, privacy: .public) \(host, privacy: .public)")
                return result.data
            }
            claudeLog.error("\(label, privacy: .public): HTTP \(status, privacy: .public) \(host, privacy: .public)")
            return nil
        } catch {
            claudeLog.error("\(label, privacy: .public): istek hatası \(String(describing: error), privacy: .public)")
            return nil
        }
    }

    private static var cacheURL: URL? {
        guard let applicationSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first else {
            return nil
        }
        return applicationSupport
            .appendingPathComponent("MacMaxxing", isDirectory: true)
            .appendingPathComponent("openusage-widget-cache.json")
    }

    private static func loadCache() -> CacheEnvelope {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let url = cacheURL,
              let data = readCacheData(at: url),
              let cache = try? JSONDecoder().decode(CacheEnvelope.self, from: data) else {
            return CacheEnvelope()
        }
        return cache
    }

    private static func saveCache(_ cache: CacheEnvelope) {
        cacheLock.lock()
        defer { cacheLock.unlock() }
        guard let url = cacheURL,
              let data = try? JSONEncoder().encode(cache), data.count <= maximumCacheBytes else { return }
        try? PrivateFileWriter.write(data, to: url)
    }
}
