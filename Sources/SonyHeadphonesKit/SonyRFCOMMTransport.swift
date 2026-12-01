import MacMaxxingCore
import Foundation
import IOBluetooth
import OSLog

public enum SonyTransportEvent: Sendable {
    case opened(deviceName: String)
    case closed
    case received([UInt8])
    case failed(String)
}

public final class SonyRFCOMMTransport: NSObject, IOBluetoothRFCOMMChannelDelegate {
    public static let serviceUUIDv1 = "96CC203E-5068-46AD-B32D-E316F5E069BA"
    public static let serviceUUIDv2 = "956C7B26-D49A-4BA8-B03F-B17D393CB6E2"

    public var onEvent: ((SonyTransportEvent) -> Void)?
    private let logger = Logger(subsystem: "com.local.MacMaxxing", category: "SonyHeadphones")
    private let bluetoothRunLoop = SonyBluetoothRunLoop.shared
    private var device: IOBluetoothDevice?
    private var channel: IOBluetoothRFCOMMChannel?
    // Confined to the Bluetooth run loop: every read and write below happens inside
    // `bluetoothRunLoop.async` (or a delegate callback hopped onto it), never on main.
    private var openingIdentifier = UUID()
    private var didRetryChannelOpen = false

    public static func pairedXM6() async -> (address: String, name: String)? {
        await discoverPairedDevice { readPairedXM6() }
    }

    // Device enumeration performs synchronous Bluetooth IPC. Keep discovery on
    // the same long-lived run loop as connection and channel operations.
    static func discoverPairedDevice(
        read: @escaping @Sendable () -> (address: String, name: String)?
    ) async -> (address: String, name: String)? {
        await withCheckedContinuation { continuation in
            SonyBluetoothRunLoop.shared.async {
                continuation.resume(returning: read())
            }
        }
    }

    private static func readPairedXM6() -> (address: String, name: String)? {
        guard let devices = IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice] else { return nil }
        return devices.compactMap { device -> (String, String)? in
            guard let address = device.addressString else { return nil }
            let name = device.name ?? device.nameOrAddress ?? address
            return name.localizedCaseInsensitiveContains("WH-1000XM6") ? (address, name) : nil
        }.first
    }

    public func connect(address: String) {
        bluetoothRunLoop.async { [weak self] in
            self?.connectOnBluetoothRunLoop(address: address)
        }
    }

    private func connectOnBluetoothRunLoop(address: String) {
        guard let paired = (IOBluetoothDevice.pairedDevices() as? [IOBluetoothDevice])?.first(where: {
            $0.addressString?.caseInsensitiveCompare(address) == .orderedSame
        }) else {
            onEvent?(.failed(L10n.tr("Eşlenmiş WH-1000XM6 bulunamadı.")))
            return
        }
        logger.info("Connecting to paired WH-1000XM6")
        openingIdentifier = UUID()
        didRetryChannelOpen = false
        device = paired
        if paired.isConnected() {
            discoverService(on: paired)
        } else {
            let result = paired.openConnection(self)
            if result != kIOReturnSuccess {
                onEvent?(.failed(L10n.tr("Bluetooth bağlantısı açılamadı (\(result)).")))
            }
        }
    }

    public func disconnect() {
        bluetoothRunLoop.async { [weak self] in
            guard let self else { return }
            self.openingIdentifier = UUID()
            self.channel?.setDelegate(nil)
            _ = self.channel?.close()
            self.channel = nil
            self.device = nil
        }
    }

    public func write(_ bytes: [UInt8]) {
        bluetoothRunLoop.async { [weak self] in
            self?.writeOnBluetoothRunLoop(bytes)
        }
    }

    private func writeOnBluetoothRunLoop(_ bytes: [UInt8]) {
        guard let channel else {
            onEvent?(.failed(L10n.tr("Sony kontrol kanalı açık değil.")))
            return
        }
        var data = bytes
        let result = data.withUnsafeMutableBytes { buffer -> IOReturn in
            guard let base = buffer.baseAddress else { return kIOReturnBadArgument }
            return channel.writeSync(base, length: UInt16(buffer.count))
        }
        if result != kIOReturnSuccess {
            onEvent?(.failed(L10n.tr("Kulaklığa komut gönderilemedi (\(result)).")))
        }
    }

    private func discoverService(on device: IOBluetoothDevice) {
        if let record = serviceRecord(on: device) {
            openChannel(on: device, record: record)
            return
        }
        let result = device.performSDPQuery(self)
        if result != kIOReturnSuccess {
            onEvent?(.failed(L10n.tr("Sony Bluetooth servisi aranamadı (\(result)).")))
        }
    }

    private func serviceRecord(on device: IOBluetoothDevice) -> IOBluetoothSDPServiceRecord? {
        [Self.serviceUUIDv2, Self.serviceUUIDv1].compactMap(Self.uuid).compactMap {
            device.getServiceRecord(for: $0)
        }.first
    }

    private func openChannel(on device: IOBluetoothDevice, record: IOBluetoothSDPServiceRecord) {
        var channelID: BluetoothRFCOMMChannelID = 0
        guard record.getRFCOMMChannelID(&channelID) == kIOReturnSuccess else {
            onEvent?(.failed(L10n.tr("Sony kontrol kanalı bulunamadı.")))
            return
        }
        let identifier = openingIdentifier
        logger.info("Opening Sony RFCOMM channel \(channelID) on dedicated run loop")
        var openedChannel: IOBluetoothRFCOMMChannel?
        let result = device.openRFCOMMChannelSync(
            &openedChannel,
            withChannelID: channelID,
            delegate: self
        )
        guard result == kIOReturnSuccess, let openedChannel else {
            logger.error("Sony RFCOMM open failed: \(result)")
            guard !didRetryChannelOpen else {
                onEvent?(.failed(L10n.tr("Kontrol profili açılamadı. Telefon bağlantısını kapatıp kulaklığı Mac Bluetooth menüsünden yeniden bağlayın.")))
                return
            }
            didRetryChannelOpen = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self else { return }
                self.bluetoothRunLoop.async { [weak self] in
                    guard let self,
                          identifier == self.openingIdentifier,
                          device === self.device else { return }
                    self.openChannel(on: device, record: record)
                }
            }
            return
        }
        guard identifier == openingIdentifier, device === self.device else {
            openedChannel.setDelegate(nil)
            _ = openedChannel.close()
            return
        }
        channel = openedChannel
        logger.info("Sony RFCOMM channel opened")
        let deviceName = device.name ?? "WH-1000XM6"
        DispatchQueue.global(qos: .userInitiated).asyncAfter(deadline: .now() + 0.5) { [weak self] in
            // Re-validate on the Bluetooth run loop: a close or disconnect in between must
            // invalidate the pending announcement.
            self?.bluetoothRunLoop.async { [weak self] in
                guard let self,
                      identifier == self.openingIdentifier,
                      self.channel === openedChannel else { return }
                self.onEvent?(.opened(deviceName: deviceName))
            }
        }
    }

    private static func uuid(_ string: String) -> IOBluetoothSDPUUID? {
        guard let uuid = UUID(uuidString: string) else { return nil }
        var bytes = uuid.uuid
        return withUnsafeBytes(of: &bytes) { IOBluetoothSDPUUID(bytes: $0.baseAddress, length: $0.count) }
    }

    @objc public func connectionComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        guard bluetoothRunLoop.isCurrent else {
            bluetoothRunLoop.async { [weak self, weak device] in
                self?.connectionComplete(device, status: status)
            }
            return
        }
        guard let device, device === self.device else { return }
        guard status == kIOReturnSuccess else {
            onEvent?(.failed(L10n.tr("Kulaklığa bağlanılamadı (\(status)).")))
            return
        }
        discoverService(on: device)
    }

    @objc public func sdpQueryComplete(_ device: IOBluetoothDevice!, status: IOReturn) {
        guard bluetoothRunLoop.isCurrent else {
            bluetoothRunLoop.async { [weak self, weak device] in
                self?.sdpQueryComplete(device, status: status)
            }
            return
        }
        guard let device, device === self.device else { return }
        guard status == kIOReturnSuccess, let record = serviceRecord(on: device) else {
            onEvent?(.failed(L10n.tr("Sony kontrol servisi bulunamadı. Kulaklığı Bluetooth menüsünden yeniden bağlayın.")))
            return
        }
        openChannel(on: device, record: record)
    }

    public func rfcommChannelOpenComplete(_ rfcommChannel: IOBluetoothRFCOMMChannel!, status error: IOReturn) {
        // The synchronous open path announces success directly after returning.
        // Some macOS releases still send this optional callback; no action is needed.
    }

    public func rfcommChannelData(
        _ rfcommChannel: IOBluetoothRFCOMMChannel!,
        data dataPointer: UnsafeMutableRawPointer!,
        length dataLength: Int
    ) {
        guard let dataPointer else { return }
        let bytes = Array(UnsafeRawBufferPointer(start: dataPointer, count: dataLength))
        guard bluetoothRunLoop.isCurrent else {
            bluetoothRunLoop.async { [weak self, weak rfcommChannel] in
                guard let self, rfcommChannel === self.channel else { return }
                self.onEvent?(.received(bytes))
            }
            return
        }
        guard rfcommChannel === channel else { return }
        onEvent?(.received(bytes))
    }

    public func rfcommChannelClosed(_ rfcommChannel: IOBluetoothRFCOMMChannel!) {
        guard bluetoothRunLoop.isCurrent else {
            bluetoothRunLoop.async { [weak self, weak rfcommChannel] in
                self?.rfcommChannelClosed(rfcommChannel)
            }
            return
        }
        guard rfcommChannel === channel else { return }
        channel = nil
        openingIdentifier = UUID() // invalidates any delayed `.opened` still in flight
        logger.info("Sony RFCOMM channel closed")
        onEvent?(.closed)
    }
}
