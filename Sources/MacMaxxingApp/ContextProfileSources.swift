import AppKit
import CoreGraphics
import Foundation
import IOKit.ps

/// Bağlam koşullarının canlı kaynağı. Hiçbir zaman zamanlayıcıyla yoklamaz: güç kaynağı değişimi
/// (IOPS çalışma döngüsü kaynağı), Düşük Güç Modu, ekran yapılandırması ve öndeki uygulama için sistem
/// bildirimlerine, Odak için ise (okunabiliyorsa) DND veritabanı klasörünün dosya olaylarına abonedir.
/// Yalnızca etkin kuralların gerek duyduğu sinyaller dinlenir.
@MainActor
final class LiveContextConditionSource: ContextConditionSource {
    var onChange: (() -> Void)?

    private var observers: [(center: NotificationCenter, token: NSObjectProtocol)] = []
    private var powerSource: CFRunLoopSource?
    private var focusWatcher: DispatchSourceFileSystemObject?
    private var watched: ContextSignals = []
    private var frontmostBundleID: String?
    private var focus: FocusStatus?
    private let ownBundleID = Bundle.main.bundleIdentifier

    var state: ContextConditionState {
        let displays = Self.displayState()
        return ContextConditionState(
            onBattery: Self.isOnBattery(),
            lowPowerMode: ProcessInfo.processInfo.isLowPowerModeEnabled,
            externalDisplayConnected: displays.externalConnected,
            externalDisplayIsPrimary: displays.externalIsPrimary,
            focus: focus,
            frontmostBundleID: frontmostBundleID
        )
    }

    func start(watching signals: ContextSignals) {
        stop()
        watched = signals
        if signals.contains(.power) { watchPowerSource() }
        if signals.contains(.lowPower) {
            observe(NotificationCenter.default, .NSProcessInfoPowerStateDidChange)
        }
        if signals.contains(.displays) {
            observe(NotificationCenter.default, NSApplication.didChangeScreenParametersNotification)
        }
        if signals.contains(.frontmostApp) || signals.contains(.focus) {
            frontmostBundleID = NSWorkspace.shared.frontmostApplication.flatMap(externalBundleID(of:)) ?? frontmostBundleID
            observeActivation()
        }
        if signals.contains(.focus) {
            focus = FocusStatusReader.current()
            watchFocusFiles()
        }
    }

    func stop() {
        for entry in observers { entry.center.removeObserver(entry.token) }
        observers.removeAll()
        if let powerSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSource, .commonModes) }
        powerSource = nil
        focusWatcher?.cancel()
        focusWatcher = nil
        watched = []
    }

    // MARK: Abonelikler

    private func observe(_ center: NotificationCenter, _ name: Notification.Name) {
        let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.onChange?() }
        }
        observers.append((center, token))
    }

    /// MacMaxxing'in kendi pencereleri (ayarlar vb.) "öndeki uygulama" sayılmaz; önceki uygulama korunur.
    private func externalBundleID(of app: NSRunningApplication) -> String? {
        guard let id = app.bundleIdentifier, id != ownBundleID else { return nil }
        return id
    }

    private func observeActivation() {
        let center = NSWorkspace.shared.notificationCenter
        let token = center.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated {
                guard let self else { return }
                if let app, let id = self.externalBundleID(of: app) { self.frontmostBundleID = id }
                // Odak değişimi dosya olayı vermeyebilir; uygulama geçişinde ucuz bir yeniden okuma yeterli.
                if self.watched.contains(.focus) { self.focus = FocusStatusReader.current() }
                self.onChange?()
            }
        }
        observers.append((center, token))
    }

    private func watchPowerSource() {
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let owner = Unmanaged<LiveContextConditionSource>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { owner.onChange?() }
        }, context)?.takeRetainedValue() else { return }
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        powerSource = source
    }

    /// `~/Library/DoNotDisturb/DB` klasörü okunabiliyorsa (Tam Disk Erişimi) değişiklikte Odak yeniden okunur.
    /// Açılamazsa sessizce atlanır; durum uygulama geçişlerinde yine yenilenir.
    private func watchFocusFiles() {
        let path = NSHomeDirectory() + "/Library/DoNotDisturb/DB"
        let descriptor = open(path, O_EVTONLY)
        guard descriptor >= 0 else { return }
        let watcher = DispatchSource.makeFileSystemObjectSource(
            fileDescriptor: descriptor, eventMask: [.write, .rename, .delete], queue: .main
        )
        watcher.setEventHandler { [weak self] in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.focus = FocusStatusReader.current()
                self.onChange?()
            }
        }
        watcher.setCancelHandler { close(descriptor) }
        watcher.resume()
        focusWatcher = watcher
    }

    // MARK: Ölçümler

    static func isOnBattery() -> Bool {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let type = IOPSGetProvidingPowerSourceType(info)?.takeUnretainedValue() as String? else { return false }
        return type == kIOPSBatteryPowerValue
    }

    static func displayState() -> (externalConnected: Bool, externalIsPrimary: Bool) {
        let ids = NSScreen.screens.compactMap {
            ($0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber)
                .map { CGDirectDisplayID($0.uint32Value) }
        }
        let connected = ids.contains { CGDisplayIsBuiltin($0) == 0 }
        let primary = CGMainDisplayID()
        return (connected, ids.contains(primary) && CGDisplayIsBuiltin(primary) == 0)
    }
}
