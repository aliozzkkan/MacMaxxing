import AppKit
import CryptoKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SonyHeadphonesKit
import SwiftUI
import XCTest

/// Renders the restored Clipboard History, Screenshot Shelf, File Shelf, Secure Shelf, Video Downloader,
/// Sony Headphones, Camera and Teleprompter details at the real `NotchPanelLayout.dashboardPopupHeight`
/// and the popup's 600 pt width, in filled, loading, unavailable and long-text states, inside the old
/// popup chrome. A failing fit or an edge-touching content pixel means clipped or overflowing content.
@MainActor
final class ShelfAndToolDetailRenderingTests: LocalizedTestCase {
    static let size = NSSize(width: 600, height: CGFloat(NotchPanelLayout.dashboardPopupHeight))
    private static let long = String(repeating: " çok uzun ayrıntı metni", count: 8)

    // MARK: Clipboard History

    func testClipboardHistoryDetailRendersEveryState() throws {
        func entry(_ index: Int, kind: String = "text", title: String? = nil) -> ClipboardHistoryEntry {
            ClipboardHistoryEntry(
                id: "c\(index)", kind: kind, title: title ?? "Kopyalanan metin \(index)", detail: nil,
                copiedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)), pinned: false
            )
        }
        let states: [(String, [ClipboardHistoryEntry])] = [
            ("filled", (0..<12).map { entry($0, kind: $0 % 3 == 0 ? "link" : "text") }),
            ("loading", []),
            ("unavailable", []),
            ("long", (0..<6).map { entry($0, title: Self.long + Self.long) })
        ]
        for (name, entries) in states {
            try assertRenders("clipboard-\(name)", content: ClipboardHistoryDetailView(
                entries: entries, onCopy: { _ in true }, onCopyCleanLink: { _ in true }, onClose: {}
            ))
        }
    }

    // MARK: Screenshot Shelf

    func testScreenshotShelfDetailRendersEveryState() throws {
        func item(_ index: Int, name: String? = nil) -> ScreenshotDetailItem {
            ScreenshotDetailItem(
                id: "s\(index)", name: name ?? "Ekran Resmi \(index).png",
                path: "/Users/test/Desktop/Ekran Resmi \(index).png",
                modifiedAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index))
            )
        }
        let states: [(String, [ScreenshotDetailItem], ScreenshotScanStatus)] = [
            ("filled", (0..<8).map { item($0) }, .ready),
            ("loading", [], .loading),
            ("empty", [], .ready),
            ("unavailable", [], .unavailable(directoryPath: "/Users/test/Desktop", reason: .permissionDenied)),
            ("long", (0..<5).map { item($0, name: Self.long + Self.long) },
             .unavailable(directoryPath: "/Volumes/" + String(repeating: "uzun-klasor/", count: 10), reason: .missing))
        ]
        for (name, items, status) in states {
            try assertRenders("screenshots-\(name)", content: ScreenshotShelfDetailView(
                items: items, scanStatus: status, actions: ScreenshotShelfDetailActions(), onClose: {}
            ))
        }
    }

    // MARK: File Shelf

    func testFileShelfDetailRendersEveryState() throws {
        func entry(_ index: Int, name: String? = nil, kind: FileShelfItemKind = .file) -> FileShelfDetailEntry {
            FileShelfDetailEntry(id: "f\(index)", item: FileShelfItem(
                name: name ?? "Dosya \(index).pdf",
                path: kind == .link ? "https://example.com/\(index)" : "/Users/test/Documents/Dosya \(index).pdf",
                kind: kind
            ))
        }
        let states: [(String, [FileShelfDetailEntry])] = [
            ("filled", (0..<9).map { entry($0, kind: $0 == 3 ? .link : (($0 == 4) ? .text : .file)) }),
            ("loading", []),
            ("unavailable", []),
            ("full", (0..<20).map { entry($0) }),
            ("long", (0..<4).map { entry($0, name: Self.long + Self.long) })
        ]
        for (name, entries) in states {
            try assertRenders("fileshelf-\(name)", content: FileShelfDetailView(
                entries: entries, onOpen: { _ in }, onClose: {}
            ))
        }
    }

    // MARK: Secure Shelf

    func testSecureShelfDetailRendersEveryState() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("secure-detail-\(UUID().uuidString)", isDirectory: true)
        defer { try? FileManager.default.removeItem(at: directory) }

        let locked = SecureShelfStore(directory: directory.appendingPathComponent("locked"), observeSystem: false)
        try assertRenders("secure-locked", content: SecureShelfDetailView(store: locked, onClose: {}))

        let empty = SecureShelfStore(directory: directory.appendingPathComponent("empty"), observeSystem: false)
        try empty.openForTesting(key: SymmetricKey(size: .bits256))
        try assertRenders("secure-empty", content: SecureShelfDetailView(store: empty, onClose: {}))

        let filled = SecureShelfStore(directory: directory.appendingPathComponent("filled"), observeSystem: false)
        try filled.openForTesting(key: SymmetricKey(size: .bits256))
        for index in 0..<6 { _ = filled.saveNote(text: "Not \(index)\n" + String(repeating: "içerik ", count: 10)) }
        _ = filled.saveNote(text: Self.long + Self.long)
        try assertRenders("secure-filled", content: SecureShelfDetailView(store: filled, onClose: {}))

        let busy = SecureShelfStore(directory: directory.appendingPathComponent("busy"), observeSystem: false)
        busy.message = Self.long + Self.long
        try assertRenders("secure-message", content: SecureShelfDetailView(store: busy, onClose: {}))
    }

    // MARK: Video Downloader

    func testVideoDownloaderDetailRendersEveryState() throws {
        let states: [(String, VideoDownloaderDetailDownload)] = [
            ("idle", VideoDownloaderDetailDownload()),
            ("preparing", VideoDownloaderDetailDownload(phase: .preparing, message: "Hazırlanıyor")),
            ("downloading", VideoDownloaderDetailDownload(
                phase: .downloading, progress: 0.42, title: "Örnek video",
                destinationPath: "/Users/test/Downloads/Örnek video.mp4", message: "Video indiriliyor"
            )),
            ("completed", VideoDownloaderDetailDownload(
                phase: .completed, progress: 1, title: "Örnek video",
                destinationPath: "/Users/test/Downloads/Örnek video.mp4", message: "Tamamlandı"
            )),
            ("failed", VideoDownloaderDetailDownload(phase: .failed, message: "Video indirilemedi.")),
            ("long", VideoDownloaderDetailDownload(
                phase: .downloading, progress: 0.9, title: Self.long + Self.long,
                destinationPath: "/Users/test/Downloads/" + String(repeating: "uzun-klasor/", count: 8) + "video.mp4",
                message: Self.long + Self.long
            ))
        ]
        for (name, download) in states {
            try assertRenders("video-\(name)", content: VideoDownloaderDetailView(
                download: download, onReveal: {}, onDownloadFromClipboard: { true }, onCancel: {}, onClose: {}
            ))
        }
    }

    // MARK: Sony Headphones

    func testSonyHeadphonesDetailRendersEveryState() throws {
        var connected = SonyHeadphonesSnapshot()
        connected.connection = .connected
        connected.ambient = SonyAmbientSoundState(mode: .ambientSound, level: 12, focusOnVoice: true)
        connected.battery = SonyBatteryStatus(level: 76, isCharging: false)
        connected.equalizer = SonyEqualizerState(presetCode: SonyEqualizerPreset.clear.rawValue)
        connected.speakToChat = true
        connected.speakToChatConfig = SonySpeakToChatConfig()
        connected.pauseWhenTakenOff = true
        connected.automaticPowerOff = .whenTakenOff
        connected.devices = [
            SonyMultipointDevice(macAddress: "AA", name: "MacBook Pro", connectedStatus: 1, isPlayback: true),
            SonyMultipointDevice(macAddress: "BB", name: "iPhone", connectedStatus: 1, isPlayback: false),
            SonyMultipointDevice(macAddress: "CC", name: Self.long, connectedStatus: 0, isPlayback: false)
        ]
        var disconnected = SonyHeadphonesSnapshot()
        disconnected.connection = .disconnected
        var connecting = SonyHeadphonesSnapshot()
        connecting.connection = .connecting
        var failed = SonyHeadphonesSnapshot()
        failed.connection = .failed("Bluetooth kapalı." + Self.long)
        // The connected state is a scroll view, as the old detail was, so its clipped bottom touches the edge.
        let states: [(String, SonyHeadphonesSnapshot, Bool)] = [
            ("connected", connected, false), ("loading", connecting, true),
            ("unavailable", disconnected, true), ("long", failed, true)
        ]
        let entry = OfficialDetailEntry(contentInset: 0, accent: .blue, make: { _ in AnyView(EmptyView()) })
        for (name, snapshot, checksEdges) in states {
            try assertRenders("sony-\(name)", entry: entry, checksEdges: checksEdges, content: SonyHeadphonesDetailView(
                snapshot: snapshot, volumePercent: 40, actions: SonyHeadphonesDetailActions(), onClose: {}
            ))
        }
    }

    // MARK: Camera

    func testCameraDetailRendersEveryState() throws {
        for (name, state) in [("ready", DetailWidgetState.available), ("permission", .needsPermission), ("unavailable", .unavailable)] {
            try assertRenders("camera-\(name)", content: CameraDetailView(state: state, onOpenCamera: {}, onClose: {}))
        }
    }

    // MARK: Teleprompter

    func testTeleprompterDetailRendersEveryState() throws {
        let states: [(String, TeleprompterStatus)] = [
            ("filled", TeleprompterStatus(wordCount: 128, preview: "Merhaba, bugün size yeni sürümü tanıtacağım…", running: false, finished: false, speed: 40, fontSize: 28)),
            ("loading", TeleprompterStatus(wordCount: 0, preview: "Metni ekleyip kaydırmayı başlat", running: false, finished: false)),
            ("empty", TeleprompterStatus(wordCount: 0, preview: "Metni ekleyip kaydırmayı başlat", running: false, finished: false, speed: 40, fontSize: 28)),
            ("running", TeleprompterStatus(wordCount: 30, preview: "Çalışan metin", running: true, finished: false, speed: 60, fontSize: 32)),
            ("long", TeleprompterStatus(wordCount: 9_999, preview: Self.long + Self.long, running: false, finished: true, speed: 40, fontSize: 28))
        ]
        for (name, status) in states {
            try assertRenders("teleprompter-\(name)", content: TeleprompterDetailView(status: status, onOpen: {}, onClose: {}))
        }
    }

    // MARK: Registry

    func testRegistryHoldsTheRestoredDetails() {
        let ids = [
            "app.macmaxxing.clipboard-history", "app.macmaxxing.screenshot-shelf", "app.macmaxxing.file-shelf",
            "app.macmaxxing.secure-shelf", "app.macmaxxing.video-downloader", "app.macmaxxing.sony-headphones",
            "app.macmaxxing.camera", "app.macmaxxing.teleprompter"
        ]
        for id in ids {
            XCTAssertNotNil(OfficialPackageDetails.entries[WidgetPackageID(rawValue: id)], id)
        }
        XCTAssertEqual(OfficialPackageDetails.entries[WidgetPackageID(rawValue: "app.macmaxxing.sony-headphones")]?.contentInset, 0)
    }

    func testDetailStateLanguageMatchesTheOldHeader() {
        XCTAssertEqual(DetailWidgetState.available.statusTitle, "Canlı")
        XCTAssertEqual(DetailWidgetState.empty.statusTitle, "Boş")
        XCTAssertEqual(DetailWidgetState.needsPermission.statusTitle, "İzin")
        XCTAssertEqual(DetailWidgetState.unavailable.statusTitle, "Kapalı")
    }

    // MARK: Glass

    func testShelfAndToolDetailsRenderInGlassDarkAndLightWithContrast() throws {
        let download = VideoDownloaderDetailDownload(
            phase: .downloading, progress: 0.42, title: "Örnek video" + Self.long,
            destinationPath: "/Users/test/Downloads/Örnek video.mp4", message: "Video indiriliyor"
        )
        let cases: [(String, AnyView)] = [
            ("video-downloading", AnyView(VideoDownloaderDetailView(download: download, onReveal: {}, onDownloadFromClipboard: { true }, onCancel: {}, onClose: {}))),
            ("video-idle", AnyView(VideoDownloaderDetailView(download: VideoDownloaderDetailDownload(), onReveal: {}, onDownloadFromClipboard: { true }, onCancel: {}, onClose: {})))
        ]
        for look in GlassDetailCheck.Look.allCases {
            for (name, view) in cases {
                let image = try GlassDetailCheck.render("shelf-\(name)", look: look, content: view)
                GlassDetailCheck.assertContrast(image, look: look, name)
            }
        }
    }

    // MARK: Support

    private func assertRenders<Content: View>(
        _ name: String,
        entry: OfficialDetailEntry = OfficialDetailEntry(make: { _ in AnyView(EmptyView()) }),
        checksEdges: Bool = true,
        content: Content,
        file: StaticString = #filePath,
        line: UInt = #line
    ) throws {
        let surface = OfficialDetailSurface(entry: entry, content: AnyView(content))
        // The floating detail panel is a dark window, so system controls (the vault, Sony) render dark.
        let framed = surface.frame(width: Self.size.width, height: Self.size.height).environment(\.colorScheme, .dark)

        let image = try renderTestBitmap(AnyView(framed), size: Self.size)
        XCTAssertEqual(image.pixelsWide, 1_200, file: file, line: line)
        XCTAssertEqual(image.pixelsHigh, Int(Self.size.height * 2), file: file, line: line)
        XCTAssertGreaterThan(Self.visiblePixelCount(in: image), 1_000, name, file: file, line: line)
        if checksEdges {
            XCTAssertEqual(Self.brightPixelsInEdgeBand(image, points: 6), 0, "\(name) draws content against the popup edge", file: file, line: line)
        }

        if let path = ProcessInfo.processInfo.environment["MACMAXXING_OFFICIAL_DETAIL_PREVIEW_DIR"] {
            let directory = URL(fileURLWithPath: path, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent("\(name).png"), options: .atomic)
        }
    }

    private static func visiblePixelCount(in image: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: image.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: image.pixelsWide, by: 4) where (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2 {
                count += 1
            }
        }
        return count
    }

    /// Bright opaque pixels (text, icons, bars) within `points` of the edge, outside the 28 pt corners
    /// and the 2 pt border stroke.
    private static func brightPixelsInEdgeBand(_ image: NSBitmapImageRep, points: CGFloat) -> Int {
        let scale = CGFloat(image.pixelsWide) / size.width
        let band = Int((points * scale).rounded())
        let border = Int((2 * scale).rounded(.up))
        let corner = Int((28 * scale).rounded())
        var count = 0
        for y in 0..<image.pixelsHigh {
            for x in 0..<image.pixelsWide {
                let inBand = x < band || y < band || x >= image.pixelsWide - band || y >= image.pixelsHigh - band
                let onBorder = x < border || y < border || x >= image.pixelsWide - border || y >= image.pixelsHigh - border
                let inCorner = (x < corner || x >= image.pixelsWide - corner) && (y < corner || y >= image.pixelsHigh - corner)
                guard inBand, !onBorder, !inCorner, let color = image.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB) else { continue }
                if color.alphaComponent > 0.5, max(color.redComponent, color.greenComponent, color.blueComponent) > 0.36 { count += 1 }
            }
        }
        return count
    }
}
