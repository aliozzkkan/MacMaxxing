import AppKit
import CoreGraphics
import Foundation

// MARK: - Tercihler

/// "Adayı gizle" kuralları. İkisi de varsayılan olarak kapalıdır.
struct IslandHidePreferences: Equatable, Sendable {
    static let fullscreenKey = "islandHideInFullscreen"
    static let appsKey = "islandHideApps"
    static let maximumApps = 50
    static let didChange = Notification.Name("MacMaxxingIslandHidePreferencesDidChange")

    var hidesInFullscreen = false
    var hiddenAppBundleIDs: [String] = []

    var isActive: Bool { hidesInFullscreen || !hiddenAppBundleIDs.isEmpty }

    static func load(from defaults: UserDefaults) -> IslandHidePreferences {
        IslandHidePreferences(
            hidesInFullscreen: defaults.object(forKey: fullscreenKey) as? Bool ?? false,
            hiddenAppBundleIDs: sanitized(defaults.stringArray(forKey: appsKey) ?? [])
        )
    }

    func save(to defaults: UserDefaults) {
        defaults.set(hidesInFullscreen, forKey: Self.fullscreenKey)
        if hiddenAppBundleIDs.isEmpty {
            defaults.removeObject(forKey: Self.appsKey)
        } else {
            defaults.set(Self.sanitized(hiddenAppBundleIDs), forKey: Self.appsKey)
        }
    }

    /// Kimlikler kırpılır, boşlar ve kopyalar atılır, sayı sınırlanır.
    static func sanitized(_ ids: [String]) -> [String] {
        var seen = Set<String>()
        return ids.compactMap { raw -> String? in
            let id = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !id.isEmpty, id.utf8.count <= 256, seen.insert(id.lowercased()).inserted else { return nil }
            return id
        }
        .prefix(maximumApps).map { $0 }
    }
}

// MARK: - Saf karar mantığı

/// Ekran listesindeki bir pencerenin kararlar için gereken özeti. Koordinatlar CoreGraphics
/// (sol üst köşe orijinli) düzenindedir.
struct IslandHideWindowSample: Equatable, Sendable {
    var ownerPID: Int32
    var ownerName: String
    var layer: Int
    var bounds: CGRect
    var alpha: Double = 1
}

struct IslandHideScreen: Equatable, Sendable {
    var id: String
    /// CoreGraphics düzeninde ekran çerçevesi.
    var bounds: CGRect
    /// Menü çubuğunun (çentikli ekranlarda çentiğin) yüksekliği.
    var menuBarHeight: CGFloat
}

struct IslandHideFrontmost: Equatable, Sendable {
    var bundleID: String?
    var pid: Int32
}

enum IslandHideDecision {
    private static let tolerance: CGFloat = 1.5
    /// Menü çubuğunun pencere katmanı (`kCGMainMenuWindowLevel`).
    static let menuBarLayer = 24

    /// Adanın gizlenmesi gereken ekranların kimlikleri.
    /// - Uygulama listesi: öndeki uygulama listedeyse tüm ekranlar.
    /// - Tam ekran: öndeki uygulamanın penceresi bir ekranı kaplıyorsa yalnızca o ekran.
    static func hiddenScreenIDs(
        preferences: IslandHidePreferences,
        frontmost: IslandHideFrontmost?,
        windows: [IslandHideWindowSample],
        screens: [IslandHideScreen],
        ownPID: Int32 = ProcessInfo.processInfo.processIdentifier
    ) -> Set<String> {
        guard preferences.isActive, let frontmost, frontmost.pid != ownPID else { return [] }
        if let bundleID = frontmost.bundleID,
           preferences.hiddenAppBundleIDs.contains(where: { $0.caseInsensitiveCompare(bundleID) == .orderedSame }) {
            return Set(screens.map(\.id))
        }
        guard preferences.hidesInFullscreen else { return [] }
        return Set(screens.filter { isFullscreen(on: $0, pid: frontmost.pid, windows: windows) }.map(\.id))
    }

    /// Öndeki uygulamanın bir penceresi ekranı kaplıyor ve menü çubuğu gizli mi?
    ///
    /// Tam ekran penceresi ya ekran çerçevesinin tamamıdır ya da (çentikli ekranlarda) çentiğin altındaki
    /// bölgedir. Yalnızca büyütülmüş (zoom) bir pencere de menü çubuğunun altında başlar; bu yüzden
    /// ikinci durumda menü çubuğu penceresinin ekranda olmaması da aranır.
    static func isFullscreen(
        on screen: IslandHideScreen,
        pid: Int32,
        windows: [IslandHideWindowSample]
    ) -> Bool {
        let frame = screen.bounds
        let menuBarShown = windows.contains { sample in
            sample.layer == menuBarLayer && sample.ownerName == "Window Server" && sample.alpha > 0
                && abs(sample.bounds.minY - frame.minY) <= tolerance
                && sample.bounds.minX >= frame.minX - tolerance && sample.bounds.maxX <= frame.maxX + tolerance
        }
        return windows.contains { window in
            guard window.ownerPID == pid, window.layer == 0, window.alpha > 0 else { return false }
            let bounds = window.bounds
            guard abs(bounds.minX - frame.minX) <= tolerance,
                  abs(bounds.maxX - frame.maxX) <= tolerance,
                  abs(bounds.maxY - frame.maxY) <= tolerance else { return false }
            if abs(bounds.minY - frame.minY) <= tolerance { return true }
            return !menuBarShown && bounds.minY - frame.minY <= screen.menuBarHeight + tolerance
        }
    }
}

// MARK: - Canlı izleyici

/// Öndeki uygulama ve tam ekran durumunu bildirimlerle izler; yoklama yapmaz.
/// Tam ekrana geçiş animasyonu bitince pencere çerçevesi oturduğundan, her olaydan sonra iki kısa gecikmeli
/// yeniden denetim yapılır.
@MainActor
final class IslandHideMonitor {
    private let defaults: UserDefaults
    private(set) var preferences = IslandHidePreferences()
    private(set) var hiddenScreenIDs: Set<String> = []
    var onChange: (() -> Void)?

    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private var settleTasks: [Task<Void, Never>] = []
    private var isStarted = false

    init(defaults: UserDefaults = AppPreferences.shared) {
        self.defaults = defaults
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true
        add(NSWorkspace.shared.notificationCenter, NSWorkspace.didActivateApplicationNotification)
        add(NSWorkspace.shared.notificationCenter, NSWorkspace.activeSpaceDidChangeNotification)
        add(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)
        add(NotificationCenter.default, IslandHidePreferences.didChange)
        add(NotificationCenter.default, .macMaxxingSettingsDidImport)
        refresh()
    }

    func isHidden(on screen: NSScreen?) -> Bool {
        guard let screen, !hiddenScreenIDs.isEmpty else { return false }
        return hiddenScreenIDs.contains(IslandScreenResolver.displayID(of: screen))
    }

    private func add(_ center: NotificationCenter, _ name: Notification.Name) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.eventReceived() }
        }
        observers.append((center, token))
    }

    private func eventReceived() {
        refresh()
        guard preferences.isActive else { return }
        settleTasks.forEach { $0.cancel() }
        settleTasks = [0.6, 1.6].map { delay in
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard !Task.isCancelled else { return }
                self?.refresh()
            }
        }
    }

    /// Kurallar kapalıysa pencere listesi hiç okunmaz.
    func refresh() {
        preferences = IslandHidePreferences.load(from: defaults)
        let hidden: Set<String>
        if preferences.isActive, let app = NSWorkspace.shared.frontmostApplication {
            hidden = IslandHideDecision.hiddenScreenIDs(
                preferences: preferences,
                frontmost: IslandHideFrontmost(bundleID: app.bundleIdentifier, pid: app.processIdentifier),
                windows: preferences.hidesInFullscreen ? Self.windowSamples() : [],
                screens: Self.screens()
            )
        } else {
            hidden = []
        }
        guard hidden != hiddenScreenIDs else { return }
        hiddenScreenIDs = hidden
        onChange?()
    }

    private static func windowSamples() -> [IslandHideWindowSample] {
        let raw = CGWindowListCopyWindowInfo([.optionOnScreenOnly], kCGNullWindowID) as? [[String: Any]] ?? []
        return raw.compactMap { entry in
            guard let boundsDictionary = entry[kCGWindowBounds as String] as? NSDictionary,
                  let bounds = CGRect(dictionaryRepresentation: boundsDictionary as CFDictionary),
                  let pid = entry[kCGWindowOwnerPID as String] as? Int32,
                  let layer = entry[kCGWindowLayer as String] as? Int else { return nil }
            return IslandHideWindowSample(
                ownerPID: pid,
                ownerName: entry[kCGWindowOwnerName as String] as? String ?? "",
                layer: layer,
                bounds: bounds,
                alpha: entry[kCGWindowAlpha as String] as? Double ?? 1
            )
        }
    }

    private static func screens() -> [IslandHideScreen] {
        NSScreen.screens.compactMap { screen in
            guard let number = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber else {
                return nil
            }
            let displayID = CGDirectDisplayID(number.uint32Value)
            return IslandHideScreen(
                id: IslandScreenResolver.displayID(of: screen),
                bounds: CGDisplayBounds(displayID),
                menuBarHeight: max(screen.safeAreaInsets.top, IslandScreenResolver.menuBarHeight(of: screen))
            )
        }
    }
}
