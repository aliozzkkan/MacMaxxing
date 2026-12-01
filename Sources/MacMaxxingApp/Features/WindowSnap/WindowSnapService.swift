import AppKit
import ApplicationServices
import MacMaxxingCore

/// Moves and resizes the focused window of the frontmost app through the Accessibility API.
@MainActor
final class WindowSnapService {
    static let shared = WindowSnapService()

    /// Space kept between windows and screen edges, in points.
    var gap: CGFloat = 0

    private struct WindowKey: Hashable {
        let pid: pid_t
        let hash: CFHashCode
    }

    private struct Memory {
        var original: CGRect       // AX coordinates, before the first snap
        var lastApplied: CGRect   // AX coordinates, what the last snap produced
        var lastAction: WindowSnapAction
        var cycleStep: Int
    }

    private var memory: [WindowKey: Memory] = [:]
    private var memoryOrder: [WindowKey] = []
    private var lastExternalApp: NSRunningApplication?
    private var activationObserver: NSObjectProtocol?
    private var users = 0

    // MARK: Lifecycle

    /// Tracks the last app that is not MacMaxxing, so palette commands still reach the right window.
    func beginTracking() {
        users += 1
        guard activationObserver == nil else { return }
        noteFrontmost(NSWorkspace.shared.frontmostApplication)
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] note in
            let app = note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
            MainActor.assumeIsolated { self?.noteFrontmost(app) }
        }
    }

    func endTracking() {
        users = max(0, users - 1)
        guard users == 0, let observer = activationObserver else { return }
        NSWorkspace.shared.notificationCenter.removeObserver(observer)
        activationObserver = nil
        lastExternalApp = nil
    }

    private func noteFrontmost(_ app: NSRunningApplication?) {
        guard let app, app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return }
        lastExternalApp = app
    }

    // MARK: Public API

    var isTrusted: Bool { AXIsProcessTrusted() }

    /// Applies `action` to the focused window of the frontmost app.
    @discardableResult
    func perform(_ action: WindowSnapAction) -> WindowSnapResult {
        perform(action, originalFrameOverride: nil)
    }

    /// `originalFrameOverride` (AppKit coordinates) is the frame to remember for `restore`
    /// when the user had already dragged the window before the snap (drag-to-edge).
    @discardableResult
    func perform(_ action: WindowSnapAction, originalFrameOverride: CGRect?) -> WindowSnapResult {
        guard isTrusted else { return .permissionRequired }
        guard let window = focusedWindow() else { return .noWindow }
        guard !isFullScreen(window.element), !isMinimized(window.element),
              let axFrame = frame(of: window.element) else { return .noWindow }

        let primaryHeight = Self.primaryHeight
        let current = WindowSnapGeometry.flip(axFrame, primaryHeight: primaryHeight)
        let key = WindowKey(pid: window.pid, hash: CFHash(window.element))
        let screens = NSScreen.screens
        let visibleFrames = screens.map(\.visibleFrame)
        guard let index = WindowSnapGeometry.bestFrameIndex(for: current, in: visibleFrames) else { return .noWindow }

        if action == .restore {
            guard let saved = memory[key] else { return .done }
            let result = apply(saved.original, to: window.element)
            forget(key)
            return result
        }

        var step = 0
        let previous = memory[key]
        let continuing = previous.map { $0.lastAction == action && WindowSnapGeometry.isClose($0.lastApplied, axFrame) } ?? false
        if action.cycles, continuing, let previous { step = previous.cycleStep + 1 }

        let target: CGRect
        switch action {
        case .nextDisplay, .previousDisplay:
            let destination = WindowSnapGeometry.adjacentDisplay(from: index, offset: action == .nextDisplay ? 1 : -1,
                                                                 frames: visibleFrames)
            guard destination != index else { return .done }
            target = WindowSnapGeometry.relocate(current, from: visibleFrames[index], to: visibleFrames[destination])
        default:
            target = action.frame(in: visibleFrames[index], current: current, gap: gap, cycleStep: step)
        }

        // Keep the frame from before the first snap while the window still sits where we put it.
        let original: CGRect
        if let override = originalFrameOverride {
            original = WindowSnapGeometry.flip(override, primaryHeight: primaryHeight)
        } else if let previous, WindowSnapGeometry.isClose(previous.lastApplied, axFrame) {
            original = previous.original
        } else {
            original = axFrame
        }
        let targetAX = WindowSnapGeometry.flip(target, primaryHeight: primaryHeight)
        let result = apply(targetAX, to: window.element)
        let applied = frame(of: window.element) ?? targetAX
        remember(key, Memory(original: original, lastApplied: applied, lastAction: action, cycleStep: step))
        return result
    }

    /// The themed explanation shown when Accessibility is not granted.
    func presentPermissionExplanation() {
        let alert = AppThemedAlert()
        alert.messageText = L10n.tr("Pencere yaslama için Erişilebilirlik izni gerekiyor")
        alert.informativeText = L10n.tr("Başka uygulamaların pencerelerini taşıyıp boyutlandırmak için Sistem Ayarları > Gizlilik ve Güvenlik > Erişilebilirlik bölümünde MacMaxxing'e izin verin.")
        alert.addButton(withTitle: L10n.tr("İzin ver"))
        alert.addButton(withTitle: L10n.tr("Vazgeç"))
        if alert.runModal() == .alertFirstButtonReturn { FeatureRequirement.accessibility.request() }
    }

    // MARK: Drag support

    /// Current frame (AppKit coordinates) of the focused window of the app in front, if any.
    func focusedWindowFrame() -> CGRect? {
        guard isTrusted, let window = focusedWindow(), !isFullScreen(window.element),
              let axFrame = frame(of: window.element) else { return nil }
        return WindowSnapGeometry.flip(axFrame, primaryHeight: Self.primaryHeight)
    }

    // MARK: Accessibility plumbing

    private static var primaryHeight: CGFloat { NSScreen.screens.first?.frame.height ?? 0 }
    private static let timeout: Float = 0.25

    private struct FoundWindow {
        let element: AXUIElement
        let pid: pid_t
    }

    private func targetApplication() -> NSRunningApplication? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        if let front = NSWorkspace.shared.frontmostApplication, front.processIdentifier != ownPID { return front }
        if let last = lastExternalApp, !last.isTerminated { return last }
        return topmostExternalApplication()
    }

    /// The app that owns the frontmost normal window that is not MacMaxxing's. Used when no activation
    /// was tracked yet (for example the dashboard was opened before tracking began); needs no permission.
    private func topmostExternalApplication() -> NSRunningApplication? {
        let ownPID = ProcessInfo.processInfo.processIdentifier
        let options: CGWindowListOption = [.optionOnScreenOnly, .excludeDesktopElements]
        guard let windows = CGWindowListCopyWindowInfo(options, kCGNullWindowID) as? [[String: Any]] else { return nil }
        for info in windows {
            guard (info[kCGWindowLayer as String] as? Int) == 0,
                  ((info[kCGWindowAlpha as String] as? Double) ?? 1) > 0,
                  let pid = info[kCGWindowOwnerPID as String] as? pid_t, pid != ownPID,
                  let app = NSRunningApplication(processIdentifier: pid), app.activationPolicy == .regular else { continue }
            return app
        }
        return nil
    }

    /// Name of the app `perform` would move right now, or nil when there is none.
    var targetApplicationName: String? { targetApplication()?.localizedName }

    private func focusedWindow() -> FoundWindow? {
        guard let app = targetApplication() else { return nil }
        let appElement = AXUIElementCreateApplication(app.processIdentifier)
        AXUIElementSetMessagingTimeout(appElement, Self.timeout)
        for attribute in [kAXFocusedWindowAttribute, kAXMainWindowAttribute] {
            var raw: CFTypeRef?
            if AXUIElementCopyAttributeValue(appElement, attribute as CFString, &raw) == .success,
               let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() {
                let element = raw as! AXUIElement // swiftlint:disable:this force_cast
                AXUIElementSetMessagingTimeout(element, Self.timeout)
                return FoundWindow(element: element, pid: app.processIdentifier)
            }
        }
        return nil
    }

    private func boolAttribute(_ name: String, of element: AXUIElement) -> Bool {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, name as CFString, &raw) == .success else { return false }
        return (raw as? Bool) ?? false
    }

    private func isFullScreen(_ element: AXUIElement) -> Bool { boolAttribute("AXFullScreen", of: element) }
    private func isMinimized(_ element: AXUIElement) -> Bool { boolAttribute(kAXMinimizedAttribute, of: element) }

    private func isSettable(_ attribute: String, of element: AXUIElement) -> Bool {
        var settable: DarwinBoolean = false
        return AXUIElementIsAttributeSettable(element, attribute as CFString, &settable) == .success && settable.boolValue
    }

    /// Frame in AX coordinates (top-left origin of the primary display).
    private func frame(of element: AXUIElement) -> CGRect? {
        var rawPosition: CFTypeRef?
        var rawSize: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &rawPosition) == .success,
              AXUIElementCopyAttributeValue(element, kAXSizeAttribute as CFString, &rawSize) == .success,
              let rawPosition, let rawSize,
              CFGetTypeID(rawPosition) == AXValueGetTypeID(), CFGetTypeID(rawSize) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        var size = CGSize.zero
        guard AXValueGetValue(rawPosition as! AXValue, .cgPoint, &point), // swiftlint:disable:this force_cast
              AXValueGetValue(rawSize as! AXValue, .cgSize, &size) else { return nil } // swiftlint:disable:this force_cast
        return CGRect(origin: point, size: size)
    }

    @discardableResult
    private func setPosition(_ point: CGPoint, of element: AXUIElement) -> Bool {
        var value = point
        guard let axValue = AXValueCreate(.cgPoint, &value) else { return false }
        return AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, axValue) == .success
    }

    @discardableResult
    private func setSize(_ size: CGSize, of element: AXUIElement) -> Bool {
        var value = size
        guard let axValue = AXValueCreate(.cgSize, &value) else { return false }
        return AXUIElementSetAttributeValue(element, kAXSizeAttribute as CFString, axValue) == .success
    }

    /// Size, position, size again: windows clamp their size against the display they are on,
    /// so the second size call corrects what the first one could not reach.
    private func apply(_ target: CGRect, to element: AXUIElement) -> WindowSnapResult {
        let resizable = isSettable(kAXSizeAttribute, of: element)
        guard isSettable(kAXPositionAttribute, of: element) else { return .notResizable }
        if resizable { setSize(target.size, of: element) }
        setPosition(target.origin, of: element)
        if resizable { setSize(target.size, of: element) }
        guard resizable else { return .notResizable }
        if let result = frame(of: element), abs(result.width - target.width) > 2 || abs(result.height - target.height) > 2 {
            // The app enforces a minimum or maximum size; keep it inside the target region.
            setPosition(target.origin, of: element)
        }
        return .done
    }

    // MARK: Memory

    private func remember(_ key: WindowKey, _ value: Memory) {
        if memory[key] == nil { memoryOrder.append(key) }
        memory[key] = value
        while memoryOrder.count > 64 { memory.removeValue(forKey: memoryOrder.removeFirst()) }
    }

    private func forget(_ key: WindowKey) {
        memory.removeValue(forKey: key)
        memoryOrder.removeAll { $0 == key }
    }
}
