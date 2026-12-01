import AppKit
import MacMaxxingCore

/// Receives the "MacMaxxing rafına ekle" commands of the macOS Services menu.
/// The selectors must match `NSMessage` of the `NSServices` entries in `Resources/Info.plist`.
@MainActor
final class FinderServicesProvider: NSObject {
    static let filesMessage = "addFilesToShelf"
    static let textMessage = "addTextToShelf"

    private let addFiles: ([URL]) -> Void
    private let addText: (String) -> Void
    private let didAdd: () -> Void

    init(addFiles: @escaping ([URL]) -> Void, addText: @escaping (String) -> Void, didAdd: @escaping () -> Void) {
        self.addFiles = addFiles
        self.addText = addText
        self.didAdd = didAdd
    }

    // MARK: Service entry points

    @objc(addFilesToShelf:userData:error:)
    func addFilesToShelf(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        if handleFiles(from: pasteboard) == 0 {
            error.pointee = L10n.tr("Rafa eklenecek dosya bulunamadı.") as NSString
        }
    }

    @objc(addTextToShelf:userData:error:)
    func addTextToShelf(_ pasteboard: NSPasteboard, userData: String?, error: AutoreleasingUnsafeMutablePointer<NSString>) {
        if !handleText(from: pasteboard) {
            error.pointee = L10n.tr("Rafa eklenecek metin bulunamadı.") as NSString
        }
    }

    // MARK: Pasteboard handling (testable)

    /// Returns the number of files added.
    @discardableResult
    func handleFiles(from pasteboard: NSPasteboard) -> Int {
        let urls = Self.fileURLs(from: pasteboard)
        guard !urls.isEmpty else { return 0 }
        addFiles(urls)
        didAdd()
        return urls.count
    }

    @discardableResult
    func handleText(from pasteboard: NSPasteboard) -> Bool {
        guard let text = pasteboard.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines),
              !text.isEmpty else { return false }
        addText(text)
        didAdd()
        return true
    }

    static func fileURLs(from pasteboard: NSPasteboard) -> [URL] {
        if let urls = pasteboard.readObjects(forClasses: [NSURL.self],
                                             options: [.urlReadingFileURLsOnly: true]) as? [URL], !urls.isEmpty {
            return urls
        }
        // Older senders only offer the legacy filename list.
        let legacy = NSPasteboard.PasteboardType("NSFilenamesPboardType")
        if let paths = pasteboard.propertyList(forType: legacy) as? [String] {
            return paths.map { URL(fileURLWithPath: $0) }
        }
        return []
    }
}
