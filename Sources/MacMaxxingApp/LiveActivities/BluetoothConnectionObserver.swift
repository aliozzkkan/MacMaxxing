import Foundation
import IOBluetooth

/// Bir Bluetooth cihazının bağlanma ya da ayrılma olayı.
struct BluetoothConnectionEvent: Equatable {
    var name: String
    var connected: Bool
}

/// Bağlanma/ayrılma olaylarının kaynağı; testlerde sahtesi kullanılır.
@MainActor
protocol BluetoothConnectionObserving: AnyObject {
    var onEvent: (@MainActor (BluetoothConnectionEvent) -> Void)? { get set }
    /// Olay kaydını başlatır; kayıt yapılamadıysa `false` döner (kaynak yoklamaya döner).
    func start() -> Bool
    func stop()
}

/// `IOBluetoothDevice` bağlanma bildirimlerini sarar. IOBluetooth kaydı başarısız olursa
/// `start()` `false` döner ve çağıran 30 sn'lik yoklamayı sürdürür.
@MainActor
final class IOBluetoothConnectionObserver: NSObject, BluetoothConnectionObserving {
    var onEvent: (@MainActor (BluetoothConnectionEvent) -> Void)?
    private var connectNotification: IOBluetoothUserNotification?
    private var disconnectNotifications: [String: IOBluetoothUserNotification] = [:]

    func start() -> Bool {
        guard connectNotification == nil else { return true }
        guard let notification = IOBluetoothDevice.register(
            forConnectNotifications: self,
            selector: #selector(deviceConnected(_:device:))
        ) else { return false }
        connectNotification = notification
        // Zaten bağlı olanların ayrılışı da yakalansın.
        for case let device as IOBluetoothDevice in IOBluetoothDevice.pairedDevices() ?? [] where device.isConnected() {
            watchDisconnect(of: device)
        }
        return true
    }

    func stop() {
        connectNotification?.unregister()
        connectNotification = nil
        for notification in disconnectNotifications.values { notification.unregister() }
        disconnectNotifications.removeAll()
    }

    @objc private func deviceConnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        watchDisconnect(of: device)
        guard let name = Self.name(of: device) else { return }
        onEvent?(BluetoothConnectionEvent(name: name, connected: true))
    }

    @objc private func deviceDisconnected(_ notification: IOBluetoothUserNotification, device: IOBluetoothDevice) {
        notification.unregister()
        if let address = device.addressString { disconnectNotifications[address] = nil }
        guard let name = Self.name(of: device) else { return }
        onEvent?(BluetoothConnectionEvent(name: name, connected: false))
    }

    private func watchDisconnect(of device: IOBluetoothDevice) {
        guard let address = device.addressString, disconnectNotifications[address] == nil,
              let notification = device.register(
                  forDisconnectNotification: self,
                  selector: #selector(deviceDisconnected(_:device:))
              ) else { return }
        disconnectNotifications[address] = notification
    }

    private static func name(of device: IOBluetoothDevice) -> String? {
        let name = device.name ?? device.nameOrAddress
        guard let name, !name.isEmpty else { return nil }
        return name
    }
}
