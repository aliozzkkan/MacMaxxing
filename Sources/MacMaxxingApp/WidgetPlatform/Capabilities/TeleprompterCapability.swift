import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// What the card shows about the teleprompter.
struct TeleprompterStatus: Equatable, Sendable {
    var wordCount: Int
    var preview: String
    var running: Bool
    var finished: Bool
    /// Scroll speed (px/s) and font size (pt) for the native detail only; not part of `value`.
    var speed: Int?
    var fontSize: Int?

    /// From the window controller's `scriptSummary`.
    init(summary: (wordCount: Int, preview: String, isRunning: Bool), finished: Bool, speed: Int? = nil, fontSize: Int? = nil) {
        wordCount = summary.wordCount
        preview = summary.preview
        running = summary.isRunning
        self.finished = finished
        self.speed = speed
        self.fontSize = fontSize
    }

    init(wordCount: Int, preview: String, running: Bool, finished: Bool, speed: Int? = nil, fontSize: Int? = nil) {
        self.wordCount = wordCount
        self.preview = preview
        self.running = running
        self.finished = finished
        self.speed = speed
        self.fontSize = fontSize
    }

    var value: JSONValue {
        .object([
            "wordCount": .number(Double(wordCount)),
            "preview": .string(preview),
            "running": .bool(running),
            "finished": .bool(finished)
        ])
    }
}

/// The teleprompter windows, as the capability sees them (`TeleprompterWindowController` stays unchanged).
@MainActor
protocol TeleprompterControlling: AnyObject, Sendable {
    var status: TeleprompterStatus { get }
    func openEditor()
    func start()
    func stop()
}

/// The real controller, created lazily by the app delegate.
@MainActor
final class LiveTeleprompterControl: TeleprompterControlling {
    private let controller: @MainActor () -> TeleprompterWindowController
    private let editor: @MainActor () -> Void

    init(controller: @escaping @MainActor () -> TeleprompterWindowController, openEditor: @escaping @MainActor () -> Void) {
        self.controller = controller
        editor = openEditor
    }

    var status: TeleprompterStatus {
        let controller = controller()
        return TeleprompterStatus(
            summary: controller.scriptSummary,
            finished: controller.model.isFinished,
            speed: Int(controller.model.speed),
            fontSize: Int(controller.model.fontSize)
        )
    }

    func openEditor() { editor() }
    func start() { controller().start() }
    func stop() { controller().stop() }
}

/// `teleprompter` — the teleprompter script state and its windows.
///
/// Methods:
/// - `status()` → `{wordCount, preview, running, finished}`.
/// - `openEditor()` / `start()` / `stop()` → `null`; run only for a user action.
/// Event `changed` carries the status. Speech recognition is asked for by the window itself.
final class TeleprompterCapability: WidgetCapability {
    static let name = "teleprompter"
    static let version = 1
    static let permission: WidgetPackageCapability? = .speechRecognition
    static let userActionMethods: Set<String> = ["openEditor", "start", "stop"]

    private let control: any TeleprompterControlling
    private let relay = CapabilityEventRelay()

    init(control: any TeleprompterControlling) {
        self.control = control
    }

    func attach(events: any WidgetCapabilityEventSink) {
        relay.attach(events)
    }

    func start() async {}
    func stop() async {}

    /// Host-side typed accessor for the native detail view. It is not a bridge method.
    func latestStatus() async -> TeleprompterStatus {
        await control.status
    }

    /// The controller reports a state change.
    func notifyChanged() {
        Task { relay.emit(Self.name, "changed", await status()) }
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "status":
            return await status()
        case "openEditor":
            await control.openEditor()
        case "start":
            await control.start()
        case "stop":
            await control.stop()
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
        relay.emit(Self.name, "changed", await status())
        return .null
    }

    private func status() async -> JSONValue {
        await control.status.value
    }
}
