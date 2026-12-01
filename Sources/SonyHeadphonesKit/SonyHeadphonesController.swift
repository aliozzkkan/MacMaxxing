import MacMaxxingCore
import Combine
import Foundation
import OSLog

public enum SonyConnectionState: Equatable, Sendable {
    case disconnected
    case connecting
    case connected
    case failed(String)
}

@MainActor
public final class SonyHeadphonesController: ObservableObject {
    public static let shared = SonyHeadphonesController()

    @Published public private(set) var connectionState: SonyConnectionState = .disconnected
    @Published public private(set) var deviceName = "WH-1000XM6"
    @Published public private(set) var ambientSound: SonyAmbientSoundState?
    @Published public private(set) var battery: SonyBatteryStatus?
    @Published public private(set) var equalizer: SonyEqualizerState?
    @Published public private(set) var speakToChatEnabled: Bool?
    @Published public private(set) var speakToChatConfig: SonySpeakToChatConfig?
    @Published public private(set) var pauseWhenTakenOff: Bool?
    @Published public private(set) var automaticPowerOff: SonyAutomaticPowerOffMode?
    @Published public private(set) var multipointDevices: [SonyMultipointDevice] = []

    private let transport: SonyRFCOMMTransport
    private let discoverDevice: @Sendable () async -> (address: String, name: String)?
    private var discoveryTask: Task<Void, Never>?
    private let logger = Logger(subsystem: "com.local.MacMaxxing", category: "SonyHeadphonesState")
    private let parser = SonyFrameParser()
    private var sequenceNumber: UInt8 = 0
    private var queue: [(SonyMessageType, [UInt8])] = []
    private var awaitingAcknowledgement = false
    private var connectTimeoutTask: Task<Void, Never>?
    private var acknowledgementTimeoutTask: Task<Void, Never>?
    private var initializationRetryTask: Task<Void, Never>?
    private var reconnectTask: Task<Void, Never>?
    private var periodicRefreshTask: Task<Void, Never>?
    private var initializationRetryCount = 0
    private var reconnectAttempt = 0
    private var didStart = false

    public init(
        transport: SonyRFCOMMTransport = SonyRFCOMMTransport(),
        discoverDevice: @escaping @Sendable () async -> (address: String, name: String)? = {
            await SonyRFCOMMTransport.pairedXM6()
        }
    ) {
        self.transport = transport
        self.discoverDevice = discoverDevice
        transport.onEvent = { [weak self] event in
            Task { @MainActor in self?.handle(event) }
        }
    }

    public func start() {
        guard !didStart else { return }
        didStart = true
        connect()
    }

    public func connect() {
        discoveryTask?.cancel()
        connectTimeoutTask?.cancel()
        initializationRetryTask?.cancel()
        reconnectTask?.cancel()
        reconnectTask = nil
        periodicRefreshTask?.cancel()
        transport.disconnect()
        parser.reset()
        sequenceNumber = 0
        queue.removeAll()
        awaitingAcknowledgement = false
        initializationRetryCount = 0
        ambientSound = nil
        battery = nil
        equalizer = nil
        speakToChatEnabled = nil
        speakToChatConfig = nil
        pauseWhenTakenOff = nil
        automaticPowerOff = nil
        multipointDevices = []
        connectionState = .connecting
        let discoverDevice = discoverDevice
        discoveryTask = Task { [weak self] in
            let device = await discoverDevice()
            guard let self, !Task.isCancelled else { return }
            self.discoveryTask = nil
            guard let device else {
                self.connectionState = .failed(L10n.tr("Eşlenmiş WH-1000XM6 bulunamadı"))
                return
            }
            self.deviceName = device.name
            self.connectionState = .connecting
            self.transport.connect(address: device.address)
            self.connectTimeoutTask = Task { [weak self] in
                try? await Task.sleep(for: .seconds(12))
                guard let self, !Task.isCancelled, self.connectionState == .connecting else { return }
                self.connectionState = .failed(L10n.tr("Kulaklık yanıt vermedi. Bluetooth bağlantısını yenileyin."))
                self.transport.disconnect()
                self.scheduleReconnect()
            }
        }
    }

    public func refresh() {
        guard connectionState == .connected else {
            didStart = true
            connect()
            return
        }
        requestFullState()
    }

    public func setNoiseControl(_ mode: SonyNoiseControlMode) {
        guard connectionState == .connected else { return }
        var state = ambientSound ?? SonyAmbientSoundState()
        state.mode = mode
        ambientSound = state
        enqueue(SonyCommands.setAmbientSound(state))
    }

    public func setAmbientLevel(_ level: Int) {
        guard connectionState == .connected else { return }
        var state = ambientSound ?? SonyAmbientSoundState(mode: .ambientSound)
        state.mode = .ambientSound
        state.level = min(max(level, 0), 20)
        ambientSound = state
        enqueue(SonyCommands.setAmbientSound(state))
    }

    public func setFocusOnVoice(_ enabled: Bool) {
        guard connectionState == .connected else { return }
        var state = ambientSound ?? SonyAmbientSoundState(mode: .ambientSound)
        state.mode = .ambientSound
        state.focusOnVoice = enabled
        ambientSound = state
        enqueue(SonyCommands.setAmbientSound(state))
    }

    public func setEqualizer(_ preset: SonyEqualizerPreset) {
        guard connectionState == .connected else { return }
        let subtype = equalizer?.subtype ?? 0x04
        equalizer = SonyEqualizerState(presetCode: preset.rawValue, bands: equalizer?.bands ?? [], subtype: subtype)
        enqueue(SonyCommands.setEqualizerPreset(preset, subtype: subtype))
    }

    public func setSpeakToChat(_ enabled: Bool) {
        guard connectionState == .connected else { return }
        speakToChatEnabled = enabled
        enqueue(SonyCommands.setSpeakToChat(enabled))
    }

    public func updateSpeakToChatConfig(_ config: SonySpeakToChatConfig) {
        guard connectionState == .connected else { return }
        speakToChatConfig = config
        enqueue(SonyCommands.setSpeakToChatConfig(config))
    }

    public func setPauseWhenTakenOff(_ enabled: Bool) {
        guard connectionState == .connected else { return }
        pauseWhenTakenOff = enabled
        enqueue(SonyCommands.setPauseWhenTakenOff(enabled))
    }

    public func setAutomaticPowerOff(_ mode: SonyAutomaticPowerOffMode) {
        guard connectionState == .connected else { return }
        automaticPowerOff = mode
        enqueue(SonyCommands.setAutomaticPowerOff(mode))
    }

    public func switchPlayback(to device: SonyMultipointDevice) {
        guard connectionState == .connected,
              let command = SonyCommands.switchPlayback(toMacAddress: device.macAddress) else { return }
        multipointDevices = multipointDevices.map { current in
            var updated = current
            updated.isPlayback = current.id == device.id
            return updated
        }
        enqueue(command, type: .command2)
        enqueue(SonyCommands.multipointDeviceList(), type: .command2)
    }

    private func handle(_ event: SonyTransportEvent) {
        switch event {
        case .opened(let name):
            deviceName = name
            logger.info("Sony control channel ready; starting handshake")
            sendInitializationAttempt()
        case .closed:
            connectionState = .disconnected
            scheduleReconnect()
        case .failed(let message):
            connectTimeoutTask?.cancel()
            connectionState = .failed(message)
            scheduleReconnect()
        case .received(let bytes):
            for message in parser.feed(bytes) { handle(message) }
        }
    }

    private func handle(_ message: SonyMessage) {
        if message.type == .acknowledgement {
            sequenceNumber = message.sequenceNumber
            awaitingAcknowledgement = false
            acknowledgementTimeoutTask?.cancel()
            sendNext()
            return
        }

        transport.write(SonyMessage(
            type: .acknowledgement,
            sequenceNumber: message.sequenceNumber ^ 1,
            payload: []
        ).encoded())

        guard let opcode = message.payload.first else { return }
        if opcode == 0x01 {
            initializationRetryTask?.cancel()
            connectTimeoutTask?.cancel()
            connectionState = .connected
            logger.info("Sony handshake completed")
            reconnectAttempt = 0
            requestFullState()
            startPeriodicRefresh()
        } else if let state = SonyCommands.decodeAmbientSound(message.payload) {
            ambientSound = state
            logger.info("Sony ambient sound state received")
        } else if let status = SonyCommands.decodeBattery(message.payload) {
            battery = status
            logger.info("Sony battery state received: \(status.level) percent")
        } else if let state = SonyCommands.decodeEqualizer(message.payload) {
            equalizer = state
            logger.info("Sony equalizer state received")
        } else if let enabled = SonyCommands.decodeSpeakToChat(message.payload) {
            speakToChatEnabled = enabled
            logger.info("Sony Speak-to-Chat state received")
        } else if let config = SonyCommands.decodeSpeakToChatConfig(message.payload) {
            speakToChatConfig = config
            logger.info("Sony Speak-to-Chat configuration received")
        } else if let enabled = SonyCommands.decodePauseWhenTakenOff(message.payload) {
            pauseWhenTakenOff = enabled
            logger.info("Sony wearing detection state received")
        } else if let mode = SonyCommands.decodeAutomaticPowerOff(message.payload) {
            automaticPowerOff = mode
            logger.info("Sony automatic power state received")
        } else if message.type == .command2,
                  let devices = SonyCommands.decodeMultipointDevices(message.payload) {
            multipointDevices = devices
            logger.info("Sony multipoint device list received: \(devices.count) devices")
        }
    }

    private func enqueue(_ payload: [UInt8], type: SonyMessageType = .command) {
        queue.append((type, payload))
        sendNext()
    }

    private func sendNext() {
        guard !awaitingAcknowledgement, !queue.isEmpty else { return }
        awaitingAcknowledgement = true
        let (type, payload) = queue.removeFirst()
        transport.write(SonyMessage(type: type, sequenceNumber: sequenceNumber, payload: payload).encoded())
        acknowledgementTimeoutTask?.cancel()
        acknowledgementTimeoutTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(3))
            guard let self, !Task.isCancelled else { return }
            self.awaitingAcknowledgement = false
            self.sendNext()
        }
    }

    private func sendInitializationAttempt() {
        awaitingAcknowledgement = true
        transport.write(SonyMessage(
            type: .command,
            sequenceNumber: sequenceNumber,
            payload: SonyCommands.initialize()
        ).encoded())
        initializationRetryTask?.cancel()
        initializationRetryTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.25))
            guard let self, !Task.isCancelled, self.connectionState == .connecting else { return }
            guard self.initializationRetryCount < 2 else { return }
            self.initializationRetryCount += 1
            self.awaitingAcknowledgement = false
            self.sendInitializationAttempt()
        }
    }

    private func requestFullState() {
        enqueue(SonyCommands.ambientSoundStatus(subtype: 0x15))
        enqueue(SonyCommands.ambientSoundStatus(subtype: 0x17))
        enqueue(SonyCommands.batteryStatus())
        enqueue(SonyCommands.equalizerStatus(subtype: 0x04))
        enqueue(SonyCommands.equalizerStatus(subtype: 0x00))
        enqueue(SonyCommands.speakToChatStatus())
        enqueue(SonyCommands.speakToChatConfigStatus())
        enqueue(SonyCommands.pauseWhenTakenOffStatus())
        enqueue(SonyCommands.automaticPowerOffStatus())
        enqueue(SonyCommands.multipointDeviceList(), type: .command2)
    }

    private func startPeriodicRefresh() {
        periodicRefreshTask?.cancel()
        periodicRefreshTask = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self, !Task.isCancelled, self.connectionState == .connected else { return }
                self.requestFullState()
            }
        }
    }

    private func scheduleReconnect() {
        guard didStart, reconnectTask == nil else { return }
        reconnectAttempt += 1
        let delay = min(30, max(3, reconnectAttempt * 5))
        reconnectTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard let self, !Task.isCancelled else { return }
            self.reconnectTask = nil
            self.connect()
        }
    }
}
