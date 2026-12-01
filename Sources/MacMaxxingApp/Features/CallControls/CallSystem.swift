import AppKit
import ApplicationServices
import AVFoundation
import CoreAudio
import CoreMediaIO
import Foundation

// MARK: - Adapter protocols (faked in tests)

@MainActor
protocol CallSignalMonitoring: AnyObject {
    var onChange: (() -> Void)? { get set }
    func start()
    func stop()
}

@MainActor
protocol CallAudioMonitoring: CallSignalMonitoring {
    /// Some process is capturing from the default input device. Reading this never needs microphone permission.
    var isInputInUse: Bool { get }
}

@MainActor
protocol CallVideoMonitoring: CallSignalMonitoring {
    var isCameraInUse: Bool { get }
}

struct CallAppSnapshot: Equatable {
    var running: [CallRunningApp] = []
    var frontmost: String?
}

@MainActor
protocol CallAppMonitoring: CallSignalMonitoring {
    var snapshot: CallAppSnapshot { get }
}

@MainActor
protocol CallAppControlling: AnyObject {
    func post(_ shortcut: CallShortcut, toPid pid: pid_t)
    func bringToFront(pid: pid_t)
}

// MARK: - CoreAudio

/// The default input device. Mute and volume are read and written on the input scope only.
@MainActor
final class SystemInputDevice: CallInputDevice {
    let id: AudioObjectID

    init(id: AudioObjectID) { self.id = id }

    static func defaultInputDeviceID() -> AudioObjectID? {
        var address = AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    static func current() -> SystemInputDevice? { defaultInputDeviceID().map(SystemInputDevice.init) }

    static func address(_ selector: AudioObjectPropertySelector, element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain,
                        scope: AudioObjectPropertyScope = kAudioDevicePropertyScopeInput) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    /// The elements of `selector` that exist: the main element, or else channels 1 and 2.
    private func elements(_ selector: AudioObjectPropertySelector) -> [AudioObjectPropertyAddress] {
        var main = Self.address(selector)
        if AudioObjectHasProperty(id, &main) { return [main] }
        return [1, 2].compactMap { channel in
            var candidate = Self.address(selector, element: AudioObjectPropertyElement(channel))
            return AudioObjectHasProperty(id, &candidate) ? candidate : nil
        }
    }

    private func settable(_ address: AudioObjectPropertyAddress) -> Bool {
        var address = address
        var flag = DarwinBoolean(false)
        return AudioObjectIsPropertySettable(id, &address, &flag) == noErr && flag.boolValue
    }

    var supportsMute: Bool {
        let targets = elements(kAudioDevicePropertyMute)
        return !targets.isEmpty && targets.allSatisfy(settable)
    }

    func isMuted() -> Bool? {
        let values: [UInt32] = elements(kAudioDevicePropertyMute).compactMap { target in
            var target = target
            var value: UInt32 = 0
            var size = UInt32(MemoryLayout<UInt32>.size)
            return AudioObjectGetPropertyData(id, &target, 0, nil, &size, &value) == noErr ? value : nil
        }
        guard !values.isEmpty else { return nil }
        return values.allSatisfy { $0 != 0 }
    }

    func setMuted(_ muted: Bool) -> Bool {
        var changed = false
        for target in elements(kAudioDevicePropertyMute) where settable(target) {
            var target = target
            var value: UInt32 = muted ? 1 : 0
            if AudioObjectSetPropertyData(id, &target, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr { changed = true }
        }
        return changed
    }

    func volume() -> Double? {
        let values: [Float] = elements(kAudioDevicePropertyVolumeScalar).compactMap { target in
            var target = target
            var value: Float = 0
            var size = UInt32(MemoryLayout<Float>.size)
            guard AudioObjectGetPropertyData(id, &target, 0, nil, &size, &value) == noErr, value.isFinite else { return nil }
            return value
        }
        return values.max().map { Double(min(1, max(0, $0))) }
    }

    func setVolume(_ volume: Double) -> Bool {
        var changed = false
        for target in elements(kAudioDevicePropertyVolumeScalar) where settable(target) {
            var target = target
            var value = Float(min(1, max(0, volume)))
            if AudioObjectSetPropertyData(id, &target, 0, nil, UInt32(MemoryLayout<Float>.size), &value) == noErr { changed = true }
        }
        return changed
    }
}

/// Property listeners on the default input device (running state, mute, volume) and on the default-device pointer.
/// Nothing is polled and the microphone is never opened.
@MainActor
final class CoreAudioInputMonitor: CallAudioMonitoring {
    var onChange: (() -> Void)?

    private struct Listener {
        var object: AudioObjectID
        var address: AudioObjectPropertyAddress
        var block: AudioObjectPropertyListenerBlock
    }

    private var listeners: [Listener] = []
    private var deviceID: AudioObjectID?
    private var running = false

    var isInputInUse: Bool {
        guard let id = deviceID ?? SystemInputDevice.defaultInputDeviceID() else { return false }
        var address = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                                 mScope: kAudioObjectPropertyScopeGlobal,
                                                 mElement: kAudioObjectPropertyElementMain)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr && value != 0
    }

    func start() {
        guard !running else { return }
        running = true
        add(AudioObjectID(kAudioObjectSystemObject),
            AudioObjectPropertyAddress(mSelector: kAudioHardwarePropertyDefaultInputDevice,
                                       mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain),
            rebinds: true)
        bindDevice()
    }

    func stop() {
        running = false
        for listener in listeners {
            var address = listener.address
            AudioObjectRemovePropertyListenerBlock(listener.object, &address, DispatchQueue.main, listener.block)
        }
        listeners = []
        deviceID = nil
    }

    private func add(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress, rebinds: Bool) {
        var address = address
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.running else { return }
                if rebinds { self.bindDevice() }
                self.onChange?()
            }
        }
        guard AudioObjectAddPropertyListenerBlock(object, &address, DispatchQueue.main, block) == noErr else { return }
        listeners.append(Listener(object: object, address: address, block: block))
    }

    private func bindDevice() {
        let system = AudioObjectID(kAudioObjectSystemObject)
        for listener in listeners where listener.object != system {
            var address = listener.address
            AudioObjectRemovePropertyListenerBlock(listener.object, &address, DispatchQueue.main, listener.block)
        }
        listeners.removeAll { $0.object != system }
        deviceID = SystemInputDevice.defaultInputDeviceID()
        guard let device = deviceID else { return }
        add(device, AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceIsRunningSomewhere,
                                               mScope: kAudioObjectPropertyScopeGlobal,
                                               mElement: kAudioObjectPropertyElementMain), rebinds: false)
        for selector in [kAudioDevicePropertyMute, kAudioDevicePropertyVolumeScalar] {
            for element in [kAudioObjectPropertyElementMain, 1, 2] {
                var candidate = SystemInputDevice.address(selector, element: element)
                if AudioObjectHasProperty(device, &candidate) { add(device, candidate, rebinds: false) }
            }
        }
    }
}

// MARK: - CoreMediaIO (camera)

/// Camera-in-use through CoreMediaIO's running-somewhere flag; needs no permission and never opens the camera.
@MainActor
final class CoreMediaCameraMonitor: CallVideoMonitoring {
    var onChange: (() -> Void)?

    private struct Listener {
        var object: CMIOObjectID
        var address: CMIOObjectPropertyAddress
        var block: CMIOObjectPropertyListenerBlock
    }

    private var listeners: [Listener] = []
    private var watched: [CMIOObjectID] = []
    private var running = false

    private static func address(_ selector: Int, scope: Int = kCMIOObjectPropertyScopeGlobal) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(mSelector: CMIOObjectPropertySelector(selector), mScope: CMIOObjectPropertyScope(scope),
                                  mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain))
    }

    private static func deviceIDs() -> [CMIOObjectID] {
        var address = address(kCMIOHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == 0, size > 0 else { return [] }
        var devices = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &devices) == 0 else { return [] }
        return devices
    }

    private static func uniqueID(of device: CMIOObjectID) -> String? {
        var address = address(kCMIODevicePropertyDeviceUID)
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        var value: Unmanaged<CFString>?
        guard CMIOObjectGetPropertyData(device, &address, 0, nil, size, &size, &value) == 0 else { return nil }
        return value?.takeRetainedValue() as String?
    }

    /// The default video device when it can be matched, otherwise every camera.
    private static func watchedDevices() -> [CMIOObjectID] {
        let all = deviceIDs()
        if let defaultUID = AVCaptureDevice.default(for: .video)?.uniqueID,
           let match = all.first(where: { uniqueID(of: $0) == defaultUID }) { return [match] }
        return all
    }

    private static func isRunning(_ device: CMIOObjectID) -> Bool {
        var address = address(kCMIODevicePropertyDeviceIsRunningSomewhere)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        var used: UInt32 = 0
        return CMIOObjectGetPropertyData(device, &address, 0, nil, size, &used, &value) == 0 && value != 0
    }

    var isCameraInUse: Bool { Self.watchedDevices().contains(where: Self.isRunning) }

    func start() {
        guard !running else { return }
        running = true
        add(CMIOObjectID(kCMIOObjectSystemObject), Self.address(kCMIOHardwarePropertyDevices), rebinds: true)
        bind()
    }

    func stop() {
        running = false
        for listener in listeners {
            var address = listener.address
            CMIOObjectRemovePropertyListenerBlock(listener.object, &address, DispatchQueue.main, listener.block)
        }
        listeners = []
        watched = []
    }

    private func add(_ object: CMIOObjectID, _ address: CMIOObjectPropertyAddress, rebinds: Bool) {
        var address = address
        let block: CMIOObjectPropertyListenerBlock = { [weak self] _, _ in
            Task { @MainActor in
                guard let self, self.running else { return }
                if rebinds { self.bind() }
                self.onChange?()
            }
        }
        guard CMIOObjectAddPropertyListenerBlock(object, &address, DispatchQueue.main, block) == 0 else { return }
        listeners.append(Listener(object: object, address: address, block: block))
    }

    private func bind() {
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        for listener in listeners where listener.object != system {
            var address = listener.address
            CMIOObjectRemovePropertyListenerBlock(listener.object, &address, DispatchQueue.main, listener.block)
        }
        listeners.removeAll { $0.object != system }
        watched = Self.watchedDevices()
        for device in watched { add(device, Self.address(kCMIODevicePropertyDeviceIsRunningSomewhere), rebinds: false) }
    }
}

// MARK: - Running apps

/// Launch, quit and activation notifications for the known conferencing apps.
@MainActor
final class WorkspaceCallAppMonitor: CallAppMonitoring {
    var onChange: (() -> Void)?
    private var observers: [NSObjectProtocol] = []
    private var activated: [String: Date] = [:]

    var snapshot: CallAppSnapshot {
        let known = CallCatalog.allBundleIDs
        let apps: [CallRunningApp] = NSWorkspace.shared.runningApplications.compactMap { app in
            guard let bundleID = app.bundleIdentifier, known.contains(bundleID), !app.isTerminated else { return nil }
            return CallRunningApp(bundleID: bundleID, pid: app.processIdentifier,
                                  lastActivated: activated[bundleID] ?? app.launchDate)
        }
        return CallAppSnapshot(running: apps, frontmost: NSWorkspace.shared.frontmostApplication?.bundleIdentifier)
    }

    func start() {
        guard observers.isEmpty else { return }
        let center = NSWorkspace.shared.notificationCenter
        let names: [Notification.Name] = [NSWorkspace.didLaunchApplicationNotification, NSWorkspace.didTerminateApplicationNotification,
                                          NSWorkspace.didActivateApplicationNotification]
        observers = names.map { name in
            center.addObserver(forName: name, object: nil, queue: .main) { [weak self] note in
                let bundleID = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                let isActivation = name == NSWorkspace.didActivateApplicationNotification
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if isActivation, let bundleID { self.activated[bundleID] = Date() }
                    self.onChange?()
                }
            }
        }
    }

    func stop() {
        let center = NSWorkspace.shared.notificationCenter
        observers.forEach(center.removeObserver)
        observers = []
    }
}

// MARK: - Controlling the call app

/// Reads the focused window title of a process through Accessibility. Returns nil without permission.
enum CallWindowTitleReader {
    static func title(forPid pid: pid_t) -> String? {
        guard AXIsProcessTrusted() else { return nil }
        let app = AXUIElementCreateApplication(pid)
        var window: CFTypeRef?
        guard AXUIElementCopyAttributeValue(app, kAXFocusedWindowAttribute as CFString, &window) == .success,
              let window, CFGetTypeID(window) == AXUIElementGetTypeID() else { return nil }
        var title: CFTypeRef?
        // swiftlint:disable:next force_cast
        guard AXUIElementCopyAttributeValue(window as! AXUIElement, kAXTitleAttribute as CFString, &title) == .success else { return nil }
        return title as? String
    }
}

@MainActor
final class SystemCallAppController: CallAppControlling {
    func post(_ shortcut: CallShortcut, toPid pid: pid_t) {
        let source = CGEventSource(stateID: .combinedSessionState)
        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: CGKeyCode(shortcut.keyCode), keyDown: keyDown) else { continue }
            event.flags = shortcut.flags
            event.postToPid(pid)
        }
    }

    func bringToFront(pid: pid_t) {
        NSRunningApplication(processIdentifier: pid)?.activate()
    }
}
