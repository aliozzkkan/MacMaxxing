import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetFoundation
import MacMaxxingWidgetRuntime
import SwiftUI
import XCTest

/// Every official package × every declared size × its state fixtures (W5). One test per package;
/// System Health stays the first entry.
@MainActor
final class PackageRenderMatrixTests: LocalizedTestCase {
    func testSystemHealth() throws {
        try assertPackageRenders("app.macmaxxing.system-health")
    }

    // Task 5: command widgets (no detail recipe).
    func testRefreshCommand() throws {
        try assertPackageRenders("app.macmaxxing.refresh", requiresDetail: false)
    }

    func testPermissionsCommand() throws {
        try assertPackageRenders("app.macmaxxing.permissions", requiresDetail: false)
    }

    func testWidgetLibraryCommand() throws {
        try assertPackageRenders("app.macmaxxing.widget-library", requiresDetail: false)
    }

    func testSettingsCommand() throws {
        try assertPackageRenders("app.macmaxxing.settings", requiresDetail: false)
    }

    func testQuitCommand() throws {
        try assertPackageRenders("app.macmaxxing.quit", requiresDetail: false)
    }

    // Task 6: power family.
    func testCurrentPower() throws {
        try assertPackageRenders("app.macmaxxing.current-power")
    }

    func testAppPower() throws {
        try assertPackageRenders("app.macmaxxing.app-power")
    }

    func testAppTraffic() throws {
        try assertPackageRenders("app.macmaxxing.app-traffic")
    }

    // Task 7: Keep Awake and system controls.
    func testKeepAwake() throws {
        try assertPackageRenders("app.macmaxxing.keep-awake")
    }

    func testSystemControls() throws {
        try assertPackageRenders("app.macmaxxing.system-controls")
    }

    func testCamera() throws {
        try assertPackageRenders("app.macmaxxing.camera")
    }

    func testTeleprompter() throws {
        try assertPackageRenders("app.macmaxxing.teleprompter")
    }

    func testVideoDownloader() throws {
        try assertPackageRenders("app.macmaxxing.video-downloader")
    }

    func testSonyHeadphones() throws {
        try assertPackageRenders("app.macmaxxing.sony-headphones")
    }

    func testSecureShelf() throws {
        try assertPackageRenders("app.macmaxxing.secure-shelf")
    }

    func testClipboardHistory() throws {
        try assertPackageRenders("app.macmaxxing.clipboard-history")
    }

    func testScreenshotShelf() throws {
        try assertPackageRenders("app.macmaxxing.screenshot-shelf")
    }

    func testMedia() throws {
        // Includes 8x4: the recipe set follows the manifest's allowed sizes.
        try assertPackageRenders("app.macmaxxing.media")
    }

    /// Liquid Glass artwork tint (accented scrubber/transport + waveform) stays inside the safe inset.
    func testMediaWithArtworkTint() throws {
        try assertPackageRenders("app.macmaxxing.media", mediaArtworkTint: true)
    }

    func testFileShelf() throws {
        try assertPackageRenders("app.macmaxxing.file-shelf")
    }

    // Phase 4a: Weather and Focus Timer.
    func testWeather() throws {
        try assertPackageRenders("app.macmaxxing.weather")
    }

    func testFocusTimer() throws {
        try assertPackageRenders("app.macmaxxing.focus-timer")
    }

    // W2: Window Layout and Screen Recorder.
    func testWindowLayout() throws {
        try assertPackageRenders("app.macmaxxing.window-layout")
    }

    func testScreenRecorder() throws {
        try assertPackageRenders("app.macmaxxing.screen-recorder")
    }

    func testQuickNotes() throws {
        try assertPackageRenders("app.macmaxxing.quick-notes")
    }

    func testDevTools() throws {
        try assertPackageRenders("app.macmaxxing.dev-tools")
    }

    func testArchiveExtractor() throws {
        try assertPackageRenders("app.macmaxxing.archive-extractor")
    }

    func testPasswordGenerator() throws {
        try assertPackageRenders("app.macmaxxing.password-generator")
    }

    func testPortableApps() throws {
        try assertPackageRenders("app.macmaxxing.portable-apps")
        try assertPackageRenders("app.macmaxxing.portable-apps", surfaceStyle: .glass)
    }

    // Liquid Glass "Sade kartlar": quiet headers, no passive fills, calm states; same safe-inset budget.
    func testGlassRepresentativePackages() throws {
        for id in ["system-health", "internet-health", "media", "current-power", "ai-usage", "file-shelf", "weather"] {
            try assertPackageRenders("app.macmaxxing.\(id)", surfaceStyle: .glass)
            // Solid reference renders (before-state previews).
            try assertPackageRenders("app.macmaxxing.\(id)", surfaceStyle: .solid)
        }
    }

    /// The calm glass error state ("Widget kullanılamıyor") stays inside the safe inset in every size.
    func testGlassUnavailableStateRendersWithinSafeInset() throws {
        let envelope = try PackageTestSupport.envelope("app.macmaxxing.system-health")
        let states = try PackageTestSupport.states("app.macmaxxing.system-health")
        let model = PackageTestSupport.model(envelope, state: states["full"] ?? .object([:]), status: .failed(L10n.tr("Widget kullanılamıyor")))
        for style in [WidgetCardSurfaceStyle.glass, .solid] {
            for size in envelope.manifest.presentation.allowedSizes {
                let frame = PackageTestSupport.frameSize(for: size)
                let image = try renderTestBitmap(
                    AnyView(PackageWidgetTile(model: model, size: size, surface: .card, onAction: { _, _ in }, onOpenDetails: {})
                        .environment(\.colorScheme, .dark)
                        .environment(\.widgetCardSurfaceStyle, style)),
                    size: frame
                )
                writePackagePreview(image, name: "unavailable-\(style == .glass ? "glass" : "solid")-\(size.rawValue)")
                let scale = CGFloat(image.pixelsWide) / frame.width
                let inset = Int((WidgetSurfaceMetrics.safeContentInset(for: size) * scale).rounded(.down))
                let outside = PackageTestSupport.foregroundPixels(image, inset: inset, border: Int((2 * scale).rounded(.up)), minAlpha: style == .glass ? 0.8 : 0.5)
                XCTAssertEqual(outside, 0, "unavailable \(size.rawValue) \(style): content crosses the safe inset")
                XCTAssertGreaterThan(PackageTestSupport.visiblePixels(image), 200, "unavailable \(size.rawValue): drew nothing")
            }
        }
    }
}

// MARK: - Shared package test support

/// Loads official packages and their state fixtures from the repository.
enum PackageTestSupport {
    static var repositoryRoot: URL {
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    }

    /// The generated package file, from the bundled or the migration folder.
    static func envelope(_ id: String) throws -> WidgetPackageEnvelope {
        for folder in BundledPackageConformanceTests.folders {
            let url = repositoryRoot.appendingPathComponent(folder).appendingPathComponent("\(id).mxwidget")
            if FileManager.default.fileExists(atPath: url.path) {
                return try WidgetPackageDocument.decode(Data(contentsOf: url)).upgradedEnvelope()
            }
        }
        throw PackageTestSupportError.missingPackage(id)
    }

    /// `Fixtures/PackageStates/<id>.json`: `{full, empty, longText}` script states.
    static func states(_ id: String) throws -> [String: JSONValue] {
        let url = repositoryRoot.appendingPathComponent("Tests/MacMaxxingAppTests/Fixtures/PackageStates/\(id).json")
        guard case .object(let states) = try JSONDecoder().decode(JSONValue.self, from: Data(contentsOf: url)) else {
            throw PackageTestSupportError.invalidFixture(id)
        }
        for name in ["full", "empty", "longText"] where states[name] == nil {
            throw PackageTestSupportError.invalidFixture("\(id): missing \(name)")
        }
        return states
    }

    /// The tile model a running host would publish for `state` (settings mirrored, Turkish locale).
    static func model(_ envelope: WidgetPackageEnvelope, state: JSONValue, status: WidgetRuntimeStatus = .running) -> PackageTileModel {
        let presentation = PackageWidgetLocale.presentation(of: envelope, languages: ["tr"])
        return PackageTileModel(
            title: presentation.title,
            symbol: presentation.systemImageName,
            accent: PackageWidgetAccent.role(for: presentation),
            envelope: envelope,
            state: PackageWidgetSettings.mirroring(envelope.manifest.defaultSettings, into: state),
            status: status,
            locale: PackageWidgetLocale.select(from: envelope.locales, languages: ["tr"])
        )
    }

    /// A tile frame at the real dashboard grid metrics.
    static func frameSize(for size: AppWidgetSize) -> NSSize {
        let span = WidgetGridLayout.span(for: size)
        let unit = CGFloat(NotchPanelLayout.dashboardGridRowHeight)
        let gap = CGFloat(NotchPanelLayout.dashboardGridRowSpacing)
        return NSSize(
            width: CGFloat(span.columns) * unit + CGFloat(max(0, span.columns - 1)) * gap,
            height: CGFloat(span.rows) * unit + CGFloat(max(0, span.rows - 1)) * gap
        )
    }

    /// The detail popup: `dashboardPopupHeight` tall at the (fixed, so narrowest) detail width.
    static let detailSize = NSSize(width: 600, height: CGFloat(NotchPanelLayout.dashboardPopupHeight))

    /// `minAlpha` 0.8 for Liquid Glass: the translucent card surface (and its edge highlight) stays below it,
    /// while text and symbols composited over it end up above.
    static func isForeground(_ color: NSColor?, minAlpha: CGFloat = 0.5) -> Bool {
        guard let color = color?.usingColorSpace(.deviceRGB) else { return false }
        return color.alphaComponent > minAlpha && max(color.redComponent, color.greenComponent, color.blueComponent) > 0.36
    }

    /// Foreground pixels between `border` and `inset` pixels from the edge.
    static func foregroundPixels(_ image: NSBitmapImageRep, inset: Int, border: Int, minAlpha: CGFloat = 0.5) -> Int {
        var count = 0
        for y in border..<(image.pixelsHigh - border) {
            for x in border..<(image.pixelsWide - border)
            where (x < inset || x >= image.pixelsWide - inset || y < inset || y >= image.pixelsHigh - inset)
                && isForeground(image.colorAt(x: x, y: y), minAlpha: minAlpha) {
                count += 1
            }
        }
        return count
    }

    static func visiblePixels(_ image: NSBitmapImageRep) -> Int {
        var count = 0
        for y in stride(from: 0, to: image.pixelsHigh, by: 4) {
            for x in stride(from: 0, to: image.pixelsWide, by: 4) where (image.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.2 {
                count += 1
            }
        }
        return count
    }
}

enum PackageTestSupportError: Error {
    case missingPackage(String)
    case invalidFixture(String)
}

/// W5: every declared size at real grid metrics in the full, empty and long-text states keeps its
/// content inside `safeContentInset` and draws something; the detail recipe at 420 pt keeps clear
/// of the popup edge in the full, loading, unavailable and long-text states.
@MainActor
func assertPackageRenders(_ id: String, requiresDetail: Bool = true, mediaArtworkTint: Bool = false, surfaceStyle: WidgetCardSurfaceStyle = .solid, file: StaticString = #filePath, line: UInt = #line) throws {
    let envelope = try PackageTestSupport.envelope(id)
    let states = try PackageTestSupport.states(id)
    let sizes = envelope.manifest.presentation.allowedSizes
    XCTAssertTrue(sizes.contains(.twoByThree) && sizes.contains(.twoByFour), "\(id) must support 2x3 and 2x4", file: file, line: line)

    for size in sizes {
        XCTAssertNotNil(envelope.views[size.rawValue], "\(id): no recipe for \(size.rawValue)", file: file, line: line)
        let frame = PackageTestSupport.frameSize(for: size)
        for name in ["full", "empty", "longText"] {
            let model = PackageTestSupport.model(envelope, state: states[name] ?? .object([:]))
            let image = try renderTestBitmap(
                AnyView(PackageWidgetTile(model: model, size: size, surface: .card, onAction: { _, _ in }, onOpenDetails: {})
                    .environment(\.colorScheme, .dark)
                    .environment(\.widgetMediaArtworkTintEnabled, mediaArtworkTint)
                    .environment(\.widgetCardSurfaceStyle, surfaceStyle)),
                size: frame
            )
            writePackagePreview(image, name: "\(id.split(separator: ".").last ?? "")-\(surfaceStyle == .glass ? "glass" : "solid")-\(size.rawValue)-\(name)")
            let scale = CGFloat(image.pixelsWide) / frame.width
            let inset = Int((WidgetSurfaceMetrics.safeContentInset(for: size) * scale).rounded(.down))
            let outside = PackageTestSupport.foregroundPixels(image, inset: inset, border: Int((2 * scale).rounded(.up)), minAlpha: surfaceStyle == .glass ? 0.8 : 0.5)
            XCTAssertEqual(outside, 0, "\(id) \(size.rawValue) \(name): content crosses the safe inset", file: file, line: line)
            XCTAssertGreaterThan(PackageTestSupport.visiblePixels(image), 200, "\(id) \(size.rawValue) \(name): drew nothing", file: file, line: line)
        }
    }

    // Command tiles have no detail recipe (AGENTS exempts commands).
    guard requiresDetail || envelope.views["detail"] != nil else { return }
    let full = PackageTestSupport.model(envelope, state: states["full"] ?? .object([:]))
    let detailStates: [(String, PackageTileModel)] = [
        ("full", full),
        ("longText", PackageTestSupport.model(envelope, state: states["longText"] ?? .object([:]))),
        ("loading", PackageTestSupport.model(envelope, state: .object([:]), status: .starting)),
        ("unavailable", PackageTestSupport.model(envelope, state: states["full"] ?? .object([:]), status: .failed(L10n.tr("Widget kullanılamıyor"))))
    ]
    XCTAssertNotNil(envelope.views["detail"], "\(id): no detail recipe", file: file, line: line)
    for (name, model) in detailStates {
        let image = try renderTestBitmap(
            AnyView(PackageWidgetTile(model: model, size: .fourByFour, surface: .detail, onAction: { _, _ in }, onOpenDetails: {}, onClose: {})
                .environment(\.colorScheme, .dark)
                .environment(\.widgetMediaArtworkTintEnabled, mediaArtworkTint)
                .environment(\.widgetCardSurfaceStyle, surfaceStyle)),
            size: PackageTestSupport.detailSize
        )
        writePackagePreview(image, name: "\(id.split(separator: ".").last ?? "")-\(surfaceStyle == .glass ? "glass" : "solid")-detail-\(name)")
        let scale = CGFloat(image.pixelsWide) / PackageTestSupport.detailSize.width
        // 3 pt: the popup's own border stroke is surface, not content.
        let edge = PackageTestSupport.foregroundPixels(image, inset: Int(12 * scale), border: Int((3 * scale).rounded(.up)), minAlpha: surfaceStyle == .glass ? 0.8 : 0.5)
        XCTAssertEqual(edge, 0, "\(id) detail \(name): content reaches the popup edge", file: file, line: line)
        XCTAssertGreaterThan(PackageTestSupport.visiblePixels(image), 1_000, "\(id) detail \(name): drew nothing", file: file, line: line)
    }
}

/// Writes a PNG when `MACMAXXING_PACKAGE_PREVIEW_DIR` is set (visual review only).
func writePackagePreview(_ image: NSBitmapImageRep, name: String) {
    guard let directory = ProcessInfo.processInfo.environment["MACMAXXING_PACKAGE_PREVIEW_DIR"] else { return }
    let url = URL(fileURLWithPath: directory, isDirectory: true)
    try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    try? image.representation(using: .png, properties: [:])?.write(to: url.appendingPathComponent("\(name).png"))
}
