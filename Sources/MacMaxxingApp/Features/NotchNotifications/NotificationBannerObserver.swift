import AppKit
import ApplicationServices

/// What the controller needs from the system side. The only implementation that touches the
/// Accessibility API is `SystemNotificationBannerSource`; tests use a fake.
@MainActor
protocol NotificationBannerSource: AnyObject {
    /// Called on the main actor with a snapshot of every Notification Center window each time something
    /// appeared or disappeared there. An empty array means nothing is on screen.
    var onWindows: (([AXNodeSnapshot]) -> Void)? { get set }
    /// Starts observing; returns false when Accessibility is not granted.
    func start() -> Bool
    func stop()
    /// Finds the banner whose content has the given signature and performs the AX action on it.
    /// Returns false when the banner is gone or the action failed.
    func perform(_ action: BannerAction, onBannerWithSignature signature: String) -> Bool
}

/// Observes the banners macOS itself draws, through the Accessibility API of the Notification Center
/// UI process. Event driven: while no banner appears or disappears nothing runs at all.
///
/// Not used: Notification Center's database, private frameworks, or clicks at screen coordinates.
@MainActor
final class SystemNotificationBannerSource: NotificationBannerSource {
    static let bundleID = "com.apple.notificationcenterui"

    var onWindows: (([AXNodeSnapshot]) -> Void)?

    private var observer: AXObserver?
    private var appElement: AXUIElement?
    private var observedPID: pid_t?
    private var workspaceTokens: [NSObjectProtocol] = []
    private var scanWork: DispatchWorkItem?
    private var running = false

    func start() -> Bool {
        guard AXIsProcessTrusted() else { return false }
        running = true
        let center = NSWorkspace.shared.notificationCenter
        workspaceTokens = [
            center.addObserver(forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                guard id == Self.bundleID else { return }
                MainActor.assumeIsolated { self?.attach() }
            },
            center.addObserver(forName: NSWorkspace.didTerminateApplicationNotification, object: nil, queue: .main) { [weak self] note in
                let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                guard id == Self.bundleID else { return }
                MainActor.assumeIsolated { self?.detach() }
            }
        ]
        attach()
        return true
    }

    func stop() {
        running = false
        let center = NSWorkspace.shared.notificationCenter
        workspaceTokens.forEach(center.removeObserver)
        workspaceTokens = []
        scanWork?.cancel()
        scanWork = nil
        detach()
    }

    // MARK: Attach / detach

    private func attach() {
        detach()
        guard running, AXIsProcessTrusted(),
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.bundleID).first else { return }
        let pid = app.processIdentifier
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let source = Unmanaged<SystemNotificationBannerSource>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { source.scheduleScan() }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        let element = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(element, NotificationSnapshotLimits.messagingTimeout)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXUIElementDestroyedNotification] {
            _ = AXObserverAddNotification(created, element, name as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .commonModes)
        observer = created
        appElement = element
        observedPID = pid
        scheduleScan()
    }

    private func detach() {
        if let observer {
            if let appElement {
                for name in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXUIElementDestroyedNotification] {
                    _ = AXObserverRemoveNotification(observer, appElement, name as CFString)
                }
            }
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .commonModes)
        }
        observer = nil
        appElement = nil
        observedPID = nil
    }

    // MARK: Scanning

    /// Banner content is filled in a moment after the window appears; coalesce bursts of events.
    private func scheduleScan() {
        scanWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.scan() }
        }
        scanWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: work)
    }

    private func scan() {
        guard running, AXIsProcessTrusted() else { return }
        onWindows?(windows().map { Self.snapshot(of: $0) })
    }

    private func windows() -> [AXUIElement] {
        guard let appElement else { return [] }
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(appElement, kAXWindowsAttribute as CFString, &raw) == .success,
              let list = raw as? [AXUIElement] else { return [] }
        return Array(list.prefix(8))
    }

    // MARK: Snapshot (bounded)

    nonisolated static func snapshot(of element: AXUIElement) -> AXNodeSnapshot {
        let deadline = Date().addingTimeInterval(NotificationSnapshotLimits.totalReadBudget)
        var count = 0
        return read(element, depth: 0, count: &count, deadline: deadline)
    }

    private nonisolated static func read(_ element: AXUIElement, depth: Int, count: inout Int, deadline: Date) -> AXNodeSnapshot {
        count += 1
        AXUIElementSetMessagingTimeout(element, NotificationSnapshotLimits.messagingTimeout)
        var node = AXNodeSnapshot(
            role: string(element, kAXRoleAttribute), subrole: string(element, kAXSubroleAttribute),
            identifier: string(element, kAXIdentifierAttribute), title: string(element, kAXTitleAttribute),
            value: string(element, kAXValueAttribute), descriptionText: string(element, kAXDescriptionAttribute)
        )
        var actionNames: CFArray?
        if AXUIElementCopyActionNames(element, &actionNames) == .success, let names = actionNames as? [String] {
            node.actions = Array(names.prefix(12))
        }
        guard depth < NotificationSnapshotLimits.maxDepth else { return node }
        var rawChildren: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXChildrenAttribute as CFString, &rawChildren) == .success,
              let children = rawChildren as? [AXUIElement] else { return node }
        for child in children {
            if count >= NotificationSnapshotLimits.maxNodes || Date() > deadline { break }
            node.children.append(read(child, depth: depth + 1, count: &count, deadline: deadline))
        }
        return node
    }

    private nonisolated static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success else { return nil }
        return raw as? String
    }

    // MARK: Actions

    func perform(_ action: BannerAction, onBannerWithSignature signature: String) -> Bool {
        guard running, AXIsProcessTrusted() else { return false }
        for window in windows() {
            let snapshot = Self.snapshot(of: window)
            guard case .banner(let banner) = NotificationBannerParser.classify(snapshot), banner.signature == signature,
                  let target = Self.resolve(path: action.path, from: window) else { continue }
            AXUIElementSetMessagingTimeout(target, NotificationSnapshotLimits.messagingTimeout)
            return AXUIElementPerformAction(target, action.axName as CFString) == .success
        }
        return false
    }

    private nonisolated static func resolve(path: [Int], from root: AXUIElement) -> AXUIElement? {
        var current = root
        for index in path {
            AXUIElementSetMessagingTimeout(current, NotificationSnapshotLimits.messagingTimeout)
            var raw: CFTypeRef?
            guard AXUIElementCopyAttributeValue(current, kAXChildrenAttribute as CFString, &raw) == .success,
                  let children = raw as? [AXUIElement], children.indices.contains(index) else { return nil }
            current = children[index]
        }
        return current
    }
}
