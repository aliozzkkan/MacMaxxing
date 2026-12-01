import AudioToolbox
import CoreAudio
import Foundation

struct AudioOutputIdentity: Equatable, Sendable {
    let object: AudioObjectID
    let uid: String
}

/// Address volume writes to the captured device, never to a later default
/// output. All volume IO is performed by the serial background worker.
enum AudioOutputVolumeIO {
    static func currentDevice() -> AudioOutputIdentity? {
        var object = AudioObjectID(0)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var address = key(kAudioHardwarePropertyDefaultOutputDevice, scope: kAudioObjectPropertyScopeGlobal)
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &object) == noErr,
              object != kAudioObjectUnknown else { return nil }
        var rawUID: Unmanaged<CFString>?
        size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        address = key(kAudioDevicePropertyDeviceUID, scope: kAudioObjectPropertyScopeGlobal)
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, &rawUID) == noErr,
              let uid = rawUID?.takeRetainedValue() as String?, !uid.isEmpty else { return nil }
        return AudioOutputIdentity(object: object, uid: uid)
    }

    static func read(_ device: AudioOutputIdentity) -> Int? {
        guard currentDevice() == device,
              let maximum = controls(device.object).map(\.value).max(), maximum.isFinite else { return nil }
        return Int((min(1, max(0, maximum)) * 100).rounded())
    }

    static func write(_ device: AudioOutputIdentity, percent: Int, onlyLower: Bool,
                      isAllowed: @Sendable () -> Bool) -> Bool {
        guard isAllowed(), currentDevice() == device else { return false }
        let values = controls(device.object)
        guard let targets = targets(for: values.map(\.value), percent: percent, onlyLower: onlyLower) else { return false }
        if onlyLower, targets == values.map(\.value) { return true }
        for control in values {
            var address = control.address
            var settable = DarwinBoolean(false)
            guard AudioObjectIsPropertySettable(device.object, &address, &settable) == noErr,
                  settable.boolValue, isAllowed(), currentDevice() == device else { return false }
        }
        var changed = false
        for (control, target) in zip(values, targets) {
            guard isAllowed(), currentDevice() == device else { return false }
            var address = control.address
            var value = target
            guard AudioObjectSetPropertyData(device.object, &address, 0, nil,
                                             UInt32(MemoryLayout<Float>.size), &value) == noErr else { return false }
            changed = true
        }
        return changed
    }

    static func targets(for values: [Float], percent: Int, onlyLower: Bool) -> [Float]? {
        guard !values.isEmpty, values.allSatisfy({ $0.isFinite && (0...1).contains($0) }),
              let maximum = values.max() else { return nil }
        let desired = Float(min(100, max(0, percent))) / 100
        if onlyLower, maximum <= desired { return values }
        // Keep the channel balance, including silent channels. A safety cap
        // cannot raise any channel, even after an external volume change.
        let ratio = maximum > 0 ? desired / maximum : 0
        return values.map {
            let value = maximum > 0 ? min(1, max(0, $0 * ratio)) : desired
            return onlyLower ? min(value, $0) : value
        }
    }

    private struct Control {
        let address: AudioObjectPropertyAddress
        let value: Float
    }

    private static func key(_ selector: AudioObjectPropertySelector,
                            scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeOutput,
                            element: AudioObjectPropertyElement = kAudioObjectPropertyElementMain) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: element)
    }

    private static func control(_ object: AudioObjectID, _ address: AudioObjectPropertyAddress) -> Control? {
        var address = address
        var value: Float = 0
        var size = UInt32(MemoryLayout<Float>.size)
        guard AudioObjectHasProperty(object, &address),
              AudioObjectGetPropertyData(object, &address, 0, nil, &size, &value) == noErr,
              value.isFinite, (0...1).contains(value) else { return nil }
        return Control(address: address, value: value)
    }

    private static func controls(_ object: AudioObjectID) -> [Control] {
        // HAL exposes the virtual main control on devices supporting it. It
        // maintains channel balance; otherwise use the native main/channels.
        for selector in [kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyVolumeScalar] {
            if let main = control(object, key(selector)) { return [main] }
        }
        var address = key(kAudioDevicePropertyStreamConfiguration)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(object, &address, 0, nil, &size) == noErr,
              size >= MemoryLayout<AudioBufferList>.size, size <= 65_536 else { return [] }
        let storage = UnsafeMutableRawPointer.allocate(byteCount: Int(size), alignment: MemoryLayout<AudioBufferList>.alignment)
        defer { storage.deallocate() }
        guard AudioObjectGetPropertyData(object, &address, 0, nil, &size, storage) == noErr else { return [] }
        let list = storage.assumingMemoryBound(to: AudioBufferList.self)
        let count = Int(list.pointee.mNumberBuffers)
        guard let offset = MemoryLayout<AudioBufferList>.offset(of: \AudioBufferList.mBuffers) else { return [] }
        let required = offset + count * MemoryLayout<AudioBuffer>.stride
        guard count > 0, count <= 256, required <= Int(size) else { return [] }
        let buffers = UnsafeMutableAudioBufferListPointer(list)
        let channels = buffers.reduce(0) { $0 + Int($1.mNumberChannels) }
        guard channels > 0, channels <= 256 else { return [] }
        return (1...channels).compactMap { control(object, key(kAudioDevicePropertyVolumeScalar, element: UInt32($0))) }
    }
}
