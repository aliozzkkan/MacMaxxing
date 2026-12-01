import AppKit
import Vision
import MacMaxxingCore

/// Recognition happens on-device; captures are temporary and are deleted after reading.
@MainActor
final class ScreenReadingService {
    static let shared = ScreenReadingService()
    private var isReading = false

    func read(path: String) {
        guard !isReading else { return }
        isReading = true
        Task {
            defer { isReading = false }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    try Self.recognize(url: URL(fileURLWithPath: path))
                }.value
                present(result)
            } catch { showError(error.localizedDescription) }
        }
    }

    func captureArea() {
        guard !isReading else { return }
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            showError(L10n.tr("Ekrandan yazı almak için Sistem Ayarları > Gizlilik ve Güvenlik > Ekran Kaydı iznini açın."))
            return
        }
        isReading = true
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("MacMaxxing-read-\(UUID().uuidString).png")
        Task {
            defer { isReading = false; try? FileManager.default.removeItem(at: url) }
            do {
                let result = try await Task.detached(priority: .userInitiated) {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    process.arguments = ["-i", "-x", "-t", "png", url.path]
                    try process.run()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0, FileManager.default.fileExists(atPath: url.path) else { return Optional<Reading>.none }
                    return try Self.recognize(url: url)
                }.value
                if let result { present(result) }
            } catch { showError(error.localizedDescription) }
        }
    }

    struct Reading: Sendable {
        let text: String
        let codes: [String]
    }

    nonisolated static func recognize(url: URL, access: ScreenshotFileAccess = .live,
                                      maximumBytes: Int = ScreenshotImageLoader.maximumFileBytes,
                                      maximumPixels: Int = ScreenshotImageLoader.maximumDecodedPixels) throws -> Reading {
        let loaded = try ScreenshotImageLoader.read(url, access: access,
                                                    maximumBytes: maximumBytes, maximumPixels: maximumPixels)
        try Task.checkCancellation()
        let text = OnDeviceTextRecognizer.makeRequest()
        let qr = VNDetectBarcodesRequest()
        qr.symbologies = [.qr]
        try VNImageRequestHandler(cgImage: loaded.image).perform([text, qr])
        try Task.checkCancellation()
        return Reading(text: OnDeviceTextRecognizer.text(from: text),
                       codes: (qr.results ?? []).compactMap(\.payloadStringValue))
    }

    private func present(_ result: Reading) {
        guard !result.text.isEmpty || !result.codes.isEmpty else {
            showError(L10n.tr("Bu görselde okunabilir metin veya QR kod bulunamadı.")); return
        }
        let alert = AppThemedAlert()
        alert.messageText = L10n.tr("Görselden okunan içerik")
        alert.informativeText = result.codes.isEmpty ? L10n.tr("Metin bu Mac üzerinde okundu.") : L10n.tr("QR içeriği bulundu. Bağlantılar otomatik açılmaz.")
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 460, height: 240))
        let view = NSTextView(frame: scroll.bounds)
        view.drawsBackground = false
        scroll.drawsBackground = false
        view.textColor = .white
        view.font = .systemFont(ofSize: 13)
        view.isEditable = false
        view.isSelectable = true
        view.autoresizingMask = [.width]
        view.textContainer?.widthTracksTextView = true
        view.string = ([result.text] + result.codes.map { "QR: " + $0 }).filter { !$0.isEmpty }.joined(separator: "\n\n")
        scroll.documentView = view
        scroll.hasVerticalScroller = true
        alert.accessoryView = scroll
        alert.addButton(withTitle: L10n.tr("Metni kopyala"))
        if !result.codes.isEmpty { alert.addButton(withTitle: L10n.tr("QR içeriğini kopyala")) }
        alert.addButton(withTitle: L10n.tr("Kapat"))
        NSApp.activate(ignoringOtherApps: true)
        let answer = alert.runModal()
        let value: String?
        if answer == .alertFirstButtonReturn { value = result.text.isEmpty ? result.codes.joined(separator: "\n") : result.text }
        else if answer == .alertSecondButtonReturn && !result.codes.isEmpty { value = result.codes.joined(separator: "\n") }
        else { value = nil }
        if let value { NSPasteboard.general.clearContents(); NSPasteboard.general.setString(value, forType: .string) }
    }

    func pickColor() {
        NSColorSampler().show { color in
            guard let rgb = color?.usingColorSpace(.sRGB) else { return }
            let value = String(format: "#%02X%02X%02X", Int((rgb.redComponent * 255).rounded()), Int((rgb.greenComponent * 255).rounded()), Int((rgb.blueComponent * 255).rounded()))
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(value, forType: .string)
        }
    }

    private func showError(_ text: String) {
        let alert = AppThemedAlert(); alert.messageText = L10n.tr("Ekrandan oku"); alert.informativeText = text
        alert.runModal()
    }
}
