import CoreGraphics
import MacMaxxingCore
import Foundation

/// Lengths of the separator item. A very long item pushes every item to its left off the screen.
enum MenuBarOrganizerLengths {
    static let collapsed: CGFloat = 10_000
    static let expanded: CGFloat = 8
}

/// Where our two items sit, in screen coordinates; `nil` frames mean the system has not laid them out.
struct MenuBarOrganizerGeometry: Equatable {
    var toggleFrame: CGRect?
    var separatorFrame: CGRect?
    var screenFrame: CGRect
}

/// Decides whether hiding is safe. Hiding is only allowed when the chevron (the way back) stays reachable.
enum MenuBarOrganizerSafety {
    /// Narrow screens (and notch layouts that leave little room) never collapse.
    static let minimumScreenWidth: CGFloat = 900

    /// Checked before collapsing: screen wide enough and the separator is left of the chevron.
    static func canCollapse(_ geometry: MenuBarOrganizerGeometry) -> Bool {
        guard geometry.screenFrame.width >= minimumScreenWidth else { return false }
        if let toggle = geometry.toggleFrame, let separator = geometry.separatorFrame {
            return separator.midX < toggle.midX
        }
        return true
    }

    /// Checked after collapsing: the chevron must still be fully on screen with some room to its left.
    static func isChevronReachable(_ geometry: MenuBarOrganizerGeometry) -> Bool {
        guard geometry.screenFrame.width >= minimumScreenWidth,
              let toggle = geometry.toggleFrame, toggle.width > 0 else { return false }
        let screen = geometry.screenFrame
        return toggle.minX >= screen.minX + 20 && toggle.maxX <= screen.maxX + 0.5
    }
}

/// The two status items the organizer owns; replaced by a fake in tests.
@MainActor
protocol MenuBarSeparatorControlling: AnyObject {
    func setSeparatorLength(_ length: CGFloat)
    func setChevron(collapsed: Bool)
    func geometry() -> MenuBarOrganizerGeometry?
    func remove()
}

struct MenuBarOrganizerConfig: Equatable {
    /// `nil`: never collapse by itself.
    var autoCollapseSeconds: Int?
    var expandOnHover: Bool

    static let autoCollapseChoices: [Int] = [5, 10, 30, 0]
}

/// The collapse/expand state machine. Time comes from the injected clock; `tick()` is driven by a timer
/// that only runs while the bar is expanded and auto-collapse is on.
@MainActor
final class MenuBarOrganizerCoordinator {
    enum Mode: Equatable { case collapsed, expanded }

    private(set) var mode: Mode = .expanded
    private(set) var isStopped = false
    var config: MenuBarOrganizerConfig {
        didSet { if mode == .expanded { expandedSince = now() } }
    }

    private let controller: MenuBarSeparatorControlling
    private let now: () -> Date
    private let scheduleVerification: (@escaping @MainActor () -> Void) -> Void
    private var expandedSince: Date?

    init(controller: MenuBarSeparatorControlling,
         config: MenuBarOrganizerConfig,
         now: @escaping () -> Date = Date.init,
         scheduleVerification: @escaping (@escaping @MainActor () -> Void) -> Void = { work in
             DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { MainActor.assumeIsolated { work() } }
         }) {
        self.controller = controller
        self.config = config
        self.now = now
        self.scheduleVerification = scheduleVerification
    }

    /// True while a repeating timer is useful.
    var needsTicker: Bool { mode == .expanded && !isStopped && (config.autoCollapseSeconds ?? 0) > 0 }

    func start(collapsed: Bool) {
        isStopped = false
        applyExpanded()
        if collapsed { collapse() }
    }

    func toggle() { mode == .collapsed ? expand() : collapse() }

    func expand() {
        guard !isStopped else { return }
        if mode == .expanded { expandedSince = now(); return }
        applyExpanded()
    }

    func collapse() {
        guard !isStopped, mode == .expanded else { return }
        if let geometry = controller.geometry(), !MenuBarOrganizerSafety.canCollapse(geometry) { return }
        mode = .collapsed
        expandedSince = nil
        controller.setSeparatorLength(MenuBarOrganizerLengths.collapsed)
        controller.setChevron(collapsed: true)
        scheduleVerification { [weak self] in self?.verifySafety() }
    }

    func hoverEntered() {
        guard config.expandOnHover, mode == .collapsed else { return }
        expand()
    }

    /// Collapses once the auto-collapse delay has passed. Returns true when it did.
    @discardableResult
    func tick() -> Bool {
        guard mode == .expanded, let seconds = config.autoCollapseSeconds, seconds > 0,
              let since = expandedSince, now().timeIntervalSince(since) >= TimeInterval(seconds) else { return false }
        collapse()
        return mode == .collapsed
    }

    /// Expands again when the chevron would not be reachable while collapsed (also called on screen changes).
    func verifySafety() {
        guard mode == .collapsed, !isStopped else { return }
        guard let geometry = controller.geometry(), MenuBarOrganizerSafety.isChevronReachable(geometry) else {
            applyExpanded()
            return
        }
    }

    /// Restores the bar and removes our items so nothing stays hidden.
    func stop() {
        guard !isStopped else { return }
        applyExpanded()
        isStopped = true
        controller.remove()
    }

    private func applyExpanded() {
        mode = .expanded
        expandedSince = now()
        controller.setSeparatorLength(MenuBarOrganizerLengths.expanded)
        controller.setChevron(collapsed: false)
    }
}
