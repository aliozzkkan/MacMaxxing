import AppKit
import MacMaxxingCore
import SwiftUI

/// Settings state shared between the feature and its SwiftUI controls.
@MainActor
final class MCPServerModel: ObservableObject {
    enum Status: Equatable {
        case stopped
        case running(port: UInt16)
        case failed(String)
    }

    @Published var status: Status = .stopped
    @Published var permissions = MCPPermissions()
    @Published var token = ""
    @Published var revealToken = false
    @Published private(set) var log: [MCPRequestLogEntry] = []

    static let maxLogEntries = 20

    func append(_ entry: MCPRequestLogEntry) {
        log.insert(entry, at: 0)
        if log.count > Self.maxLogEntries { log.removeLast(log.count - Self.maxLogEntries) }
    }

    func clearLog() { log = [] }

    var port: UInt16? {
        if case .running(let port) = status { return port }
        return nil
    }

    var endpoint: String? { port.map { "http://127.0.0.1:\($0)/mcp" } }

    // Connection snippets. They are only shown or copied, never written into any client's config.

    static func claudeCodeCommand(endpoint: String, token: String) -> String {
        "claude mcp add --transport http macmaxxing \(endpoint) --header \"Authorization: Bearer \(token)\""
    }

    static func cursorConfig(endpoint: String, token: String) -> String {
        """
        {
          "mcpServers": {
            "macmaxxing": {
              "url": "\(endpoint)",
              "headers": { "Authorization": "Bearer \(token)" }
            }
          }
        }
        """
    }

    static func codexConfig(endpoint: String, token: String) -> String {
        """
        export MACMAXXING_MCP_TOKEN="\(token)"

        [mcp_servers.macmaxxing]
        url = "\(endpoint)"
        bearer_token_env_var = "MACMAXXING_MCP_TOKEN"
        """
    }
}

/// Exposes a few MacMaxxing tools to local AI clients over the Model Context Protocol.
/// Off by default; every tool group is off until the user enables it.
@MainActor
final class MCPServerFeature: AppFeature {
    let id = "mcp-server"
    var title: String { L10n.tr("MCP sunucusu") }
    var summary: String {
        L10n.tr("Bu Mac'teki yapay zekâ uygulamalarının, izin verdiğiniz araçlara (sistem sağlığı, raf, pano) yerel bir MCP bağlantısıyla erişmesini sağlar. Hiçbir şey bu Mac'ten çıkmaz.")
    }
    let symbol = "point.3.connected.trianglepath.dotted"
    let category = FeatureCategory.developer
    let defaultEnabled = false

    let model = MCPServerModel()
    private let tokenStore: any MCPTokenStoring
    private let makeBackend: @MainActor (FeatureContext) -> any MCPToolBackend
    private var store: FeatureDefaults?
    private var shared: MCPSharedState?
    private var server: MCPHTTPServer?
    private var startTask: Task<Void, Never>?
    /// The previous listener's release; the next start waits for it before binding.
    private var pendingClose: MCPHTTPServer.Closure?

    init(tokenStore: any MCPTokenStoring = MCPKeychainTokenStore(),
         makeBackend: @escaping @MainActor (FeatureContext) -> any MCPToolBackend = { MCPLiveBackend(context: $0) }) {
        self.tokenStore = tokenStore
        self.makeBackend = makeBackend
    }

    func start(context: FeatureContext) {
        stop()
        let store = FeatureDefaults(featureID: id, defaults: context.defaults)
        self.store = store
        var permissions = MCPPermissions()
        for group in MCPPermissionGroup.allCases where store.bool(group.defaultsKey, default: false) {
            permissions.enabled.insert(group)
        }
        model.permissions = permissions

        guard let token = tokenStore.load() ?? Self.createToken(in: tokenStore) else {
            model.status = .failed(L10n.tr("Belirteç Anahtarlık'a kaydedilemedi"))
            return
        }
        model.token = token

        let model = self.model
        let state = MCPSharedState(token: token, permissions: permissions) { entry in
            Task { @MainActor in model.append(entry) }
        }
        shared = state
        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
        let handler = MCPRequestHandler(state: state, executor: MCPToolExecutor(backend: makeBackend(context)), serverVersion: version)
        let server = MCPHTTPServer(handler: handler)
        self.server = server

        let savedPort = UInt16(clamping: max(0, store.integer("port", default: 0)))
        let closing = pendingClose
        pendingClose = nil
        startTask = Task { @MainActor [weak self] in
            // The old listener must be fully closed before its port can be bound again; binding
            // earlier fails with "address in use" and used to fall through to a different port.
            await closing?.wait()
            var bound: UInt16?
            // A busy saved port is retried briefly (the previous owner may still be closing); if it
            // stays busy the server moves to a free port. The UI and every connection snippet are
            // derived from the port that is actually bound (`model.status`), never the saved one.
            let candidates: [UInt16] = savedPort == 0 ? [0] : [savedPort, savedPort, savedPort, 0]
            for (index, candidate) in candidates.enumerated() {
                if Task.isCancelled { return }
                if index > 0, candidate != 0 { try? await Task.sleep(nanoseconds: 300_000_000) }
                if let port = try? await server.start(port: candidate) { bound = port; break }
            }
            guard let self, !Task.isCancelled, self.server === server else {
                if self?.server !== server { server.stop() }
                return
            }
            if let bound {
                store.set(Int(bound), for: "port")
                self.model.status = .running(port: bound)
            } else {
                self.model.status = .failed(L10n.tr("Yerel bağlantı noktası açılamadı"))
            }
        }
    }

    func stop() {
        startTask?.cancel()
        startTask = nil
        if let old = server { pendingClose = old.stop() }
        server = nil
        shared = nil
        model.status = .stopped
        model.revealToken = false
    }

    /// Lets tests wait until the listener is up (or has failed).
    func waitUntilStarted() async { await startTask?.value }

    private static func createToken(in store: any MCPTokenStoring) -> String? {
        guard let token = MCPToken.generate(), store.save(token) else { return nil }
        return token
    }

    func setPermission(_ group: MCPPermissionGroup, enabled: Bool) {
        if enabled { model.permissions.enabled.insert(group) } else { model.permissions.enabled.remove(group) }
        store?.set(enabled, for: group.defaultsKey)
        shared?.permissions = model.permissions
    }

    /// Existing clients stop working until they are given the new token.
    func regenerateToken() {
        guard let token = MCPToken.generate(), tokenStore.save(token) else { return }
        model.token = token
        shared?.token = token
    }

    func settingsContent() -> AnyView? {
        AnyView(MCPServerSettingsView(feature: self, model: model))
    }
}

// MARK: - Settings view

private struct MCPServerSettingsView: View {
    let feature: MCPServerFeature
    @ObservedObject var model: MCPServerModel

    private var statusText: String {
        switch model.status {
        case .stopped: return L10n.tr("Kapalı")
        case .running(let port): return L10n.tr("Çalışıyor · 127.0.0.1:\(String(port))")
        case .failed(let reason): return L10n.tr("Kapalı · \(reason)")
        }
    }

    private var maskedToken: String {
        guard !model.token.isEmpty else { return "" }
        return model.revealToken ? model.token : String(repeating: "•", count: 24)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            statusRow
            VStack(alignment: .leading, spacing: 6) {
                Text(L10n.tr("Araç izinleri")).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                ForEach(MCPPermissionGroup.allCases, id: \.self) { group in
                    Toggle(isOn: Binding(get: { model.permissions.allows(group) },
                                         set: { feature.setPermission(group, enabled: $0) })) {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(group.title).font(.system(size: 12, weight: .medium, design: .rounded))
                            Text(group.detail).font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary)
                        }
                    }
                }
            }
            tokenRow
            if let endpoint = model.endpoint, !model.token.isEmpty {
                snippets(endpoint: endpoint)
            }
            Label(L10n.tr("Hiçbir veri bu Mac'ten çıkmaz. Yalnızca belirteci bilen yerel uygulamalar bağlanabilir."),
                  systemImage: "lock.shield")
                .font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary)
            logSection
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
    }

    private var statusRow: some View {
        HStack(spacing: 6) {
            Circle().fill(model.port != nil ? Color.green : Color.secondary).frame(width: 7, height: 7)
            Text(statusText).font(.system(size: 12, weight: .medium, design: .rounded))
        }
    }

    private var tokenRow: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.tr("Belirteç")).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            HStack(spacing: 8) {
                Text(maskedToken)
                    .font(.system(size: 11, design: .monospaced))
                    .lineLimit(1).truncationMode(.middle)
                    .textSelection(.enabled)
                Spacer(minLength: 4)
                Button(model.revealToken ? L10n.tr("Gizle") : L10n.tr("Göster")) { model.revealToken.toggle() }
                Button(L10n.tr("Kopyala")) { copy(model.token) }
                Button(L10n.tr("Belirteci yenile")) { feature.regenerateToken() }
            }
            .controlSize(.small)
        }
    }

    private func snippets(endpoint: String) -> some View {
        let token = model.token
        let shown = model.revealToken ? token : "••••••••"
        return VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tr("Bağlantı örnekleri")).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
            Text(L10n.tr("MacMaxxing hiçbir yapay zekâ uygulamasının ayarını değiştirmez; aşağıdakileri kendiniz yapıştırın."))
                .font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary)
            snippet(title: "Claude Code", shown: MCPServerModel.claudeCodeCommand(endpoint: endpoint, token: shown),  // l10n:neutral
                    copied: MCPServerModel.claudeCodeCommand(endpoint: endpoint, token: token))
            snippet(title: "Cursor (~/.cursor/mcp.json)", shown: MCPServerModel.cursorConfig(endpoint: endpoint, token: shown),  // l10n:neutral
                    copied: MCPServerModel.cursorConfig(endpoint: endpoint, token: token))
            snippet(title: "Codex (~/.codex/config.toml)", shown: MCPServerModel.codexConfig(endpoint: endpoint, token: shown),  // l10n:neutral
                    copied: MCPServerModel.codexConfig(endpoint: endpoint, token: token))
        }
    }

    private func snippet(title: String, shown: String, copied: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(title).font(.system(size: 11, weight: .medium, design: .rounded))
                Spacer()
                Button(L10n.tr("Kopyala")) { copy(copied) }.controlSize(.small)
            }
            Text(shown)
                .font(.system(size: 10, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).stroke(Color.primary.opacity(0.15)))
        }
    }

    private var logSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L10n.tr("Son istekler")).font(.system(size: 11, weight: .semibold, design: .rounded)).foregroundStyle(.secondary)
                Spacer()
                if !model.log.isEmpty { Button(L10n.tr("Temizle")) { model.clearLog() }.controlSize(.small) }
            }
            if model.log.isEmpty {
                Text(L10n.tr("Henüz istek yok.")).font(.system(size: 10, design: .rounded)).foregroundStyle(.secondary)
            } else {
                ForEach(model.log) { entry in
                    HStack(spacing: 6) {
                        Text(entry.date, style: .time).font(.system(size: 10, design: .monospaced)).foregroundStyle(.secondary)
                        Text(entry.tool ?? "—").font(.system(size: 10, design: .monospaced)).lineLimit(1)
                        Spacer(minLength: 4)
                        Text(entry.allowed ? L10n.tr("izin verildi") : L10n.tr("reddedildi"))
                            .font(.system(size: 10, weight: .medium, design: .rounded))
                            .foregroundStyle(entry.allowed ? Color.green : Color.orange)
                    }
                }
            }
        }
    }

    private func copy(_ text: String) {
        // Belirteç ve belirteç içeren ayarlar panoya gizli/geçici işaretle yazılır; pano geçmişi bunları atlar.
        let item = NSPasteboardItem()
        item.setString(text, forType: .string)
        item.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        item.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        NSPasteboard.general.clearContents()
        NSPasteboard.general.writeObjects([item])
    }
}
