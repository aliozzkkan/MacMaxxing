import Foundation

public enum SystemNowPlayingParser {
    public static func snapshot(info: [String: Any], appName: String?) -> NowPlayingSnapshot? {
        let title = cleanedString(info["kMRMediaRemoteNowPlayingInfoTitle"])
        let artist = cleanedString(info["kMRMediaRemoteNowPlayingInfoArtist"])
        let cleanedAppName = cleanedString(appName)
        let elapsedTime = nonnegativeTime(info["kMRMediaRemoteNowPlayingInfoElapsedTime"])
        let duration = positiveTime(info["kMRMediaRemoteNowPlayingInfoDuration"])
        let playbackRate = numericValue(info["kMRMediaRemoteNowPlayingInfoPlaybackRate"])
        let hasPlaybackEvidence = playbackRate != nil || (elapsedTime != nil && duration != nil)
        guard title != nil
                || artist != nil
                || (cleanedAppName != nil && hasPlaybackEvidence)
        else {
            return nil
        }

        return NowPlayingSnapshot(
            state: playbackState(from: playbackRate),
            title: title,
            artist: artist,
            appName: cleanedAppName,
            albumTitle: cleanedString(info["kMRMediaRemoteNowPlayingInfoAlbum"]),
            artworkData: info["kMRMediaRemoteNowPlayingInfoArtworkData"] as? Data,
            elapsedTime: elapsedTime,
            duration: duration
        )
    }

    private static func playbackState(from value: Any?) -> NowPlayingState {
        guard let rate = numericValue(value) else {
            return .unknown
        }

        return rate > 0 ? .playing : .paused
    }

    private static func numericValue(_ value: Any?) -> Double? {
        switch value {
        case let number as NSNumber:
            return number.doubleValue
        case let double as Double:
            return double
        case let int as Int:
            return Double(int)
        default:
            return nil
        }
    }

    private static func nonnegativeTime(_ value: Any?) -> TimeInterval? {
        guard let value = numericValue(value), value.isFinite, value >= 0 else {
            return nil
        }
        return value
    }

    private static func positiveTime(_ value: Any?) -> TimeInterval? {
        guard let value = numericValue(value), value.isFinite, value > 0 else {
            return nil
        }
        return value
    }

    private static func cleanedString(_ value: Any?) -> String? {
        guard let string = value as? String else {
            return nil
        }

        let cleaned = string.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned.isEmpty ? nil : cleaned
    }
}
