import AVFoundation
import Foundation
import MacMaxxingCore

enum SystemMirrorReader {
    static func read(requestPermission: Bool = false) -> MirrorSnapshot {
        if AVCaptureDevice.authorizationStatus(for: .video) == .notDetermined, requestPermission {
            // Only the WidgetRefreshBoundary refresh path requests permission;
            // it runs on a detached task. `showMirror()` reads without asking.
            PermissionPromptWaiter.assertOffMainThread()
            PermissionPromptWaiter.wait { done in
                AVCaptureDevice.requestAccess(for: .video) { _ in
                    done()
                }
            }
        }

        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized, .notDetermined:
            return MirrorSnapshot(status: .ready)
        case .denied, .restricted:
            return MirrorSnapshot(status: .needsPermission)
        @unknown default:
            return MirrorSnapshot(status: .unavailable)
        }
    }
}
