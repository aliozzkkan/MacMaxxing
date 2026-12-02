import Foundation
import MacMaxxingCore

/// `mediaremote-adapter stream --micros` çıktısını (satır başına bir JSON) birleştirip anlık
/// `NowPlayingSnapshot`'a çevirir. Geçen süre, akıştan gelen `elapsedTime` + `timestamp` + hızdan
/// yerel olarak ilerletilir; böylece sürekli yoklamaya gerek kalmaz.
struct NowPlayingStreamState {
    private var payload: [String: Any] = [:]
    private var artwork: Data?
    private var lastUpdate = Date.distantPast
    private(set) var hasReceivedData = false

    /// Bir akış satırını uygular. Durum (parça, oynatma, süre bilgisi) değiştiyse `true`.
    @discardableResult
    mutating func apply(line: Data, now: Date = Date()) -> Bool {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any],
              (object["type"] as? String) == "data",
              let incoming = object["payload"] as? [String: Any]
        else { return false }

        let before = signature
        let diff = (object["diff"] as? Bool) ?? false
        if !diff {
            payload.removeAll(keepingCapacity: true)
            artwork = nil
        }
        for (key, value) in incoming {
            if value is NSNull {
                payload.removeValue(forKey: key)
                if key == "artworkData" { artwork = nil }
            } else if key == "artworkData" {
                if let encoded = value as? String {
                    artwork = MediaRemoteAdapterClient.artworkData(from: encoded)
                }
            } else {
                payload[key] = value
            }
        }
        lastUpdate = now
        hasReceivedData = true
        return before != signature
    }

    var currentBundleIdentifier: String? {
        MediaRemoteAdapterClient.cleaned(payload["parentApplicationBundleIdentifier"] as? String)
            ?? MediaRemoteAdapterClient.cleaned(payload["bundleIdentifier"] as? String)
    }

    mutating func reset() {
        payload.removeAll()
        artwork = nil
        hasReceivedData = false
        lastUpdate = .distantPast
    }

    /// Değişim bildirimi için parmak izi: geçen süre ilerlemesi sayılmaz, ama konum atlaması
    /// (elapsedTimeMicros/timestamp değişimi) sayılır.
    private var signature: String {
        let keys = ["bundleIdentifier", "parentApplicationBundleIdentifier", "playing", "title", "artist",
                    "album", "durationMicros", "elapsedTimeMicros", "timestampEpochMicros", "playbackRate"]
        let parts = keys.map { key in payload[key].map { "\($0)" } ?? "-" }
        return parts.joined(separator: "|") + "|\(artwork?.count ?? 0)"
    }

    func snapshot(
        now: Date = Date(),
        appNameForBundleID: (String) -> String? = { _ in nil }
    ) -> NowPlayingSnapshot? {
        guard hasReceivedData else { return nil }
        let title = MediaRemoteAdapterClient.cleaned(payload["title"] as? String)
        let artist = MediaRemoteAdapterClient.cleaned(payload["artist"] as? String)
        guard title != nil || artist != nil else { return nil }

        let bundleID = MediaRemoteAdapterClient.cleaned(payload["parentApplicationBundleIdentifier"] as? String)
            ?? MediaRemoteAdapterClient.cleaned(payload["bundleIdentifier"] as? String)
        let rate = number("playbackRate")
        let state: NowPlayingState
        if let playing = payload["playing"] as? Bool {
            state = playing ? .playing : .paused
        } else if let rate {
            state = rate > 0 ? .playing : .paused
        } else {
            state = .unknown
        }

        let duration = number("durationMicros").map { $0 / 1_000_000 }
        var elapsed = number("elapsedTimeMicros").map { $0 / 1_000_000 }
        if let base = elapsed {
            if state == .playing {
                let reference = number("timestampEpochMicros").map { Date(timeIntervalSince1970: $0 / 1_000_000) }
                    ?? lastUpdate
                let advanced = max(0, now.timeIntervalSince(reference)) * max(rate ?? 1, 0)
                elapsed = base + advanced
            }
            if let duration, duration > 0, let value = elapsed { elapsed = min(value, duration) }
        }

        return NowPlayingSnapshot(
            state: state,
            title: title,
            artist: artist,
            appName: bundleID.flatMap(appNameForBundleID),
            albumTitle: MediaRemoteAdapterClient.cleaned(payload["album"] as? String),
            artworkData: artwork,
            elapsedTime: MediaRemoteAdapterClient.nonnegative(elapsed),
            duration: MediaRemoteAdapterClient.positive(duration)
        )
    }

    private func number(_ key: String) -> Double? {
        (payload[key] as? NSNumber)?.doubleValue
    }
}
