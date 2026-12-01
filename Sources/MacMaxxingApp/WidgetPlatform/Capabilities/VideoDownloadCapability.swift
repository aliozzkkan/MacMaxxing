import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// What the capability reports about the running (or last) download.
struct VideoDownloadStatus: Equatable, Sendable {
    enum State: String, Sendable {
        case idle, preparing, downloading, finished, failed, cancelled
    }

    var state: State
    /// 0...1 while a download runs.
    var progress: Double?
    var title: String?
    var message: String?
    var file: URL?
}

/// The download service as the capability sees it. `VideoDownloadService` (yt-dlp and FFmpeg,
/// its process lifecycle and cleanup) stays unchanged behind it.
@MainActor
protocol VideoDownloading: AnyObject, Sendable {
    var status: VideoDownloadStatus { get }
    func start(url: URL, format: VideoDownloaderFormat, maximumHeight: Int)
    func cancelDownload()
    func reveal()
}

extension VideoDownloadService: VideoDownloading {
    var status: VideoDownloadStatus {
        switch phase {
        case .idle:
            return VideoDownloadStatus(state: .idle)
        case .preparing:
            return VideoDownloadStatus(state: .preparing, progress: 0, title: videoTitle, message: statusMessage)
        case .downloading:
            return VideoDownloadStatus(
                state: .downloading, progress: progress, title: videoTitle, message: statusMessage,
                file: destinationPath.map { URL(fileURLWithPath: $0) }
            )
        case .completed:
            return VideoDownloadStatus(
                state: .finished, progress: 1, title: videoTitle, message: statusMessage,
                file: destinationPath.map { URL(fileURLWithPath: $0) }
            )
        case .failed:
            return VideoDownloadStatus(state: .failed, title: videoTitle, message: statusMessage)
        }
    }

    func start(url: URL, format: VideoDownloaderFormat, maximumHeight: Int) {
        start(url: url, preferences: VideoDownloadCapability.preferences(format: format, maximumHeight: maximumHeight))
    }

    func cancelDownload() {
        cancel(resetToIdle: true)
    }

    func reveal() {
        revealLastDownload()
    }
}

/// `video.download` — downloads a video link with yt-dlp and FFmpeg into the Downloads folder.
///
/// Not visible-only: a download keeps running when the dashboard hides. The app still cancels
/// and waits for cleanup on quit (the host does that; the capability never owns the process).
///
/// Methods:
/// - `status()` → `{state: "idle" | "preparing" | "downloading" | "finished" | "failed" | "cancelled",
///   progress?: 0–100, title?, message?, lastFile?: handle}`; `lastFile` is a file handle of the
///   finished download (never a path).
/// - `start({url, format?: "compatibleMP4" | "best" | "audioMP3", maxHeight?: 720 | 1080 | 1440 | 2160})`
///   → status; only http and https links. `startFromClipboard({format?, maxHeight?})` takes the
///   link from the clipboard. Both run only for a user action.
/// - `cancel()` and `reveal()` → status / `null`.
/// Event `progress` carries the status (coalesced by the registry, at most four per second).
final class VideoDownloadCapability: WidgetCapability {
    static let name = "video.download"
    static let version = 1
    static let permission: WidgetPackageCapability? = .executableDownloads
    static let userActionMethods: Set<String> = ["start", "startFromClipboard", "reveal", "cancel"]

    /// Heights the settings offer; 0 (no limit) only survives from an older preference.
    static let allowedHeights = [0, 720, 1080, 1440, 2160]

    enum CapabilityError: Error, Equatable, LocalizedError {
        case invalidURL
        case noLinkOnClipboard

        var errorDescription: String? {
            switch self {
            case .invalidURL: return "start needs {url: an http or https link}"
            case .noLinkOnClipboard: return "the clipboard holds no http or https link"
            }
        }
    }

    /// Mutable bookkeeping, only touched on the main actor.
    @MainActor
    private final class Bookkeeping {
        var cancelled = false
        var handle: String?
        var handleURL: URL?
    }

    private let downloader: any VideoDownloading
    private let content: WidgetContentStore
    private let clipboard: @Sendable @MainActor () -> URL?
    private let relay = CapabilityEventRelay()
    private let bookkeeping = Bookkeeping()

    init(
        downloader: any VideoDownloading,
        content: WidgetContentStore,
        clipboard: @escaping @Sendable @MainActor () -> URL? = { VideoDownloadCapability.clipboardURL() }
    ) {
        self.downloader = downloader
        self.content = content
        self.clipboard = clipboard
    }

    func attach(events: any WidgetCapabilityEventSink) {
        relay.attach(events)
    }

    /// Host-side typed accessor for the native detail view. It is not a bridge method, so a
    /// package script never sees the destination path.
    @MainActor
    func latestStatus() -> VideoDownloadStatus {
        var current = downloader.status
        if current.state == .idle, bookkeeping.cancelled { current.state = .cancelled }
        return current
    }

    func start() async {}
    func stop() async {}

    /// The service reported progress or a state change.
    func notifyChanged() {
        Task { relay.emit(Self.name, "progress", await status()) }
    }

    /// Starts from the clipboard for the host's context menu (the settings come from the tile).
    @MainActor
    func startFromClipboard(format: VideoDownloaderFormat, maximumHeight: Int) throws {
        guard let url = clipboard() else { throw CapabilityError.noLinkOnClipboard }
        begin(url: url, format: format, maximumHeight: maximumHeight)
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "status":
            return await status()
        case "start":
            guard let url = VideoDownloaderURLParser.parse(arguments["url"]?.stringValue) else { throw CapabilityError.invalidURL }
            let options = Self.options(arguments)
            await begin(url: url, format: options.format, maximumHeight: options.maximumHeight)
        case "startFromClipboard":
            let options = Self.options(arguments)
            try await startFromClipboard(format: options.format, maximumHeight: options.maximumHeight)
        case "cancel":
            await cancelDownload()
        case "reveal":
            await downloader.reveal()
            return .null
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
        return await status()
    }

    // MARK: Main-actor work

    @MainActor
    private func begin(url: URL, format: VideoDownloaderFormat, maximumHeight: Int) {
        bookkeeping.cancelled = false
        downloader.start(url: url, format: format, maximumHeight: maximumHeight)
    }

    @MainActor
    private func cancelDownload() {
        downloader.cancelDownload()
        bookkeeping.cancelled = true
    }

    @MainActor
    private func statusValue() -> JSONValue {
        var current = downloader.status
        if current.state == .idle, bookkeeping.cancelled { current.state = .cancelled }
        if current.state == .preparing || current.state == .downloading { bookkeeping.cancelled = false }

        var fields: [String: JSONValue] = ["state": .string(current.state.rawValue)]
        if let progress = current.progress { fields["progress"] = .number((min(max(progress, 0), 1) * 100).rounded()) }
        if let title = current.title, !title.isEmpty { fields["title"] = .string(title) }
        if let message = current.message, !message.isEmpty { fields["message"] = .string(message) }
        if current.state == .finished, let file = current.file {
            if bookkeeping.handleURL != file || bookkeeping.handle == nil {
                content.revoke(owner: .capability(Self.name))
                bookkeeping.handle = content.register(.file(file), owner: .capability(Self.name))
                bookkeeping.handleURL = file
            }
            if let handle = bookkeeping.handle { fields["lastFile"] = .string(handle) }
        }
        return .object(fields)
    }

    private func status() async -> JSONValue {
        await statusValue()
    }

    // MARK: Arguments and clipboard

    static func options(_ arguments: JSONValue) -> (format: VideoDownloaderFormat, maximumHeight: Int) {
        let format: VideoDownloaderFormat
        switch arguments["format"]?.stringValue {
        case "best", "original": format = .original
        case "audioMP3": format = .audioMP3
        default: format = .compatibleMP4
        }
        let height = arguments["maxHeight"]?.doubleValue.map { Int($0) }
        let maximumHeight = height.flatMap { allowedHeights.contains($0) ? $0 : nil }
            ?? VideoDownloaderWidgetPreferences.defaultMaximumHeight
        return (format, maximumHeight)
    }

    static func preferences(format: VideoDownloaderFormat, maximumHeight: Int) -> WidgetPreferences {
        WidgetPreferences(
            maximumRows: 5,
            integerOptions: [VideoDownloaderWidgetPreferences.maximumHeightKey: maximumHeight],
            textOptions: [VideoDownloaderWidgetPreferences.formatKey: format.rawValue]
        )
    }

    /// The http/https link on the pasteboard (an URL object first, then plain text).
    @MainActor
    static func clipboardURL(pasteboard: NSPasteboard = .general) -> URL? {
        if let pasted = pasteboard.readObjects(forClasses: [NSURL.self], options: nil)?.first as? URL,
           let url = VideoDownloaderURLParser.parse(pasted.absoluteString) {
            return url
        }
        return VideoDownloaderURLParser.parse(pasteboard.string(forType: .string))
    }
}
