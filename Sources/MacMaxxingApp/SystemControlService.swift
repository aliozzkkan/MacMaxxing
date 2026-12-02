import CoreAudio
import Foundation
import MacMaxxingCore

enum SystemControlService {
    enum Command: Sendable {
        case toggleMute
        case volumeDown
        case volumeUp
        case displaySleep
    }

    private static let executor = SystemControlExecutor { operation in
        switch operation {
        case .command(let command):
            send(command)
            return read()
        case .volume(let value):
            setOutputVolume(value)
            return SystemControlSnapshot(volumePercent: value, isMuted: false)
        }
    }

    static func sendInBackground(_ command: Command) async -> SystemControlSnapshot {
        await executor.send(command)
    }

    @MainActor
    static func setOutputVolumeInBackground(_ value: Int) {
        let safeValue = min(max(value, 0), 100)
        Task { await executor.setVolume(safeValue) }
    }

    static func read() -> SystemControlSnapshot {
        let volume = readOutputVolume()
        let muted = readMuted()
        return SystemControlSnapshot(volumePercent: volume, isMuted: muted)
    }

    static func send(_ command: Command) {
        switch command {
        case .toggleMute:
            runAppleScript("""
            set currentMuted to output muted of (get volume settings)
            set volume output muted (not currentMuted)
            return "ok"
            """)
        case .volumeDown:
            runAppleScript("""
            set currentVolume to output volume of (get volume settings)
            set nextVolume to currentVolume - 10
            if nextVolume < 0 then set nextVolume to 0
            set volume output volume nextVolume
            return "ok"
            """)
        case .volumeUp:
            runAppleScript("""
            set currentVolume to output volume of (get volume settings)
            set nextVolume to currentVolume + 10
            if nextVolume > 100 then set nextVolume to 100
            set volume output volume nextVolume
            return "ok"
            """)
        case .displaySleep:
            _ = ProcessCommandRunner.run(
                executablePath: "/usr/bin/pmset",
                arguments: ["displaysleepnow"],
                timeoutSeconds: 2
            )
        }
    }

    static func setOutputVolume(_ value: Int) {
        let safeValue = min(max(value, 0), 100)
        runAppleScript("set volume output volume \(safeValue)")
    }

    private static func readOutputVolume() -> Int? {
        guard let output = runAppleScript("output volume of (get volume settings)") else {
            return nil
        }
        return Int(output.trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Sessiz durumu önce CoreAudio'dan (süreç başlatmadan), olmazsa AppleScript'ten okur.
    static func readMuted() -> Bool {
        coreAudioOutputMuted() ?? readOutputMuted() ?? false
    }

    static func coreAudioOutputMuted() -> Bool? {
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        var defaultOutput = AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
        guard AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &defaultOutput, 0, nil, &size, &device) == noErr,
              device != kAudioObjectUnknown else { return nil }
        var values: [Bool] = []
        for element in [kAudioObjectPropertyElementMain, 1, 2] {
            var address = AudioObjectPropertyAddress(
                mSelector: kAudioDevicePropertyMute,
                mScope: kAudioDevicePropertyScopeOutput,
                mElement: element
            )
            guard AudioObjectHasProperty(device, &address) else { continue }
            var muted: UInt32 = 0
            var valueSize = UInt32(MemoryLayout<UInt32>.size)
            if AudioObjectGetPropertyData(device, &address, 0, nil, &valueSize, &muted) == noErr {
                values.append(muted != 0)
                if element == kAudioObjectPropertyElementMain { break }
            }
        }
        return values.isEmpty ? nil : values.allSatisfy { $0 }
    }

    private static func readOutputMuted() -> Bool? {
        guard let output = runAppleScript("output muted of (get volume settings)") else {
            return nil
        }
        return output.trimmingCharacters(in: .whitespacesAndNewlines) == "true"
    }

    @discardableResult
    private static func runAppleScript(_ script: String) -> String? {
        ProcessCommandRunner.run(
            executablePath: "/usr/bin/osascript",
            arguments: ["-e", script],
            timeoutSeconds: 2
        )?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Commands retain their order; a moving slider keeps only its latest pending
/// value while a system call finishes. No system call runs on the main actor.
actor SystemControlExecutor {
    enum Operation: Sendable { case command(SystemControlService.Command), volume(Int) }
    private struct Request {
        var operation: Operation
        let reply: CheckedContinuation<SystemControlSnapshot, Never>?
    }
    private let execute: @Sendable (Operation) -> SystemControlSnapshot
    private var requests: [Request] = []
    private var running = false

    init(execute: @escaping @Sendable (Operation) -> SystemControlSnapshot) { self.execute = execute }

    func send(_ command: SystemControlService.Command) async -> SystemControlSnapshot {
        await withCheckedContinuation { reply in
            requests.append(Request(operation: .command(command), reply: reply))
            startIfNeeded()
        }
    }

    func setVolume(_ value: Int) {
        if let last = requests.indices.last, case .volume = requests[last].operation {
            requests[last].operation = .volume(value)
        } else {
            requests.append(Request(operation: .volume(value), reply: nil))
        }
        startIfNeeded()
    }

    private func startIfNeeded() {
        guard !running else { return }
        running = true
        Task {
            while !requests.isEmpty {
                let request = requests.removeFirst()
                let execute = execute
                let result = await Task.detached(priority: .userInitiated) { execute(request.operation) }.value
                request.reply?.resume(returning: result)
            }
            running = false
        }
    }
}
