import MacMaxxingCore
import Foundation
import Network

// MARK: - Devices

struct LocalSendDevice: Identifiable, Equatable, Sendable {
    var info: LocalSendPeerInfo
    var host: String
    var lastSeen: Date

    var id: String { info.fingerprint }
    var deviceType: LocalSendDeviceType { info.deviceType ?? .desktop }
    var endpoint: LocalSendEndpoint { LocalSendEndpoint(scheme: info.scheme, host: host, port: info.port) }
}

/// Pure bookkeeping of the devices seen on the network. Times are passed in so tests can inject a clock.
struct LocalSendDeviceRegistry: Equatable, Sendable {
    /// Receivers answer our announcements only, so a device that stayed silent for several announce rounds is gone.
    static let staleAfter: TimeInterval = 20

    let ownFingerprint: String
    private(set) var devices: [LocalSendDevice] = []

    init(ownFingerprint: String) { self.ownFingerprint = ownFingerprint }

    /// Returns true when the visible list changed.
    @discardableResult
    mutating func receive(_ info: LocalSendPeerInfo, host: String, at now: Date) -> Bool {
        guard info.fingerprint != ownFingerprint, info.isSupported,
              !info.alias.trimmingCharacters(in: .whitespaces).isEmpty, !host.isEmpty else { return false }
        let device = LocalSendDevice(info: info, host: host, lastSeen: now)
        if let index = devices.firstIndex(where: { $0.id == device.id }) {
            let before = devices[index]
            devices[index] = device
            // lastSeen alone is not a visible change.
            return before.info != device.info || before.host != device.host
        }
        devices.append(device)
        devices.sort { $0.info.alias.localizedCaseInsensitiveCompare($1.info.alias) == .orderedAscending }
        return true
    }

    @discardableResult
    mutating func prune(at now: Date) -> Bool {
        let before = devices.count
        devices.removeAll { now.timeIntervalSince($0.lastSeen) > Self.staleAfter }
        return devices.count != before
    }
}

// MARK: - Announcements

enum LocalSendAnnouncementCodec {
    static func decode(_ data: Data) -> LocalSendPeerInfo? {
        try? JSONDecoder().decode(LocalSendPeerInfo.self, from: data)
    }

    static func encode(_ info: LocalSendPeerInfo) -> Data? {
        try? JSONEncoder().encode(info)
    }

    /// Our own device info for announcements and for the `info` part of `prepare-upload`.
    static func ownInfo(alias: String, fingerprint: String) -> LocalSendPeerInfo {
        LocalSendPeerInfo(alias: alias, deviceModel: "Mac", deviceType: .desktop, fingerprint: fingerprint,
                          port: LocalSendProtocol.defaultPort, scheme: .http, download: false)
    }

    static func randomFingerprint() -> String {
        (0..<32).map { _ in String(format: "%02x", UInt8.random(in: 0...255)) }.joined()
    }
}

// MARK: - State

enum LocalSendDiscoveryState: Equatable, Sendable {
    case idle
    case searching
    case permissionDenied
    case failed(String)

    /// The system reports a denied Local Network permission as a policy error or as "no route to host".
    static func state(for error: NWError) -> LocalSendDiscoveryState {
        switch error {
        case .dns(let code) where code == -65570:
            return .permissionDenied
        case .posix(let code) where code == .EPERM || code == .EACCES || code == .EHOSTUNREACH:
            return .permissionDenied
        default:
            return .failed(error.localizedDescription)
        }
    }
}

struct LocalSendDiscoverySnapshot: Equatable, Sendable {
    var devices: [LocalSendDevice]
    var state: LocalSendDiscoveryState
}

protocol LocalSendDiscovering: AnyObject {
    func start(onUpdate: @escaping @Sendable (LocalSendDiscoverySnapshot) -> Void)
    func stop()
}

// MARK: - Multicast discovery

/// Announces this Mac on the LocalSend multicast group and collects the answers. Runs only between
/// `start` and `stop`; the picker window owns that window of time. No server is started: receivers that
/// cannot reach one answer with a UDP `announce: false` packet instead.
final class LocalSendDiscovery: LocalSendDiscovering, @unchecked Sendable {
    static let announceInterval: TimeInterval = 4

    private let queue = DispatchQueue(label: "io.appnor.macmaxxing.localsend-discovery")
    private let ownInfo: LocalSendPeerInfo
    private let clock: @Sendable () -> Date
    private var registry: LocalSendDeviceRegistry
    private var group: NWConnectionGroup?
    private var timer: DispatchSourceTimer?
    private var state: LocalSendDiscoveryState = .idle
    private var onUpdate: (@Sendable (LocalSendDiscoverySnapshot) -> Void)?

    init(ownInfo: LocalSendPeerInfo, clock: @escaping @Sendable () -> Date = { Date() }) {
        self.ownInfo = ownInfo
        self.clock = clock
        self.registry = LocalSendDeviceRegistry(ownFingerprint: ownInfo.fingerprint)
    }

    func start(onUpdate: @escaping @Sendable (LocalSendDiscoverySnapshot) -> Void) {
        queue.async { [self] in
            teardown()
            self.onUpdate = onUpdate
            registry = LocalSendDeviceRegistry(ownFingerprint: ownInfo.fingerprint)
            do {
                let endpoint = NWEndpoint.hostPort(host: NWEndpoint.Host(LocalSendProtocol.multicastAddress),
                                                   port: NWEndpoint.Port(rawValue: UInt16(LocalSendProtocol.defaultPort))!)
                let multicast = try NWMulticastGroup(for: [endpoint])
                let parameters = NWParameters.udp
                parameters.allowLocalEndpointReuse = true
                let group = NWConnectionGroup(with: multicast, using: parameters)
                group.setReceiveHandler(maximumMessageSize: 65_535, rejectOversizedMessages: true) { [weak self] message, content, _ in
                    guard let self, let content else { return }
                    self.queue.async { self.handle(content, from: message.remoteEndpoint) }
                }
                group.stateUpdateHandler = { [weak self] newState in
                    guard let owner = self else { return }
                    owner.queue.async { owner.groupStateChanged(newState) }
                }
                self.group = group
                state = .searching
                publish()
                group.start(queue: queue)
                startTimer()
            } catch {
                state = LocalSendDiscoveryState.state(for: (error as? NWError) ?? .posix(.EIO))
                publish()
            }
        }
    }

    func stop() {
        queue.async { [self] in
            teardown()
            onUpdate = nil
        }
    }

    // MARK: Queue-confined

    private func teardown() {
        timer?.cancel()
        timer = nil
        group?.cancel()
        group = nil
        state = .idle
    }

    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 0.4, repeating: Self.announceInterval)
        timer.setEventHandler { [weak self] in
            guard let self else { return }
            self.announce()
            if self.registry.prune(at: self.clock()) { self.publish() }
        }
        timer.resume()
        self.timer = timer
    }

    private func announce() {
        guard let group, let data = LocalSendAnnouncementCodec.encode(ownInfo.withAnnounce(true)) else { return }
        group.send(content: data) { [weak self] error in
            guard let error, let owner = self else { return }
            owner.queue.async {
                guard owner.group != nil else { return }
                owner.state = LocalSendDiscoveryState.state(for: error)
                owner.publish()
            }
        }
    }

    private func groupStateChanged(_ newState: NWConnectionGroup.State) {
        guard group != nil else { return }
        switch newState {
        case .ready:
            if state != .searching { state = .searching; publish() }
        case .waiting(let error), .failed(let error):
            state = LocalSendDiscoveryState.state(for: error)
            publish()
        default:
            break
        }
    }

    private func handle(_ data: Data, from endpoint: NWEndpoint?) {
        guard let info = LocalSendAnnouncementCodec.decode(data), let host = Self.ipv4Host(of: endpoint) else { return }
        if state != .searching { state = .searching }
        if registry.receive(info, host: host, at: clock()) { publish() }
    }

    private func publish() {
        onUpdate?(LocalSendDiscoverySnapshot(devices: registry.devices, state: state))
    }

    /// Only IPv4 senders are used: link-local IPv6 addresses would need a scope in the URL.
    static func ipv4Host(of endpoint: NWEndpoint?) -> String? {
        guard case .hostPort(let host, _)? = endpoint, case .ipv4(let address) = host else { return nil }
        return "\(address)".split(separator: "%").first.map(String.init)
    }
}
