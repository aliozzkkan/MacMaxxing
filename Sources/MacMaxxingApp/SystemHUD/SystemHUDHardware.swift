import AppKit
import AudioToolbox
import CoreAudio
import Darwin

/// Output volume / mute access for the default output device. Kept separate from
/// `AudioOutputVolumeIO` (safety-cap writer) so the HUD never changes its semantics.
enum SystemHUDAudio {
    static func defaultOutputDevice() -> AudioObjectID? {
        var device = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var addr = address(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &addr, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        return device
    }

    static func address(_ selector: AudioObjectPropertySelector,
                        scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput,
                        element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    /// Every address whose change can alter what the user hears: the virtual main
    /// volume, per-channel scalars and mute, on the main element and channels 1-2.
    static func watchedAddresses(on device: AudioObjectID) -> [AudioObjectPropertyAddress] {
        var result: [AudioObjectPropertyAddress] = []
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar, kAudioDevicePropertyMute] {
            for element in [kAudioObjectPropertyElementMain, 1, 2] {
                var candidate = address(selector, element: element)
                if AudioObjectHasProperty(device, &candidate) { result.append(candidate) }
            }
        }
        return result
    }

    private static func volumeAddress(on device: AudioObjectID) -> AudioObjectPropertyAddress? {
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar] {
            var candidate = address(selector)
            if AudioObjectHasProperty(device, &candidate) { return candidate }
        }
        return nil
    }

    private static func muteAddress(on device: AudioObjectID) -> AudioObjectPropertyAddress? {
        for element in [kAudioObjectPropertyElementMain, 1] {
            var candidate = address(kAudioDevicePropertyMute, element: element)
            if AudioObjectHasProperty(device, &candidate) { return candidate }
        }
        return nil
    }

    static func readVolume(_ device: AudioObjectID) -> Double? {
        if let main = volumeAddress(on: device) { return read(device, main) }
        // Channel-only devices: use the louder of channels 1 and 2.
        return [1, 2].compactMap { read(device, address(kAudioDevicePropertyVolumeScalar, element: UInt32($0))) }.max()
    }

    private static func read(_ device: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Double? {
        var address = address
        var value: Float = 0
        var size = UInt32(MemoryLayout<Float>.size)
        guard AudioObjectHasProperty(device, &address),
              AudioObjectGetPropertyData(device, &address, 0, nil, &size, &value) == noErr, value.isFinite else { return nil }
        return Double(min(1, max(0, value)))
    }

    static func readMuted(_ device: AudioObjectID) -> Bool {
        guard var addr = muteAddress(on: device) else { return false }
        var value: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        return AudioObjectGetPropertyData(device, &addr, 0, nil, &size, &value) == noErr && value != 0
    }

    /// True only when at least one volume control accepted the value.
    static func setVolume(_ device: AudioObjectID, _ level: Double) -> Bool {
        var targets: [AudioObjectPropertyAddress] = []
        if let main = volumeAddress(on: device) { targets = [main] }
        else { targets = [1, 2].map { address(kAudioDevicePropertyVolumeScalar, element: UInt32($0)) } }
        var changed = false
        for target in targets {
            var target = target
            var settable = DarwinBoolean(false)
            guard AudioObjectHasProperty(device, &target),
                  AudioObjectIsPropertySettable(device, &target, &settable) == noErr, settable.boolValue else { continue }
            var value = Float(min(1, max(0, level)))
            if AudioObjectSetPropertyData(device, &target, 0, nil, UInt32(MemoryLayout<Float>.size), &value) == noErr { changed = true }
        }
        return changed
    }

    static func setMuted(_ device: AudioObjectID, _ muted: Bool) -> Bool {
        guard var addr = muteAddress(on: device) else { return false }
        var settable = DarwinBoolean(false)
        guard AudioObjectIsPropertySettable(device, &addr, &settable) == noErr, settable.boolValue else { return false }
        var value: UInt32 = muted ? 1 : 0
        return AudioObjectSetPropertyData(device, &addr, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value) == noErr
    }
}

/// Display brightness through the private DisplayServices framework, resolved with
/// dlopen/dlsym so a missing symbol (or a future macOS dropping it) degrades to
/// "no brightness HUD" instead of a crash or link failure. There is no public API
/// and no change notification for the built-in panel, hence key-triggered polling.
final class SystemHUDDisplayServices: @unchecked Sendable {
    private typealias GetBrightness = @convention(c) (CGDirectDisplayID, UnsafeMutablePointer<Float>) -> Int32
    private typealias SetBrightness = @convention(c) (CGDirectDisplayID, Float) -> Int32
    private let handle: UnsafeMutableRawPointer?
    private let getBrightness: GetBrightness?
    private let setBrightness: SetBrightness?

    init() {
        let handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY)
        self.handle = handle
        getBrightness = handle.flatMap { dlsym($0, "DisplayServicesGetBrightness") }.map { unsafeBitCast($0, to: GetBrightness.self) }
        setBrightness = handle.flatMap { dlsym($0, "DisplayServicesSetBrightness") }.map { unsafeBitCast($0, to: SetBrightness.self) }
    }

    deinit { if let handle { dlclose(handle) } }

    var isAvailable: Bool { getBrightness != nil }

    /// Display under the mouse pointer (the one macOS would adjust for a brightness key).
    /// When the pointer is on a display DisplayServices cannot drive (most third-party
    /// externals), `read`/`write` fail and the key is passed through to the system.
    /// Falls back to the built-in panel, then the main display, if the pointer cannot be located.
    static func targetDisplay() -> CGDirectDisplayID {
        // CGEvent location is already in global display coordinates (top-left origin).
        if let location = CGEvent(source: nil)?.location {
            var id: CGDirectDisplayID = 0
            var count: UInt32 = 0
            if CGGetDisplaysWithPoint(location, 1, &id, &count) == .success, count > 0, id != 0 { return id }
        }
        var count: UInt32 = 0
        var ids = [CGDirectDisplayID](repeating: 0, count: 16)
        if CGGetOnlineDisplayList(16, &ids, &count) == .success,
           let builtIn = ids.prefix(Int(count)).first(where: { CGDisplayIsBuiltin($0) != 0 }) { return builtIn }
        return CGMainDisplayID()
    }

    func read() -> Double? {
        guard let getBrightness else { return nil }
        var value: Float = 0
        guard getBrightness(Self.targetDisplay(), &value) == 0, value.isFinite else { return nil }
        return Double(min(1, max(0, value)))
    }

    @discardableResult
    func write(_ level: Double) -> Bool {
        guard let setBrightness else { return false }
        return setBrightness(Self.targetDisplay(), Float(min(1, max(0, level)))) == 0
    }
}
