import CoreMediaIO
import Foundation

/// CoreMediaIO dinleyicileri: herhangi bir video aygıtı çalışıyor mu. Olay güdümlüdür.
@MainActor
final class PrivacyCameraMonitor {
    private typealias Listener = (id: CMIOObjectID, address: CMIOObjectPropertyAddress, block: CMIOObjectPropertyListenerBlock)

    private var onChange: (() -> Void)?
    private var listListener: Listener?
    private var deviceListeners: [CMIOObjectID: Listener] = [:]

    private static func address(_ selector: Int) -> CMIOObjectPropertyAddress {
        CMIOObjectPropertyAddress(
            mSelector: CMIOObjectPropertySelector(selector),
            mScope: CMIOObjectPropertyScope(kCMIOObjectPropertyScopeGlobal),
            mElement: CMIOObjectPropertyElement(kCMIOObjectPropertyElementMain)
        )
    }

    func start(onChange: @escaping () -> Void) {
        guard self.onChange == nil else { return }
        self.onChange = onChange
        listListener = makeListener(id: CMIOObjectID(kCMIOObjectSystemObject), selector: kCMIOHardwarePropertyDevices) { [weak self] in
            self?.resync()
            self?.onChange?()
        }
        resync()
    }

    func stop() {
        onChange = nil
        if let listListener { Self.remove(listListener) }
        listListener = nil
        deviceListeners.values.forEach(Self.remove)
        deviceListeners = [:]
    }

    private func makeListener(id: CMIOObjectID, selector: Int, handler: @escaping @MainActor () -> Void) -> Listener? {
        var address = Self.address(selector)
        let block: CMIOObjectPropertyListenerBlock = { _, _ in
            MainActor.assumeIsolated { handler() }
        }
        guard CMIOObjectAddPropertyListenerBlock(id, &address, .main, block) == noErr else { return nil }
        return (id, address, block)
    }

    private static func remove(_ listener: Listener) {
        var address = listener.address
        CMIOObjectRemovePropertyListenerBlock(listener.id, &address, .main, listener.block)
    }

    private func resync() {
        let ids = Set(Self.devices())
        for gone in Set(deviceListeners.keys).subtracting(ids) {
            if let listener = deviceListeners.removeValue(forKey: gone) { Self.remove(listener) }
        }
        for id in ids.subtracting(deviceListeners.keys) {
            if let listener = makeListener(id: id, selector: kCMIODevicePropertyDeviceIsRunningSomewhere, handler: { [weak self] in
                self?.onChange?()
            }) {
                deviceListeners[id] = listener
            }
        }
    }

    func isAnyRunning() -> Bool {
        Self.devices().contains { id in
            var address = Self.address(kCMIODevicePropertyDeviceIsRunningSomewhere)
            var value: UInt32 = 0
            var used: UInt32 = 0
            let size = UInt32(MemoryLayout<UInt32>.size)
            let status = CMIOObjectGetPropertyData(id, &address, 0, nil, size, &used, &value)
            return status == noErr && value != 0
        }
    }

    private static func devices() -> [CMIOObjectID] {
        var address = address(kCMIOHardwarePropertyDevices)
        var size: UInt32 = 0
        let system = CMIOObjectID(kCMIOObjectSystemObject)
        guard CMIOObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [CMIOObjectID](repeating: 0, count: Int(size) / MemoryLayout<CMIOObjectID>.size)
        var used: UInt32 = 0
        guard CMIOObjectGetPropertyData(system, &address, 0, nil, size, &used, &ids) == noErr else { return [] }
        return ids
    }
}
