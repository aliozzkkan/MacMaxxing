import AppKit
import CoreGraphics
import Foundation
import MacMaxxingCore
import ScreenCaptureKit
import UniformTypeIdentifiers

enum ElementCaptureError: Error, Equatable {
    case permissionDenied
    case noDisplay
    case emptyRegion
    case failed
}

/// What the user chose, in global CG space (points, top-left origin of the primary display).
enum CaptureTarget: Equatable, Sendable {
    case rect(CGRect)
    case window(PickedWindow)
    case display(CaptureDisplay)
}

/// Grabs raw pixels. Production uses ScreenCaptureKit; tests use a fake so the real screen is never read.
protocol ElementCaptureEngine: Sendable {
    /// The whole display at native scale, without MacMaxxing's own windows.
    func captureDisplay(_ display: CaptureDisplay) async throws -> CGImage
    /// One window, even when partly covered.
    func captureWindow(_ window: PickedWindow, includeShadow: Bool) async throws -> CGImage
}

struct ScreenCaptureKitEngine: ElementCaptureEngine {
    func captureDisplay(_ display: CaptureDisplay) async throws -> CGImage {
        let content = try await Self.shareableContent()
        guard let scDisplay = content.displays.first(where: { $0.displayID == display.id }) else {
            throw ElementCaptureError.noDisplay
        }
        let own = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
        let filter = SCContentFilter(display: scDisplay, excludingApplications: own, exceptingWindows: [])
        let configuration = SCStreamConfiguration()
        let size = CaptureGeometry.pixelSize(of: display)
        configuration.width = Int(size.width)
        configuration.height = Int(size.height)
        configuration.showsCursor = false
        return try await Self.grab(filter, configuration)
    }

    func captureWindow(_ window: PickedWindow, includeShadow: Bool) async throws -> CGImage {
        let content = try await Self.shareableContent()
        guard let scWindow = content.windows.first(where: { $0.windowID == window.id }) else {
            throw ElementCaptureError.emptyRegion
        }
        let filter = SCContentFilter(desktopIndependentWindow: scWindow)
        let configuration = SCStreamConfiguration()
        let scale = CGFloat(filter.pointPixelScale)
        configuration.width = max(1, Int((filter.contentRect.width * scale).rounded()))
        configuration.height = max(1, Int((filter.contentRect.height * scale).rounded()))
        configuration.showsCursor = false
        configuration.ignoreShadowsSingleWindow = !includeShadow
        return try await Self.grab(filter, configuration)
    }

    private static func shareableContent() async throws -> SCShareableContent {
        do {
            return try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true)
        } catch {
            throw ElementCaptureError.permissionDenied
        }
    }

    private static func grab(_ filter: SCContentFilter, _ configuration: SCStreamConfiguration) async throws -> CGImage {
        do {
            return try await SCScreenshotManager.captureImage(contentFilter: filter, configuration: configuration)
        } catch {
            throw ElementCaptureError.failed
        }
    }
}

struct ElementCaptureOptions: Equatable, Sendable {
    var copyToClipboard = true
    var openMarkup = true
    var includeWindowShadow = false
}

/// Chosen target -> pixels -> PNG in the screenshot folder -> clipboard -> markup editor.
@MainActor
final class ElementCapturePipeline {
    private let engine: ElementCaptureEngine
    private let displays: () -> [CaptureDisplay]
    private let directory: () -> URL
    private let now: () -> Date
    private let ensureScreenAccess: () -> Bool
    private let copyPNG: (Data) -> Void
    private let openMarkup: (URL, CGImage) -> Void
    private let fileManager: FileManager

    init(engine: ElementCaptureEngine,
         displays: @escaping () -> [CaptureDisplay],
         directory: @escaping () -> URL = { ScreenshotHistoryReader.screenshotDirectory() },
         now: @escaping () -> Date = Date.init,
         ensureScreenAccess: @escaping () -> Bool,
         copyPNG: @escaping (Data) -> Void,
         openMarkup: @escaping (URL, CGImage) -> Void,
         fileManager: FileManager = .default) {
        self.engine = engine
        self.displays = displays
        self.directory = directory
        self.now = now
        self.ensureScreenAccess = ensureScreenAccess
        self.copyPNG = copyPNG
        self.openMarkup = openMarkup
        self.fileManager = fileManager
    }

    /// Captures `target`, saves and delivers it. Returns the file written.
    @discardableResult
    func run(_ target: CaptureTarget, options: ElementCaptureOptions) async throws -> URL {
        // Permission is requested here, the first time a capture is actually performed.
        guard ensureScreenAccess() else { throw ElementCaptureError.permissionDenied }
        let image = try await grab(target, options: options)
        let data = try Self.pngData(image)
        let url = try save(data)
        if options.copyToClipboard { copyPNG(data) }
        if options.openMarkup { openMarkup(url, image) }
        return url
    }

    func grab(_ target: CaptureTarget, options: ElementCaptureOptions) async throws -> CGImage {
        let all = displays()
        switch target {
        case .window(let window):
            return try await engine.captureWindow(window, includeShadow: options.includeWindowShadow)
        case .display(let display):
            return try await engine.captureDisplay(display)
        case .rect(let rect):
            guard let display = CaptureGeometry.display(bestFor: rect, in: all) else { throw ElementCaptureError.noDisplay }
            guard let pixelRect = CaptureGeometry.pixelRect(forGlobal: rect, on: display) else {
                throw ElementCaptureError.emptyRegion
            }
            let full = try await engine.captureDisplay(display)
            return try Self.crop(full, pixelRect: pixelRect, expectedSize: CaptureGeometry.pixelSize(of: display))
        }
    }

    /// `expectedSize` is what the display should produce; a differently sized capture is scaled proportionally.
    nonisolated static func crop(_ image: CGImage, pixelRect: CGRect, expectedSize: CGSize) throws -> CGImage {
        guard expectedSize.width > 0, expectedSize.height > 0 else { throw ElementCaptureError.failed }
        let sx = CGFloat(image.width) / expectedSize.width, sy = CGFloat(image.height) / expectedSize.height
        let scaled = CGRect(x: pixelRect.minX * sx, y: pixelRect.minY * sy,
                            width: pixelRect.width * sx, height: pixelRect.height * sy)
            .integral.intersection(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        guard !scaled.isNull, scaled.width >= 1, scaled.height >= 1, let cropped = image.cropping(to: scaled) else {
            throw ElementCaptureError.emptyRegion
        }
        return cropped
    }

    nonisolated static func pngData(_ image: CGImage) throws -> Data {
        let bytes = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(bytes, UTType.png.identifier as CFString, 1, nil) else {
            throw ElementCaptureError.failed
        }
        CGImageDestinationAddImage(destination, image, nil)
        guard CGImageDestinationFinalize(destination) else { throw ElementCaptureError.failed }
        return bytes as Data
    }

    private func save(_ data: Data) throws -> URL {
        let folder = directory()
        let scoped = ScreenshotFolderAccess.beginAccess(to: folder)
        defer { scoped?.stopAccessingSecurityScopedResource() }
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true)
        let date = now()
        while true {
            let url = CaptureFileNaming.uniqueURL(in: folder, date: date, exists: { [fileManager] in
                fileManager.fileExists(atPath: $0.path)
            })
            do {
                // Exclusive rename: a file that appears meanwhile is never replaced. The screenshot
                // marker lets the history and the shelf treat the capture like a system screenshot.
                try ScreenshotAnnotationService.writeAtomically(data, to: url, overwrite: false, marker: true)
                return url
            } catch let error as POSIXError where error.code == .EEXIST {
                continue
            }
        }
    }
}
