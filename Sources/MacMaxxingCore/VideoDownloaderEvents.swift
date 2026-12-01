import Foundation

public enum VideoDownloaderEvent {
    public static let droppedURL = Notification.Name("MacMaxxing.VideoDownloader.DroppedURL")
    public static let cancel = Notification.Name("MacMaxxing.VideoDownloader.Cancel")
    public static let reveal = Notification.Name("MacMaxxing.VideoDownloader.Reveal")
    /// The package tile's "paste" menu entry: the host starts a download from the clipboard.
    public static let startFromClipboard = Notification.Name("MacMaxxing.VideoDownloader.StartFromClipboard")
    public static let urlUserInfoKey = "url"
}

public enum VideoDownloaderURLParser {
    public static func parse(_ value: String?) -> URL? {
        guard let value else { return nil }
        let trimmedValue = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            let url = URL(string: trimmedValue),
            let scheme = url.scheme?.lowercased(),
            ["http", "https"].contains(scheme),
            url.host?.isEmpty == false
        else {
            return nil
        }
        return url
    }
}
