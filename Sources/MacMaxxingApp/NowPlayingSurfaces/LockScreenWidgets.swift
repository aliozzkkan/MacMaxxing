import AppKit
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SwiftUI

// MARK: - Tür bilgileri

extension LockScreenWidgetKind {
    var title: String {
        switch self {
        case .nowPlaying: return L10n.tr("Şimdi çalıyor")
        case .awake: return L10n.tr("Uyanık Tut")
        case .focus: return L10n.tr("Odak")
        case .battery: return L10n.tr("Pil")
        case .weather: return L10n.tr("Hava durumu")
        case .nextEvent: return L10n.tr("Sıradaki etkinlik")
        case .timer: return L10n.tr("Odak zamanlayıcısı")
        case .connectivity: return L10n.tr("Bağlantı")
        case .bluetoothBattery: return L10n.tr("Bluetooth pili")
        }
    }

    var summary: String {
        switch self {
        case .nowPlaying: return L10n.tr("Çalan parça için cam oynatıcı.")
        case .awake: return L10n.tr("Uyanık Tut açık mı ve ne zaman bitiyor.")
        case .focus: return L10n.tr("Odak modunun durumu.")
        case .battery: return L10n.tr("Pil yüzdesi ve şarj durumu.")
        case .weather: return L10n.tr("Anlık sıcaklık; konum izni zaten verilmişse.")
        case .nextEvent: return L10n.tr("Takvimdeki bir sonraki etkinlik; takvim izni zaten verilmişse.")
        case .timer: return L10n.tr("Çalışan odak zamanlayıcısının bitiş saati.")
        case .connectivity: return L10n.tr("Bu Mac'in çevrimiçi olup olmadığı.")
        case .bluetoothBattery: return L10n.tr("Bağlı Bluetooth cihazlarının en düşük pili.")
        }
    }

    var symbol: String {
        switch self {
        case .nowPlaying: return "play.circle"
        case .awake: return "sun.max"
        case .focus: return "moon"
        case .battery: return "battery.100percent"
        case .weather: return "cloud.sun"
        case .nextEvent: return "calendar"
        case .timer: return "timer"
        case .connectivity: return "wifi"
        case .bluetoothBattery: return "headphones"
        }
    }
}

// MARK: - Veri

/// Kilit ekranı widget satırının okuduğu anlık değerler. Alanı `nil` olan tür çizilmez.
struct LockScreenWidgetSnapshot: Equatable, Sendable {
    struct Battery: Equatable, Sendable {
        var percent: Int
        var isCharging: Bool
        var isConnected: Bool
    }

    struct Weather: Equatable, Sendable {
        var temperature: Int
        var symbol: String
        var condition: String
    }

    struct NextEvent: Equatable, Sendable {
        var title: String
        var start: Date
        var isAllDay: Bool
    }

    struct Timer: Equatable, Sendable {
        var phase: FocusPhase
        var isRunning: Bool
        var endsAt: Date?
        var progress: Double
    }

    struct BluetoothDevice: Equatable, Sendable {
        var name: String
        var percent: Int
    }

    var awake: AwakeStatusStore.State?
    var focus: FocusStatus?
    var battery: Battery?
    var weather: Weather?
    var nextEvent: NextEvent?
    var timer: Timer?
    /// `nil`: bilinmiyor; aksi halde çevrimiçi mi.
    var isOnline: Bool?
    var bluetooth: BluetoothDevice?
}

// MARK: - Çipler

struct LockScreenWidgetChip: Equatable, Identifiable {
    enum Tint: Equatable {
        case neutral, good, warning, critical, accent
    }

    let kind: LockScreenWidgetKind
    let title: String
    let symbol: String
    let value: String
    let tint: Tint
    /// 0...1; yoksa ilerleme çubuğu çizilmez.
    let progress: Double?

    var id: LockScreenWidgetKind { kind }
}

/// Anlık değerlerden çizilecek çipleri üreten saf mantık.
enum LockScreenWidgetLayout {
    static let maxPerRow = 3
    static let maxRows = 2
    static var maxChips: Int { maxPerRow * maxRows }

    /// `enabled` sırasıyla, verisi olan türlerin çipleri. `nowPlaying` oynatıcıdır, çip değildir.
    static func chips(
        for snapshot: LockScreenWidgetSnapshot,
        enabled: [LockScreenWidgetKind],
        locale: Locale = L10n.currentLocale
    ) -> [LockScreenWidgetChip] {
        var result: [LockScreenWidgetChip] = []
        for kind in LockScreenWidgetKind.sanitized(enabled) where kind != .nowPlaying {
            if let chip = chip(for: kind, snapshot: snapshot, locale: locale) { result.append(chip) }
            if result.count == maxChips { break }
        }
        return result
    }

    static func rowCount(forChipCount count: Int) -> Int {
        let limited = min(max(count, 0), maxChips)
        return limited == 0 ? 0 : (limited <= maxPerRow ? 1 : 2)
    }

    /// Çipleri en fazla `maxRows` satıra böler; ilk satır dolu başlar.
    static func rows(for chips: [LockScreenWidgetChip]) -> [[LockScreenWidgetChip]] {
        let limited = Array(chips.prefix(maxChips))
        guard !limited.isEmpty else { return [] }
        if limited.count <= maxPerRow { return [limited] }
        let first = (limited.count + 1) / 2
        return [Array(limited[..<first]), Array(limited[first...])]
    }

    private static func chip(
        for kind: LockScreenWidgetKind,
        snapshot: LockScreenWidgetSnapshot,
        locale: Locale
    ) -> LockScreenWidgetChip? {
        switch kind {
        case .nowPlaying:
            return nil
        case .awake:
            guard let awake = snapshot.awake else { return nil }
            let status = LockScreenStatus(awake: awake, focus: nil)
            return LockScreenWidgetChip(
                kind: kind, title: kind.title, symbol: awake.isActive ? "sun.max.fill" : "moon.zzz",
                value: status.awakeValueText(locale: locale), tint: awake.isActive ? .good : .neutral, progress: nil
            )
        case .focus:
            guard let focus = snapshot.focus else { return nil }
            let status = LockScreenStatus(focus: focus)
            return LockScreenWidgetChip(
                kind: kind, title: kind.title, symbol: focus.isActive ? "moon.fill" : "moon",
                value: status.focusValueText ?? L10n.tr("Kapalı"), tint: focus.isActive ? .accent : .neutral, progress: nil
            )
        case .battery:
            guard let battery = snapshot.battery else { return nil }
            let tint: LockScreenWidgetChip.Tint
            if battery.isCharging { tint = .good } else if battery.percent <= 10 { tint = .critical } else if battery.percent <= 20 { tint = .warning } else { tint = .neutral }
            let symbol = battery.isCharging ? "battery.100percent.bolt" : batterySymbol(percent: battery.percent)
            return LockScreenWidgetChip(
                kind: kind, title: kind.title, symbol: symbol, value: "\(battery.percent)%",
                tint: tint, progress: Double(min(max(battery.percent, 0), 100)) / 100
            )
        case .weather:
            guard let weather = snapshot.weather else { return nil }
            return LockScreenWidgetChip(
                kind: kind, title: weather.condition, symbol: weather.symbol, value: "\(weather.temperature)°",
                tint: .neutral, progress: nil
            )
        case .nextEvent:
            guard let event = snapshot.nextEvent else { return nil }
            let time: String
            if event.isAllDay {
                time = L10n.tr("Tüm gün")
            } else {
                let formatter = DateFormatter()
                formatter.locale = locale
                formatter.dateStyle = .none
                formatter.timeStyle = .short
                time = formatter.string(from: event.start)
            }
            return LockScreenWidgetChip(
                kind: kind, title: time, symbol: "calendar", value: event.title, tint: .neutral, progress: nil
            )
        case .timer:
            guard let timer = snapshot.timer else { return nil }
            let value: String
            if timer.isRunning, let endsAt = timer.endsAt {
                let formatter = DateFormatter()
                formatter.locale = locale
                formatter.dateStyle = .none
                formatter.timeStyle = .short
                value = L10n.tr("Bitiş \(formatter.string(from: endsAt))")
            } else {
                value = L10n.tr("Duraklatıldı")
            }
            return LockScreenWidgetChip(
                kind: kind, title: timer.phase.title, symbol: "timer", value: value,
                tint: .accent, progress: min(max(timer.progress, 0), 1)
            )
        case .connectivity:
            guard let online = snapshot.isOnline else { return nil }
            return LockScreenWidgetChip(
                kind: kind, title: kind.title, symbol: online ? "wifi" : "wifi.slash",
                value: online ? L10n.tr("Çevrimiçi") : L10n.tr("Çevrimdışı"),
                tint: online ? .good : .critical, progress: nil
            )
        case .bluetoothBattery:
            guard let device = snapshot.bluetooth else { return nil }
            let tint: LockScreenWidgetChip.Tint = device.percent <= 10 ? .critical : (device.percent <= 20 ? .warning : .neutral)
            return LockScreenWidgetChip(
                kind: kind, title: device.name, symbol: "headphones", value: "\(device.percent)%",
                tint: tint, progress: Double(min(max(device.percent, 0), 100)) / 100
            )
        }
    }

    private static func batterySymbol(percent: Int) -> String {
        switch percent {
        case ..<13: return "battery.0percent"
        case ..<38: return "battery.25percent"
        case ..<63: return "battery.50percent"
        case ..<88: return "battery.75percent"
        default: return "battery.100percent"
        }
    }
}

// MARK: - Veri sağlayıcı

/// Sağlayıcının okuduğu kaynaklar. Eşzamansızlar kısa bir zaman aşımıyla çağrılır.
struct LockScreenWidgetSources {
    var awake: @MainActor () -> AwakeStatusStore.State? = { nil }
    var focus: @MainActor () -> FocusStatus? = { nil }
    var power: @MainActor () -> PowerMetrics? = { nil }
    var timer: @MainActor () -> FocusTimerSnapshot? = { nil }
    var weather: @Sendable () async -> LockScreenWidgetSnapshot.Weather? = { nil }
    var nextEvent: @Sendable () async -> LockScreenWidgetSnapshot.NextEvent? = { nil }
    var isOnline: @Sendable () async -> Bool? = { nil }
    var bluetooth: @Sendable () async -> [BluetoothDeviceBattery]? = { nil }

    /// Hiçbir şey okumayan kaynaklar (testler için).
    static let inert = LockScreenWidgetSources()

    /// Gerçek kaynaklar. Yeni izin istemez: konum ve takvim yalnızca zaten verilmişse okunur.
    @MainActor
    static func live(power: @escaping @MainActor () -> PowerMetrics?) -> LockScreenWidgetSources {
        let lazy = LiveReaders()
        var sources = LockScreenWidgetSources()
        sources.awake = { AwakeStatusStore.shared.state }
        sources.focus = { FocusStatusReader.current() }
        sources.power = power
        sources.timer = { FocusTimerService.shared.snapshot() }
        sources.weather = { await lazy.weather() }
        sources.nextEvent = { await lazy.nextEvent() }
        sources.isOnline = { await lazy.isOnline() }
        sources.bluetooth = { await lazy.bluetooth() }
        return sources
    }

    /// Yetenek nesneleri ilk okumada oluşturulur; kilit açıkken hiçbiri yaratılmaz.
    private final class LiveReaders: @unchecked Sendable {
        private let lock = NSLock()
        private var weatherCapability: WeatherCapability?
        private var locator: CoreLocationWeatherLocator?
        private var calendar: CalendarEventsCapability?
        private var network: NetworkHealthCapability?
        private var devices: DeviceBatteriesCapability?

        private func make<T>(_ keyPath: ReferenceWritableKeyPath<LiveReaders, T?>, _ create: () -> T) -> T {
            lock.withLock {
                if let existing = self[keyPath: keyPath] { return existing }
                let created = create()
                self[keyPath: keyPath] = created
                return created
            }
        }

        @MainActor
        private func locatorInstance() -> CoreLocationWeatherLocator {
            make(\.locator) { CoreLocationWeatherLocator() }
        }

        func weather() async -> LockScreenWidgetSnapshot.Weather? {
            let locator = await locatorInstance()
            // İzin sorusu açılmasın: yalnızca zaten yetkili ise.
            guard await locator.access() == .authorized else { return nil }
            let capability = make(\.weatherCapability) { WeatherCapability(locator: locator) }
            let payload = await capability.snapshot(city: "", units: .metric)
            guard payload["status"]?.stringValue == "ok",
                  let temperature = payload["temperature"]?.doubleValue else { return nil }
            return LockScreenWidgetSnapshot.Weather(
                temperature: Int(temperature.rounded()),
                symbol: payload["symbol"]?.stringValue ?? "cloud.sun",
                condition: payload["condition"]?.stringValue ?? ""
            )
        }

        func nextEvent() async -> LockScreenWidgetSnapshot.NextEvent? {
            let capability = make(\.calendar) { CalendarEventsCapability() }
            let snapshot = await capability.latestSnapshot(hours: 24)
            guard snapshot.status == .ok, let event = snapshot.events.first else { return nil }
            return LockScreenWidgetSnapshot.NextEvent(title: event.title, start: event.start, isAllDay: event.isAllDay)
        }

        func isOnline() async -> Bool? {
            let capability = make(\.network) { NetworkHealthCapability() }
            return await capability.latestReading().isOnline
        }

        func bluetooth() async -> [BluetoothDeviceBattery]? {
            let capability = make(\.devices) { DeviceBatteriesCapability() }
            return await capability.latestDeviceBatteries()
        }
    }
}

/// Kilitliyken widget verilerini 30 sn'de bir (ve kilitlenir kilitlenmez) okur; kilit açıkken hiçbir şey okumaz.
@MainActor
final class LockScreenWidgetProvider {
    static let refreshInterval: TimeInterval = 30
    static let readTimeout: TimeInterval = 4

    private(set) var snapshot = LockScreenWidgetSnapshot()
    private(set) var isActive = false
    private(set) var enabledKinds: [LockScreenWidgetKind] = []
    var onChange: ((LockScreenWidgetSnapshot) -> Void)?

    private let sources: LockScreenWidgetSources
    private let readTimeout: TimeInterval
    private var ticker: Foundation.Timer?
    private var generation = 0

    init(sources: LockScreenWidgetSources, readTimeout: TimeInterval = LockScreenWidgetProvider.readTimeout) {
        self.sources = sources
        self.readTimeout = readTimeout
    }

    func setEnabledKinds(_ kinds: [LockScreenWidgetKind]) {
        let sanitized = LockScreenWidgetKind.sanitized(kinds)
        guard sanitized != enabledKinds else { return }
        enabledKinds = sanitized
        if isActive { scheduleRefresh() }
    }

    /// Kilitlenince çağrılır: hemen okur, sonra periyodik okur.
    func start() {
        guard !isActive else { return }
        isActive = true
        scheduleRefresh()
        let ticker = Foundation.Timer(timeInterval: Self.refreshInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleRefresh() }
        }
        ticker.tolerance = Self.refreshInterval * 0.1
        RunLoop.main.add(ticker, forMode: .common)
        self.ticker = ticker
    }

    /// Kilit açılınca çağrılır: okumayı keser ve değerleri atar.
    func stop() {
        isActive = false
        generation += 1
        ticker?.invalidate()
        ticker = nil
        if snapshot != LockScreenWidgetSnapshot() {
            snapshot = LockScreenWidgetSnapshot()
        }
    }

    private func scheduleRefresh() {
        generation += 1
        let token = generation
        Task { @MainActor [weak self] in
            await self?.refresh(token: token)
        }
    }

    /// Etkin türlerin kaynaklarını okur (testler doğrudan çağırabilir).
    func refresh() async {
        generation += 1
        await refresh(token: generation)
    }

    private func refresh(token: Int) async {
        guard isActive else { return }
        let kinds = Set(enabledKinds)
        var next = LockScreenWidgetSnapshot()
        if kinds.contains(.awake) { next.awake = sources.awake() }
        if kinds.contains(.focus) { next.focus = sources.focus() }
        if kinds.contains(.battery), let metrics = sources.power(), let percent = metrics.batteryPercent {
            next.battery = .init(percent: percent, isCharging: metrics.isCharging, isConnected: metrics.isConnected)
        }
        if kinds.contains(.timer), let timer = sources.timer(), timer.runState != .idle {
            next.timer = .init(
                phase: timer.phase, isRunning: timer.runState == .running,
                endsAt: timer.endsAt, progress: timer.progress
            )
        }
        let timeout = readTimeout
        async let weather: LockScreenWidgetSnapshot.Weather? = kinds.contains(.weather)
            ? Self.withTimeout(timeout, sources.weather) : nil
        async let event: LockScreenWidgetSnapshot.NextEvent? = kinds.contains(.nextEvent)
            ? Self.withTimeout(timeout, sources.nextEvent) : nil
        async let online: Bool? = kinds.contains(.connectivity)
            ? Self.withTimeout(timeout, sources.isOnline) : nil
        async let devices: [BluetoothDeviceBattery]? = kinds.contains(.bluetoothBattery)
            ? Self.withTimeout(timeout, sources.bluetooth) : nil
        next.weather = await weather
        next.nextEvent = await event
        next.isOnline = await online
        if let list = await devices {
            next.bluetooth = list
                .compactMap { device in device.effectivePercent.map { LockScreenWidgetSnapshot.BluetoothDevice(name: device.name, percent: $0) } }
                .min { $0.percent < $1.percent }
        }
        // Bu arada kilit açıldıysa ya da daha yeni bir okuma başladıysa sonucu at.
        guard isActive, token == generation else { return }
        if next != snapshot {
            snapshot = next
            onChange?(next)
        }
    }

    /// Zaman aşımında `nil` döner; işlem iptale uymasa bile beklemeyi bırakır.
    nonisolated static func withTimeout<T: Sendable>(
        _ seconds: TimeInterval,
        _ operation: @escaping @Sendable () async -> T?
    ) async -> T? {
        await withCheckedContinuation { (continuation: CheckedContinuation<T?, Never>) in
            let gate = TimeoutGate(continuation)
            Task.detached { gate.finish(await operation()) }
            Task.detached {
                try? await Task.sleep(nanoseconds: UInt64(max(0, seconds) * 1_000_000_000))
                gate.finish(nil)
            }
        }
    }

    private final class TimeoutGate<T: Sendable>: @unchecked Sendable {
        private let lock = NSLock()
        private var continuation: CheckedContinuation<T?, Never>?

        init(_ continuation: CheckedContinuation<T?, Never>) { self.continuation = continuation }

        func finish(_ value: T?) {
            let pending = lock.withLock { () -> CheckedContinuation<T?, Never>? in
                defer { continuation = nil }
                return continuation
            }
            pending?.resume(returning: value)
        }
    }
}

// MARK: - Görünüm modeli

@MainActor
final class LockScreenWidgetModel: ObservableObject {
    @Published private(set) var chips: [LockScreenWidgetChip] = []
    @Published private(set) var showsPlayer = true

    func update(chips: [LockScreenWidgetChip], showsPlayer: Bool) {
        if chips != self.chips { self.chips = chips }
        if showsPlayer != self.showsPlayer { self.showsPlayer = showsPlayer }
    }
}

// MARK: - Görünüm

struct LockScreenWidgetChipView: View {
    let chip: LockScreenWidgetChip

    static let height: CGFloat = 50
    static let cornerRadius: CGFloat = 16

    private var reduceTransparency: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.cornerRadius, style: .continuous)
        ZStack {
            background(shape)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Image(systemName: chip.symbol)
                        .islandFont(IslandTheme.Typography.smallStrong)
                        .foregroundStyle(symbolColor)
                    Text(verbatim: chip.title)
                        .islandFont(IslandTheme.Typography.caption)
                        .foregroundStyle(IslandTheme.Text.secondary)
                        .lineLimit(1)
                }
                Text(verbatim: chip.value)
                    .islandFont(IslandTheme.Typography.bodyStrong)
                    .foregroundStyle(IslandTheme.Text.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if let progress = chip.progress {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(IslandTheme.Surface.track)
                            Capsule().fill(symbolColor).frame(width: max(2, proxy.size.width * progress))
                        }
                    }
                    .frame(height: 3)
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(height: Self.height)
        .clipShape(shape)
        .overlay(shape.strokeBorder(IslandTheme.Surface.outline, lineWidth: 1).allowsHitTesting(false))
        .preferredColorScheme(.dark)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder
    private func background(_ shape: RoundedRectangle) -> some View {
        if reduceTransparency {
            Color(white: 0.12)
        } else if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
            Color.black.opacity(0.22)
        } else {
            AppGlassMaterialView()
            Color.black.opacity(0.22)
        }
    }

    private var symbolColor: Color {
        switch chip.tint {
        case .neutral: return IslandTheme.Accent.onControl.opacity(0.96)
        case .good: return Color(red: 0.19, green: 0.82, blue: 0.45)
        case .warning: return Color(red: 1.0, green: 0.74, blue: 0.2)
        case .critical: return Color(red: 1.0, green: 0.31, blue: 0.29)
        case .accent: return IslandAccent.override() ?? Color(red: 0.25, green: 0.62, blue: 1.0)
        }
    }
}

/// Bir satır cam çip; çipler satırı eşit genişlikte paylaşır.
struct LockScreenWidgetRow: View {
    let chips: [LockScreenWidgetChip]

    static let gap: CGFloat = 8
    static let rowHeight = LockScreenWidgetChipView.height

    var body: some View {
        HStack(spacing: Self.gap) {
            ForEach(chips) { chip in
                LockScreenWidgetChipView(chip: chip).frame(maxWidth: .infinity)
            }
        }
        .frame(height: Self.rowHeight)
    }
}

/// Kilit ekranı panelinin kök görünümü: (varsa) oynatıcı + altında en fazla iki satır widget çipi.
struct LockScreenPlayerRootView: View {
    @ObservedObject var model: NowPlayingSurfaceModel
    @ObservedObject var widgets: LockScreenWidgetModel
    let actions: NowPlayingSurfaceActions
    let isInteractive: Bool

    static let gap: CGFloat = 8

    /// Gösterilenlere göre panel boyutu.
    static func contentSize(showsPlayer: Bool, chipCount: Int) -> CGSize {
        let player = LockScreenPlayerController.size.contentSize
        let rows = LockScreenWidgetLayout.rowCount(forChipCount: chipCount)
        var height: CGFloat = 0
        if showsPlayer { height += player.height }
        if rows > 0 {
            if showsPlayer { height += gap }
            height += CGFloat(rows) * LockScreenWidgetRow.rowHeight + CGFloat(rows - 1) * gap
        }
        return CGSize(width: player.width, height: height)
    }

    var body: some View {
        let size = Self.contentSize(showsPlayer: widgets.showsPlayer, chipCount: widgets.chips.count)
        VStack(spacing: Self.gap) {
            if widgets.showsPlayer {
                NowPlayingGlassPlayerView(
                    model: model,
                    size: LockScreenPlayerController.size,
                    actions: actions,
                    isInteractive: isInteractive
                )
            }
            ForEach(Array(LockScreenWidgetLayout.rows(for: widgets.chips).enumerated()), id: \.offset) { _, row in
                LockScreenWidgetRow(chips: row)
            }
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .islandThemed(maxScale: NowPlayingSurfaceTextScale.maxScale)
    }
}
