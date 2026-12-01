import Foundation

public enum BrowserMediaControl {
    public enum Action: Sendable {
        case play
        case pause
        case playPause
        case next
        case previous
        case skipBackward15
        case skipForward15
    }

    public static let activeMediaJavaScript = """
    (() => {
      const media = Array.from(document.querySelectorAll('video,audio'));
      const active = media.find(item => !item.paused && !item.ended)
        || media.find(item => item.paused && !item.ended && item.currentTime > 0);
      if (!active) return 'no-media';
      const state = active.paused ? 'paused' : 'playing';
      const metadata = navigator.mediaSession && navigator.mediaSession.metadata;
      const title = (metadata && metadata.title)
        || active.getAttribute('title')
        || active.getAttribute('aria-label')
        || document.title
        || '';
      const artist = (metadata && metadata.artist) || '';
      const album = (metadata && metadata.album) || '';
      const artwork = (metadata && Array.isArray(metadata.artwork) && metadata.artwork.length)
        ? (metadata.artwork[metadata.artwork.length - 1].src || '')
        : '';
      const elapsed = Number.isFinite(active.currentTime) ? active.currentTime : '';
      const duration = Number.isFinite(active.duration) ? active.duration : '';
      return [state, title, location.href || '', artist, album, artwork, elapsed, duration]
        .map(value => encodeURIComponent(String(value)))
        .join('||');
    })();
    """

    public static let playPauseJavaScript = javaScript(for: .playPause)

    /// Candidate list expression. With `playingOnly` the script only sees elements that are
    /// audibly playing right now, so a paused tab can never win over the tab that is playing.
    static func mediaListExpression(playingOnly: Bool) -> String {
        let base = "Array.from(document.querySelectorAll('video,audio'))"
        return playingOnly
            ? "\(base).filter(item => !item.paused && !item.ended && item.readyState > 2)"
            : base
    }

    public static func seekJavaScript(to position: TimeInterval, playingOnly: Bool = false) -> String {
        guard position.isFinite, position >= 0 else {
            return "(() => 'no-media')();"
        }
        return """
        (() => {
          const media = \(mediaListExpression(playingOnly: playingOnly));
          const active = media.find(item => !item.ended && (item.currentTime > 0 || item.readyState > 0));
          if (!active || !Number.isFinite(active.duration)) return 'no-media';
          active.currentTime = Math.min(active.duration, \(position));
          return 'seek';
        })();
        """
    }

    public static func javaScript(for action: Action, playingOnly: Bool = false) -> String {
        let operation: String
        switch action {
        case .play:
            operation = """
              const active = media.find(item => item.paused && !item.ended && (item.currentTime > 0 || item.readyState > 0));
              if (!active) return 'no-media';
              active.play();
              return 'play';
            """
        case .pause:
            operation = """
              const active = media.find(item => !item.paused && !item.ended);
              if (!active) return 'no-media';
              active.pause();
              return 'pause';
            """
        case .playPause:
            operation = """
              const active = media.find(item => !item.paused && !item.ended)
                || media.find(item => item.paused && !item.ended && (item.currentTime > 0 || item.readyState > 0));
              if (!active) return 'no-media';
              if (active.paused) {
                active.play();
                return 'play';
              }
              active.pause();
              return 'pause';
            """
        case .next:
            operation = """
              if (!media.some(item => !item.ended && (item.currentTime > 0 || item.readyState > 0))) return 'no-media';
              const button = document.querySelector('.ytp-next-button, [aria-label*="Next" i], [aria-label*="Sonraki" i], [data-testid*="next" i]');
              if (!button) return 'no-media';
              button.click();
              return 'next';
            """
        case .previous:
            operation = """
              if (!media.some(item => !item.ended && (item.currentTime > 0 || item.readyState > 0))) return 'no-media';
              const button = document.querySelector('[aria-label*="Previous" i], [aria-label*="Önceki" i], [data-testid*="previous" i]');
              if (!button) return 'no-media';
              button.click();
              return 'previous';
            """
        case .skipBackward15:
            operation = """
              const active = media.find(item => !item.ended && (item.currentTime > 0 || item.readyState > 0));
              if (!active || !Number.isFinite(active.currentTime)) return 'no-media';
              active.currentTime = Math.max(0, active.currentTime - 15);
              return 'skip-backward-15';
            """
        case .skipForward15:
            operation = """
              const active = media.find(item => !item.ended && (item.currentTime > 0 || item.readyState > 0));
              if (!active || !Number.isFinite(active.currentTime)) return 'no-media';
              const target = active.currentTime + 15;
              active.currentTime = Number.isFinite(active.duration) ? Math.min(active.duration, target) : target;
              return 'skip-forward-15';
            """
        }

        return """
        (() => {
          const media = \(mediaListExpression(playingOnly: playingOnly));
        \(operation)
        })();
        """
    }

    public static func didToggleMedia(fromAppleScriptOutput output: String?) -> Bool {
        let cleaned = output?.trimmingCharacters(in: .whitespacesAndNewlines)
        return cleaned == "play" || cleaned == "pause"
    }

    public static func didPerformAction(fromAppleScriptOutput output: String?) -> Bool {
        let cleaned = output?.trimmingCharacters(in: .whitespacesAndNewlines)
        return ["play", "pause", "next", "previous", "skip-backward-15", "skip-forward-15"].contains(cleaned)
    }
}
