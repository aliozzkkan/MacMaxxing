import MacMaxxingCore
import Combine
import Foundation

enum LocalSendFlowPhase: Equatable {
    case picking
    case preparing
    case sending
    case finished
    case failed(LocalSendTransferError)
    case cancelled

    var isRunning: Bool { self == .preparing || self == .sending }
}

/// State of one "send to a device" window: first the picker, then the progress view.
@MainActor
final class LocalSendFlowModel: ObservableObject {
    @Published private(set) var devices: [LocalSendDevice] = []
    @Published private(set) var discoveryState: LocalSendDiscoveryState = .idle
    @Published var search = ""
    @Published var selectedID: String?
    @Published private(set) var phase: LocalSendFlowPhase = .picking
    @Published private(set) var files: [LocalSendFileProgress] = []
    @Published private(set) var targetName = ""

    let sources: [URL]
    let ownInfo: LocalSendPeerInfo
    var onClose: () -> Void = {}

    private let discovery: any LocalSendDiscovering
    private let requestPIN: @MainActor () async -> String?
    private let makeClient: (LocalSendDevice) -> LocalSendClient
    private var task: Task<Void, Never>?

    init(sources: [URL], ownInfo: LocalSendPeerInfo, discovery: any LocalSendDiscovering,
         requestPIN: @escaping @MainActor () async -> String?,
         makeClient: @escaping (LocalSendDevice) -> LocalSendClient = {
             LocalSendClient(endpoint: $0.endpoint, expectedFingerprint: $0.info.fingerprint)
         }) {
        self.sources = sources
        self.ownInfo = ownInfo
        self.discovery = discovery
        self.requestPIN = requestPIN
        self.makeClient = makeClient
    }

    // MARK: Picker

    var visibleDevices: [LocalSendDevice] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return devices }
        return devices.filter {
            $0.info.alias.localizedCaseInsensitiveContains(query)
                || ($0.info.deviceModel?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    var selectedDevice: LocalSendDevice? { devices.first { $0.id == selectedID } }
    var canSend: Bool { phase == .picking && selectedDevice != nil && !sources.isEmpty }

    var summary: String {
        let count = sources.count
        let total = sources.reduce(Int64(0)) { $0 + Self.size(of: $1) }
        let size = ByteCountFormatter.string(fromByteCount: total, countStyle: .file)
        return count == 1
            ? "\(sources[0].lastPathComponent) · \(size)"
            : L10n.tr("\(count) öğe · \(size)")
    }

    private static func size(of url: URL) -> Int64 {
        let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isDirectoryKey])
        guard values?.isDirectory != true else { return 0 }
        return Int64(values?.fileSize ?? 0)
    }

    func startDiscovery() {
        discoveryState = .searching
        discovery.start { [weak self] snapshot in
            Task { @MainActor [weak self] in self?.apply(snapshot) }
        }
    }

    func stopDiscovery() { discovery.stop() }

    func apply(_ snapshot: LocalSendDiscoverySnapshot) {
        guard phase == .picking else { return }
        devices = snapshot.devices
        discoveryState = snapshot.state
        if let selectedID, !snapshot.devices.contains(where: { $0.id == selectedID }) { self.selectedID = nil }
    }

    /// Preview and test hook.
    func setDevicesForPreview(_ devices: [LocalSendDevice], state: LocalSendDiscoveryState = .searching) {
        apply(LocalSendDiscoverySnapshot(devices: devices, state: state))
    }

    /// Preview and test hook for the progress view.
    func setProgressForPreview(phase: LocalSendFlowPhase, files: [LocalSendFileProgress], target: String) {
        self.phase = phase
        self.files = files
        self.targetName = target
    }

    // MARK: Transfer

    func send() {
        guard canSend, let device = selectedDevice else { return }
        stopDiscovery()
        targetName = device.info.alias
        phase = .preparing
        files = sources.map { LocalSendFileProgress(id: $0.path, name: $0.lastPathComponent, size: 0) }
        let sources = self.sources
        let ownInfo = self.ownInfo
        let client = makeClient(device)
        let pin = requestPIN
        let relay: @Sendable (LocalSendUpdate) -> Void = { [weak self] update in
            Task { @MainActor in self?.apply(update) }
        }
        task = Task { [weak self] in
            var archives: [URL] = []
            defer { client.invalidate() }
            do {
                let prepared = try await LocalSendSourcePreparer.prepare(sources)
                archives = prepared.temporaryArchives
                self?.files = prepared.files.map { LocalSendFileProgress(id: $0.id, name: $0.name, size: $0.size) }
                self?.phase = .sending
                let engine = LocalSendTransferEngine(client: client, senderInfo: ownInfo, requestPIN: { await pin() })
                try await engine.run(files: prepared.files, onUpdate: relay)
                LocalSendSourcePreparer.discard(archives)
                // Let queued progress updates land before judging the result.
                await Task.yield()
                self?.finish()
            } catch {
                LocalSendSourcePreparer.discard(archives)
                let mapped = (error as? LocalSendTransferError) ?? .networkLost
                self?.phase = mapped == .cancelled ? .cancelled : .failed(mapped)
            }
        }
    }

    func apply(_ update: LocalSendUpdate) {
        LocalSendProgressMath.apply(update, to: &files)
    }

    private func finish() {
        let active = files.filter { $0.status != .skipped }
        phase = active.isEmpty ? .failed(.rejected) : .finished
    }

    func cancelTransfer() {
        task?.cancel()
    }

    /// From a failure or cancellation back to the device list.
    func backToPicker() {
        guard !phase.isRunning else { return }
        task = nil
        files = []
        phase = .picking
        startDiscovery()
    }

    func shutdown() {
        discovery.stop()
        task?.cancel()
    }

    var totalFraction: Double { LocalSendProgressMath.fraction(files) }
    var totalSentBytes: Int64 { LocalSendProgressMath.sentBytes(files) }
    var totalBytes: Int64 { LocalSendProgressMath.totalBytes(files) }
}
