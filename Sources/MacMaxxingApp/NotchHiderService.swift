import MacMaxxingCore
import AppKit
import CoreGraphics
import Foundation
import ScreenCaptureKit
import UniformTypeIdentifiers
import os

private let notchHiderLog = Logger(subsystem: "com.local.MacMaxxing", category: "NotchHider")

enum NotchHiderState: Equatable, Sendable {
    case visible
    case hidden
    case working
    case unsupported
    /// The strip is in place, but macOS draws its own menu bar background above it.
    case blockedByMenuBarBackground
    case failed(String)

    var isHidden: Bool {
        self == .hidden
    }

    var primaryText: String {
        switch self {
        case .visible: return L10n.tr("Görünüyor")
        case .hidden: return L10n.tr("Gizlendi")
        case .working: return L10n.tr("Hazırlanıyor")
        case .unsupported: return L10n.tr("Desteklenmiyor")
        case .blockedByMenuBarBackground: return L10n.tr("Menü arka planı açık")
        case .failed: return L10n.tr("İşlem başarısız")
        }
    }

    var secondaryText: String {
        switch self {
        case .visible: return L10n.tr("Üst şeridi siyahlaştır")
        case .hidden: return L10n.tr("Kapat")
        case .working: return L10n.tr("Hazırlanıyor")
        case .unsupported: return L10n.tr("Çentikli dahili ekran bulunamadı")
        case .blockedByMenuBarBackground: return L10n.tr("Menü Çubuğu ayarlarında arka planı kapat")
        case .failed(let message): return message
        }
    }
}

/// Hides the notch with a black strip behind the menu bar.
///
/// macOS picks the menu bar text color from the wallpaper luminance only, so a
/// window strip alone leaves dark text invisible on light wallpapers. Like other
/// notch hiders, the service therefore always shows a copy of the wallpaper with
/// a black top band: it captures the wallpaper as currently shown (dynamic and
/// aerial wallpapers become a still), sets the copy, and restores the original
/// wallpaper store entries when turned off.
@MainActor
final class NotchHiderService {
    typealias WallpaperCapture = @MainActor (NSScreen) async -> CGImage?

    private let fileManager: FileManager
    private let screenProvider: () -> NSScreen?
    private let readWallpaper: (NSScreen) -> URL?
    private let writeWallpaper: (URL, NSScreen) throws -> Void
    private let captureWallpaper: WallpaperCapture
    private let menuBarBackgroundVisible: () -> Bool
    private let wallpaperStoreURL: URL
    private let restartWallpaperAgent: (_ force: Bool) -> Void
    private let requestScreenCaptureAccess: () -> Void
    private let patchCooldown: TimeInterval
    private let restoreRetryInterval: TimeInterval
    private let legacyCacheRoot: URL
    /// `true` when the menu bar currently draws light (white) text, `nil` when unknown.
    var menuBarUsesLightText: () -> Bool?
    private var desiredHiddenState = false
    private var hasCheckedLegacyWallpaper = false
    private var isProcessing = false
    private var lastFailedPatch: (wallpaper: URL?, date: Date)?
    private var lastPatchDate: Date?
    /// The store selection the current copy was made from; `nil` inside means a
    /// wallpaper that is not an image file (aerial, dynamic, colour).
    private var lastPatchSource: URL??
    private var hasRequestedScreenCapture = false
    private var restoreAttempts = 0
    private var lastRestoreDate: Date?
    /// Re-checked once at launch so a copy left behind by a previous run is restored.
    private var storeMayHavePatchedEntries = true
    private var monitorTask: Task<Void, Never>?
    private(set) var stripWindow: NotchHiderStripPanel?
    var onStateChange: (() -> Void)?
    private(set) var state: NotchHiderState = .unsupported {
        didSet {
            guard oldValue != state else { return }
            onStateChange?()
        }
    }

    private var patchedWallpaperDirectory: URL { legacyCacheRoot.appendingPathComponent("wallpaper", isDirectory: true) }
    private var storeBackupURL: URL { legacyCacheRoot.appendingPathComponent("wallpaper-store-backup.plist") }

    init(
        fileManager: FileManager = .default,
        screenProvider: @escaping () -> NSScreen? = { NotchHiderService.notchedBuiltInScreen() },
        readWallpaper: @escaping (NSScreen) -> URL? = { NotchHiderService.currentWallpaper(on: $0) },
        writeWallpaper: @escaping (URL, NSScreen) throws -> Void = { url, screen in
            try NSWorkspace.shared.setDesktopImageURL(url, for: screen, options: [
                .imageScaling: NSImageScaling.scaleProportionallyUpOrDown.rawValue,
                .allowClipping: true,
            ])
        },
        captureWallpaper: @escaping WallpaperCapture = { await NotchHiderService.captureDisplayedWallpaper(on: $0) },
        menuBarUsesLightText: @escaping () -> Bool? = { nil },
        wallpaperStoreURL: URL = NotchHiderService.defaultWallpaperStoreURL,
        restartWallpaperAgent: @escaping (_ force: Bool) -> Void = { NotchHiderService.restartSystemWallpaperAgent(force: $0) },
        requestScreenCaptureAccess: @escaping () -> Void = { _ = CGRequestScreenCaptureAccess() },
        legacyCacheRoot: URL? = nil,
        menuBarBackgroundVisible: @escaping () -> Bool = { NotchHiderService.systemMenuBarBackgroundVisible() },
        patchCooldown: TimeInterval = 5,
        restoreRetryInterval: TimeInterval = 10,
        monitorsChanges: Bool = true
    ) {
        self.patchCooldown = patchCooldown
        self.restoreRetryInterval = restoreRetryInterval
        self.menuBarBackgroundVisible = menuBarBackgroundVisible
        self.fileManager = fileManager
        self.screenProvider = screenProvider
        self.readWallpaper = readWallpaper
        self.writeWallpaper = writeWallpaper
        self.captureWallpaper = captureWallpaper
        self.menuBarUsesLightText = menuBarUsesLightText
        self.wallpaperStoreURL = wallpaperStoreURL
        self.restartWallpaperAgent = restartWallpaperAgent
        self.requestScreenCaptureAccess = requestScreenCaptureAccess
        self.legacyCacheRoot = legacyCacheRoot ?? fileManager.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/MacMaxxing/NotchHider")
        refreshState()
        if monitorsChanges {
            monitorTask = Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleepWhileActive(for: Self.monitorInterval, tolerance: .milliseconds(500)) } catch { return }
                    guard let self else { return }
                    await self.reconcileWallpaper()
                }
            }
        }
    }

    /// Steady-state period of the wallpaper monitor; retry/cool-down timing is date based.
    static let monitorInterval: Duration = .seconds(2)

    deinit { monitorTask?.cancel() }

    func refreshState() {
        guard let screen = screenProvider() else {
            stripWindow?.orderOut(nil)
            state = .unsupported
            return
        }
        guard desiredHiddenState else {
            stripWindow?.orderOut(nil)
            if !isProcessing, state != .working { state = .visible }
            return
        }
        let frame = Self.stripFrame(screenFrame: screen.frame,
            notchHeight: screen.safeAreaInsets.top,
            menuBarHeight: max(NSStatusBar.system.thickness, screen.frame.maxY - screen.visibleFrame.maxY))
        let window: NotchHiderStripPanel
        if let stripWindow {
            window = stripWindow
        } else {
            window = NotchHiderStripPanel(contentRect: frame,
                styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
            window.backgroundColor = .black
            window.isOpaque = true
            window.hasShadow = false
            window.ignoresMouseEvents = true
            window.hidesOnDeactivate = false
            window.isMovable = false
            window.isReleasedWhenClosed = false
            window.level = NSWindow.Level(rawValue: Int(CGWindowLevelForKey(.mainMenuWindow)) - 1)
            window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
            self.stripWindow = window
        }
        if window.frame != frame { window.setFrame(frame, display: true) }
        if !window.isVisible { window.orderFrontRegardless() }
        guard !isProcessing else { return }
        if case .failed = state, lastFailedPatch != nil { return }
        state = menuBarBackgroundVisible() ? .blockedByMenuBarBackground : .hidden
    }

    /// macOS 26+ "Show menu bar background" draws a material at the menu bar level,
    /// above any window that still leaves the menu titles visible.
    nonisolated static func systemMenuBarBackgroundVisible() -> Bool {
        let key = "SLSMenuBarUseBlurredAppearance" as CFString
        CFPreferencesAppSynchronize(kCFPreferencesAnyApplication)
        return CFPreferencesGetAppBooleanValue(key, kCFPreferencesAnyApplication, nil)
    }

    static let menuBarSettingsURL = URL(string: "x-apple.systempreferences:com.apple.ControlCenter-Settings.extension")

    func toggle() async { await setHidden(!desiredHiddenState) }

    func setHidden(_ shouldHide: Bool) async {
        if desiredHiddenState != shouldHide {
            lastFailedPatch = nil
            lastPatchSource = nil
            restoreAttempts = 0
            lastRestoreDate = nil
        }
        desiredHiddenState = shouldHide
        if !hasCheckedLegacyWallpaper, let screen = screenProvider() {
            hasCheckedLegacyWallpaper = true
            do { try restoreLegacyWallpaperIfNeeded(on: screen) }
            catch {
                state = .failed(L10n.tr("Orijinal duvar kâğıdı bulunamadı"))
                return
            }
        }
        await reconcileWallpaper()
    }

    /// Called every second: keeps the strip in place and the wallpaper copy in sync
    /// with the preference, the selected wallpaper and the current Space.
    func reconcileWallpaper() async {
        guard !isProcessing else { return }
        refreshState()
        guard let screen = screenProvider() else { return }
        if desiredHiddenState {
            guard !menuBarBackgroundVisible() else { return }
            if let lastPatchDate, Date().timeIntervalSince(lastPatchDate) < patchCooldown { return }
            let current = readWallpaper(screen)
            // Always show the copy, so the menu text never turns dark. The store's
            // display entry can lag behind per-Space wallpapers, so dark menu text
            // also triggers a new copy even when the entry still names one of ours.
            let textIsDark = menuBarUsesLightText() == false
            let needsCopy = !isPatchedWallpaper(current) && lastPatchSource != .some(current)
            guard textIsDark || needsCopy else { return }
            if let lastFailedPatch, lastFailedPatch.wallpaper == current,
               Date().timeIntervalSince(lastFailedPatch.date) < 30 { return }
            await patchWallpaper(on: screen)
        } else if storeMayHavePatchedEntries {
            guard storeContainsPatchedWallpaper() else {
                storeMayHavePatchedEntries = false
                restoreAttempts = 0
                try? fileManager.removeItem(at: patchedWallpaperDirectory)
                try? fileManager.removeItem(at: storeBackupURL)
                if !isProcessing { state = .visible }
                return
            }
            // WallpaperAgent may still be restarting; give each attempt time to settle.
            if let lastRestoreDate, Date().timeIntervalSince(lastRestoreDate) < restoreRetryInterval { return }
            guard restoreAttempts < 3 else {
                state = .failed(L10n.tr("Orijinal duvar kâğıdı bulunamadı"))
                return
            }
            restoreOriginalWallpapers(forceAgentRestart: restoreAttempts > 0)
        }
    }

    nonisolated static func stripFrame(screenFrame: NSRect, notchHeight: CGFloat, menuBarHeight: CGFloat) -> NSRect {
        let height = max(notchHeight, menuBarHeight)
        return NSRect(x: screenFrame.minX, y: screenFrame.maxY - height,
            width: screenFrame.width, height: height)
    }

    // MARK: - Wallpaper copy

    private func patchWallpaper(on screen: NSScreen) async {
        isProcessing = true
        state = .working
        defer { isProcessing = false; refreshState() }
        let sourceWallpaper = readWallpaper(screen)
        do {
            try backUpWallpaperStore()
            var image = await captureWallpaper(screen)
            if image == nil, let sourceWallpaper, fileManager.fileExists(atPath: sourceWallpaper.path),
               let source = CGImageSourceCreateWithURL(sourceWallpaper as CFURL, nil) {
                image = CGImageSourceCreateImageAtIndex(source, 0, nil)
            }
            guard let image else { throw NotchHiderError.wallpaperUnavailable }
            let scale = max(1, screen.backingScaleFactor)
            let menuBarHeight = max(screen.safeAreaInsets.top, NSStatusBar.system.thickness,
                screen.frame.maxY - screen.visibleFrame.maxY)
            guard let processed = Self.imageWithBlackTopBar(image,
                pixelSize: CGSize(width: screen.frame.width * scale, height: screen.frame.height * scale),
                topBarHeight: (menuBarHeight * scale).rounded(.up)) else { throw NotchHiderError.imageUnreadable }
            try fileManager.createDirectory(at: patchedWallpaperDirectory, withIntermediateDirectories: true)
            let output = patchedWallpaperDirectory.appendingPathComponent(UUID().uuidString).appendingPathExtension("png")
            guard let destination = CGImageDestinationCreateWithURL(output as CFURL, UTType.png.identifier as CFString, 1, nil) else {
                throw NotchHiderError.imageCannotBeWritten
            }
            CGImageDestinationAddImage(destination, processed, nil)
            guard CGImageDestinationFinalize(destination) else { throw NotchHiderError.imageCannotBeWritten }
            // The preference or the selected wallpaper may have changed while capturing.
            guard desiredHiddenState, readWallpaper(screen) == sourceWallpaper else {
                notchHiderLog.notice("Wallpaper copy discarded: preference or wallpaper changed")
                try? fileManager.removeItem(at: output)
                return
            }
            Self.selectedImageURLCache.invalidate()
            try writeWallpaper(output, screen)
            Self.selectedImageURLCache.invalidate()
            storeMayHavePatchedEntries = true
            lastPatchDate = Date()
            lastPatchSource = .some(sourceWallpaper)
            lastFailedPatch = nil
            // The store is updated asynchronously; never delete the copy just set.
            removeUnusedPatchedWallpapers(keeping: output)
            notchHiderLog.notice("Wallpaper copy with black menu bar band applied")
            state = .hidden
        } catch {
            lastFailedPatch = (sourceWallpaper, Date())
            if case NotchHiderError.wallpaperUnavailable = error, !hasRequestedScreenCapture {
                // Only a still capture works for wallpapers that are not image files.
                hasRequestedScreenCapture = true
                requestScreenCaptureAccess()
            }
            notchHiderLog.error("Wallpaper copy failed: \(String(describing: error), privacy: .public)")
            state = .failed(Self.userMessage(for: error))
        }
    }

    /// Keeps the first-seen original for every store entry, so restoring after
    /// several Spaces were patched brings each of them back.
    private func backUpWallpaperStore() throws {
        guard let snapshot = Self.readPropertyList(at: wallpaperStoreURL) else { return }
        var backup = snapshot
        if let previous = Self.readPropertyList(at: storeBackupURL) {
            backup = Self.replacingPatchedEntries(in: snapshot, from: previous, marker: patchedWallpaperMarker).plist
        }
        try fileManager.createDirectory(at: legacyCacheRoot, withIntermediateDirectories: true)
        let data = try PropertyListSerialization.data(fromPropertyList: backup, format: .binary, options: 0)
        try data.write(to: storeBackupURL, options: .atomic)
    }

    private func restoreOriginalWallpapers(forceAgentRestart: Bool) {
        restoreAttempts += 1
        lastRestoreDate = Date()
        guard let current = Self.readPropertyList(at: wallpaperStoreURL) else { return }
        guard let backup = Self.readPropertyList(at: storeBackupURL) else {
            state = .failed(L10n.tr("Orijinal duvar kâğıdı bulunamadı"))
            return
        }
        let result = Self.replacingPatchedEntries(in: current, from: backup, marker: patchedWallpaperMarker)
        guard result.replaced > 0,
              let data = try? PropertyListSerialization.data(fromPropertyList: result.plist, format: .binary, options: 0),
              (try? data.write(to: wallpaperStoreURL, options: .atomic)) != nil else {
            Self.selectedImageURLCache.invalidate()
            state = .failed(L10n.tr("Orijinal duvar kâğıdı bulunamadı"))
            return
        }
        Self.selectedImageURLCache.invalidate()
        restartWallpaperAgent(forceAgentRestart)
        notchHiderLog.notice("Restored \(result.replaced) original wallpaper entries")
        // The backup and copies are removed only once the store is verified clean.
        state = .visible
    }

    private func removeUnusedPatchedWallpapers(keeping kept: URL) {
        guard let files = try? fileManager.contentsOfDirectory(at: patchedWallpaperDirectory, includingPropertiesForKeys: nil),
              let store = try? Data(contentsOf: wallpaperStoreURL) else { return }
        let referenced = Self.referencedWallpaperURLs(in: store).map { $0.lastPathComponent }
        for file in files where file.lastPathComponent != kept.lastPathComponent
            && !referenced.contains(file.lastPathComponent) {
            try? fileManager.removeItem(at: file)
        }
    }

    private var patchedWallpaperMarker: String { patchedWallpaperDirectory.standardizedFileURL.path }

    private func isPatchedWallpaper(_ url: URL?) -> Bool {
        guard let url else { return false }
        return url.standardizedFileURL.deletingLastPathComponent().path == patchedWallpaperMarker
    }

    private func storeContainsPatchedWallpaper() -> Bool {
        guard let store = Self.readPropertyList(at: wallpaperStoreURL) else { return false }
        return Self.containsPatchedEntry(store, marker: patchedWallpaperMarker)
    }

    // MARK: - Wallpaper store

    nonisolated static var defaultWallpaperStoreURL: URL {
        FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/com.apple.wallpaper/Store/Index.plist")
    }

    /// launchd restarts the agent, which then reloads the store. A forced restart
    /// keeps a stuck agent from writing its old selection back on exit.
    nonisolated static func restartSystemWallpaperAgent(force: Bool) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/killall")
        process.arguments = force ? ["-KILL", "WallpaperAgent"] : ["WallpaperAgent"]
        try? process.run()
    }

    nonisolated private static func readPropertyList(at url: URL) -> Any? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        return try? PropertyListSerialization.propertyList(from: data, format: nil)
    }

    /// Image file URLs named by every `Desktop` choice in the store.
    nonisolated static func referencedWallpaperURLs(in data: Data) -> [URL] {
        guard let store = try? PropertyListSerialization.propertyList(from: data, format: nil) else { return [] }
        var urls: [URL] = []
        func walk(_ node: Any) {
            if let dictionary = node as? [String: Any] {
                if let desktop = dictionary["Desktop"] as? [String: Any] { urls += desktopImageURLs(desktop) }
                dictionary.values.forEach(walk)
            } else if let array = node as? [Any] {
                array.forEach(walk)
            }
        }
        walk(store)
        return urls
    }

    nonisolated private static func desktopImageURLs(_ desktop: [String: Any]) -> [URL] {
        guard let content = desktop["Content"] as? [String: Any],
              let choices = content["Choices"] as? [[String: Any]] else { return [] }
        return choices.compactMap { choice in
            guard let data = choice["Configuration"] as? Data,
                  let configuration = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
                  let url = configuration["url"] as? [String: Any],
                  let relative = url["relative"] as? String else { return nil }
            return URL(string: relative)
        }
    }

    nonisolated private static func isPatchedDesktop(_ desktop: Any?, marker: String) -> Bool {
        guard let desktop = desktop as? [String: Any] else { return false }
        return desktopImageURLs(desktop).contains { $0.standardizedFileURL.deletingLastPathComponent().path == marker }
    }

    nonisolated static func containsPatchedEntry(_ store: Any, marker: String) -> Bool {
        if let dictionary = store as? [String: Any] {
            if isPatchedDesktop(dictionary["Desktop"], marker: marker) { return true }
            return dictionary.values.contains { containsPatchedEntry($0, marker: marker) }
        }
        return false
    }

    /// Replaces every `Desktop` entry that points into `marker` with the entry at
    /// the same key path in `backup`. Other entries are left untouched.
    nonisolated static func replacingPatchedEntries(in store: Any, from backup: Any, marker: String) -> (plist: Any, replaced: Int) {
        guard var dictionary = store as? [String: Any], let backupDictionary = backup as? [String: Any] else {
            return (store, 0)
        }
        var replaced = 0
        for (key, value) in dictionary {
            guard let backupValue = backupDictionary[key] else {
                // Created after the backup (a new Space, for example) while the copy
                // was set: drop it so macOS falls back to the restored defaults.
                if containsPatchedEntry([key: value], marker: marker) {
                    dictionary.removeValue(forKey: key)
                    replaced += 1
                }
                continue
            }
            if key == "Desktop", isPatchedDesktop(value, marker: marker) {
                if !isPatchedDesktop(backupValue, marker: marker) {
                    dictionary[key] = backupValue
                    replaced += 1
                }
            } else {
                let result = replacingPatchedEntries(in: value, from: backupValue, marker: marker)
                dictionary[key] = result.plist
                replaced += result.replaced
            }
        }
        return (dictionary, replaced)
    }

    // MARK: - Capture and rendering

    /// Captures only the system wallpaper window of the given screen, so desktop
    /// icons, widgets and app windows are never baked into the copy. Requires the
    /// Screen Recording permission; never prompts for it.
    static func captureDisplayedWallpaper(on screen: NSScreen) async -> CGImage? {
        guard CGPreflightScreenCaptureAccess(),
              let primaryHeight = NSScreen.screens.first?.frame.height,
              let content = try? await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: true) else {
            return nil
        }
        let target = CGRect(x: screen.frame.minX, y: primaryHeight - screen.frame.maxY,
            width: screen.frame.width, height: screen.frame.height)
        guard let window = content.windows.first(where: {
            $0.owningApplication?.bundleIdentifier == "com.apple.WindowManager" && $0.title == "Wallpaper"
                && $0.frame.integral == target.integral
        }) else { return nil }
        let configuration = SCStreamConfiguration()
        let scale = max(1, screen.backingScaleFactor)
        configuration.width = Int(window.frame.width * scale)
        configuration.height = Int(window.frame.height * scale)
        configuration.showsCursor = false
        return try? await SCScreenshotManager.captureImage(
            contentFilter: SCContentFilter(desktopIndependentWindow: window), configuration: configuration)
    }

    nonisolated static func imageWithBlackTopBar(_ image: CGImage, pixelSize: CGSize, topBarHeight: CGFloat) -> CGImage? {
        let width = max(1, Int(pixelSize.width.rounded()))
        let height = max(1, Int(pixelSize.height.rounded()))
        guard let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB) ?? CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let target = CGSize(width: width, height: height)
        let fill = max(target.width / CGFloat(image.width), target.height / CGFloat(image.height))
        let drawSize = CGSize(width: CGFloat(image.width) * fill, height: CGFloat(image.height) * fill)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: (target.width - drawSize.width) / 2, y: (target.height - drawSize.height) / 2,
            width: drawSize.width, height: drawSize.height))
        context.setFillColor(CGColor(gray: 0, alpha: 1))
        context.fill(CGRect(x: 0, y: target.height - topBarHeight, width: target.width, height: topBarHeight))
        return context.makeImage()
    }

    private static func userMessage(for error: Error) -> String {
        switch error {
        case NotchHiderError.wallpaperUnavailable:
            return L10n.tr("Açık duvar kâğıdında yazıların görünmesi için Ekran Kaydı izni gerekli")
        default:
            return L10n.tr("Duvar kâğıdı işlenemedi")
        }
    }

    // MARK: - Legacy migration

    // Only migrate an image currently selected from our old processed folder.
    // A new macOS wallpaper selection is never replaced by an old cache entry.
    private func restoreLegacyWallpaperIfNeeded(on screen: NSScreen) throws {
        guard let currentURL = readWallpaper(screen),
              currentURL.standardizedFileURL.deletingLastPathComponent().path
                == legacyCacheRoot.appendingPathComponent("processed").standardizedFileURL.path else { return }
        let originals = legacyCacheRoot.appendingPathComponent("original")
        let identifier = currentURL.deletingPathExtension().lastPathComponent
        guard let original = try fileManager.contentsOfDirectory(at: originals, includingPropertiesForKeys: nil)
            .first(where: { $0.deletingPathExtension().lastPathComponent == identifier }) else {
            throw CocoaError(.fileNoSuchFile)
        }
        guard readWallpaper(screen) == currentURL else { return }
        try writeWallpaper(original, screen)
    }

    // Modern built-in wallpapers can make NSWorkspace report DefaultDesktop or
    // a previously used file. Never use that fallback when the current selection
    // exists in the wallpaper store but is not an image file.
    private static func currentWallpaper(on screen: NSScreen) -> URL? {
        let storeURL = defaultWallpaperStoreURL
        guard FileManager.default.fileExists(atPath: storeURL.path) else {
            return NSWorkspace.shared.desktopImageURL(for: screen)
        }
        guard let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
              let uuid = CGDisplayCreateUUIDFromDisplayID(displayID)?.takeRetainedValue() else { return nil }
        let uuidString = CFUUIDCreateString(nil, uuid) as String
        return selectedImageURLCache.value(for: storeURL, displayID: uuidString) { data in
            selectedImageURL(in: data, displayID: uuidString)
        }
    }

    nonisolated static let selectedImageURLCache = SelectedWallpaperCache()

    nonisolated static func selectedImageURL(in data: Data, displayID: String) -> URL? {
        guard let store = (try? PropertyListSerialization.propertyList(from: data, format: nil)) as? [String: Any],
              let displays = store["Displays"] as? [String: Any],
              let display = displays[displayID] as? [String: Any],
              let desktop = display["Desktop"] as? [String: Any],
              let content = desktop["Content"] as? [String: Any],
              let choices = content["Choices"] as? [[String: Any]], choices.count == 1,
              let choice = choices.first,
              choice["Provider"] as? String == "com.apple.wallpaper.choice.image",
              let configurationData = choice["Configuration"] as? Data,
              let configuration = (try? PropertyListSerialization.propertyList(from: configurationData, format: nil)) as? [String: Any],
              configuration["type"] as? String == "imageFile",
              let urlDictionary = configuration["url"] as? [String: Any],
              let relative = urlDictionary["relative"] as? String,
              let url = URL(string: relative), url.isFileURL else { return nil }
        return url
    }

    private static func notchedBuiltInScreen() -> NSScreen? {
        NSScreen.screens.first { screen in
            guard let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID,
                  CGDisplayIsBuiltin(displayID) != 0 else {
                return false
            }
            return screen.auxiliaryTopLeftArea != nil && screen.auxiliaryTopRightArea != nil
        }
    }
}

/// Remembers the parsed wallpaper selection until the store file's modification date or size changes,
/// so the ~350 KB plist is not re-read and re-parsed on every monitor tick.
final class SelectedWallpaperCache: @unchecked Sendable {
    private struct Entry {
        let path: String
        let modified: Date
        let size: Int
        let displayID: String
        let result: URL?
    }

    private let lock = NSLock()
    private var entry: Entry?

    func invalidate() {
        lock.lock()
        entry = nil
        lock.unlock()
    }

    func value(for storeURL: URL, displayID: String, parse: (Data) -> URL?) -> URL? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: storeURL.path),
              let modified = attributes[.modificationDate] as? Date,
              let size = (attributes[.size] as? NSNumber)?.intValue else { return nil }
        lock.lock()
        if let entry, entry.path == storeURL.path, entry.modified == modified,
           entry.size == size, entry.displayID == displayID {
            lock.unlock()
            return entry.result
        }
        lock.unlock()
        guard let data = try? Data(contentsOf: storeURL) else { return nil }
        let result = parse(data)
        lock.lock()
        entry = Entry(path: storeURL.path, modified: modified, size: size, displayID: displayID, result: result)
        lock.unlock()
        return result
    }
}

private enum NotchHiderError: Error {
    case wallpaperUnavailable
    case imageUnreadable
    case imageCannotBeWritten
}

@MainActor
final class NotchHiderStripPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    // AppKit normally pushes windows below the menu bar. This anchored layer
    // must occupy the actual notch strip, rather than the content below it.
    override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
}
