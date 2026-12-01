import AppKit
import ApplicationServices

@MainActor
enum WindowSearchService {
    enum Outcome {
        case permissionRequired
        case windows([Result])
    }
    struct Result {
        let id: String
        let title: String
        let applicationName: String
        let activate: @MainActor () -> Void
    }

    private struct Application: @unchecked Sendable { let app: NSRunningApplication }
    private struct Window: @unchecked Sendable {
        let app: NSRunningApplication
        let element: AXUIElement
        let index: Int
        let title: String
    }
    private enum ScanOutcome: Sendable {
        case permissionRequired
        case windows([Window])
    }

    static func openWindows(isTrusted: () -> Bool = AXIsProcessTrusted,
                            read: @MainActor () async -> Outcome = readWindows) async -> Outcome {
        guard !Task.isCancelled else { return .windows([]) }
        guard isTrusted() else { return .permissionRequired }
        let results = await read()
        guard !Task.isCancelled else { return .windows([]) }
        // A permission removed during the scan is not an ordinary empty list.
        guard isTrusted() else { return .permissionRequired }
        return results
    }

    private static func readWindows() async -> Outcome {
        let apps = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }.map { Application(app: $0) }
        let work = Task.detached(priority: .userInitiated) { scan(apps) }
        let scanned = await withTaskCancellationHandler(operation: { await work.value }, onCancel: { work.cancel() })
        guard !Task.isCancelled else { return .windows([]) }
        guard case .windows(let windows) = scanned else { return .permissionRequired }
        return .windows(windows.map { window in
            Result(id: "\(window.app.processIdentifier)-\(window.index)", title: window.title,
                   applicationName: window.app.localizedName ?? "", activate: {
                guard !window.app.isTerminated else { return }
                _ = window.app.activate()
                AXUIElementSetAttributeValue(window.element, kAXMainAttribute as CFString, kCFBooleanTrue)
                AXUIElementSetAttributeValue(window.element, kAXFocusedAttribute as CFString, kCFBooleanTrue)
            })
        })
    }

    nonisolated private static func scan(_ apps: [Application]) -> ScanOutcome {
        let deadline = ContinuousClock.now + .seconds(3)
        var results: [Window] = []
        for application in apps {
            guard !Task.isCancelled, ContinuousClock.now < deadline else { break }
            let app = application.app
            let element = AXUIElementCreateApplication(app.processIdentifier)
            AXUIElementSetMessagingTimeout(element, 0.15)
            var rawWindows: CFTypeRef?
            let windowError = AXUIElementCopyAttributeValue(element, kAXWindowsAttribute as CFString, &rawWindows)
            if windowError == .apiDisabled { return .permissionRequired }
            guard windowError == .success,
                  let windows = rawWindows as? [AXUIElement] else { continue }
            for (index, window) in windows.prefix(12).enumerated() {
                guard !Task.isCancelled, ContinuousClock.now < deadline else { return .windows(results) }
                AXUIElementSetMessagingTimeout(window, 0.15)
                var rawTitle: CFTypeRef?
                let titleError = AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &rawTitle)
                if titleError == .apiDisabled { return .permissionRequired }
                guard titleError == .success,
                      let title = rawTitle as? String, !title.isEmpty else { continue }
                results.append(Window(app: app, element: window, index: index, title: title))
                if results.count >= 60 { return .windows(results) }
            }
        }
        return .windows(results)
    }
}
