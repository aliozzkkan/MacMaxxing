import AppKit
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SwiftUI

// Live wrappers for the Power Center, App Power, System Controls, Device Batteries, Time Machine,
// Local Servers and Internet Health details. Each polls the typed host-side accessor of its
// capability and sends user clicks to the capability's `invoke` (a host-side call, so the
// `userActionMethods` gate is satisfied by the click itself).

// MARK: - Power Center

@MainActor
struct PowerCenterLiveDetail: View {
    let context: OfficialDetailContext
    @State private var hero: PowerCenterDetailHero
    @State private var processes: [PowerCenterProcessLine] = []

    init(context: OfficialDetailContext) {
        self.context = context
        _hero = State(initialValue: Self.currentHero(context.sources))
    }

    var body: some View {
        IslandPowerDetailPopup(hero: hero, processes: processes, processCount: processes.count, onClose: context.onClose)
            .task {
                while !Task.isCancelled {
                    hero = Self.currentHero(context.sources)
                    if let capability = context.sources.powerProcesses {
                        processes = PowerCenterDetailData.processLines(await capability.latestEstimates())
                    }
                    try? await Task.sleep(for: .seconds(2))
                }
            }
    }

    private static func currentHero(_ sources: OfficialDetailSources) -> PowerCenterDetailHero {
        guard let state = sources.powerMetrics?.latestState() else { return PowerCenterDetailHero() }
        return PowerCenterDetailData.hero(metrics: state.metrics, history: state.history)
    }
}

// MARK: - App Power

@MainActor
struct AppPowerLiveDetail: View {
    let context: OfficialDetailContext
    @State private var content = AppPowerLiveDetail.content(for: [])

    var body: some View {
        AppPowerDetailView(symbol: context.symbol, title: context.title, content: content, onClose: context.onClose)
            .detailChrome(content.state)
            .task {
                while !Task.isCancelled {
                    if let capability = context.sources.powerProcesses {
                        content = Self.content(for: PowerCenterDetailData.processLines(await capability.latestEstimates()))
                    }
                    try? await Task.sleep(for: .seconds(2))
                }
            }
    }

    /// The summary lines the old section produced: the top app and its CPU share.
    static func content(for lines: [PowerCenterProcessLine]) -> StatusDetailContent {
        guard let first = lines.first else {
            return StatusDetailContent(primaryText: L10n.tr("Uygulama verisi bekleniyor"), secondaryText: nil, state: .empty)
        }
        return StatusDetailContent(
            primaryText: "\(first.title) \(first.value)",
            secondaryText: first.detail ?? L10n.tr("Uygulama watt değerleri tahminidir"),
            rows: lines.map { OfficialWidgetRow(title: $0.title, value: $0.value, detail: $0.detail) }
        )
    }
}

// MARK: - System Controls

@MainActor
struct SystemControlsLiveDetail: View {
    let context: OfficialDetailContext
    @State private var snapshot: SystemControlSnapshot?

    var body: some View {
        SystemControlsDetailView(
            symbol: context.symbol,
            title: context.title,
            volume: snapshot?.volumePercent,
            isMuted: snapshot?.isMuted ?? false,
            state: snapshot == nil ? .unavailable : .available,
            onMute: { call("toggleMute") },
            onVolumeDown: { call("volumeDown") },
            onVolumeUp: { call("volumeUp") },
            onDisplaySleep: { call("displaySleep") },
            onClose: context.onClose
        )
        .detailChrome(snapshot == nil ? PackageDetailAvailability.unavailable : .available)
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func refresh() async {
        guard let capability = context.sources.systemControls else { return }
        snapshot = await capability.latestSnapshot()
    }

    /// A user click, so the capability's user-action methods apply.
    private func call(_ method: String) {
        guard let capability = context.sources.systemControls else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: method, arguments: .object([:]))
            await refresh()
        }
    }
}

// MARK: - Device Batteries

@MainActor
struct DeviceBatteriesLiveDetail: View {
    let context: OfficialDetailContext
    @State private var content = DeviceBatteriesLiveDetail.unreadable

    static let unreadable = StatusDetailContent.unavailable(
        primary: L10n.tr("Cihazlar okunamadı"), secondary: L10n.tr("Bluetooth verisi kullanılamıyor")
    )

    var body: some View {
        DeviceBatteriesDetailView(symbol: context.symbol, title: context.title, content: content, onClose: context.onClose)
            .detailChrome(content.state)
            .task {
                guard let capability = context.sources.deviceBatteries else { return }
                while !Task.isCancelled {
                    if let snapshot = await capability.latestSnapshot() {
                        content = StatusDetailContent(snapshot, state: snapshot.rows.isEmpty ? .empty : .available)
                    } else {
                        content = Self.unreadable
                    }
                    try? await Task.sleep(for: .seconds(5))
                }
            }
    }
}

// MARK: - Time Machine

@MainActor
struct TimeMachineLiveDetail: View {
    let context: OfficialDetailContext
    @State private var content = StatusDetailContent.unavailable(
        primary: L10n.tr("Yedekleme bulunamadı"),
        secondary: L10n.tr("Veri kaynağı kurulduğunda son yedekleme zamanı burada görünür.")
    )
    @State private var now = Date()

    var body: some View {
        TimeMachineDetailView(symbol: context.symbol, title: context.title, content: content, now: now, onClose: context.onClose)
            .detailChrome(content.state)
            .task {
                guard let capability = context.sources.timeMachine else { return }
                while !Task.isCancelled {
                    content = StatusDetailContent(await capability.latestSnapshot())
                    now = Date()
                    try? await Task.sleep(for: .seconds(5))
                }
            }
    }
}

// MARK: - Local Servers

@MainActor
struct LocalServersLiveDetail: View {
    let context: OfficialDetailContext
    @State private var rows: [OfficialWidgetRow] = []

    var body: some View {
        LocalServersDetailView(
            rows: rows,
            onClose: context.onClose,
            onReveal: { call("reveal", $0) },
            onStop: stop
        )
        .task {
            guard let capability = context.sources.localServers else { return }
            while !Task.isCancelled {
                rows = await capability.latestSnapshot()?.rows ?? []
                try? await Task.sleep(for: .seconds(3))
            }
        }
    }

    /// Ids are `<pid>-<port>`, the key the capability lists a server under.
    private func serverID(_ server: LocalServerMetadata) -> JSONValue {
        .object(["id": .string("\(server.pid)-\(server.port)")])
    }

    private func call(_ method: String, _ server: LocalServerMetadata) {
        guard let capability = context.sources.localServers else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: method, arguments: serverID(server))
        }
    }

    /// The same confirmation and failure notice the old Stop button showed; the stop itself is the
    /// capability's (which re-checks the process is still the one listed).
    private func stop(_ server: LocalServerMetadata) {
        guard let capability = context.sources.localServers else { return }
        let confirm = AppThemedAlert()
        confirm.messageText = L10n.tr("Yerel sunucu durdurulsun mu?")
        confirm.informativeText = L10n.tr("\(server.port) portunu kullanan \(server.pid) numaralı işlem kapatılacak. Kaydedilmemiş işler etkilenebilir.")
        confirm.addButton(withTitle: L10n.tr("İşlemi durdur"))
        confirm.addButton(withTitle: L10n.tr("Vazgeç"))
        guard confirm.runModal() == .alertFirstButtonReturn else { return }
        Task { @MainActor in
            let result = try? await capability.invoke(method: "stop", arguments: serverID(server))
            if result?["stopped"] == .bool(true) {
                context.onClose()
            } else {
                let alert = AppThemedAlert()
                alert.messageText = L10n.tr("İşlem durdurulamadı")
                alert.informativeText = L10n.tr("Port kapanmış, işlem değişmiş veya bu işlem için iznin olmayabilir.")
                alert.runModal()
            }
        }
    }
}

// MARK: - Internet Health

@MainActor
struct InternetHealthLiveDetail: View {
    let context: OfficialDetailContext
    @State private var reading: NetworkHealthReading?

    var body: some View {
        InternetHealthDetailView(
            symbol: context.symbol,
            title: context.title,
            content: content,
            isTesting: reading?.isTesting ?? false,
            currentDownloadMbps: reading?.currentDownloadMbps,
            onClose: context.onClose,
            onStartSpeedTest: { startSpeedTest() }
        )
        .detailChrome(content.state)
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(1))
            }
        }
    }

    private var content: StatusDetailContent {
        guard let reading else {
            return .unavailable(primary: L10n.tr("İnternet yok"), secondary: L10n.tr("Test adresine ulaşılamadı"))
        }
        return StatusDetailContent(reading.snapshot, state: reading.isOnline ? .available : .unavailable)
    }

    private func refresh() async {
        guard let capability = context.sources.networkHealth else { return }
        reading = await capability.latestReading()
    }

    /// A user click, so the capability's user-action methods apply.
    private func startSpeedTest() {
        guard let capability = context.sources.networkHealth else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: "startSpeedTest", arguments: .object([:]))
            await refresh()
        }
    }
}
