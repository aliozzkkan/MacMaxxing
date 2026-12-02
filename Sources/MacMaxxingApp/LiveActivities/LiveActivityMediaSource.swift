import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Çalan medya: kapak + dalga formu. Panel kapalıyken paket yetenekleri çalışmadığından
/// sistem okuyucusunu doğrudan seyrek yoklar; duraklatınca 5 sn daha kalır.
@MainActor
final class LiveActivityMediaSource: LiveActivitySource {
    static let activityID = "media.nowPlaying"
    static let pauseLinger: TimeInterval = 5

    private let center: LiveActivityCenter
    private let read: @Sendable () -> NowPlayingSnapshot?
    private let pollInterval: Duration
    private let idlePollInterval: Duration
    private var lastActiveAt: Date?
    private var task: Task<Void, Never>?
    private var pausedSince: Date?
    private var artworkKey: String?
    private var artwork: (image: NSImage, tint: Color?)?

    init(
        center: LiveActivityCenter,
        pollInterval: Duration = .seconds(4),
        idlePollInterval: Duration = .seconds(45),
        read: @escaping @Sendable () -> NowPlayingSnapshot? = { SystemNowPlayingReader.read() }
    ) {
        self.center = center
        self.pollInterval = pollInterval
        self.idlePollInterval = idlePollInterval
        self.read = read
    }

    func start() {
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let reader = self.read
                let snapshot = await Task.detached(priority: .utility) { reader() }.value
                guard !Task.isCancelled else { return }
                let now = Date()
                self.ingest(snapshot, now: now)
                try? await SharedNowPlayingProvider.shared.sleepUntilChange(
                    for: self.nextInterval(after: snapshot, now: now),
                    tolerance: .seconds(1)
                )
            }
        }
    }

    static let idleThreshold: TimeInterval = 60

    /// Keeps the normal interval while media plays or was active in the last minute; otherwise backs off.
    func nextInterval(after snapshot: NowPlayingSnapshot?, now: Date) -> Duration {
        if let snapshot, snapshot.state == .playing || snapshot.state == .paused {
            lastActiveAt = now
            return pollInterval
        }
        if let lastActiveAt, now.timeIntervalSince(lastActiveAt) < Self.idleThreshold {
            return pollInterval
        }
        return idlePollInterval
    }

    func stop() {
        lastActiveAt = nil
        task?.cancel()
        task = nil
        pausedSince = nil
        artworkKey = nil
        artwork = nil
        center.end(id: Self.activityID)
    }

    func ingest(_ snapshot: NowPlayingSnapshot?, now: Date) {
        guard let snapshot, snapshot.state == .playing || snapshot.state == .paused else {
            pausedSince = nil
            center.end(id: Self.activityID)
            return
        }
        if snapshot.state == .playing {
            pausedSince = nil
        } else if pausedSince == nil {
            pausedSince = now
        }
        if let pausedSince, now.timeIntervalSince(pausedSince) >= Self.pauseLinger {
            center.end(id: Self.activityID)
            return
        }
        let resolved = resolveArtwork(snapshot)
        center.post(Self.activity(
            for: snapshot,
            artwork: resolved?.image,
            tint: resolved?.tint,
            expiresAt: pausedSince.map { $0.addingTimeInterval(Self.pauseLinger) }
        ))
    }

    static func activity(
        for snapshot: NowPlayingSnapshot,
        artwork: NSImage?,
        tint: Color?,
        expiresAt: Date?
    ) -> LiveActivity {
        let title = snapshot.title ?? snapshot.appName ?? L10n.tr("Çalan medya")
        let label = [title, snapshot.artist].compactMap { $0 }.joined(separator: " - ")
        return LiveActivity(
            id: activityID,
            kind: .media,
            priority: 20,
            leading: artwork.map { .image($0) } ?? .symbol("music.note"),
            trailing: .waveform(isPlaying: snapshot.state == .playing),
            tint: tint ?? .white,
            accessibilityLabel: label,
            expiresAt: expiresAt
        )
    }

    /// Kapak görüntüsünü ve vurgu rengini parça başına bir kez çözer.
    private func resolveArtwork(_ snapshot: NowPlayingSnapshot) -> (image: NSImage, tint: Color?)? {
        let key = "\(snapshot.title ?? "")|\(snapshot.artist ?? "")|\(snapshot.artworkData?.count ?? 0)"
        if key == artworkKey { return artwork }
        artworkKey = key
        guard let data = snapshot.artworkData, let image = NSImage(data: data) else {
            artwork = nil
            return nil
        }
        let tint = ComponentKitArtworkAccent.color(for: image, handle: key)
        artwork = (image, tint)
        return artwork
    }
}
