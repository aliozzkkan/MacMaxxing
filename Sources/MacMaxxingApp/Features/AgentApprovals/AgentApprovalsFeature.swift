import AppKit
import MacMaxxingCore
import SwiftUI

/// Claude Code izin isteklerini çentikten yanıtlama. İsteğe bağlıdır ve varsayılan olarak kapalıdır.
/// Dinleyici yalnızca özellik açıkken çalışır; Claude Code'a bağlanma ayrı ve açık bir kullanıcı eylemidir.
@MainActor
final class AgentApprovalsFeature: AppFeature {
    let id = "agent-approvals"
    var title: String { L10n.tr("Çentikten ajan onayı") }
    var summary: String { L10n.tr("Claude Code bir izin istediğinde çentikte \"İzin ver\" ve \"Reddet\" düğmeleri gösterir. Yanıtlamazsanız Claude Code kendi istemini gösterir.") }
    let symbol = "hand.raised.square"
    let category = FeatureCategory.developer
    let defaultEnabled = false

    private var server: AgentApprovalSocketServer?
    private var broker: AgentApprovalBroker?

    static func supportFolder() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return AgentApprovalHelper.folder(in: base)
    }

    func start(context: FeatureContext) {
        let folder = Self.supportFolder()
        guard (try? AgentApprovalHelper.write(in: folder)) != nil else { return }
        let center = context.liveActivities
        let broker = AgentApprovalBroker(center: center)
        let server = AgentApprovalSocketServer(socketURL: folder.appendingPathComponent(AgentApprovalHelper.socketName)) { request, reply in
            Task { @MainActor in
                // "AI ajanları" hapı kapalıyken istek görünmez; beklemeden yanıtsız dönülür ve
                // Claude Code kendi istemini hemen gösterir.
                guard Self.acceptsRequests(center: center) else { reply(nil); return }
                broker.receive(request, reply: reply)
            }
        }
        do { try server.start() } catch { return }
        self.broker = broker
        self.server = server
        AgentApprovalDecisionRouter.handler = { [weak broker] id, allow in broker?.answer(id: id, allow: allow) }
    }

    /// Onay kartı yalnızca ajan hapı görünebiliyorsa sunulur.
    static func acceptsRequests(center: LiveActivityCenter) -> Bool {
        center.isActive(.agents)
    }

    func stop() {
        server?.stop()
        server = nil
        broker?.shutdown()
        broker = nil
        AgentApprovalDecisionRouter.handler = nil
    }

    func settingsContent() -> AnyView? {
        AnyView(AgentApprovalsSettingsView())
    }
}

/// Gerçek `~/.claude/settings.json` yalnızca bu görünümdeki düğmelerle, kullanıcı onayından sonra değişir.
private struct AgentApprovalsSettingsView: View {
    @State private var installed = false
    @State private var message: String?
    /// The confirmation is shown inline: a separate modal dialog blocked the
    /// whole app when it could not receive clicks (an inactive accessory app).
    @State private var confirming = false

    private var settingsURL: URL {
        URL(fileURLWithPath: NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory(), isDirectory: true)
            .appendingPathComponent(".claude/settings.json")
    }

    private var scriptCommand: String {
        ClaudeHookSettingsInstaller.command(forScript: AgentApprovalsFeature.supportFolder().appendingPathComponent(AgentApprovalHelper.scriptName))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(installed ? L10n.tr("Claude Code'a bağlı.") : L10n.tr("Claude Code'a bağlı değil."))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .opacity(0.7)
            if confirming {
                confirmation
            } else {
                HStack(spacing: 8) {
                    Button(L10n.tr("Claude Code'a bağla")) { message = nil; confirming = true }.disabled(installed)
                    Button(L10n.tr("Bağlantıyı kaldır"), action: disconnect).disabled(!installed)
                }
                .controlSize(.small)
            }
            if let message {
                Text(message).font(.system(size: 11, weight: .medium, design: .rounded)).opacity(0.7)
            }
        }
        .onAppear { installed = ClaudeHookSettingsInstaller.isInstalled(settingsURL: settingsURL) }
    }

    private var confirmation: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(L10n.tr("Claude Code'a bağlansın mı?"))
                .font(.system(size: 12, weight: .semibold, design: .rounded))
            Text(L10n.tr("Aşağıdaki kanca \(settingsURL.path) dosyasına eklenecek. Dosyanın yanına zaman damgalı bir yedek alınır; diğer ayarlarınıza dokunulmaz. İstediğiniz zaman kaldırabilirsiniz."))
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .opacity(0.7)
                .fixedSize(horizontal: false, vertical: true)
            ScrollView {
                Text(ClaudeHookSettingsInstaller.snippet(command: scriptCommand))
                    .font(.system(size: 11, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
            }
            .frame(height: 130)
            .background(Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            HStack(spacing: 8) {
                Button(L10n.tr("Bağla"), action: connect).keyboardShortcut(.defaultAction)
                Button(L10n.tr("Vazgeç")) { confirming = false }
            }
            .controlSize(.small)
        }
    }

    private func connect() {
        confirming = false
        do {
            let outcome = try ClaudeHookSettingsInstaller.install(settingsURL: settingsURL, command: scriptCommand)
            message = outcome.backupURL.map { L10n.tr("Yedek: \($0.lastPathComponent)") }
        } catch {
            message = L10n.tr("Bağlanamadı: ayar dosyası değiştirilmedi.")
        }
        installed = ClaudeHookSettingsInstaller.isInstalled(settingsURL: settingsURL)
    }

    private func disconnect() {
        do {
            let outcome = try ClaudeHookSettingsInstaller.remove(settingsURL: settingsURL)
            message = outcome.backupURL.map { L10n.tr("Yedek: \($0.lastPathComponent)") }
        } catch {
            message = L10n.tr("Kaldırılamadı: ayar dosyası değiştirilmedi.")
        }
        installed = ClaudeHookSettingsInstaller.isInstalled(settingsURL: settingsURL)
    }
}
