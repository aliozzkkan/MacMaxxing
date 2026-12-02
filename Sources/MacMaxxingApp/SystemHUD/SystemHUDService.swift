import AppKit
import ApplicationServices
import CoreAudio
import CoreGraphics

/// Coordinates detection, optional system-OSD suppression and the HUD window.
///
/// Detection
///  - Volume/mute: CoreAudio property listeners on the default output device
///    (re-armed when the default device changes). No polling, no permission.
///  - Brightness: no public notification exists, so a `.systemDefined` global monitor
///    notices brightness keys and DisplayServices is polled (50 ms) for ~1.2 s afterwards.
///    Global monitors for media keys have not required Input Monitoring in practice, but
///    that is not guaranteed by Apple; without delivery the brightness HUD simply stays quiet.
///  - Keyboard backlight: private CoreBrightness client (SystemHUDKeyboardBacklight); when it cannot be
///    read the key is left alone and nothing is shown.
///  - Caps Lock: global + local `.flagsChanged` monitors (no Accessibility needed).
///  - Focus: polled every 5 s only while the HUD and the Focus option are on, plus on wake/unlock.
///
/// Suppressing the system OSD (tradeoff)
///  The only way to stop macOS drawing its own HUD is to consume the media key in a
///  CGEventTap and apply the change ourselves. That needs Accessibility (already used by
///  the app, see PermissionCenter) and carries real risk: a tap that stalls delays every
///  system key, and we lose the volume feedback click and per-device quirks. So the tap is
///  only installed when Accessibility is already granted, only consumes a key when our own
///  CoreAudio/DisplayServices write demonstrably succeeded (otherwise the event passes
///  through untouched), and is re-enabled or dropped if the system disables it. Without
///  Accessibility both HUDs show together.
@MainActor
final class SystemHUDService {
    private let window = SystemHUDWindowController()

    /// Called with `true` while the indicator is on screen.
    var onVisibilityChanged: ((Bool) -> Void)? {
        get { window.onVisibilityChanged }
        set { window.onVisibilityChanged = newValue }
    }
    private let displayServices = SystemHUDDisplayServices()
    private(set) var isRunning = false

    private var device: AudioObjectID?
    private var deviceListeners: [(AudioObjectPropertyAddress, AudioObjectPropertyListenerBlock)] = []
    private var defaultDeviceListener: AudioObjectPropertyListenerBlock?
    private var lastVolume: Double?
    private var lastMuted = false
    private var lastBrightness: Double?
    private var keyMonitor: Any?
    private var tap: CFMachPort?
    private var tapSource: CFRunLoopSource?
    private var consumedKeyUps: Set<SystemHUDMediaKey> = []
    private var brightnessPollTask: Task<Void, Never>?

    private let keyboardBacklight = SystemHUDKeyboardBacklight()
    private var lastBacklight: Double?
    private var lastNonZeroBacklight = 0.5
    private var backlightPollTask: Task<Void, Never>?
    private var capsDetector = CapsLockTransitionDetector(initiallyOn: false)
    private var capsGlobalMonitor: Any?
    private var capsLocalMonitor: Any?
    private var focusDetector = FocusChangeDetector(initial: nil)
    private var focusPollTask: Task<Void, Never>?
    private var focusObservers: [NSObjectProtocol] = []
    private var defaultsObserver: NSObjectProtocol?
    private var preferences: SystemHUDPreferences { window.preferences }

    var isSuppressingSystemHUD: Bool { tap != nil }

    func setEnabled(_ enabled: Bool) {
        enabled ? start() : stop()
    }

    func start() {
        guard !isRunning else { return }
        isRunning = true
        installDefaultDeviceListener()
        attachToDefaultDevice(baseline: true)
        lastBrightness = displayServices.read()
        keyMonitor = NSEvent.addGlobalMonitorForEvents(matching: .systemDefined) { [weak self] event in
            let subtype = Int(event.subtype.rawValue), data1 = event.data1
            Task { @MainActor [weak self] in self?.handleObservedKey(subtype: subtype, data1: data1) }
        }
        installTapIfTrusted()
        installCapsLockMonitors()
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in self?.preferencesChanged() }
        }
        updateFocusMonitoring()
    }

    func stop() {
        guard isRunning else { return }
        isRunning = false
        removeTap()
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
        brightnessPollTask?.cancel()
        brightnessPollTask = nil
        backlightPollTask?.cancel()
        backlightPollTask = nil
        removeCapsLockMonitors()
        stopFocusMonitoring()
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
        defaultsObserver = nil
        lastBacklight = nil
        detachDeviceListeners()
        if let block = defaultDeviceListener {
            var address = SystemHUDAudio.address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
            AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block)
        }
        defaultDeviceListener = nil
        window.tearDown()
        device = nil
        lastVolume = nil
        lastBrightness = nil
    }

    // MARK: Volume (CoreAudio listeners)

    private func installDefaultDeviceListener() {
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.attachToDefaultDevice(baseline: true) }
        }
        defaultDeviceListener = block
        var address = SystemHUDAudio.address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, DispatchQueue.main, block)
    }

    private func detachDeviceListeners() {
        if let device {
            for (address, block) in deviceListeners {
                var address = address
                AudioObjectRemovePropertyListenerBlock(device, &address, DispatchQueue.main, block)
            }
        }
        deviceListeners = []
    }

    /// Switching output device re-baselines silently: a different device's volume is not a "change".
    private func attachToDefaultDevice(baseline: Bool) {
        detachDeviceListeners()
        device = SystemHUDAudio.defaultOutputDevice()
        guard let device else { lastVolume = nil; return }
        for address in SystemHUDAudio.watchedAddresses(on: device) {
            let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.audioChanged() }
            }
            var mutable = address
            if AudioObjectAddPropertyListenerBlock(device, &mutable, DispatchQueue.main, block) == noErr {
                deviceListeners.append((address, block))
            }
        }
        if baseline {
            lastVolume = SystemHUDAudio.readVolume(device)
            lastMuted = SystemHUDAudio.readMuted(device)
        }
    }

    private func audioChanged() {
        guard isRunning, let device, let volume = SystemHUDAudio.readVolume(device) else { return }
        let muted = SystemHUDAudio.readMuted(device)
        defer { lastVolume = volume; lastMuted = muted }
        guard lastVolume.map({ abs($0 - volume) > 0.0005 }) ?? false || muted != lastMuted else { return }
        window.show(SystemHUDState(kind: .volume, level: volume, isMuted: muted))
    }

    // MARK: Brightness (key-triggered polling)

    private func handleObservedKey(subtype: Int, data1: Int) {
        guard isRunning, let event = SystemHUDKeyDecoder.decode(subtype: subtype, data1: data1), event.isDown else { return }
        switch event.key.kind {
        case .brightness:
            if tap == nil { installTapIfTrusted() }   // Accessibility may have been granted since start().
            pollBrightnessBriefly()
        case .keyboardBacklight:
            pollBacklightBriefly()
        default:
            break
        }
    }

    // MARK: Keyboard backlight

    /// Without our own write (no tap) the system changes the level; we only report it when it is readable.
    private func pollBacklightBriefly() {
        guard preferences.keyboardBacklight, keyboardBacklight.isAvailable else { return }
        if lastBacklight == nil { lastBacklight = keyboardBacklight.read() }
        backlightPollTask?.cancel()
        backlightPollTask = Task { [weak self] in
            for _ in 0..<24 {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self, self.isRunning else { return }
                if let value = self.keyboardBacklight.read(), self.lastBacklight.map({ abs($0 - value) > 0.002 }) ?? false {
                    self.lastBacklight = value
                    if value > 0 { self.lastNonZeroBacklight = value }
                    self.window.show(SystemHUDState(kind: .keyboardBacklight, level: value))
                }
            }
        }
    }

    private func applyBacklightKey(_ key: SystemHUDMediaKey, fine: Bool) -> Bool {
        guard preferences.keyboardBacklight, keyboardBacklight.isAvailable, let current = keyboardBacklight.read() else { return false }
        if current > 0 { lastNonZeroBacklight = current }
        let next: Double
        switch key {
        case .illuminationToggle: next = current > 0 ? 0 : lastNonZeroBacklight
        default: next = SystemHUDStepper.next(level: current, direction: key.direction, fine: fine)
        }
        guard keyboardBacklight.write(next) else { return false }
        lastBacklight = next
        window.show(SystemHUDState(kind: .keyboardBacklight, level: next))
        return true
    }

    // MARK: Caps Lock

    private func installCapsLockMonitors() {
        capsDetector = CapsLockTransitionDetector(initiallyOn: NSEvent.modifierFlags.contains(.capsLock))
        capsGlobalMonitor = NSEvent.addGlobalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = event.modifierFlags, time = event.timestamp
            Task { @MainActor [weak self] in self?.capsLockEvent(flags: flags, time: time) }
        }
        capsLocalMonitor = NSEvent.addLocalMonitorForEvents(matching: .flagsChanged) { [weak self] event in
            let flags = event.modifierFlags, time = event.timestamp
            Task { @MainActor [weak self] in self?.capsLockEvent(flags: flags, time: time) }
            return event
        }
    }

    private func removeCapsLockMonitors() {
        if let capsGlobalMonitor { NSEvent.removeMonitor(capsGlobalMonitor) }
        if let capsLocalMonitor { NSEvent.removeMonitor(capsLocalMonitor) }
        capsGlobalMonitor = nil
        capsLocalMonitor = nil
    }

    private func capsLockEvent(flags: NSEvent.ModifierFlags, time: TimeInterval) {
        guard isRunning, let isOn = capsDetector.ingest(flags: flags, at: time), preferences.capsLock else { return }
        window.show(.capsLock(isOn: isOn))
    }

    // MARK: Focus

    private func preferencesChanged() {
        guard isRunning else { return }
        updateFocusMonitoring()
    }

    private func updateFocusMonitoring() {
        let wanted = isRunning && preferences.focus && SystemHUDPreferences.isFocusReadable
        if wanted, focusPollTask == nil {
            startFocusMonitoring()
        } else if !wanted, focusPollTask != nil || !focusObservers.isEmpty {
            stopFocusMonitoring()
        }
    }

    private func startFocusMonitoring() {
        focusDetector = FocusChangeDetector(initial: FocusStatusReader.current())
        guard focusDetector.isPollable else { return }   // Unreadable: never poll.
        focusPollTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleepWhileActive(for: .seconds(5))
                guard !Task.isCancelled else { return }
                await self?.checkFocus()
            }
        }
        let workspace = NSWorkspace.shared.notificationCenter
        for name in [NSWorkspace.didWakeNotification, NSWorkspace.sessionDidBecomeActiveNotification] {
            focusObservers.append(workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor [weak self] in await self?.checkFocus() }
            })
        }
    }

    private func stopFocusMonitoring() {
        focusPollTask?.cancel()
        focusPollTask = nil
        for observer in focusObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        focusObservers = []
    }

    private func checkFocus() async {
        let status = await Task.detached { FocusStatusReader.current() }.value
        guard isRunning, preferences.focus, let changed = focusDetector.ingest(status) else { return }
        window.show(.focus(isActive: changed.isActive, name: changed.name))
    }

    private func pollBrightnessBriefly() {
        guard displayServices.isAvailable else { return }
        if lastBrightness == nil { lastBrightness = displayServices.read() }
        brightnessPollTask?.cancel()
        brightnessPollTask = Task { [weak self] in
            for _ in 0..<24 {
                try? await Task.sleep(for: .milliseconds(50))
                guard !Task.isCancelled, let self, self.isRunning else { return }
                if let value = self.displayServices.read(), self.lastBrightness.map({ abs($0 - value) > 0.002 }) ?? true {
                    self.lastBrightness = value
                    self.window.show(SystemHUDState(kind: .brightness, level: value))
                }
            }
        }
    }

    // MARK: Event tap (system OSD suppression)

    private func installTapIfTrusted() {
        guard tap == nil, AXIsProcessTrusted() else { return }
        let mask = CGEventMask(1) << CGEventMask(14) // NX_SYSDEFINED
        let callback: CGEventTapCallBack = { _, type, event, refcon in
            guard let refcon else { return Unmanaged.passUnretained(event) }
            let service = Unmanaged<SystemHUDService>.fromOpaque(refcon).takeUnretainedValue()
            // The tap source lives on the main run loop, so this callback is on the main thread.
            let consumed = MainActor.assumeIsolated { service.tapEvent(type: type, event: event) }
            return consumed ? nil : Unmanaged.passUnretained(event)
        }
        guard let port = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap, options: .defaultTap,
                                           eventsOfInterest: mask, callback: callback,
                                           userInfo: Unmanaged.passUnretained(self).toOpaque()) else { return }
        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, port, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: port, enable: true)
        tap = port
        tapSource = source
    }

    private func removeTap() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false); CFMachPortInvalidate(tap) }
        if let tapSource { CFRunLoopRemoveSource(CFRunLoopGetMain(), tapSource, .commonModes) }
        tap = nil
        tapSource = nil
        consumedKeyUps = []
    }

    /// Returns true when the event was fully handled and must not reach the system.
    fileprivate func tapEvent(type: CGEventType, event: CGEvent) -> Bool {
        if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
            // Fall back to pass-through and try once to come back; if Accessibility was
            // revoked the re-enable is a no-op and the next key re-checks trust.
            if let tap, AXIsProcessTrusted() { CGEvent.tapEnable(tap: tap, enable: true) } else { removeTap() }
            return false
        }
        guard isRunning, type.rawValue == 14, let nsEvent = NSEvent(cgEvent: event),
              let key = SystemHUDKeyDecoder.decode(subtype: Int(nsEvent.subtype.rawValue), data1: nsEvent.data1) else { return false }
        if !key.isDown {
            return consumedKeyUps.remove(key.key) != nil
        }
        let flags = event.flags
        let option = flags.contains(.maskAlternate), shift = flags.contains(.maskShift)
        guard SystemHUDStepper.shouldHandle(command: flags.contains(.maskCommand), control: flags.contains(.maskControl),
                                            option: option, shift: shift) else { return false }
        let fine = SystemHUDStepper.isFine(option: option, shift: shift)
        let handled: Bool
        switch key.key.kind {
        case .volume: handled = applyVolumeKey(key.key, fine: fine)
        case .brightness: handled = applyBrightnessKey(key.key, fine: fine)
        case .keyboardBacklight: handled = applyBacklightKey(key.key, fine: fine)
        case .capsLock, .focus: handled = false
        }
        if handled { consumedKeyUps.insert(key.key) }
        return handled
    }

    private func applyVolumeKey(_ key: SystemHUDMediaKey, fine: Bool) -> Bool {
        guard let device, let volume = SystemHUDAudio.readVolume(device) else { return false }
        let muted = SystemHUDAudio.readMuted(device)
        var newVolume = volume, newMuted = muted
        if key == .mute {
            newMuted = !muted
            guard SystemHUDAudio.setMuted(device, newMuted) else { return false }
        } else {
            newVolume = SystemHUDStepper.next(level: muted ? 0 : volume, direction: key.direction, fine: fine)
            guard SystemHUDAudio.setVolume(device, newVolume) else { return false }
            if muted, newVolume > 0 { _ = SystemHUDAudio.setMuted(device, false); newMuted = false }
        }
        lastVolume = newVolume
        lastMuted = newMuted
        window.show(SystemHUDState(kind: .volume, level: newVolume, isMuted: newMuted))
        return true
    }

    private func applyBrightnessKey(_ key: SystemHUDMediaKey, fine: Bool) -> Bool {
        guard let current = displayServices.read() else { return false }
        let next = SystemHUDStepper.next(level: current, direction: key.direction, fine: fine)
        guard displayServices.write(next) else { return false }
        lastBrightness = next
        window.show(SystemHUDState(kind: .brightness, level: next))
        return true
    }
}
