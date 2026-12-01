import AppKit
import Foundation
import MacMaxxingCore
import SwiftUI

// MARK: - Settings

@MainActor
final class NotchNotificationsSettings: ObservableObject {
    static let allowedDurations: [Int] = [4, 6, 10]

    @Published var hidePreview: Bool { didSet { store.set(hidePreview, for: "hidePreview") } }
    @Published var suppressDuringFocus: Bool { didSet { store.set(suppressDuringFocus, for: "suppressDuringFocus") } }
    @Published var duration: Int { didSet { store.set(duration, for: "duration") } }
    @Published var excludedApps: [String] { didSet { store.setValue(excludedApps, for: "excludedApps") } }
    /// Session-only: the watchdog tripped, parsing is off until the app restarts.
    @Published var structureUnrecognized = false

    let store: FeatureDefaults

    init(store: FeatureDefaults) {
        self.store = store
        hidePreview = store.bool("hidePreview", default: false)
        suppressDuringFocus = store.bool("suppressDuringFocus", default: false)
        let stored = store.integer("duration", default: 6)
        duration = Self.allowedDurations.contains(stored) ? stored : 6
        excludedApps = store.value("excludedApps", as: [String].self) ?? []
    }

    func isExcluded(_ appName: String) -> Bool {
        excludedApps.contains { $0.caseInsensitiveCompare(appName) == .orderedSame }
    }

    func toggleExclusion(_ appName: String) {
        if let index = excludedApps.firstIndex(where: { $0.caseInsensitiveCompare(appName) == .orderedSame }) {
            excludedApps.remove(at: index)
        } else {
            excludedApps.append(appName)
        }
    }
}

// MARK: - Entries

/// One notification as kept in memory. Never written to disk.
struct NotificationEntry: Identifiable, Equatable {
    let id: UUID
    var appName: String
    var title: String
    var subtitle: String?
    var body: String?
    var receivedAt: Date
    var previewHidden: Bool
    var isStack: Bool
    var signature: String
    var actions: [BannerAction]

    var canOpen: Bool { true }
    var canClose: Bool { actions.contains { $0.kind == .close } }
}

/// Newest-first, bounded, memory only.
struct NotificationRingBuffer {
    static let defaultLimit = 10
    let limit: Int
    private(set) var entries: [NotificationEntry] = []

    init(limit: Int = NotificationRingBuffer.defaultLimit) { self.limit = max(1, limit) }

    mutating func append(_ entry: NotificationEntry) {
        entries.insert(entry, at: 0)
        if entries.count > limit { entries.removeLast(entries.count - limit) }
    }

    mutating func removeAll() { entries.removeAll() }
}

/// After this many unrecognised banners in a row the structure is considered unknown.
struct NotificationParseWatchdog {
    static let threshold = 5
    private(set) var consecutiveFailures = 0
    var isTripped: Bool { consecutiveFailures >= Self.threshold }

    mutating func recordUnrecognized() { consecutiveFailures += 1 }
    mutating func recordRecognized() { consecutiveFailures = 0 }
}

/// What may be shown for a banner, given the privacy mode. Pure.
enum NotificationPresentation {
    struct Text: Equatable {
        var title: String
        var subtitle: String?
        var body: String?
    }

    static func text(for banner: ParsedBanner, hidePreview: Bool) -> Text {
        if hidePreview { return Text(title: banner.appName, subtitle: nil, body: L10n.tr("Yeni bildirim")) }
        return Text(title: banner.title, subtitle: banner.subtitle, body: banner.body)
    }

    static func preview(of text: Text) -> String? {
        let line = (text.body ?? text.subtitle)?.replacingOccurrences(of: "\n", with: " ")
        guard let line, !line.isEmpty else { return nil }
        return String(line.prefix(80))
    }
}

// MARK: - App lookup

struct InstalledAppInfo: Identifiable, Equatable {
    var name: String
    var url: URL
    var id: String { name }
}

@MainActor
protocol NotificationAppResolving: AnyObject {
    func icon(forAppNamed name: String) -> NSImage?
    func activate(appNamed name: String) -> Bool
}

/// Resolves the sender by display name: running apps first, then the installed applications folders.
@MainActor
final class NotificationAppResolver: NotificationAppResolving {
    private var cache: [InstalledAppInfo]?

    func installedApps() -> [InstalledAppInfo] {
        if let cache { return cache }
        var found: [String: InstalledAppInfo] = [:]
        let roots = ["/Applications", "/System/Applications", "/System/Applications/Utilities",
                     "/Applications/Utilities", NSHomeDirectory() + "/Applications"]
        for root in roots {
            let urls = (try? FileManager.default.contentsOfDirectory(
                at: URL(fileURLWithPath: root), includingPropertiesForKeys: nil)) ?? []
            for url in urls where url.pathExtension == "app" {
                let name = url.deletingPathExtension().lastPathComponent
                if found[name.lowercased()] == nil { found[name.lowercased()] = InstalledAppInfo(name: name, url: url) }
            }
        }
        let list = found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        cache = list
        return list
    }

    func runningApp(named name: String) -> NSRunningApplication? {
        NSWorkspace.shared.runningApplications.first {
            $0.activationPolicy == .regular && $0.localizedName?.caseInsensitiveCompare(name) == .orderedSame
        }
    }

    func icon(forAppNamed name: String) -> NSImage? {
        if let icon = runningApp(named: name)?.icon { return icon }
        guard let app = installedApps().first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return nil }
        return NSWorkspace.shared.icon(forFile: app.url.path)
    }

    func activate(appNamed name: String) -> Bool {
        if let running = runningApp(named: name) { return running.activate() }
        guard let app = installedApps().first(where: { $0.name.caseInsensitiveCompare(name) == .orderedSame }) else { return false }
        NSWorkspace.shared.openApplication(at: app.url, configuration: NSWorkspace.OpenConfiguration())
        return true
    }
}

// MARK: - Controller

/// Turns banners into live activities and owns the in-memory history. No system access of its own:
/// the source, the app lookup, the Focus reader and the clock are injected.
@MainActor
final class NotchNotificationsController: ObservableObject {
    static let activityID = "notch-notifications.current"
    static let priority = 38
    /// The same content seen again within this window is the same banner re-scanned.
    static let duplicateWindow: TimeInterval = 8

    let settings: NotchNotificationsSettings
    private let center: LiveActivityCenter
    private let source: NotificationBannerSource
    private let apps: NotificationAppResolving
    private let focus: () -> FocusStatus?
    private let now: () -> Date

    private(set) var ring = NotificationRingBuffer()
    private(set) var watchdog = NotificationParseWatchdog()
    /// Entries of the current burst, newest first (those that arrived while the pill was still showing).
    @Published private(set) var burst: [NotificationEntry] = []
    @Published var cardIndex = 0
    private var onScreen: Set<String> = []
    private var lastSeen: [String: Date] = [:]
    private var burstEndsAt: Date = .distantPast
    private(set) var isRunning = false

    var onOpenCard: () -> Void = {}
    var onCloseCard: () -> Void = {}

    init(settings: NotchNotificationsSettings, center: LiveActivityCenter, source: NotificationBannerSource,
         apps: NotificationAppResolving, focus: @escaping () -> FocusStatus? = { FocusStatusReader.current() },
         now: @escaping () -> Date = Date.init) {
        self.settings = settings
        self.center = center
        self.source = source
        self.apps = apps
        self.focus = focus
        self.now = now
    }

    var recent: [NotificationEntry] { ring.entries }
    var currentEntry: NotificationEntry? { burst.indices.contains(cardIndex) ? burst[cardIndex] : nil }
    /// Older entries of the burst that "Sonrakiler" can still step through.
    var olderCount: Int { max(0, burst.count - 1 - cardIndex) }

    // MARK: Lifecycle

    @discardableResult
    func start() -> Bool {
        guard !isRunning else { return true }
        source.onWindows = { [weak self] windows in self?.ingest(windows: windows) }
        guard source.start() else { source.onWindows = nil; return false }
        isRunning = true
        return true
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        source.stop()
        source.onWindows = nil
        center.end(id: Self.activityID)
        ring.removeAll()
        burst = []
        cardIndex = 0
        onScreen = []
        lastSeen = [:]
        onCloseCard()
    }

    // MARK: Ingest

    func ingest(windows: [AXNodeSnapshot]) {
        guard isRunning else { return }
        if windows.isEmpty { onScreen = []; return }
        var seenNow: Set<String> = []
        for window in windows {
            switch NotificationBannerParser.classify(window) {
            case .ignored:
                continue
            case .unrecognized:
                guard !settings.structureUnrecognized else { continue }
                watchdog.recordUnrecognized()
                if watchdog.isTripped {
                    settings.structureUnrecognized = true
                    center.end(id: Self.activityID)
                }
            case .banner(let banner):
                guard !settings.structureUnrecognized else { continue }
                watchdog.recordRecognized()
                seenNow.insert(banner.signature)
                guard !onScreen.contains(banner.signature) else { continue }
                present(banner)
            }
        }
        onScreen = seenNow
    }

    private func present(_ banner: ParsedBanner) {
        let time = now()
        if let last = lastSeen[banner.signature], time.timeIntervalSince(last) < Self.duplicateWindow { return }
        guard !settings.isExcluded(banner.appName) else { return }
        if settings.suppressDuringFocus, focus()?.isActive == true { return }
        lastSeen[banner.signature] = time
        lastSeen = lastSeen.filter { time.timeIntervalSince($0.value) < Self.duplicateWindow * 4 }

        let text = NotificationPresentation.text(for: banner, hidePreview: settings.hidePreview)
        let entry = NotificationEntry(
            id: UUID(), appName: banner.appName, title: text.title, subtitle: text.subtitle, body: text.body,
            receivedAt: time, previewHidden: settings.hidePreview, isStack: banner.isStack,
            signature: banner.signature, actions: banner.actions
        )
        ring.append(entry)
        if time > burstEndsAt { burst = [] }
        burst.insert(entry, at: 0)
        if burst.count > NotificationRingBuffer.defaultLimit { burst.removeLast() }
        cardIndex = 0
        burstEndsAt = time.addingTimeInterval(TimeInterval(settings.duration))
        post(entry, at: time)
    }

    private func post(_ entry: NotificationEntry, at time: Date) {
        let icon = apps.icon(forAppNamed: entry.appName)
        let preview = NotificationPresentation.preview(of: .init(title: entry.title, subtitle: entry.subtitle, body: entry.body))
        let activity = LiveActivity(
            id: Self.activityID, kind: .notifications, priority: Self.priority,
            leading: icon.map { .image($0) } ?? .symbol("bell.fill"),
            trailing: .twoLine(entry.title, preview),
            tint: .white,
            accessibilityLabel: entry.previewHidden
                ? L10n.tr("Bildirim: \(entry.appName)")
                : L10n.tr("Bildirim: \(entry.appName), \(entry.title)"),
            expiresAt: burstEndsAt,
            tapAction: { [weak self] in self?.onOpenCard() }
        )
        center.post(activity)
    }

    // MARK: Card actions

    func showOlder() {
        guard olderCount > 0 else { return }
        cardIndex += 1
    }

    /// Presses the banner's own open action when it is still on screen, otherwise activates the sender.
    @discardableResult
    func openCurrent() -> Bool {
        guard let entry = currentEntry else { return false }
        var done = false
        if let action = entry.actions.first(where: { $0.kind == .open }) {
            done = source.perform(action, onBannerWithSignature: entry.signature)
        }
        if !done { done = apps.activate(appNamed: entry.appName) }
        dismissCurrent()
        return done
    }

    /// Performs the banner's close action when present; always dismisses our own pill and card.
    @discardableResult
    func closeCurrent() -> Bool {
        guard let entry = currentEntry else { return false }
        var done = false
        if let action = entry.actions.first(where: { $0.kind == .close }) {
            done = source.perform(action, onBannerWithSignature: entry.signature)
        }
        dismissCurrent()
        return done
    }

    func dismissCurrent() {
        center.end(id: Self.activityID)
        burst = []
        cardIndex = 0
        burstEndsAt = .distantPast
        onCloseCard()
    }
}
