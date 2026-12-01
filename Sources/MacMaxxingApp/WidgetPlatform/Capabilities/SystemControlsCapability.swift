import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// What the capability needs from the system. Tests use a recorder; the app uses
/// `SystemControlService` (osascript and pmset run off the main actor).
protocol SystemControlling: Sendable {
    func read() async -> SystemControlSnapshot
    func send(_ command: SystemControlService.Command) async -> SystemControlSnapshot
    func setVolume(_ value: Int) async -> SystemControlSnapshot
}

struct LiveSystemControls: SystemControlling {
    func read() async -> SystemControlSnapshot {
        await Task.detached { SystemControlService.read() }.value
    }

    func send(_ command: SystemControlService.Command) async -> SystemControlSnapshot {
        await SystemControlService.sendInBackground(command)
    }

    func setVolume(_ value: Int) async -> SystemControlSnapshot {
        await Task.detached {
            SystemControlService.setOutputVolume(value)
            return SystemControlService.read()
        }.value
    }
}

/// `system.controls` — output volume, mute and display sleep.
///
/// - `snapshot()` → `{volume, muted}`; `volume` is 0…100 or `null` when it could not be read.
/// - `toggleMute()`, `volumeUp()` / `volumeDown()` (10 points), `setVolume({value})` (0…100,
///   values outside are clamped; a non-number is rejected) → the new snapshot.
/// - `displaySleep()` puts the display to sleep; it only runs while a user action is handled.
///
/// It serves a visible tile, so it stops while the dashboard is hidden.
final class SystemControlsCapability: WidgetCapability, @unchecked Sendable {
    static let name = "system.controls"
    static let version = 1
    static let permission: WidgetPackageCapability? = .appControl
    static let runsOnlyWhileDashboardVisible = true
    static let userActionMethods: Set<String> = ["displaySleep", "setVolume", "toggleMute", "volumeUp", "volumeDown"]

    private let controls: any SystemControlling

    init(controls: any SystemControlling = LiveSystemControls()) {
        self.controls = controls
    }

    func start() async {}
    func stop() async {}

    /// The current output volume and mute state for the host's native official detail (typed,
    /// host-side only: scripts keep using `snapshot`).
    func latestSnapshot() async -> SystemControlSnapshot {
        await controls.read()
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "snapshot":
            return Self.value(await controls.read())
        case "toggleMute":
            return Self.value(await controls.send(.toggleMute))
        case "volumeUp":
            return Self.value(await controls.send(.volumeUp))
        case "volumeDown":
            return Self.value(await controls.send(.volumeDown))
        case "displaySleep":
            return Self.value(await controls.send(.displaySleep))
        case "setVolume":
            guard let number = arguments["value"]?.doubleValue, number.isFinite else {
                throw SystemControlsCapabilityError.invalidArguments
            }
            return Self.value(await controls.setVolume(Self.clampedVolume(number)))
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    static func clampedVolume(_ value: Double) -> Int {
        Int(min(max(value, 0), 100).rounded())
    }

    static func value(_ snapshot: SystemControlSnapshot) -> JSONValue {
        .object([
            "volume": snapshot.volumePercent.map { .number(Double(min(max($0, 0), 100))) } ?? .null,
            "muted": .bool(snapshot.isMuted)
        ])
    }
}

enum SystemControlsCapabilityError: Error, Equatable, LocalizedError {
    case invalidArguments

    var errorDescription: String? { "setVolume needs {value: number}" }
}
