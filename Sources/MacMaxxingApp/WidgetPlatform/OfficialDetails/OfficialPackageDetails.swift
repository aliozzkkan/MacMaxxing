import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SwiftUI

/// Host-side typed handles to the capabilities the native official details read. They are set
/// where the app creates its capabilities and are never reachable from a package script: a script
/// only ever goes through `WidgetHostBridge` and the registry's grant and user-action gates.
@MainActor
final class OfficialDetailSources {
    var systemHealth: SystemHealthCapability?
    var awake: SystemAwakeCapability?
    var media: MediaNowPlayingCapability?
    var aiUsage: AIUsageCapability?
    var calendar: CalendarEventsCapability?
    var reminders: RemindersCapability?
    var github: GitHubNotificationsCapability?
    var powerMetrics: PowerMetricsCapability?
    var powerProcesses: PowerProcessesCapability?
    var systemControls: SystemControlsCapability?
    var deviceBatteries: DeviceBatteriesCapability?
    var timeMachine: TimeMachineCapability?
    var localServers: LocalServersCapability?
    var networkHealth: NetworkHealthCapability?
    var clipboard: ClipboardHistoryCapability?
    var screenshots: ScreenshotsHistoryCapability?
    var files: FilesShelfCapability?
    var secureShelf: SecureShelfCapability?
    var video: VideoDownloadCapability?
    var sony: SonyHeadphonesCapability?
    var camera: CameraStudioCapability?
    var teleprompter: TeleprompterCapability?

    init() {}
}

/// What a native official detail receives for one placed instance.
struct OfficialDetailContext {
    let instance: WidgetInstanceID
    /// The package's localized title and symbol as the tile shows them.
    let title: String
    let symbol: String
    let sources: OfficialDetailSources
    let onClose: () -> Void
    /// The instance's resolved package settings (manifest defaults overlaid with stored values).
    var settings: [String: JSONValue] = [:]
    /// The instance's grid size (AI Usage's provider limit follows it).
    var size: AppWidgetSize = .fourByFour
    /// Writes one declared package setting of this instance (the same value the Settings window edits).
    var updateSetting: (String, JSONValue) -> Void = { _, _ in }
}

/// One registered native detail: the factory plus the chrome the old built-in details had
/// (`IslandWidgetDetailPopup`: 18 pt inset and `islandPopupBackground`; Keep Awake drew its own).
struct OfficialDetailEntry {
    var contentInset: CGFloat = 18
    var accent: Color = .green
    let make: @MainActor (OfficialDetailContext) -> AnyView
}

/// Package id → native SwiftUI detail view.
///
/// The registry answers only for an installed record that is trusted official
/// (`InstalledPackageRecord.isTrustedOfficial`: official id **and** bundled or official-catalog
/// origin). A community or developer package, even one that claims an official id, never resolves
/// here and keeps the recipe detail. See `.superpowers/sdd/details-restore-guide.md`.
enum OfficialPackageDetails {
    @MainActor
    static let entries: [WidgetPackageID: OfficialDetailEntry] = [
        WidgetPackageID(rawValue: "app.macmaxxing.system-health"): OfficialDetailEntry { context in
            AnyView(SystemHealthLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.keep-awake"): OfficialDetailEntry(contentInset: 0) { context in
            AnyView(AwakeLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.media"): OfficialDetailEntry(accent: .pink) { context in
            AnyView(NowPlayingLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.ai-usage"): OfficialDetailEntry { context in
            AnyView(AIUsageLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.calendar"): OfficialDetailEntry { context in
            AnyView(CalendarLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.reminders"): OfficialDetailEntry { context in
            AnyView(RemindersLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.next-meeting"): OfficialDetailEntry { context in
            AnyView(NextMeetingLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.github-center"): OfficialDetailEntry { context in
            AnyView(GitHubCenterLiveDetail(context: context))
        },
        // Power, system and status group (Power Center ... Internet Health).
        WidgetPackageID(rawValue: "app.macmaxxing.current-power"): OfficialDetailEntry(contentInset: 0) { context in
            AnyView(PowerCenterLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.app-power"): OfficialDetailEntry { context in
            AnyView(AppPowerLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.system-controls"): OfficialDetailEntry { context in
            AnyView(SystemControlsLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.device-batteries"): OfficialDetailEntry { context in
            AnyView(DeviceBatteriesLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.time-machine"): OfficialDetailEntry { context in
            AnyView(TimeMachineLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.local-servers"): OfficialDetailEntry { context in
            AnyView(LocalServersLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.internet-health"): OfficialDetailEntry { context in
            AnyView(InternetHealthLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.clipboard-history"): OfficialDetailEntry { context in
            AnyView(ClipboardHistoryLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.screenshot-shelf"): OfficialDetailEntry { context in
            AnyView(ScreenshotShelfLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.file-shelf"): OfficialDetailEntry { context in
            AnyView(FileShelfLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.secure-shelf"): OfficialDetailEntry { context in
            AnyView(SecureShelfLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.video-downloader"): OfficialDetailEntry { context in
            AnyView(VideoDownloaderLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.sony-headphones"): OfficialDetailEntry(contentInset: 0, accent: .blue) { context in
            AnyView(SonyHeadphonesLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.camera"): OfficialDetailEntry { context in
            AnyView(CameraLiveDetail(context: context))
        },
        WidgetPackageID(rawValue: "app.macmaxxing.teleprompter"): OfficialDetailEntry { context in
            AnyView(TeleprompterLiveDetail(context: context))
        }
    ]

    /// The native detail for an installed record, or nil (recipe detail). Never answers for a
    /// record that is not trusted official.
    @MainActor
    static func entry(for record: InstalledPackageRecord?) -> OfficialDetailEntry? {
        guard let record, record.isTrustedOfficial else { return nil }
        return entries[record.envelope.manifest.id]
    }

    /// The native detail for a placed instance: its installed record must be trusted official and
    /// the tile must run (a revoked, permission-less or missing package keeps the recipe's state panel).
    @MainActor
    static func entry(for instance: WidgetInstanceID, in host: PackageWidgetHost) -> (entry: OfficialDetailEntry, model: PackageTileModel)? {
        guard let model = host.tiles[instance], model.unavailable == nil,
              let id = instance.widget.packageID,
              let entry = entry(for: host.record(for: id)) else { return nil }
        return (entry, model)
    }
}

/// The old detail popup chrome around a native official detail.
struct OfficialDetailSurface: View {
    let entry: OfficialDetailEntry
    let content: AnyView
    @State private var reportedAccent: Color?

    var body: some View {
        content
            .padding(entry.contentInset)
            .background(islandPopupBackground(accent: reportedAccent ?? entry.accent))
            .onPreferenceChange(OfficialDetailAccentKey.self) { reportedAccent = $0 }
    }
}

/// A native detail's current chrome tint, reported from its live data (nil: the entry's own accent).
struct OfficialDetailAccentKey: PreferenceKey {
    static let defaultValue: Color? = nil
    static func reduce(value: inout Color?, nextValue: () -> Color?) { value = nextValue() ?? value }
}

extension View {
    /// Tints the detail popup like the old `IslandWidgetDetailPopup`: blue when empty, orange when a
    /// permission is needed, red when unavailable; live data keeps the entry's own accent.
    func detailChrome(_ state: PackageDetailAvailability) -> some View {
        preference(key: OfficialDetailAccentKey.self, value: state == .available ? nil : state.detailAccent)
    }

    func detailChrome(_ state: DetailWidgetState) -> some View {
        preference(key: OfficialDetailAccentKey.self, value: state == .available ? nil : state.tint)
    }

    func detailChrome(_ state: StatusDetailState) -> some View {
        preference(key: OfficialDetailAccentKey.self, value: state == .available ? nil : state.tint)
    }
}

// MARK: - System Health

private struct SystemHealthLiveDetail: View {
    let context: OfficialDetailContext
    @State private var rows: [OfficialWidgetRow] = []

    var body: some View {
        SystemHealthDetailView(symbol: context.symbol, rows: rows, onClose: context.onClose)
            .task {
                guard let capability = context.sources.systemHealth else { return }
                while !Task.isCancelled {
                    if let snapshot = await capability.latestSnapshot() { rows = snapshot.rows }
                    try? await Task.sleep(for: .seconds(2))
                }
            }
    }
}

// MARK: - Keep Awake

@MainActor
private struct AwakeLiveDetail: View {
    let context: OfficialDetailContext
    @State private var status: AwakeSessionStatus
    @State private var options: AwakeOptions

    init(context: OfficialDetailContext) {
        self.context = context
        _status = State(initialValue: context.sources.awake?.latestStatus() ?? .inactive)
        _options = State(initialValue: context.sources.awake?.options ?? AwakeOptions())
    }

    var body: some View {
        AwakeControlDetailView(
            status: status,
            options: options,
            onClose: context.onClose,
            onActivate: { minutes, indefinite in
                var arguments: [String: JSONValue] = [:]
                if let minutes { arguments["minutes"] = .number(Double(minutes)) }
                if indefinite { arguments["indefinite"] = .bool(true) }
                call("activate", .object(arguments))
            },
            onDeactivate: { call("deactivate", .object([:])) },
            onConfigure: { updated in
                options = updated
                call("configure", .object([
                    "allowsDisplaySleep": .bool(updated.allowsDisplaySleep),
                    "lidClosed": .bool(updated.lidClosed),
                    "lowBatteryProtection": .bool(updated.lowBatteryProtection),
                    "lowBatteryThreshold": .number(Double(updated.lowBatteryThreshold)),
                    "notifications": .bool(updated.notifications)
                ]))
            }
        )
        .task {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private func refresh() {
        guard let capability = context.sources.awake else { return }
        status = capability.latestStatus()
        options = capability.options
    }

    /// A user click, so the capability's user-action methods apply.
    private func call(_ method: String, _ arguments: JSONValue) {
        guard let capability = context.sources.awake else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: method, arguments: arguments)
            refresh()
        }
    }
}

// MARK: - Media

@MainActor
private struct NowPlayingLiveDetail: View {
    let context: OfficialDetailContext
    @State private var snapshot: NowPlayingSnapshot?

    init(context: OfficialDetailContext) {
        self.context = context
        _snapshot = State(initialValue: context.sources.media?.latestSnapshot)
    }

    var body: some View {
        NowPlayingDetailView(
            title: context.title,
            symbol: context.symbol,
            snapshot: snapshot,
            actions: WidgetDetailMediaActions(
                playPause: { call("playPause") },
                next: { call("next") },
                previous: { call("previous") },
                skipBackward: { call("skip", .object(["seconds": .number(-15)])) },
                skipForward: { call("skip", .object(["seconds": .number(15)])) },
                openSource: { call("openSource") }
            ),
            onClose: context.onClose
        )
        .task {
            while !Task.isCancelled {
                snapshot = context.sources.media?.latestSnapshot
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// A user click, so the capability's user-action methods apply.
    private func call(_ method: String, _ arguments: JSONValue = .object([:])) {
        guard let capability = context.sources.media else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: method, arguments: arguments)
            snapshot = capability.latestSnapshot
        }
    }
}

// MARK: - Shelves, downloads, headphones, camera and teleprompter

/// A capability call result that is a bool.
private func shelfBoolResult(_ value: JSONValue?) -> Bool {
    if case .bool(let flag)? = value { return flag }
    return false
}

private func shelfIDArguments(_ id: String) -> JSONValue {
    .object(["id": .string(id)])
}

@MainActor
private struct ClipboardHistoryLiveDetail: View {
    let context: OfficialDetailContext
    @State private var entries: [ClipboardHistoryEntry]

    init(context: OfficialDetailContext) {
        self.context = context
        _entries = State(initialValue: context.sources.clipboard?.latestEntries() ?? [])
    }

    var body: some View {
        ClipboardHistoryDetailView(
            title: context.title,
            symbol: context.symbol,
            entries: entries,
            onCopy: { id in await call("copy", id) },
            onCopyCleanLink: { id in await call("copyCleanLink", id) },
            onSetTags: { id, tags in await setTags(id, tags) },
            onClose: context.onClose
        )
        .detailChrome(entries.isEmpty ? DetailWidgetState.empty : .available)
        .task {
            while !Task.isCancelled {
                entries = context.sources.clipboard?.latestEntries() ?? []
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// A user click, so the capability's user-action methods apply.
    private func call(_ method: String, _ id: String) async -> Bool {
        guard let capability = context.sources.clipboard else { return false }
        return shelfBoolResult(try? await capability.invoke(method: method, arguments: shelfIDArguments(id)))
    }

    /// A user action from the row menu: replaces the entry's labels.
    private func setTags(_ id: String, _ tags: [String]) async -> Bool {
        guard let capability = context.sources.clipboard else { return false }
        let arguments: JSONValue = .object(["id": .string(id), "tags": .array(tags.map(JSONValue.string))])
        guard (try? await capability.invoke(method: "setTags", arguments: arguments)) != nil else { return false }
        entries = capability.latestEntries()
        return true
    }
}

@MainActor
private struct ScreenshotShelfLiveDetail: View {
    let context: OfficialDetailContext
    @State private var listing: ScreenshotDetailListing

    init(context: OfficialDetailContext) {
        self.context = context
        _listing = State(initialValue: context.sources.screenshots?.detailListing()
            ?? ScreenshotDetailListing(items: [], scanStatus: .loading))
    }

    var body: some View {
        ScreenshotShelfDetailView(
            title: context.title,
            symbol: context.symbol,
            items: listing.items,
            scanStatus: listing.scanStatus,
            actions: actions,
            onClose: context.onClose
        )
        .detailChrome(chromeState)
        .task {
            while !Task.isCancelled {
                refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var chromeState: DetailWidgetState {
        if listing.scanStatus.isReady { return listing.items.isEmpty ? .empty : .available }
        return listing.scanStatus.needsFolderPermission ? .needsPermission : .unavailable
    }

    private func refresh() {
        if let value = context.sources.screenshots?.detailListing() { listing = value }
    }

    private var actions: ScreenshotShelfDetailActions {
        ScreenshotShelfDetailActions(
            preview: { item in call("preview", item.id) },
            readText: { path in ScreenReadingService.shared.read(path: path) },
            reveal: { path in ScreenshotHistoryActionService.reveal(path: path) },
            copyImage: { path in await ScreenshotHistoryActionService.copyImage(path: path) },
            copyPath: { path in ScreenshotHistoryActionService.copyPath(path: path) },
            trash: { item in
                guard let capability = context.sources.screenshots else { return false }
                let trashed = shelfBoolResult(try? await capability.invoke(method: "trash", arguments: shelfIDArguments(item.id)))
                refresh()
                return trashed
            },
            requestAccess: {
                guard let capability = context.sources.screenshots else { return }
                _ = try? await capability.invoke(method: "requestFolderAccess", arguments: .object([:]))
                refresh()
            },
            retry: {
                await context.sources.screenshots?.refreshNow()
                refresh()
            },
            actionablePath: { ScreenshotHistoryReader.actionablePath(for: $0) }
        )
    }

    private func call(_ method: String, _ id: String) {
        guard let capability = context.sources.screenshots else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: method, arguments: shelfIDArguments(id))
        }
    }
}

@MainActor
private struct FileShelfLiveDetail: View {
    let context: OfficialDetailContext
    @State private var entries: [FileShelfDetailEntry]
    @State private var jobs: [FileShelfJob] = []

    init(context: OfficialDetailContext) {
        self.context = context
        _entries = State(initialValue: Self.read(context))
    }

    var body: some View {
        FileShelfDetailView(
            title: context.title,
            symbol: context.symbol,
            entries: entries,
            jobs: jobs,
            onOpen: { entry in open(entry) },
            onTrayAction: { action, targets in runTray(action, targets) },
            onCancelJob: { id in
                guard let capability = context.sources.files else { return }
                Task { @MainActor in _ = try? await capability.invoke(method: "cancelJob", arguments: .object(["jobId": .string(id)])) }
            },
            onClose: context.onClose
        )
        .detailChrome(entries.isEmpty ? DetailWidgetState.empty : .available)
        .task {
            while !Task.isCancelled {
                entries = Self.read(context)
                jobs = context.sources.files?.detailJobs() ?? []
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// A user click, so the capability's user-action methods apply.
    private func runTray(_ action: FileShelfTrayAction, _ targets: [FileShelfDetailEntry]) {
        guard let capability = context.sources.files else { return }
        var arguments = action.call.extra
        arguments["ids"] = .array(targets.map { .string($0.id) })
        let method = action.call.method
        Task { @MainActor in
            if action == .trim {
                guard let first = targets.first(where: { $0.item.kind == .file }),
                      let range = await FileShelfTrimPrompt.present(for: URL(fileURLWithPath: first.item.path)) else { return }
                arguments["ids"] = .array([.string(first.id)])
                arguments["start"] = .number(range.start)
                arguments["end"] = .number(range.end)
            }
            _ = try? await capability.invoke(method: method, arguments: .object(arguments))
            jobs = capability.detailJobs()
        }
    }

    private static func read(_ context: OfficialDetailContext) -> [FileShelfDetailEntry] {
        (context.sources.files?.detailItems() ?? []).map { FileShelfDetailEntry(id: $0.id, item: $0.item) }
    }

    /// A user click: links open only when they are http(s), as the old built-in did.
    private func open(_ entry: FileShelfDetailEntry) {
        guard let capability = context.sources.files else { return }
        if entry.item.kind == .link {
            guard let url = URL(string: entry.item.path), ["http", "https"].contains(url.scheme?.lowercased() ?? "") else { return }
        }
        Task { @MainActor in
            _ = try? await capability.invoke(method: "open", arguments: shelfIDArguments(entry.id))
        }
    }
}

@MainActor
private struct SecureShelfLiveDetail: View {
    let context: OfficialDetailContext

    var body: some View {
        if let store = context.sources.secureShelf?.detailStore {
            SecureShelfDetailView(store: store, actions: actions, onClose: context.onClose)
        }
    }

    private var actions: SecureShelfDetailActions {
        SecureShelfDetailActions(
            unlock: { await call("unlock") },
            lock: { Task { @MainActor in await call("lock") } },
            pickFiles: { Task { @MainActor in await call("pickFiles") } },
            newNote: {
                guard case .object(let fields)? = await call("newNote"),
                      let id = fields["id"]?.stringValue else { return nil }
                return UUID(uuidString: id)
            },
            copyNote: { id in Task { @MainActor in await call("copyNote", shelfIDArguments(id.uuidString)) } },
            export: { id in Task { @MainActor in await call("export", shelfIDArguments(id.uuidString)) } },
            remove: { id in Task { @MainActor in await call("remove", shelfIDArguments(id.uuidString)) } }
        )
    }

    /// A user click, so the capability's user-action methods apply.
    @discardableResult
    private func call(_ method: String, _ arguments: JSONValue = .object([:])) async -> JSONValue? {
        guard let capability = context.sources.secureShelf else { return nil }
        return try? await capability.invoke(method: method, arguments: arguments)
    }
}

@MainActor
private struct VideoDownloaderLiveDetail: View {
    let context: OfficialDetailContext
    @State private var download: VideoDownloaderDetailDownload

    init(context: OfficialDetailContext) {
        self.context = context
        _download = State(initialValue: Self.read(context))
    }

    var body: some View {
        VideoDownloaderDetailView(
            title: context.title,
            symbol: context.symbol,
            download: download,
            onReveal: { call("reveal") },
            onDownloadFromClipboard: {
                guard VideoDownloadCapability.clipboardURL() != nil else { return false }
                call("startFromClipboard")
                return true
            },
            onCancel: { call("cancel") },
            onClose: context.onClose
        )
        .detailChrome(download.state)
        .task {
            while !Task.isCancelled {
                download = Self.read(context)
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private static func read(_ context: OfficialDetailContext) -> VideoDownloaderDetailDownload {
        context.sources.video.map { VideoDownloaderDetailDownload($0.latestStatus()) } ?? VideoDownloaderDetailDownload()
    }

    /// A user click, so the capability's user-action methods apply.
    private func call(_ method: String) {
        guard let capability = context.sources.video else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: method, arguments: .object([:]))
            download = Self.read(context)
        }
    }
}

@MainActor
private struct SonyHeadphonesLiveDetail: View {
    let context: OfficialDetailContext
    @State private var snapshot: SonyHeadphonesSnapshot
    @StateObject private var volumeModel = SystemOutputVolumeModel()

    init(context: OfficialDetailContext) {
        self.context = context
        _snapshot = State(initialValue: context.sources.sony?.latestSnapshot ?? SonyHeadphonesSnapshot())
    }

    var body: some View {
        SonyHeadphonesDetailView(
            snapshot: snapshot,
            volumePercent: volumeModel.percent,
            actions: actions,
            onClose: context.onClose
        )
        .task {
            await volumeModel.refresh()
        }
        .task {
            while !Task.isCancelled {
                if let value = context.sources.sony?.latestSnapshot { snapshot = value }
                try? await Task.sleep(for: .milliseconds(500))
            }
        }
    }

    private var actions: SonyHeadphonesDetailActions {
        SonyHeadphonesDetailActions(
            setNoiseControl: { mode in call("setNoiseControl", ["mode": .string(Self.name(of: mode, in: SonyHeadphonesCapability.noiseModes))]) },
            setAmbientLevel: { level in call("setAmbientLevel", ["value": .number(Double(level))]) },
            setFocusOnVoice: { enabled in call("setFocusOnVoice", ["enabled": .bool(enabled)]) },
            setEqualizer: { preset in call("setEqualizer", ["preset": .string(Self.name(of: preset, in: SonyHeadphonesCapability.equalizerPresets))]) },
            setSpeakToChat: { enabled in call("setSpeakToChat", ["enabled": .bool(enabled)]) },
            setSpeakToChatConfig: { config in
                call("setSpeakToChatConfig", [
                    "sensitivity": .string(Self.name(of: config.sensitivity, in: SonyHeadphonesCapability.sensitivities)),
                    "timeout": .string(Self.name(of: config.timeout, in: SonyHeadphonesCapability.timeouts))
                ])
            },
            setPauseWhenTakenOff: { enabled in call("setPauseWhenTakenOff", ["enabled": .bool(enabled)]) },
            setAutomaticPowerOff: { mode in call("setAutomaticPowerOff", ["mode": .string(Self.name(of: mode, in: SonyHeadphonesCapability.powerOffModes))]) },
            switchPlayback: { id in call("switchPlayback", ["deviceID": .string(id)]) },
            connect: { call("connect", [:]) },
            refresh: { call("refresh", [:]) },
            setVolume: { percent in volumeModel.set(percent) }
        )
    }

    private static func name<Value: Equatable>(of value: Value, in table: [(String, Value)]) -> String {
        table.first { $0.1 == value }?.0 ?? ""
    }

    /// A user click, so the capability's user-action methods apply.
    private func call(_ method: String, _ arguments: [String: JSONValue]) {
        guard let capability = context.sources.sony else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: method, arguments: .object(arguments))
            snapshot = capability.latestSnapshot
        }
    }
}

@MainActor
private struct CameraLiveDetail: View {
    let context: OfficialDetailContext
    @State private var authorization = CameraAuthorization.authorized

    var body: some View {
        CameraDetailView(
            title: context.title,
            symbol: context.symbol,
            state: authorization == .denied ? .needsPermission : .available,
            onOpenCamera: openStudio,
            onClose: context.onClose
        )
        .detailChrome(authorization == .denied ? DetailWidgetState.needsPermission : .available)
        .task {
            while !Task.isCancelled {
                if let capability = context.sources.camera { authorization = await capability.latestAuthorization() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// A user click, so the capability's user-action methods apply.
    private func openStudio() {
        guard let capability = context.sources.camera else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: "openStudio", arguments: .object([:]))
        }
    }
}

@MainActor
private struct TeleprompterLiveDetail: View {
    let context: OfficialDetailContext
    @State private var status = TeleprompterStatus(
        wordCount: 0, preview: L10n.tr("Metni ekleyip kaydırmayı başlat"), running: false, finished: false
    )

    var body: some View {
        TeleprompterDetailView(
            title: context.title,
            symbol: context.symbol,
            status: status,
            onOpen: open,
            onClose: context.onClose
        )
        .task {
            while !Task.isCancelled {
                if let capability = context.sources.teleprompter { status = await capability.latestStatus() }
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    /// A user click, so the capability's user-action methods apply.
    private func open() {
        guard let capability = context.sources.teleprompter else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: "openEditor", arguments: .object([:]))
        }
    }
}
