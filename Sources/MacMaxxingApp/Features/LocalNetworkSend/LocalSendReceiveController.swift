import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

// MARK: - Settings

/// Receive-side settings, stored next to the sender's alias under the feature's own keys. Everything is off by default.
struct LocalSendReceiveSettings: @unchecked Sendable {
    static let enabledKey = "receive.enabled"
    static let pinKey = "receive.pin"
    static let autoAcceptKey = "receive.autoAccept"
    static let trustedKey = "receive.trusted"
    static let maximumTrusted = 50

    let store: FeatureDefaults

    var isEnabled: Bool {
        get { store.bool(Self.enabledKey) }
        nonmutating set { store.set(newValue, for: Self.enabledKey) }
    }

    var pin: String? {
        get {
            let value = store.string(Self.pinKey)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return value.isEmpty ? nil : value
        }
        nonmutating set {
            let value = newValue?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            store.set(value.isEmpty ? nil : value, for: Self.pinKey)
        }
    }

    var autoAcceptKnown: Bool {
        get { store.bool(Self.autoAcceptKey) }
        nonmutating set { store.set(newValue, for: Self.autoAcceptKey) }
    }

    var trustedFingerprints: [String] { store.value(Self.trustedKey, as: [String].self) ?? [] }

    /// The fingerprint is only a string the sender claims and is broadcast on the LAN, so it proves nothing
    /// on its own: auto-accept is honoured only while a PIN is configured (the receiver checks it first).
    func isTrusted(_ fingerprint: String) -> Bool {
        pin != nil && autoAcceptKnown && trustedFingerprints.contains(LocalSendCertificatePolicy.normalized(fingerprint))
    }

    /// Senders the user accepted once are remembered; auto-accept only looks at them when its switch is on.
    func remember(_ fingerprint: String) {
        let normalized = LocalSendCertificatePolicy.normalized(fingerprint)
        guard !normalized.isEmpty else { return }
        var list = trustedFingerprints.filter { $0 != normalized }
        list.append(normalized)
        store.setValue(Array(list.suffix(Self.maximumTrusted)), for: Self.trustedKey)
    }

    func forgetAll() { store.remove(Self.trustedKey) }

    var alias: String {
        let stored = store.string("alias")?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return stored.isEmpty ? (Host.current().localizedName ?? ProcessInfo.processInfo.hostName) : stored
    }
}

// MARK: - Status

@MainActor
final class LocalSendReceiveStatus: ObservableObject {
    enum State: Equatable {
        case off
        case starting
        case running(port: Int)
        case failed(String)
    }

    static let shared = LocalSendReceiveStatus()
    @Published fileprivate(set) var state: State = .off
}

// MARK: - Controller

/// Runs the receiver while the setting is on: server, multicast presence, approval pill and progress pills.
@MainActor
final class LocalSendReceiveController {
    static let approvalPrefix = "localsend:"
    static let approvalActivityID = "localsend.receive.approval"
    static let progressActivityID = "localsend.receive.progress"
    static let approvalPriority = 62
    static let progressPriority = 30

    /// Decided by `AgentApprovalDecisionRouter` for ids that start with `approvalPrefix`.
    private let settings: LocalSendReceiveSettings
    private let context: FeatureContext
    private let status = LocalSendReceiveStatus.shared
    private var server: LocalSendReceiverServer?
    private var presence: LocalSendPresence?
    private var pending: [String: (answer: @Sendable (Bool) -> Void, transfer: LocalSendIncomingTransfer)] = [:]
    private var completionTask: Task<Void, Never>?
    private(set) var fingerprint: String?
    private var starting = false
    private var restartAttempts = 0
    private var runningSince: Date?
    private var restartTask: Task<Void, Never>?
    static let maximumRestartAttempts = 3
    private let portBox = PortBox()

    final class PortBox: @unchecked Sendable {
        private let lock = NSLock()
        private var value = LocalSendProtocol.defaultPort
        var port: Int {
            get { lock.lock(); defer { lock.unlock() }; return value }
            set { lock.lock(); value = newValue; lock.unlock() }
        }
    }

    init(settings: LocalSendReceiveSettings, context: FeatureContext) {
        self.settings = settings
        self.context = context
    }

    static func destinationDirectory() -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return base.appendingPathComponent("MacMaxxing", isDirectory: true)
            .appendingPathComponent("LocalSend Received", isDirectory: true)
    }

    /// Brings the server in line with the setting.
    func apply() {
        if settings.isEnabled { start() } else { stop() }
    }

    func start() {
        guard server == nil, !starting else { return }
        guard let identity = LocalSendIdentityStore.loadOrCreate() else {
            status.state = .failed(L10n.tr("Cihaz kimliği oluşturulamadı. Anahtar zinciri erişimini kontrol edin."))
            return
        }
        starting = true
        status.state = .starting
        let fingerprint = identity.fingerprint
        self.fingerprint = fingerprint
        let settings = self.settings
        let portBox = self.portBox
        let ownInfo: @Sendable () -> LocalSendPeerInfo = {
            LocalSendPeerInfo(alias: settings.alias, deviceModel: "Mac", deviceType: .desktop, fingerprint: fingerprint,
                              port: portBox.port, scheme: .https, download: false)
        }
        var configuration = LocalSendReceiverConfiguration(ownInfo: ownInfo, destinationDirectory: Self.destinationDirectory())
        configuration.pin = { settings.pin }
        configuration.isTrusted = { settings.isTrusted($0) }
        configuration.askApproval = { [weak self] transfer, answer in
            Task { @MainActor in
                if let self { self.presentApproval(transfer, answer: answer) } else { answer(false) }
            }
        }
        configuration.onEvent = { [weak self] event in Task { @MainActor in self?.handle(event) } }
        configuration.onFileStored = { [weak self] url in Task { @MainActor in self?.context.addFilesToShelf([url]) } }

        let server = LocalSendReceiverServer(engine: LocalSendReceiverEngine(configuration: configuration), identity: identity)
        server.onListenerFailure = { [weak self, weak server] reason in
            Task { @MainActor in
                guard let self, let server else { return }
                self.listenerFailed(server, reason: reason)
            }
        }
        self.server = server
        AgentApprovalDecisionRouter.localSendHandler = { [weak self] id, allow in self?.decide(id: id, allow: allow) }
        Task { @MainActor [weak self] in
            do {
                let port = try await server.start(preferredPort: LocalSendProtocol.defaultPort)
                guard let self, self.server === server else { server.stop(); return }
                self.starting = false
                portBox.port = port
                self.status.state = .running(port: port)
                self.runningSince = Date()
                let presence = LocalSendPresence(ownInfo: ownInfo)
                presence.start()
                self.presence = presence
            } catch {
                guard let self, self.server === server else { return }
                self.starting = false
                self.server = nil
                self.status.state = .failed(L10n.tr("Alma başlatılamadı: \(error.localizedDescription)"))
            }
        }
    }

    /// The listener died after it was ready: stop presence and try again a few times with a growing delay.
    private func listenerFailed(_ failed: LocalSendReceiverServer, reason: String) {
        guard server === failed else { return }
        if let runningSince, Date().timeIntervalSince(runningSince) > 60 { restartAttempts = 0 }
        runningSince = nil
        presence?.stop()
        presence = nil
        failed.stop()
        server = nil
        starting = false
        restartAttempts += 1
        guard restartAttempts <= Self.maximumRestartAttempts else {
            status.state = .failed(L10n.tr("Alma başlatılamadı: \(reason)"))
            return
        }
        status.state = .starting
        let delay = UInt64(restartAttempts) * 2_000_000_000
        restartTask?.cancel()
        restartTask = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: delay)
            guard !Task.isCancelled, let self, self.settings.isEnabled, self.server == nil else { return }
            self.start()
        }
    }

    func stop() {
        starting = false
        restartAttempts = 0
        runningSince = nil
        restartTask?.cancel()
        restartTask = nil
        presence?.stop()
        presence = nil
        server?.stop()
        server = nil
        fingerprint = nil
        pending.removeAll()
        completionTask?.cancel()
        AgentApprovalDecisionRouter.localSendHandler = nil
        context.liveActivities.end(id: Self.approvalActivityID)
        context.liveActivities.end(id: Self.progressActivityID)
        status.state = .off
    }

    // MARK: Approval

    private func presentApproval(_ transfer: LocalSendIncomingTransfer, answer: @escaping @Sendable (Bool) -> Void) {
        // Onay hapı görünemiyorsa (canlı aktiviteler ya da İndirmeler kapalı) gönderen 30 sn boşuna
        // beklemesin: istek hemen reddedilir.
        guard context.liveActivities.isActive(Self.approvalKind) else {
            answer(false)
            return
        }
        pending[transfer.id] = (answer, transfer)
        context.liveActivities.post(Self.approvalActivity(for: transfer, expires: Date().addingTimeInterval(30)))
    }

    private func decide(id: String, allow: Bool) {
        guard id.hasPrefix(Self.approvalPrefix) else { return }
        let transferID = String(id.dropFirst(Self.approvalPrefix.count))
        guard let item = pending.removeValue(forKey: transferID) else { return }
        if allow { settings.remember(item.transfer.sender.fingerprint) }
        context.liveActivities.end(id: Self.approvalActivityID)
        item.answer(allow)
    }

    /// Gelen dosya onayı, alım ilerlemesi gibi "İndirmeler" türündedir; AI ajanları anahtarına bağlı değildir.
    static let approvalKind: LiveActivityKind = .downloads

    static func approvalActivity(for transfer: LocalSendIncomingTransfer, expires: Date) -> LiveActivity {
        let alias = transfer.sender.alias
        let count = transfer.files.count
        let message = L10n.tr("\(alias) \(count) dosya göndermek istiyor")
        return LiveActivity(
            id: approvalActivityID,
            kind: approvalKind,
            priority: approvalPriority,
            leading: .symbol("arrow.down.circle.fill"),
            trailing: .twoLine(alias, L10n.tr("\(count) dosya")),
            tint: .blue,
            accessibilityLabel: message,
            expiresAt: expires,
            detailLines: transfer.files.prefix(AgentActivityPolicy.maximumCardLines).map(\.fileName),
            agentDetail: AgentCardDetail(
                providerName: alias,
                approval: AgentApprovalPrompt(id: approvalPrefix + transfer.id, tool: L10n.tr("Dosya alımı"),
                                              target: L10n.tr("\(count) dosya"), queued: 0)
            )
        )
    }

    // MARK: Progress

    private func handle(_ event: LocalSendReceiverEvent) {
        switch event {
        case .approvalClosed(let id):
            pending[id] = nil
            context.liveActivities.end(id: Self.approvalActivityID)
        case .progress(let received, let total, _, let count):
            completionTask?.cancel()
            let fraction = total > 0 ? min(1, Double(received) / Double(total)) : 0
            context.liveActivities.post(Self.progressActivity(fraction: fraction, fileCount: count))
        case .finished(let count):
            showCompletion(count: count)
        case .ended(let received):
            context.liveActivities.end(id: Self.progressActivityID)
            if received > 0 { showCompletion(count: received) }
        }
    }

    static func progressActivity(fraction: Double, fileCount: Int) -> LiveActivity {
        let percent = Int((fraction * 100).rounded())
        return LiveActivity(
            id: progressActivityID, kind: .downloads, priority: progressPriority,
            leading: .symbol("arrow.down.circle"),
            trailing: .ring(progress: fraction, label: "\(percent)%"),
            tint: .blue,
            accessibilityLabel: L10n.tr("Yerel ağdan \(fileCount) dosya alınıyor, yüzde \(percent)"),
            expiresAt: nil)
    }

    static func completionActivity(count: Int, expires: Date) -> LiveActivity {
        LiveActivity(
            id: progressActivityID, kind: .downloads, priority: progressPriority,
            leading: .symbol("checkmark.circle.fill"),
            trailing: .twoLine(L10n.tr("Alındı"), L10n.tr("\(count) dosya")),
            tint: .green,
            accessibilityLabel: L10n.tr("\(count) dosya rafa alındı"),
            expiresAt: expires)
    }

    private func showCompletion(count: Int) {
        context.liveActivities.post(Self.completionActivity(count: count, expires: Date().addingTimeInterval(6)))
    }
}
