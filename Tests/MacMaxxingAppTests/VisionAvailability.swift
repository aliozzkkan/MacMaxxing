import AppKit
import Vision
import XCTest

/// Some machines cannot run Vision's text and barcode recognition at all: GitHub's macOS VMs and,
/// at times, a Mac whose Neural Engine cache is broken (`e5rtError` / `nilError`). Tests that need
/// real OCR or QR decoding skip there with the reason instead of failing.
enum VisionAvailability {
    private static let probe: String? = {
        let image = NSImage(size: NSSize(width: 320, height: 90), flipped: false) { rect in
            NSColor.white.setFill(); rect.fill()
            ("OCR 123" as NSString).draw(at: NSPoint(x: 16, y: 24), withAttributes: [.font: NSFont.systemFont(ofSize: 40)])
            return true
        }
        guard let cgImage = image.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return "no test image" }
        let request = VNRecognizeTextRequest()
        do {
            try VNImageRequestHandler(cgImage: cgImage).perform([request])
        } catch {
            return "Vision text recognition is unavailable on this machine: \(error)"
        }
        let text = (request.results ?? []).compactMap { $0.topCandidates(1).first?.string }.joined()
        return text.contains("123") ? nil : "Vision text recognition returned no text on this machine"
    }()

    static func skipUnlessAvailable() throws {
        if let reason = probe { throw XCTSkip(reason) }
    }
}
