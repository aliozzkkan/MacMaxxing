import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// What the capability needs from the media machinery (the live one is
/// `LiveMediaNowPlayingService`, which wraps `SystemNowPlayingReader`,
/// `SystemMediaControlService` and the host's optimistic transport handling).
@MainActor
protocol MediaNowPlayingServing: AnyObject {
    /// A fresh system reading.
    func read() async -> NowPlayingSnapshot?
    func togglePlayPause()
    func next()
    func previous()
    /// A relative jump in seconds (negative goes back).
    func skip(seconds: Double)
    func seek(to position: Double)
    func open(_ url: URL)
}

enum MediaNowPlayingCapabilityError: Error, Equatable, LocalizedError {
    case invalidArguments(String)

    var errorDescription: String? {
        switch self {
        case .invalidArguments(let message): return message
        }
    }
}

/// `media.nowPlaying` — what is playing and its transport controls, for packages and the
/// persistent player.
///
/// The persistent player holds the capability as host feature `"persistentPlayer"` while
/// `keepsMediaPlayerVisible`, so it keeps being fed without any widget. The capability is not
/// dashboard-only: it reads for widget instances whether or not the dashboard is open.
///
/// Progress is never pushed per second: `snapshot()` carries `{elapsed, rate, at}` and the host
/// advances `elapsed`/`scrubber` itself. The `changed` event fires only when the track, the play
/// state or the position (a seek) changed.
///
/// Methods:
/// - `snapshot()` → `{state: "playing"|"paused"|"idle", title, artist, album, appName, bundleID,
///   artwork: handle?, elapsed, duration, rate, at, sourceURL?, queue: [{title, artist}]}`
/// - `playPause()`, `next()`, `previous()`, `skip({seconds: -15|15})`, `seek({position})`,
///   `openSource()` → `null`; all of them only run while a user action is handled.
@MainActor
final class MediaNowPlayingCapability: WidgetCapability {
    nonisolated static let name = "media.nowPlaying"
    /// Paketlere giden sıra uzunluğu sözleşmesi; ada daha uzun listeyi kendi gösterir.
    nonisolated static let widgetQueueLimit = 3
    nonisolated static let version = 1
    nonisolated static let permission: WidgetPackageCapability? = .mediaControl
    nonisolated static let userActionMethods: Set<String> = ["playPause", "next", "previous", "skip", "seek", "openSource"]

    private final class EventBox: @unchecked Sendable {
        private let lock = NSLock()
        private var sink: (any WidgetCapabilityEventSink)?
        func set(_ value: any WidgetCapabilityEventSink) { lock.withLock { sink = value } }
        func emit(_ payload: JSONValue) {
            let current = lock.withLock { sink }
            current?.emit(MediaNowPlayingCapability.name, event: "changed", payload: payload)
        }
    }

    private let service: any MediaNowPlayingServing
    private let content: WidgetContentStore
    private let pollInterval: Duration
    private let idlePollInterval: Duration
    private var lastActiveAt: Date?
    private let clock: @Sendable () -> Date
    private let events = EventBox()
    private var pollTask: Task<Void, Never>?
    private var latest: NowPlayingSnapshot?
    private var latestAt = Date.distantPast
    private var signature = ""
    private var artworkHandle: String?
    /// Called on the main actor with every reading the capability made (the host mirrors it).
    var onReading: (@MainActor (NowPlayingSnapshot?) -> Void)?

    init(
        service: any MediaNowPlayingServing,
        content: WidgetContentStore,
        pollInterval: Duration = .seconds(5),
        idlePollInterval: Duration = .seconds(45),
        clock: @escaping @Sendable () -> Date = Date.init
    ) {
        self.service = service
        self.content = content
        self.pollInterval = pollInterval
        self.idlePollInterval = idlePollInterval
        self.clock = clock
    }

    var isPolling: Bool { pollTask != nil }

    /// The newest reading, for the host's native official detail (typed, host-side only: scripts
    /// keep using `snapshot`). Nil before the first reading.
    var latestSnapshot: NowPlayingSnapshot? { latest }

    nonisolated func attach(events sink: any WidgetCapabilityEventSink) {
        events.set(sink)
    }

    func start() async {
        guard pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let reading = await self.service.read()
                guard !Task.isCancelled else { return }
                self.onReading?(reading)
                self.ingest(reading)
                try? await SharedNowPlayingProvider.shared.sleepUntilChange(
                    for: self.nextPollInterval(after: reading),
                    tolerance: .seconds(1)
                )
            }
        }
    }

    /// Normal interval while media plays/pauses or did within the last minute; idle back-off otherwise.
    func nextPollInterval(after reading: NowPlayingSnapshot?) -> Duration {
        let now = clock()
        if let reading, reading.state == .playing || reading.state == .paused {
            lastActiveAt = now
            return pollInterval
        }
        if let lastActiveAt, now.timeIntervalSince(lastActiveAt) < 60 { return pollInterval }
        return idlePollInterval
    }

    func stop() async {
        lastActiveAt = nil
        pollTask?.cancel()
        pollTask = nil
    }

    /// A new reading, from the capability's own poll or from the host (optimistic transport
    /// updates). Fires `changed` when the track, the state or the position (a seek) changed.
    func ingest(_ snapshot: NowPlayingSnapshot?) {
        let now = clock()
        let next = Self.signature(of: snapshot)
        var changed = next != signature
        if !changed, let previous = latest, let current = snapshot, previous.state == .playing {
            let expected = (previous.elapsedTime ?? 0) + now.timeIntervalSince(latestAt)
            changed = abs((current.elapsedTime ?? 0) - expected) > 3
        }
        if signature != next, Self.trackSignature(of: latest) != Self.trackSignature(of: snapshot) {
            content.revoke(owner: .capability(Self.name))
            artworkHandle = nil
        }
        latest = snapshot
        latestAt = now
        signature = next
        if changed { events.emit(.object(["state": .string(Self.state(of: snapshot))])) }
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "snapshot":
            if latest == nil, pollTask != nil {
                let reading = await service.read()
                onReading?(reading)
                ingest(reading)
            }
            return snapshotValue()
        case "playPause":
            service.togglePlayPause()
            return .null
        case "next":
            service.next()
            return .null
        case "previous":
            service.previous()
            return .null
        case "skip":
            guard let seconds = arguments["seconds"]?.doubleValue, seconds == -15 || seconds == 15 else {
                throw MediaNowPlayingCapabilityError.invalidArguments("skip needs {seconds: -15 | 15}")
            }
            service.skip(seconds: seconds)
            return .null
        case "seek":
            guard let position = arguments["position"]?.doubleValue, position.isFinite, position >= 0 else {
                throw MediaNowPlayingCapabilityError.invalidArguments("seek needs {position: seconds >= 0}")
            }
            service.seek(to: position)
            return .null
        case "openSource":
            if let url = latest?.sourceURL { service.open(url) }
            return .null
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    // MARK: Encoding

    private func snapshotValue() -> JSONValue {
        let snapshot = latest
        let state = Self.state(of: snapshot)
        var value: [String: JSONValue] = [
            "state": .string(state),
            "title": .string(snapshot?.title ?? ""),
            "artist": .string(snapshot?.artist ?? ""),
            "album": .string(snapshot?.albumTitle ?? ""),
            "appName": .string(snapshot?.appName ?? ""),
            "bundleID": .string(""),
            "elapsed": .number(max(snapshot?.elapsedTime ?? 0, 0)),
            "duration": .number(max(snapshot?.duration ?? 0, 0)),
            "rate": .number(state == "playing" ? 1 : 0),
            "at": .number(latestAt == .distantPast ? clock().timeIntervalSince1970 : latestAt.timeIntervalSince1970),
            "queue": .array((snapshot?.queueItems ?? []).prefix(Self.widgetQueueLimit).map { item in
                .object(["title": .string(item.title), "artist": .string(item.artist ?? "")])
            })
        ]
        if let url = snapshot?.sourceURL { value["sourceURL"] = .string(url.absoluteString) }
        if let handle = artwork(for: snapshot) { value["artwork"] = .string(handle) }
        return .object(value)
    }

    /// One handle per track, registered when first asked for and revoked when the track changes.
    private func artwork(for snapshot: NowPlayingSnapshot?) -> String? {
        if let artworkHandle { return artworkHandle }
        guard let data = snapshot?.artworkData, let image = NSImage(data: data) else { return nil }
        let handle = content.register(.image(image), owner: .capability(Self.name))
        artworkHandle = handle
        return handle
    }

    nonisolated static func state(of snapshot: NowPlayingSnapshot?) -> String {
        switch snapshot?.state {
        case .playing?: return "playing"
        case .paused?, .unknown?: return "paused"
        case .unavailable?, nil: return "idle"
        }
    }

    /// Identifies the track (artwork follows it).
    nonisolated private static func trackSignature(of snapshot: NowPlayingSnapshot?) -> String {
        guard let snapshot else { return "" }
        return [snapshot.title, snapshot.artist, snapshot.albumTitle, snapshot.appName, snapshot.sourceURL?.absoluteString]
            .map { $0 ?? "" }.joined(separator: "\u{1f}") + "\u{1f}\(snapshot.artworkData?.count ?? 0)"
    }

    /// Track, play state, duration and queue: what a package re-reads on `changed`.
    nonisolated private static func signature(of snapshot: NowPlayingSnapshot?) -> String {
        guard let snapshot else { return "idle" }
        let queue = snapshot.queueItems.prefix(widgetQueueLimit).map { "\($0.title)|\($0.artist ?? "")" }.joined(separator: ";")
        return state(of: snapshot) + "\u{1f}" + trackSignature(of: snapshot) + "\u{1f}\(snapshot.duration ?? 0)\u{1f}" + queue
    }
}

// MARK: - Live service

/// The real media machinery. The host passes closures for the transport so the optimistic
/// updates, browser permission help and logging stay where they are.
@MainActor
final class LiveMediaNowPlayingService: MediaNowPlayingServing {
    struct Hooks {
        var togglePlayPause: @MainActor () -> Void
        var command: @MainActor (SystemMediaControlService.Command) -> Void
        var skip: @MainActor (Double) -> Void
        var seek: @MainActor (Double) -> Void
    }

    private let hooks: Hooks

    init(hooks: Hooks) {
        self.hooks = hooks
    }

    func read() async -> NowPlayingSnapshot? {
        await Task.detached(priority: .utility) { SystemNowPlayingReader.read() }.value
    }

    func togglePlayPause() { hooks.togglePlayPause() }
    func next() { hooks.command(.next) }
    func previous() { hooks.command(.previous) }
    func skip(seconds: Double) { hooks.skip(seconds) }
    func seek(to position: Double) { hooks.seek(position) }
    func open(_ url: URL) { NSWorkspace.shared.open(url) }
}
