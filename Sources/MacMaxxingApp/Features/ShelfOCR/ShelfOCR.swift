import AppKit
import ImageIO
import MacMaxxingCore
import PDFKit
import Vision

/// The one on-device text recognizer shared by the screen reader and the shelf OCR action.
/// Nothing leaves the Mac.
enum OnDeviceTextRecognizer {
    /// Preferred system languages first, then Turkish and English, limited to what Vision supports.
    static func languages(preferred: [String], supported: [String]) -> [String] {
        var result: [String] = []
        func add(_ language: String) {
            if !result.contains(language) { result.append(language) }
        }
        for candidate in preferred + ["tr-TR", "en-US"] {
            if supported.isEmpty { add(candidate); continue }
            if supported.contains(candidate) { add(candidate); continue }
            // "de-DE" -> "de", "en" -> "en-US"
            let code = candidate.split(separator: "-").first.map(String.init) ?? candidate
            if let match = supported.first(where: { $0 == code }) ?? supported.first(where: { $0.hasPrefix(code + "-") }) {
                add(match)
            }
        }
        return result
    }

    static func makeRequest() -> VNRecognizeTextRequest {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = true
        let supported = (try? request.supportedRecognitionLanguages()) ?? []
        let chosen = languages(preferred: Locale.preferredLanguages, supported: supported)
        if chosen.isEmpty { request.automaticallyDetectsLanguage = true } else { request.recognitionLanguages = chosen }
        return request
    }

    static func text(from request: VNRecognizeTextRequest) -> String {
        (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined(separator: "\n")
    }

    static func recognize(_ image: CGImage) throws -> String {
        let request = makeRequest()
        try VNImageRequestHandler(cgImage: image).perform([request])
        return text(from: request)
    }
}

/// One finished extraction as the history remembers it.
struct OCRHistoryEntry: Codable, Equatable, Identifiable, Sendable {
    let id: UUID
    let date: Date
    let sourceName: String
    /// First 120 characters of the text.
    let preview: String
    /// The saved `.txt` with the full text.
    let textPath: String
}

/// Last 50 extractions, local only (stored through `FeatureDefaults`).
struct OCRHistoryStore {
    static let capacity = 50
    static let previewLength = 120
    static let featureID = "shelf-ocr"
    private static let lock = NSLock()

    private let store: FeatureDefaults

    init(defaults: UserDefaults = .standard) {
        store = FeatureDefaults(featureID: Self.featureID, defaults: defaults)
    }

    var entries: [OCRHistoryEntry] { store.value("history", as: [OCRHistoryEntry].self) ?? [] }

    @discardableResult
    func record(sourceName: String, text: String, textPath: String, date: Date = Date()) -> OCRHistoryEntry {
        let collapsed = text.split(whereSeparator: \.isNewline).joined(separator: " ")
        let entry = OCRHistoryEntry(id: UUID(), date: date, sourceName: sourceName,
                                    preview: String(collapsed.prefix(Self.previewLength)), textPath: textPath)
        Self.lock.withLock {
            let updated = Array(([entry] + entries).prefix(Self.capacity))
            store.setValue(updated, for: "history")
        }
        return entry
    }

    func clear() { store.remove("history") }
}

enum ShelfOCRService {
    /// One text block per image, or per PDF page.
    nonisolated static func recognize(url: URL) throws -> [String] {
        if FileShelfTransformService.isPDF(url) {
            guard let document = PDFDocument(url: url), document.pageCount > 0 else {
                throw FileShelfTransformError.unreadable(url.lastPathComponent)
            }
            return try (0..<document.pageCount).map { index in
                try Task.checkCancellation()
                guard let page = document.page(at: index), let image = renderedImage(of: page) else {
                    throw FileShelfTransformError.unreadable(url.lastPathComponent)
                }
                return try OnDeviceTextRecognizer.recognize(image)
            }
        }
        guard let image = loadImage(url) else { throw FileShelfTransformError.unreadable(url.lastPathComponent) }
        return [try OnDeviceTextRecognizer.recognize(image)]
    }

    /// Renders a page at 2x (the longest side is capped to keep memory bounded).
    nonisolated static func renderedImage(of page: PDFPage, scale: CGFloat = 2, maximumEdge: CGFloat = 6_000) -> CGImage? {
        let box = page.bounds(for: .mediaBox)
        let quarterTurn = page.rotation % 180 != 0
        let natural = quarterTurn ? CGSize(width: box.height, height: box.width) : box.size
        guard natural.width > 0, natural.height > 0 else { return nil }
        let factor = min(scale, maximumEdge / max(natural.width, natural.height))
        let size = NSSize(width: (natural.width * factor).rounded(), height: (natural.height * factor).rounded())
        var rect = CGRect(origin: .zero, size: size)
        return page.thumbnail(of: size, for: .mediaBox).cgImage(forProposedRect: &rect, context: nil, hints: nil)
    }

    nonisolated static func loadImage(_ url: URL, maximumPixelSize: Int = 8_192) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maximumPixelSize
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    /// Reads every file, writes `<name>.txt` next to it (unique name), records the history and copies
    /// the text to the clipboard. Returns the written files; files with no readable text are skipped.
    static func extractText(from urls: [URL], history: OCRHistoryStore = OCRHistoryStore(),
                            copyToClipboard: Bool = true) async throws -> [URL] {
        let usable = urls.filter { FileShelfTransformService.isImage($0) || FileShelfTransformService.isPDF($0) }
        guard !usable.isEmpty else { throw FileShelfTransformError.nothingToDo }
        var outputs: [URL] = []
        var combined: [String] = []
        for source in usable {
            try Task.checkCancellation()
            let blocks = try recognize(url: source)
            let text = blocks.joined(separator: "\n\n").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let output = FileShelfTransformService.uniqueURL(
                in: FileShelfTransformService.outputDirectory(for: source),
                base: source.deletingPathExtension().lastPathComponent, pathExtension: "txt")
            try text.write(to: output, atomically: true, encoding: .utf8)
            history.record(sourceName: source.lastPathComponent, text: text, textPath: output.path)
            outputs.append(output)
            combined.append(text)
        }
        guard !outputs.isEmpty else { throw FileShelfTransformError.failed(L10n.tr("Bu dosyada okunabilir metin bulunamadı.")) }
        if copyToClipboard {
            let joined = combined.joined(separator: "\n\n")
            await MainActor.run {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(joined, forType: .string)
            }
        }
        return outputs
    }
}

/// Palette access to the OCR history: `ocr.history` pops the list, typing "ocr" in the palette lists it too.
@MainActor
final class ShelfOCRFeature: AppFeature, PaletteQueryProvider {
    let id = OCRHistoryStore.featureID
    var title: String { L10n.tr("OCR geçmişi") }
    var summary: String { L10n.tr("Raftan çıkarılan metinlerin son 50 kaydını Komut Paleti'nde listeler; seçileni kopyalar. Her şey bu Mac'te kalır.") }
    let symbol = "text.viewfinder"
    let category = FeatureCategory.productivity
    let defaultEnabled = true

    static let historyCommandID = "ocr.history"
    private var defaults: UserDefaults = .standard

    var paletteProvider: (any PaletteQueryProvider)? { self }
    var resultLimit: Int { 10 }

    func start(context: FeatureContext) { defaults = context.defaults }
    func stop() {}

    func paletteCommands() -> [PaletteCommand] {
        [PaletteCommand(id: Self.historyCommandID, title: L10n.tr("OCR geçmişi"),
                        subtitle: L10n.tr("Çıkarılan metinler"), symbol: "text.viewfinder",
                        action: { [weak self] in self?.showMenu() })]
    }

    func results(for query: String) async -> [PaletteCommand] {
        let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard trimmed == "ocr" || trimmed.hasPrefix("ocr ") else { return [] }
        let term = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
        return Self.rows(OCRHistoryStore(defaults: defaults).entries.filter {
            term.isEmpty || $0.sourceName.lowercased().contains(term) || $0.preview.lowercased().contains(term)
        })
    }

    static func rows(_ entries: [OCRHistoryEntry]) -> [PaletteCommand] {
        entries.map { entry in
            PaletteCommand(id: "ocr.history.\(entry.id.uuidString)",
                           title: entry.preview.isEmpty ? entry.sourceName : entry.preview,
                           subtitle: "\(entry.sourceName) • \(entry.date.formatted(date: .abbreviated, time: .shortened))",
                           symbol: "text.viewfinder", section: L10n.tr("OCR geçmişi"),
                           action: { copy(entry) })
        }
    }

    @discardableResult
    static func copy(_ entry: OCRHistoryEntry) -> Bool {
        guard let text = try? String(contentsOfFile: entry.textPath, encoding: .utf8) else { NSSound.beep(); return false }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        return true
    }

    private var menuTargets: [OCRMenuTarget] = []

    private func showMenu() {
        let entries = OCRHistoryStore(defaults: defaults).entries
        let menu = NSMenu(title: L10n.tr("OCR geçmişi"))
        menuTargets = []
        if entries.isEmpty {
            let empty = NSMenuItem(title: L10n.tr("Henüz çıkarılan metin yok"), action: nil, keyEquivalent: "")
            empty.isEnabled = false
            menu.addItem(empty)
        }
        for entry in entries {
            let target = OCRMenuTarget(entry: entry)
            menuTargets.append(target)
            let label = (entry.preview.isEmpty ? entry.sourceName : entry.preview)
            let item = NSMenuItem(title: String(label.prefix(60)), action: #selector(OCRMenuTarget.pick), keyEquivalent: "")
            item.target = target
            item.toolTip = entry.sourceName
            menu.addItem(item)
        }
        menu.popUp(positioning: nil, at: NSEvent.mouseLocation, in: nil)
    }
}

@MainActor
private final class OCRMenuTarget: NSObject {
    let entry: OCRHistoryEntry
    init(entry: OCRHistoryEntry) { self.entry = entry }
    @objc func pick() { ShelfOCRFeature.copy(entry) }
}
