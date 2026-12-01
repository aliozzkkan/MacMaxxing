import CoreAudio
import Foundation

/// CoreAudio dinleyicileri: giriş kullanan süreçler ve varsayılan giriş aygıtı. Olay güdümlüdür.
@MainActor
final class PrivacyAudioMonitor {
    struct Reading {
        var processes: [LiveActivityPrivacySource.AudioProcess]?
        var deviceRunning: Bool
    }

    private typealias Listener = (id: AudioObjectID, address: AudioObjectPropertyAddress, block: AudioObjectPropertyListenerBlock)

    private var onChange: (() -> Void)?
    private var systemListeners: [Listener] = []
    private var processListeners: [AudioObjectID: Listener] = [:]
    private var deviceListener: Listener?
    private let system = AudioObjectID(kAudioObjectSystemObject)

    private static func address(_ selector: AudioObjectPropertySelector) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
    }

    func start(onChange: @escaping () -> Void) {
        guard self.onChange == nil else { return }
        self.onChange = onChange
        add(to: &systemListeners, id: system, selector: kAudioHardwarePropertyDefaultInputDevice) { [weak self] in
            self?.resyncDevice()
            self?.onChange?()
        }
        if #available(macOS 14.2, *) {
            add(to: &systemListeners, id: system, selector: kAudioHardwarePropertyProcessObjectList) { [weak self] in
                self?.resyncProcesses()
                self?.onChange?()
            }
            resyncProcesses()
        }
        resyncDevice()
    }

    func stop() {
        onChange = nil
        systemListeners.forEach(Self.remove)
        systemListeners = []
        processListeners.values.forEach(Self.remove)
        processListeners = [:]
        if let deviceListener { Self.remove(deviceListener) }
        deviceListener = nil
    }

    private func add(to list: inout [Listener], id: AudioObjectID, selector: AudioObjectPropertySelector, handler: @escaping @MainActor () -> Void) {
        if let listener = makeListener(id: id, selector: selector, handler: handler) { list.append(listener) }
    }

    private func makeListener(id: AudioObjectID, selector: AudioObjectPropertySelector, handler: @escaping @MainActor () -> Void) -> Listener? {
        var address = Self.address(selector)
        let block: AudioObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { handler() }
        }
        guard AudioObjectAddPropertyListenerBlock(id, &address, .main, block) == noErr else { return nil }
        return (id, address, block)
    }

    private static func remove(_ listener: Listener) {
        var address = listener.address
        AudioObjectRemovePropertyListenerBlock(listener.id, &address, .main, listener.block)
    }

    // MARK: Dinleyici eşitleme

    private func resyncDevice() {
        if let deviceListener { Self.remove(deviceListener) }
        deviceListener = nil
        guard let device = Self.defaultInputDevice() else { return }
        deviceListener = makeListener(id: device, selector: kAudioDevicePropertyDeviceIsRunningSomewhere) { [weak self] in
            self?.onChange?()
        }
    }

    @available(macOS 14.2, *)
    private func resyncProcesses() {
        let ids = Set(Self.processObjects() ?? [])
        for gone in Set(processListeners.keys).subtracting(ids) {
            if let listener = processListeners.removeValue(forKey: gone) { Self.remove(listener) }
        }
        for id in ids.subtracting(processListeners.keys) {
            if let listener = makeListener(id: id, selector: kAudioProcessPropertyIsRunningInput, handler: { [weak self] in
                self?.onChange?()
            }) {
                processListeners[id] = listener
            }
        }
    }

    // MARK: Okuma

    func read() -> Reading {
        var processes: [LiveActivityPrivacySource.AudioProcess]?
        if #available(macOS 14.2, *), let ids = Self.processObjects() {
            processes = ids.compactMap(Self.process)
        }
        let running: Bool
        if let device = Self.defaultInputDevice() {
            running = (Self.uint32(device, kAudioDevicePropertyDeviceIsRunningSomewhere) ?? 0) != 0
        } else {
            running = false
        }
        return Reading(processes: processes, deviceRunning: running)
    }

    private static func defaultInputDevice() -> AudioObjectID? {
        var address = address(kAudioHardwarePropertyDefaultInputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr && device != kAudioObjectUnknown ? device : nil
    }

    @available(macOS 14.2, *)
    private static func processObjects() -> [AudioObjectID]? {
        var address = address(kAudioHardwarePropertyProcessObjectList)
        var size: UInt32 = 0
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr else { return nil }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return nil }
        return ids
    }

    private static func uint32(_ id: AudioObjectID, _ selector: AudioObjectPropertySelector) -> UInt32? {
        var address = address(selector)
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(id, &address, 0, nil, &size, &value) == noErr ? value : nil
    }

    @available(macOS 14.2, *)
    private static func process(_ id: AudioObjectID) -> LiveActivityPrivacySource.AudioProcess? {
        guard let pid = uint32(id, kAudioProcessPropertyPID) else { return nil }
        let running = (uint32(id, kAudioProcessPropertyIsRunningInput) ?? 0) != 0
        var address = address(kAudioProcessPropertyBundleID)
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        let status = withUnsafeMutablePointer(to: &value) {
            AudioObjectGetPropertyData(id, &address, 0, nil, &size, $0)
        }
        let bundle: String? = status == noErr ? value?.takeRetainedValue() as String? : nil
        return LiveActivityPrivacySource.AudioProcess(pid: pid_t(bitPattern: pid), bundleID: bundle?.isEmpty == true ? nil : bundle, isRunningInput: running)
    }
}
