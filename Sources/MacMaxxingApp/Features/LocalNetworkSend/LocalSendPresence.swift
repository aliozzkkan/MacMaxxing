import Foundation
import Network

/// Keeps this Mac visible to other LocalSend devices while receiving is on: announces it on the multicast group
/// and answers every `announce: true` from a peer with an `announce: false` packet (the protocol's fallback for
/// peers that cannot reach our `/register` endpoint). Runs only while the receiver runs.
final class LocalSendPresence: @unchecked Sendable {
    static let reannounceInterval: TimeInterval = 30
    static let replyCooldown: TimeInterval = 2

    private let queue = DispatchQueue(label: "io.appnor.macmaxxing.localsend-presence")
    private let ownInfo: @Sendable () -> LocalSendPeerInfo
    private var group: NWConnectionGroup?
    private var timer: DispatchSourceTimer?
    private var lastReply: [String: Date] = [:]

    init(ownInfo: @escaping @Sendable () -> LocalSendPeerInfo) { self.ownInfo = ownInfo }

    func start() {
        queue.async { [self] in
            teardown()
            guard let port = NWEndpoint.Port(rawValue: UInt16(LocalSendProtocol.defaultPort)),
                  let multicast = try? NWMulticastGroup(for: [
                      .hostPort(host: NWEndpoint.Host(LocalSendProtocol.multicastAddress), port: port)
                  ]) else { return }
            let parameters = NWParameters.udp
            parameters.allowLocalEndpointReuse = true
            let group = NWConnectionGroup(with: multicast, using: parameters)
            group.setReceiveHandler(maximumMessageSize: 65_535, rejectOversizedMessages: true) { [weak self] _, content, _ in
                guard let self, let content else { return }
                self.queue.async { self.handle(content) }
            }
            group.stateUpdateHandler = { [weak self] state in
                guard case .ready = state, let self else { return }
                self.queue.async { self.announce(announce: true) }
            }
            self.group = group
            group.start(queue: queue)
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now() + Self.reannounceInterval, repeating: Self.reannounceInterval)
            timer.setEventHandler { [weak self] in self?.announce(announce: true) }
            timer.resume()
            self.timer = timer
        }
    }

    func stop() { queue.async { [self] in teardown() } }

    private func teardown() {
        timer?.cancel()
        timer = nil
        group?.cancel()
        group = nil
        lastReply = [:]
    }

    private func announce(announce: Bool) {
        guard let group, let data = LocalSendAnnouncementCodec.encode(ownInfo().withAnnounce(announce)) else { return }
        group.send(content: data) { _ in }
    }

    private func handle(_ data: Data) {
        let own = ownInfo()
        guard let peer = LocalSendAnnouncementCodec.decode(data), peer.announce == true,
              peer.fingerprint != own.fingerprint, peer.isSupported else { return }
        let now = Date()
        if let last = lastReply[peer.fingerprint], now.timeIntervalSince(last) < Self.replyCooldown { return }
        lastReply[peer.fingerprint] = now
        announce(announce: false)
    }
}
