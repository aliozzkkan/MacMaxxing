import AppKit
import EventKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Adanın dış dünyadan okuduğu veriler ve gönderdiği komutlar. Testlerde değiştirilebilir.
struct IslandDataSource: Sendable {
    var readMedia: @Sendable () -> NowPlayingSnapshot?
    var readCalendar: @Sendable () -> CalendarSnapshot
    var sendCommand: @Sendable (SystemMediaControlService.Command, String?) -> Void
    var seek: @Sendable (TimeInterval, String?) -> Void
    /// Ay görünümü için aralık okuması (başlangıç, bitiş).
    var readCalendarRange: @Sendable (Date, Date) -> CalendarSnapshot = { _, _ in
        CalendarSnapshot(status: .unavailable, events: [])
    }
    /// Karıştır / tekrarla durumu (yalnızca Müzik ve Spotify).
    var readPlaybackModes: @Sendable (String?) -> SystemMediaControlService.PlaybackModes? = { _ in nil }
    /// Senkron sözler; yalnızca kullanıcı sözleri açınca çağrılır. nil: ağ hatası.
    var fetchLyrics: @Sendable (LyricsQuery) async -> LyricsContent? = { _ in nil }
    /// Sıradaki bir Apple Music parçasını (kalıcı kimliğiyle) hemen çalar.
    var playQueueItem: @Sendable (String) -> Void = { _ in }

    static let live = IslandDataSource(
        readMedia: { SystemNowPlayingReader.read() },
        // İzin ASLA kendiliğinden istenmez; yalnızca kullanıcı düğmeye basınca istenir.
        readCalendar: { SystemCalendarReader.read(requestPermission: false, lookAheadHours: 24) },
        sendCommand: { command, appName in SystemMediaControlService.send(command, preferredAppName: appName) },
        seek: { position, appName in SystemMediaControlService.seek(to: position, preferredAppName: appName) },
        readCalendarRange: { start, end in SystemCalendarReader.readRange(from: start, to: end) },
        readPlaybackModes: { SystemMediaControlService.readPlaybackModes(appName: $0) },
        fetchLyrics: { await LyricsService.fetch($0) },
        playQueueItem: { SystemMediaControlService.playMusicTrack(databaseID: $0) }
    )
}

/// Bugünün takvim satırı.
struct IslandCalendarEntry: Identifiable, Equatable {
    let id: Int
    let title: String
    let timeText: String
    let colorHex: String?
    /// Etkinlik şu anda sürüyor mu.
    let isOngoing: Bool
    var startDate: Date?
    var endDate: Date?
    var meetingURL: URL?
}

struct IslandCalendarState: Equatable {
    var status: PermissionBackedStatus
    var entries: [IslandCalendarEntry]
    /// İlk okuma henüz bitmedi.
    var isLoading: Bool = false

    static let loading = IslandCalendarState(status: .available, entries: [], isLoading: true)
}

/// Ada düzeninin paylaşılan durumu: seçili sekme, oynatıcı, takvim ve raf verisi.
/// Panel gizliyken hiçbir yoklama çalışmaz.
@MainActor
final class IslandModel: ObservableObject {
    static let shared = IslandModel(homeStore: SettingsStore(), lyricsStore: .shared)

    /// Uygulama çalıştığı sürece hatırlanır; her açılışta Ana ile başlar.
    @Published var selectedTab: IslandTab = .home
    @Published private(set) var nowPlaying: NowPlayingSnapshot?
    @Published private(set) var lastPlayed: NowPlayingSnapshot?
    @Published private(set) var artwork: NSImage?
    @Published private(set) var accent: Color?
    @Published private(set) var mediaReadAt = Date()
    /// Karıştır / tekrarla; nil: kaynak desteklemiyor veya henüz okunmadı.
    @Published private(set) var playbackModes: SystemMediaControlService.PlaybackModes?
    /// Kullanıcı "Sözler"i açtı mı. Ağ isteği yalnızca bu açıkken yapılır.
    /// Medya sekmesindeki sayfa (oynatıcı / uygulama sesleri).
    @Published private(set) var mediaPage: IslandMediaPage = .player
    @Published private(set) var lyricsEnabled = false
    @Published private(set) var lyricsState = LyricsState.idle
    @Published private(set) var calendar = IslandCalendarState.loading
    // Takvim gezintisi (ay görünümü, seçili gün); mantık IslandCalendarBrowsing.swift içinde.
    @Published var calendarMode: IslandCalendarMode = .list
    @Published var visibleMonth = Date()
    /// `nil`: bugün.
    @Published var selectedDay: Date?
    @Published var monthEvents: [CalendarEvent] = []
    var lastMonthRead = Date.distantPast
    var monthReadKey: Date?
    @Published private(set) var shelfItems: [FileShelfItem] = []
    @Published private(set) var shelfJobLabel: String?
    /// Az önce adaya bırakılan dosyaların yolları; Raf sekmesindeki geçici eylem şeridini besler.
    @Published private(set) var recentShelfPaths: [String] = []
    private var recentShelfTask: Task<Void, Never>?
    /// Panel her görünür olduğunda artar; açılış sıralı girişini tetikler.
    @Published private(set) var openCount = 0
    /// Ana sekmenin özelleştirilebilir öğeleri; yalnızca `homeStore` varsa kalıcıdır.
    @Published private(set) var homeLayout = IslandHomeLayout.default
    /// Ana ekran düzenleme modu (öğeleri sürükle, boyutlandır, kaldır, ekle).
    @Published private(set) var isEditingHome = false
    private let homeStore: SettingsStore?
    /// Ana öğeleri değişince paket çalıştırıcısını eşitlemek için.
    var onHomeLayoutChanged: (() -> Void)?
    /// Ayarlardan: paneli açıp Ana ekran düzenlemesini başlatır.
    var onRequestHomeEditing: (() -> Void)?
    /// Widget seçicisinden: Widget Kütüphanesi'ni açar.
    var onRequestWidgetLibrary: (() -> Void)?
    /// Uygulama sesleri sayfası görünür olunca `true`, kapanınca `false`; yoklama yalnızca o sırada çalışır.
    var mixerPollingHook: ((Bool) -> Void)?
    /// Uygulama sesleri sayfasının modeli; testlerde değiştirilebilir.
    var mixer: ApplicationAudioMixer = .shared
    private var isMixerPolling = false

    func requestHomeEditing() {
        if let onRequestHomeEditing { onRequestHomeEditing() } else { beginEditingHome() }
    }

    var dataSource: IslandDataSource
    var shelf: (any FileShelfServing)?
    /// Raf değişince widget tarafını haberdar eder.
    var onShelfChanged: (() -> Void)?
    /// Takvim iznini mevcut izin yolu üzerinden ister.
    var onRequestCalendarAccess: (() -> Void)?

    static let mediaPollInterval: TimeInterval = 2
    static let calendarPollInterval: TimeInterval = 60

    private(set) var isPanelVisible = false
    private var pollTask: Task<Void, Never>?
    private var lastMediaRead = Date.distantPast
    private var lastCalendarRead = Date.distantPast
    private var artworkKey: String?
    private var mediaGeneration = 0
    private let lyricsStore: LyricsCache
    private var lyricsTask: Task<Void, Never>?
    private var lyricsKey: String?
    private var lastModesRead = Date.distantPast

    init(dataSource: IslandDataSource = .live, homeStore: SettingsStore? = nil, lyricsStore: LyricsCache = LyricsCache()) {
        self.lyricsStore = lyricsStore
        self.dataSource = dataSource
        self.homeStore = homeStore
        if let homeStore { homeLayout = homeStore.loadHomeLayout() }
    }

    // MARK: Ana ekran düzenleme

    func beginEditingHome() {
        selectedTab = .home
        isEditingHome = true
    }

    func endEditingHome() { isEditingHome = false }

    func setHomeEditingForPreview(_ editing: Bool) { isEditingHome = editing }

    func setHomeLayout(_ layout: IslandHomeLayout) {
        guard layout != homeLayout else { return }
        homeLayout = layout
        homeStore?.saveHomeLayout(layout)
        onHomeLayoutChanged?()
    }

    func addHomeItem(_ kind: IslandHomeKind) {
        if let next = homeLayout.adding(kind) { setHomeLayout(next) }
    }

    func removeHomeItem(_ kind: IslandHomeKind) {
        if let next = homeLayout.removing(kind) { setHomeLayout(next) }
    }

    func toggleHomeSize(_ kind: IslandHomeKind) {
        guard let item = homeLayout.items.first(where: { $0.kind == kind }),
              let next = homeLayout.resizing(kind, to: item.size.toggled) else { return }
        setHomeLayout(next)
    }

    func moveHomeItem(_ kind: IslandHomeKind, toIndex index: Int) {
        setHomeLayout(homeLayout.moving(kind, toIndex: index))
    }

    // MARK: Görünürlük

    /// Ana ekrandaki paket widgetının başlığından istenen detay; pano sekmesi açılınca sunar.
    @Published var pendingPackageDetail: WidgetInstanceID?
    private var didPrefetch = false

    /// Ada ilk açıldığında "çalan bir şey yok" görünüp sonra içeriğin üstüne binmesin diye
    /// medya ve takvim açılıştan önce bir kez okunur.
    func prefetchIfNeeded() {
        guard !didPrefetch else { return }
        didPrefetch = true
        Task { @MainActor [weak self] in await self?.refresh() }
    }

    func openPackageDetail(_ instance: WidgetInstanceID) {
        pendingPackageDetail = instance
        select(.widgets)
    }

    func setPanelVisible(_ visible: Bool) {
        guard visible != isPanelVisible else { return }
        isPanelVisible = visible
        SharedNowPlayingProvider.shared.setPanelVisible(visible)
        if visible {
            openCount += 1
            lastMediaRead = .distantPast
            lastCalendarRead = .distantPast
            resetCalendarBrowsing()
            startPolling()
        } else {
            pollTask?.cancel()
            pollTask = nil
            isEditingHome = false
        }
        syncMixerPolling()
    }

    // MARK: Medya sayfaları

    func setMediaPage(_ page: IslandMediaPage, reduceMotion: Bool = false) {
        guard page != mediaPage else { return }
        let animation = IslandMotion.tabSpring
        withAnimation(animation) { mediaPage = page }
        syncMixerPolling()
    }

    private func syncMixerPolling() {
        let wanted = isPanelVisible && selectedTab == .media && mediaPage == .mixer
        guard wanted != isMixerPolling else { return }
        isMixerPolling = wanted
        if let mixerPollingHook { mixerPollingHook(wanted) } else { mixer.setEmbeddedVisible(wanted) }
    }

    var isPolling: Bool { pollTask != nil }

    /// Sekme gövdesinin yüksekliğini belirleyen mevcut içerik durumu.
    var contentHint: IslandContentHint {
        let kind: IslandContentHint.CalendarKind
        switch calendar.status {
        case .needsPermission: kind = .permission
        case .unavailable: kind = .quiet
        case .available:
            let count = displayedCalendarEntries.count
            kind = calendarMode == .month ? .month : (count == 0 ? .quiet : .list(rows: count))
        }
        return IslandContentHint(
            hasMedia: (nowPlaying ?? lastPlayed) != nil,
            calendar: kind,
            shelfCount: shelfItems.count,
            mediaPage: mediaPage,
            home: homeLayout
        )
    }

    /// Seçili sekmenin gövde boyutu.
    func bodySize(gridSize: CGSize) -> CGSize {
        IslandLayoutMetrics.bodySize(for: selectedTab, gridSize: gridSize, content: contentHint)
    }

    private func startPolling() {
        guard pollTask == nil else { return }
        pollTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                await self.refresh()
                try? await Task.sleepWhileActive(for: .seconds(1), tolerance: .milliseconds(200))
            }
        }
    }

    /// Seçili sekmenin ihtiyaç duyduğu veriyi, süresi dolduysa yeniler.
    func refresh(now: Date = Date()) async {
        switch selectedTab {
        case .shelf:
            reloadShelf()
        case .home, .media:
            // Yavaş bir medya okuması takvimi bekletmesin: ikisi aynı anda yürür.
            async let media: Void = refreshMedia(now: now)
            async let calendar: Void = refreshCalendar(now: now)
            _ = await (media, calendar)
        case .widgets:
            break
        }
    }

    private func refreshMedia(now: Date) async {
        guard now.timeIntervalSince(lastMediaRead) >= Self.mediaPollInterval else { return }
        lastMediaRead = now
        let source = dataSource
        let generation = mediaGeneration
        let reading = await Task.detached(priority: .utility) { source.readMedia() }.value
        guard !Task.isCancelled, generation == mediaGeneration else { return }
        ingestMedia(reading, at: Date())
        await refreshPlaybackModes(now: now)
    }

    private func refreshPlaybackModes(now: Date) async {
        let appName = (nowPlaying ?? lastPlayed)?.appName
        guard selectedTab == .media, SystemMediaControlService.supportsPlaybackModes(appName: appName) else {
            if playbackModes != nil { playbackModes = nil }
            return
        }
        guard now.timeIntervalSince(lastModesRead) >= Self.mediaPollInterval else { return }
        lastModesRead = now
        let source = dataSource
        let modes = await Task.detached(priority: .utility) { source.readPlaybackModes(appName) }.value
        guard !Task.isCancelled else { return }
        if modes != playbackModes { playbackModes = modes }
    }

    func toggleShuffle() {
        guard var modes = playbackModes else { return }
        modes.shuffle.toggle()
        playbackModes = modes
        send(.toggleShuffle, appName: (nowPlaying ?? lastPlayed)?.appName)
        lastModesRead = .distantPast
    }

    func toggleRepeat() {
        guard var modes = playbackModes else { return }
        modes.repeat.toggle()
        playbackModes = modes
        send(.toggleRepeat, appName: (nowPlaying ?? lastPlayed)?.appName)
        lastModesRead = .distantPast
    }

    // MARK: Sözler

    func setLyricsEnabled(_ enabled: Bool) {
        guard enabled != lyricsEnabled else { return }
        lyricsEnabled = enabled
        if enabled {
            loadLyricsIfNeeded()
        } else {
            lyricsTask?.cancel()
            lyricsTask = nil
            lyricsKey = nil
            lyricsState = .idle
        }
    }

    private func loadLyricsIfNeeded() {
        let snapshot = nowPlaying ?? lastPlayed
        guard let query = LyricsQuery(
            title: snapshot?.title, artist: snapshot?.artist,
            album: snapshot?.albumTitle, duration: snapshot?.duration
        ) else {
            lyricsTask?.cancel()
            lyricsKey = nil
            lyricsState = snapshot == nil ? .idle : .content(.notFound)
            return
        }
        let key = query.cacheKey
        guard key != lyricsKey else { return }
        lyricsTask?.cancel()
        lyricsKey = key
        if let cached = lyricsStore.cached(for: query) {
            lyricsState = .content(cached)
            return
        }
        lyricsState = .loading
        let fetch = dataSource.fetchLyrics
        let store = lyricsStore
        lyricsTask = Task { @MainActor [weak self] in
            // Ağ hatası (nil) önbelleğe alınmaz; parça değişince veya sözler yeniden açılınca tekrar denenir.
            let content = await store.load(query, fetch: fetch)
            guard let self, !Task.isCancelled, self.lyricsKey == key else { return }
            self.lyricsState = .content(content ?? .notFound)
        }
    }

    /// Testler ve önizleme için doğrudan söz durumu.
    func setLyricsForPreview(_ state: LyricsState, enabled: Bool = true) {
        lyricsEnabled = enabled
        lyricsState = state
    }

    func setPlaybackModesForPreview(_ modes: SystemMediaControlService.PlaybackModes?) { playbackModes = modes }

    private func refreshCalendar(now: Date) async {
        guard selectedTab == .home, now.timeIntervalSince(lastCalendarRead) >= Self.calendarPollInterval else { return }
        lastCalendarRead = now
        let source = dataSource
        let snapshot = await Task.detached(priority: .utility) { source.readCalendar() }.value
        guard !Task.isCancelled else { return }
        ingestCalendar(snapshot, now: Date())
        await refreshCalendarMonth(now: now)
    }

    func select(_ tab: IslandTab, reduceMotion: Bool = false) {
        guard tab != selectedTab else { return }
        let animation = IslandMotion.tabSpring
        withAnimation(animation) { selectedTab = tab }
        if tab == .shelf { reloadShelf() }
        syncMixerPolling()
    }

    // MARK: Medya

    func ingestMedia(_ snapshot: NowPlayingSnapshot?, at date: Date) {
        let usable = snapshot.flatMap { $0.state == .playing || $0.state == .paused ? $0 : nil }
        nowPlaying = usable
        mediaReadAt = date
        if let usable, usable.title != nil {
            lastPlayed = usable
        }
        updateArtwork(for: usable ?? lastPlayed)
        if lyricsEnabled { loadLyricsIfNeeded() }
    }

    private func updateArtwork(for snapshot: NowPlayingSnapshot?) {
        guard let snapshot else {
            artworkKey = nil
            artwork = nil
            accent = nil
            return
        }
        let key = "\(snapshot.title ?? "")|\(snapshot.artist ?? "")|\(snapshot.artworkData?.count ?? 0)"
        guard key != artworkKey else { return }
        artworkKey = key
        guard let data = snapshot.artworkData, let image = NSImage(data: data) else {
            artwork = nil
            accent = nil
            return
        }
        artwork = image
        accent = ComponentKitArtworkAccent.color(for: image, handle: key)
    }

    /// Çalma konumu: okuma anındaki konum artı geçen süre (yalnızca çalarken).
    func elapsed(at date: Date, of snapshot: NowPlayingSnapshot?) -> TimeInterval? {
        guard let snapshot, let elapsed = snapshot.elapsedTime else { return nil }
        var value = elapsed
        if snapshot.state == .playing {
            value += max(0, date.timeIntervalSince(mediaReadAt))
        }
        if let duration = snapshot.duration, duration > 0 { value = min(value, duration) }
        return max(0, value)
    }

    func togglePlayPause() {
        guard let current = nowPlaying ?? lastPlayed else {
            send(.playPause, appName: nil)
            return
        }
        let target: NowPlayingState = current.state == .playing ? .paused : .playing
        let updated = Self.copy(current, state: target, elapsed: elapsed(at: Date(), of: current))
        nowPlaying = updated
        lastPlayed = updated
        mediaReadAt = Date()
        send(target == .playing ? .play : .pause, appName: current.appName)
        refreshSoon()
    }

    func next() {
        send(.next, appName: (nowPlaying ?? lastPlayed)?.appName)
        refreshSoon()
    }

    func previous() {
        send(.previous, appName: (nowPlaying ?? lastPlayed)?.appName)
        refreshSoon()
    }

    func seek(to position: TimeInterval) {
        guard let current = nowPlaying else { return }
        let updated = Self.copy(current, state: current.state, elapsed: position)
        nowPlaying = updated
        mediaReadAt = Date()
        let source = dataSource
        let appName = current.appName
        Task.detached(priority: .userInitiated) { source.seek(position, appName) }
        refreshSoon()
    }

    // MARK: Beğeni ve sıra (Apple Music)

    /// Kalp düğmesi yalnızca Apple Music çalarken ve beğeni durumu okunabildiğinde gösterilir.
    var canFavorite: Bool {
        let snapshot = nowPlaying ?? lastPlayed
        return SystemMediaControlService.supportsFavorites(appName: snapshot?.appName) && snapshot?.isFavorite != nil
    }

    /// Önce kalbi çevirir, sonra komutu gönderip kısa süre sonra gerçek durumu yeniden okur.
    func toggleFavorite() {
        guard canFavorite, let current = nowPlaying ?? lastPlayed, let favorite = current.isFavorite else { return }
        let updated = Self.copy(current, state: current.state, elapsed: current.elapsedTime, isFavorite: !favorite)
        if nowPlaying != nil { nowPlaying = updated }
        lastPlayed = updated
        send(.toggleFavorite, appName: current.appName)
        refreshSoon()
    }

    /// Sıradaki satıra tıklanınca o parça şimdi çalınır. Yalnızca Apple Music'te (kalıcı kimlik gerekir).
    var canPlayQueueItems: Bool {
        SystemMediaControlService.supportsFavorites(appName: (nowPlaying ?? lastPlayed)?.appName)
    }

    func playQueueItem(_ item: NowPlayingQueueItem) {
        guard canPlayQueueItems else { return }
        let source = dataSource
        let id = item.id
        Task.detached(priority: .userInitiated) { source.playQueueItem(id) }
        refreshSoon()
    }

    func openMusicApp() {
        let workspace = NSWorkspace.shared
        if let url = workspace.urlForApplication(withBundleIdentifier: "com.apple.Music") {
            workspace.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
        }
    }

    func outputDevices() -> [AudioOutputDevice] { AudioOutputDevices.all() }
    func currentOutputUID() -> String? { AudioOutputVolumeIO.currentDevice()?.uid }
    func selectOutput(_ device: AudioOutputDevice) { AudioOutputDevices.setDefault(device) }

    func openSoundSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.Sound-Settings.extension") {
            NSWorkspace.shared.open(url)
        }
    }

    private func send(_ command: SystemMediaControlService.Command, appName: String?) {
        let source = dataSource
        Task.detached(priority: .userInitiated) { source.sendCommand(command, appName) }
    }

    private func refreshSoon() {
        mediaGeneration += 1
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(650))
            guard let self, self.isPanelVisible else { return }
            self.lastMediaRead = .distantPast
            await self.refresh()
        }
    }

    private static func copy(
        _ s: NowPlayingSnapshot, state: NowPlayingState, elapsed: TimeInterval?, isFavorite: Bool? = nil
    ) -> NowPlayingSnapshot {
        NowPlayingSnapshot(
            state: state, title: s.title, artist: s.artist, appName: s.appName, albumTitle: s.albumTitle,
            artworkData: s.artworkData, elapsedTime: elapsed, duration: s.duration, sourceURL: s.sourceURL,
            queueItems: s.queueItems, isFavorite: isFavorite ?? s.isFavorite
        )
    }

    // MARK: Takvim

    func ingestCalendar(_ snapshot: CalendarSnapshot, now: Date, calendar cal: Calendar = .current) {
        calendar = Self.calendarState(from: snapshot, now: now, calendar: cal)
    }

    static func calendarState(from snapshot: CalendarSnapshot, now: Date, calendar: Calendar = .current) -> IslandCalendarState {
        guard snapshot.status == .available else {
            return IslandCalendarState(status: snapshot.status, entries: [])
        }
        let dayStart = calendar.startOfDay(for: now)
        let dayEnd = calendar.date(byAdding: .day, value: 1, to: dayStart) ?? now
        let formatter = DateFormatter()
        formatter.locale = L10n.currentLocale
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        let today = snapshot.meetingEvents
            .filter { event in
                guard let start = event.startDate else { return false }
                let end = event.endDate ?? start
                return start < dayEnd && end > now
            }
            .sorted { ($0.startDate ?? .distantPast) < ($1.startDate ?? .distantPast) }
        let entries = today.prefix(3).enumerated().map { index, event in
            IslandCalendarEntry(event: event, index: index, now: now, formatter: formatter)
        }
        return IslandCalendarState(status: .available, entries: Array(entries))
    }

    /// Hızlı ekleme bir kayıt oluşturduktan sonra takvimi hemen yeniden okur.
    func refreshCalendarAfterEdit() async {
        lastCalendarRead = .distantPast
        await refresh()
    }

    func requestCalendarAccess() {
        // macOS shows the calendar prompt only once. After a denial a request silently does
        // nothing, so the button opens the Calendars privacy pane instead.
        if PermissionCenter.level(for: EKEventStore.authorizationStatus(for: .event)) == .needsAction,
           let url = PermissionCenter.settingsURL(for: .calendar) {
            NSWorkspace.shared.open(url)
        } else {
            onRequestCalendarAccess?()
        }
        // İzin penceresi kapandıktan sonra yeniden oku.
        Task { @MainActor [weak self] in
            for delay in [2.5, 6.0] {
                try? await Task.sleep(for: .seconds(delay))
                guard let self, self.isPanelVisible else { return }
                self.lastCalendarRead = .distantPast
                await self.refresh()
            }
        }
    }

    // MARK: Raf

    func reloadShelf() {
        let items = (shelf?.items() ?? []).reversed().map { $0 }
        if items != shelfItems { shelfItems = items }
    }

    /// Testler ve önizleme için doğrudan örnek veri.
    func resetMedia() {
        nowPlaying = nil
        lastPlayed = nil
        updateArtwork(for: nil)
    }
    func setShelfItems(_ items: [FileShelfItem]) { shelfItems = items }
    func setCalendarState(_ state: IslandCalendarState) { calendar = state }

    func addToShelf(urls: [URL]) {
        shelf?.add(urls: urls)
        shelfDidChange()
    }

    func remove(_ item: FileShelfItem) {
        _ = shelf?.remove(item)
        shelfDidChange()
    }

    func open(_ item: FileShelfItem) { _ = shelf?.open(item) }
    func reveal(_ item: FileShelfItem) { _ = shelf?.reveal(item) }
    func quickLook(_ item: FileShelfItem) { _ = shelf?.quickLook(item) }
    func copyFile(_ item: FileShelfItem) { _ = shelf?.copyFile(item) }
    func copyPath(_ item: FileShelfItem) { _ = shelf?.copyPath(item) }

    private func shelfDidChange() {
        reloadShelf()
        onShelfChanged?()
    }

    // MARK: Az önce eklenenler

    /// Raf eylem şeridinin görünme süresi.
    var recentShelfDuration: Duration = .seconds(8)

    /// Adaya/panele bırakılan dosyalar rafa eklendikten sonra çağrılır: Raf sekmesi ~8 sn boyunca
    /// bu öğeler için eylem şeridi gösterir. Dönüştürme çıktıları (`runShelfAction`) buradan geçmez.
    func noteDroppedShelfFiles(_ urls: [URL]) {
        let paths = urls.filter(\.isFileURL).map(\.path)
        guard !paths.isEmpty else { return }
        if shelf != nil { reloadShelf() }
        recentShelfPaths = paths
        recentShelfTask?.cancel()
        let duration = recentShelfDuration
        recentShelfTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: duration)
            guard !Task.isCancelled else { return }
            self?.dismissRecentShelf()
        }
    }

    func dismissRecentShelf() {
        recentShelfTask?.cancel()
        recentShelfTask = nil
        if !recentShelfPaths.isEmpty { recentShelfPaths = [] }
    }

    /// Şeridin ilgilendiği, hâlâ rafta duran öğeler.
    var recentShelfItems: [FileShelfItem] {
        guard !recentShelfPaths.isEmpty else { return [] }
        let paths = Set(recentShelfPaths)
        return shelfItems.filter { $0.kind == .file && paths.contains($0.path) }
    }

    /// Raf öğesine dönüştürme / paylaşma eylemi uygular; çıktı rafa eklenir.
    func runShelfAction(_ action: FileShelfTrayAction, on item: FileShelfItem) {
        runShelfAction(action, on: [item])
    }

    /// Birden çok öğeye eylem uygular (zip ve PDF birleştirme tek çıktı üretir).
    func runShelfAction(_ action: FileShelfTrayAction, on items: [FileShelfItem]) {
        let urls = items.filter { $0.kind == .file }.map { URL(fileURLWithPath: $0.path) }
        guard !urls.isEmpty else { return }
        if action == .airDrop {
            _ = FilesShelfCapability.sendViaAirDrop(urls)
            return
        }
        guard shelfJobLabel == nil else { return }
        if action == .trim {
            guard let first = urls.first else { return }
            Task { @MainActor [weak self] in
                guard let range = await FileShelfTrimPrompt.present(for: first) else { return }
                self?.startShelfAction(action, urls: [first], options: FileShelfActionOptions(trimStart: range.start, trimEnd: range.end))
            }
            return
        }
        startShelfAction(action, urls: urls, options: FileShelfActionOptions())
    }

    private func startShelfAction(_ action: FileShelfTrayAction, urls: [URL], options: FileShelfActionOptions) {
        guard shelfJobLabel == nil else { return }
        shelfJobLabel = action.title.replacingOccurrences(of: "…", with: "") + "…"
        let archiveName = L10n.tr("Arşiv")
        let suffix = L10n.tr("sıkıştırılmış")
        let mergedName = L10n.tr("Birleştirilmiş")
        Task { @MainActor [weak self] in
            do {
                let outputs = try await Task.detached(priority: .userInitiated) { () async throws -> [URL] in
                    try await action.perform(on: urls, archiveName: archiveName, compressedSuffix: suffix, mergedName: mergedName, options: options)
                }.value
                if !outputs.isEmpty { self?.shelf?.add(urls: outputs) }
                self?.shelfJobLabel = nil
                self?.shelfDidChange()
            } catch {
                self?.shelfJobLabel = (error as? FileShelfTransformError) == .noSubject
                    ? error.localizedDescription : L10n.tr("Başarısız")
                try? await Task.sleep(for: .seconds(3))
                self?.shelfJobLabel = nil
            }
        }
    }
}

/// Ada hareket jetonları. Hareketi azalt ayarını kendileri okur (çağıran unutamaz) ve
/// genel hız çarpanını (`speed`, varsayılan 1) uygular. Dekoratif hareket (hover, kayma) kapalıyken
/// `nil` döner; yer değiştirme animasyonları çok kısa bir yumuşak geçişe iner.
enum IslandMotion {
    /// 1 = varsayılan; ileride ayarlardan değişecek genel hız çarpanı (büyük = daha hızlı).
    nonisolated(unsafe) static var speed: Double = 1

    static var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    private static func resolve(_ animation: Animation, decorative: Bool = false) -> Animation? {
        if reduceMotion { return decorative ? nil : .easeOut(duration: 0.08) }
        return speed == 1 ? animation : animation.speed(max(speed, 0.1))
    }

    static var tabSpring: Animation? { resolve(.spring(response: 0.42, dampingFraction: 0.82)) }
    /// Izgara düzeni / düzenleme kipi / seçici değişimleri.
    static var layout: Animation? { resolve(.spring(response: 0.34, dampingFraction: 0.86)) }
    /// Açılışta öğelerin yerine oturması.
    static var reveal: Animation? { resolve(.spring(response: 0.38, dampingFraction: 0.86)) }
    static var press: Animation? { resolve(.spring(response: 0.25, dampingFraction: 0.62), decorative: true) }
    static var dropTarget: Animation? { resolve(.spring(response: 0.28, dampingFraction: 0.8), decorative: true) }
    static var trackChange: Animation? { resolve(.easeInOut(duration: 0.3), decorative: true) }
    static var hover: Animation? { resolve(.easeOut(duration: 0.12), decorative: true) }
    static var quick: Animation? { resolve(.easeOut(duration: 0.15), decorative: true) }
    static var fade: Animation? { resolve(.easeOut(duration: 0.2), decorative: true) }
    static var toggle: Animation? { resolve(.easeOut(duration: 0.14), decorative: true) }
}
