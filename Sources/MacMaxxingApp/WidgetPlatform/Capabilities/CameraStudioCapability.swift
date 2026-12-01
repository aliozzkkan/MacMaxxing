import AppKit
import AVFoundation
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

enum CameraAuthorization: String, Sendable {
    case authorized, notDetermined, denied
}

/// The camera studio window and the camera permission, as the capability sees them.
/// The window itself (`MirrorWindowController`) stays in the host unchanged.
@MainActor
protocol CameraStudioControlling: AnyObject, Sendable {
    var authorization: CameraAuthorization { get }
    var isRecording: Bool { get }
    func requestAccess() async
    func openStudio()
    func startRecording()
    /// Opens System Settings > Privacy > Camera.
    func openPrivacySettings()
}

extension CameraStudioControlling {
    func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") else { return }
        NSWorkspace.shared.open(url)
    }
}

/// The real window and `AVCaptureDevice`, wired by the app delegate (which owns the window).
@MainActor
final class LiveCameraStudioControl: CameraStudioControlling {
    private let open: @MainActor () -> Void
    private let record: @MainActor () -> Void
    private let recording: @MainActor () -> Bool

    init(
        open: @escaping @MainActor () -> Void,
        startRecording: @escaping @MainActor () -> Void,
        isRecording: @escaping @MainActor () -> Bool
    ) {
        self.open = open
        record = startRecording
        recording = isRecording
    }

    /// Reads the status only; asking for access is `requestAccess()`.
    var authorization: CameraAuthorization {
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized: return .authorized
        case .notDetermined: return .notDetermined
        default: return .denied
        }
    }

    var isRecording: Bool { recording() }

    func requestAccess() async {
        guard authorization == .notDetermined else { return }
        _ = await AVCaptureDevice.requestAccess(for: .video)
    }

    func openStudio() { open() }
    func startRecording() { record() }
}

/// `camera.studio` — camera permission and the Camera Studio window.
///
/// Methods:
/// - `status()` → `{permission: "authorized" | "notDetermined" | "denied", recording: Bool}`.
///   It never shows a permission prompt.
/// - `requestAccess()` → status; asks for camera access when it was not decided yet.
/// - `openStudio()` → `null`; opens the studio window.
/// - `startRecording()` → `null`; opens the studio and starts a recording once the camera runs.
/// - `openPrivacySettings()` → `null`; opens System Settings > Privacy > Camera (for the denied state).
/// Event `changed` carries the status. The four actions run only for a user action.
final class CameraStudioCapability: WidgetCapability {
    static let name = "camera.studio"
    static let version = 1
    static let permission: WidgetPackageCapability? = .camera
    static let userActionMethods: Set<String> = ["requestAccess", "openStudio", "startRecording", "openPrivacySettings"]

    private let control: any CameraStudioControlling
    private let relay = CapabilityEventRelay()

    init(control: any CameraStudioControlling) {
        self.control = control
    }

    func attach(events: any WidgetCapabilityEventSink) {
        relay.attach(events)
    }

    func start() async {}
    func stop() async {}

    /// Host-side typed accessor for the native detail view. It is not a bridge method.
    func latestAuthorization() async -> CameraAuthorization {
        await control.authorization
    }

    /// The window reports a change (recording started or ended).
    func notifyChanged() {
        Task { relay.emit(Self.name, "changed", await status()) }
    }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "status":
            return await status()
        case "requestAccess":
            await control.requestAccess()
            let value = await status()
            relay.emit(Self.name, "changed", value)
            return value
        case "openStudio":
            await control.openStudio()
            relay.emit(Self.name, "changed", await status())
            return .null
        case "startRecording":
            await control.startRecording()
            relay.emit(Self.name, "changed", await status())
            return .null
        case "openPrivacySettings":
            await control.openPrivacySettings()
            return .null
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    private func status() async -> JSONValue {
        let permission = await control.authorization
        let recording = await control.isRecording
        return .object(["permission": .string(permission.rawValue), "recording": .bool(recording)])
    }
}
