import AppKit
import CoreWLAN
import MacMaxxingCore
import Network
import SystemConfiguration

/// Wi-Fi, çevrimdışı uyarısı, VPN ve harici disk olaylarını canlı aktiviteye çevirir. Hepsi olay
/// güdümlüdür (NWPathMonitor, SCDynamicStore, CoreWLAN olayları, NSWorkspace bildirimleri);
/// yoklama döngüsü yoktur. Konum izni istenmez: SSID okunamazsa ad gösterilmez.
@MainActor
final class LiveActivityConnectivitySource: LiveActivitySource {
    private let center: LiveActivityCenter
    private let preferences: ConnectivityPreferences
    private let now: () -> Date

    private var pathMonitor: NWPathMonitor?
    private var store: SCDynamicStore?
    private var storeSource: CFRunLoopSource?
    private var wifiBridge: WiFiEventBridge?
    private var observers: [NSObjectProtocol] = []

    private var offline = OfflineTracker()
    private var offlineTask: Task<Void, Never>?
    private var vpn = VPNTracker()
    private var vpnRefreshTask: Task<Void, Never>?
    private var lastWiFi: WiFiSnapshot?
    private var pathIsWiFi = false
    private var drives: [String: DriveInfo] = [:]
    private var ejecting: Set<String> = []

    init(center: LiveActivityCenter, preferences: ConnectivityPreferences = ConnectivityPreferences(), now: @escaping () -> Date = Date.init) {
        self.center = center
        self.preferences = preferences
        self.now = now
    }

    func start() {
        guard pathMonitor == nil else { return }
        startPathMonitor()
        startInterfaceStore()
        startWiFiEvents()
        startVolumeObservers()
    }

    func stop() {
        pathMonitor?.cancel()
        pathMonitor = nil
        if let storeSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), storeSource, .commonModes) }
        storeSource = nil
        store = nil
        CWWiFiClient.shared().delegate = nil
        try? CWWiFiClient.shared().stopMonitoringAllEvents()
        wifiBridge = nil
        observers.forEach { NSWorkspace.shared.notificationCenter.removeObserver($0) }
        observers = []
        offlineTask?.cancel()
        vpnRefreshTask?.cancel()
        offlineTask = nil
        vpnRefreshTask = nil
        offline = OfflineTracker()
        vpn = VPNTracker()
        lastWiFi = nil
        drives = [:]
        ejecting = []
        center.endAll(kind: .devices, idPrefix: ConnectivityActivityBuilder.idPrefix)
    }

    // MARK: Yol (Wi-Fi + çevrimdışı)

    private func startPathMonitor() {
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] path in
            let satisfied = path.status == .satisfied
            let wifi = satisfied && path.usesInterfaceType(.wifi)
            Task { @MainActor in self?.handlePath(satisfied: satisfied, isWiFi: wifi) }
        }
        monitor.start(queue: DispatchQueue(label: "macmaxxing.connectivity.path"))
        pathMonitor = monitor
    }

    private func handlePath(satisfied: Bool, isWiFi: Bool) {
        pathIsWiFi = isWiFi
        applyOffline(offline.update(satisfied: satisfied, now: now()))
        refreshWiFi()
    }

    private func applyOffline(_ action: OfflineTracker.Action) {
        guard preferences.offline || action == .hide else { return }
        switch action {
        case .none: break
        case let .scheduleCheck(after):
            offlineTask?.cancel()
            offlineTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(after))
                guard !Task.isCancelled, let self else { return }
                self.applyOffline(self.offline.check(now: self.now()))
            }
        case .show: center.post(ConnectivityActivityBuilder.offline())
        case .hide:
            offlineTask?.cancel()
            center.end(id: ConnectivityActivityBuilder.offlineID)
        }
    }

    private func refreshWiFi() {
        let snapshot = WiFiSnapshot(isUp: pathIsWiFi, ssid: pathIsWiFi ? Self.currentSSID() : nil)
        defer { lastWiFi = snapshot }
        guard preferences.wifi, let transition = WiFiTracker.transition(from: lastWiFi, to: snapshot) else { return }
        center.post(ConnectivityActivityBuilder.wifi(transition, now: now()))
    }

    /// Konum izni olmadan dönmeyebilir; o zaman `nil` (ad gösterilmez). İzin istenmez.
    private static func currentSSID() -> String? {
        let ssid = CWWiFiClient.shared().interface()?.ssid()
        return ssid?.isEmpty == false ? ssid : nil
    }

    private func startWiFiEvents() {
        let bridge = WiFiEventBridge { [weak self] in Task { @MainActor in self?.refreshWiFi() } }
        wifiBridge = bridge
        let client = CWWiFiClient.shared()
        client.delegate = bridge
        try? client.startMonitoringEvent(with: .ssidDidChange)
    }

    // MARK: VPN

    private func startInterfaceStore() {
        var context = SCDynamicStoreContext(
            version: 0, info: Unmanaged.passUnretained(self).toOpaque(), retain: nil, release: nil, copyDescription: nil)
        let callback: SCDynamicStoreCallBack = { _, _, info in
            guard let info else { return }
            let source = Unmanaged<LiveActivityConnectivitySource>.fromOpaque(info).takeUnretainedValue()
            Task { @MainActor in source.refreshVPN() }
        }
        guard let store = SCDynamicStoreCreate(nil, "MacMaxxing.Connectivity" as CFString, callback, &context) else { return }
        let keys = ["State:/Network/Global/IPv4"] as CFArray
        let patterns = ["State:/Network/Service/[^/]+/IPv4"] as CFArray
        SCDynamicStoreSetNotificationKeys(store, keys, patterns)
        guard let source = SCDynamicStoreCreateRunLoopSource(nil, store, 0) else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        self.store = store
        storeSource = source
        refreshVPN()
    }

    private func currentSnapshot() -> NetworkInterfaceSnapshot {
        guard let store else { return NetworkInterfaceSnapshot() }
        let global = SCDynamicStoreCopyValue(store, "State:/Network/Global/IPv4" as CFString) as? [String: Any]
        var interfaces: [String] = []
        let keys = SCDynamicStoreCopyKeyList(store, "State:/Network/Service/[^/]+/IPv4" as CFString) as? [String] ?? []
        for key in keys {
            if let value = SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any],
               let name = value["InterfaceName"] as? String { interfaces.append(name) }
        }
        return NetworkInterfaceSnapshot(primary: global?["PrimaryInterface"] as? String, serviceInterfaces: interfaces)
    }

    private func refreshVPN() {
        let current = now()
        let transition = vpn.update(currentSnapshot(), now: current)
        guard preferences.vpn else { return }
        switch transition {
        case .connected:
            center.post(ConnectivityActivityBuilder.vpnEvent(connected: true, duration: nil, now: current))
        case let .disconnected(duration):
            center.end(id: ConnectivityActivityBuilder.vpnStatusID)
            center.post(ConnectivityActivityBuilder.vpnEvent(connected: false, duration: duration, now: current))
        case nil: break
        }
        publishVPNStatus()
    }

    /// Bağlıyken süre satırını dakikada bir yeniler (tek bekleme görevi, daha sık değil).
    private func publishVPNStatus() {
        vpnRefreshTask?.cancel()
        vpnRefreshTask = nil
        guard preferences.vpn, let since = vpn.connectedSince else { return }
        center.post(ConnectivityActivityBuilder.vpnStatus(since: since, now: now()))
        vpnRefreshTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                try? await Task.sleepWhileActive(for: .seconds(60))
                guard !Task.isCancelled, let self, let since = self.vpn.connectedSince else { return }
                self.center.post(ConnectivityActivityBuilder.vpnStatus(since: since, now: self.now()))
            }
        }
    }

    // MARK: Diskler

    private func startVolumeObservers() {
        let workspace = NSWorkspace.shared.notificationCenter
        observers.append(workspace.addObserver(forName: NSWorkspace.didMountNotification, object: nil, queue: .main) { [weak self] note in
            let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            MainActor.assumeIsolated { if let url { self?.volumeMounted(url) } }
        })
        observers.append(workspace.addObserver(forName: NSWorkspace.didUnmountNotification, object: nil, queue: .main) { [weak self] note in
            let url = note.userInfo?[NSWorkspace.volumeURLUserInfoKey] as? URL
            MainActor.assumeIsolated { if let url { self?.volumeUnmounted(url) } }
        })
    }

    static func driveInfo(for url: URL) -> DriveInfo? {
        let keys: Set<URLResourceKey> = [
            .volumeNameKey, .volumeTotalCapacityKey, .volumeIsRemovableKey, .volumeIsEjectableKey,
            .volumeIsInternalKey, .volumeIsLocalKey
        ]
        guard let values = try? url.resourceValues(forKeys: keys) else { return nil }
        return DriveInfo(
            name: values.volumeName ?? url.lastPathComponent, path: url.path,
            capacityBytes: values.volumeTotalCapacity.map(Int64.init),
            isRemovable: values.volumeIsRemovable ?? false, isEjectable: values.volumeIsEjectable ?? false,
            isInternal: values.volumeIsInternal ?? false, isLocal: values.volumeIsLocal ?? true)
    }

    private func volumeMounted(_ url: URL) {
        guard preferences.drives, let drive = Self.driveInfo(for: url),
              let content = DrivePillPolicy.content(for: drive) else { return }
        drives[drive.path] = drive
        center.post(ConnectivityActivityBuilder.drive(drive, content: content, now: now(), eject: { [weak self] in
            self?.eject(drive, url: url)
        }))
    }

    private func volumeUnmounted(_ url: URL) {
        guard let drive = drives.removeValue(forKey: url.path) else { return }
        // Çıkar düğmesiyle çıkarıldıysa sonuç hapı zaten gösterildi.
        guard ejecting.remove(drive.path) == nil, preferences.drives else { return }
        center.post(ConnectivityActivityBuilder.driveRemoved(drive, now: now()))
    }

    private func eject(_ drive: DriveInfo, url: URL) {
        ejecting.insert(drive.path)
        Task { @MainActor [weak self] in
            do {
                try await Task.detached { try NSWorkspace.shared.unmountAndEjectDevice(at: url) }.value
                guard let self else { return }
                self.center.post(ConnectivityActivityBuilder.driveEjected(drive, now: self.now()))
            } catch {
                guard let self else { return }
                self.ejecting.remove(drive.path)
                self.center.post(ConnectivityActivityBuilder.driveEjectFailed(drive, message: error.localizedDescription, now: self.now()))
            }
        }
    }
}

/// CoreWLAN olay temsilcisi; SSID değişince ana iş parçacığına haber verir.
private final class WiFiEventBridge: NSObject, CWEventDelegate, @unchecked Sendable {
    private let onChange: @Sendable () -> Void
    init(onChange: @escaping @Sendable () -> Void) { self.onChange = onChange }
    func ssidDidChangeForWiFiInterface(withName interfaceName: String) { onChange() }
}

/// `.devices` türünde hem Bluetooth hem bağlantı kaynağı çalışır.
@MainActor
final class LiveActivityCompositeSource: LiveActivitySource {
    private let sources: [any LiveActivitySource]
    init(_ sources: [any LiveActivitySource]) { self.sources = sources }
    func start() { sources.forEach { $0.start() } }
    func stop() { sources.reversed().forEach { $0.stop() } }
}
