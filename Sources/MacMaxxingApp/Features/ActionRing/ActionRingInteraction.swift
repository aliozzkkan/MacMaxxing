import CoreGraphics
import Foundation

/// The hold / tap / pin state machine of the ring. No AppKit; time comes from an injected clock.
struct ActionRingInteraction {
    enum Phase: Equatable { case closed, holding, pinned }
    enum Outcome: Equatable {
        case none
        /// The ring should appear (key went down).
        case open
        /// A quick tap: keep the ring on screen for mouse use.
        case pin
        /// Run the item at this index and close.
        case run(Int)
        case close
    }

    static let tapThreshold: TimeInterval = 0.25

    var itemCount: Int
    var pinsOnTap: Bool
    var clock: () -> Date
    private(set) var phase: Phase = .closed
    private(set) var highlighted: Int?
    private var pressedAt: Date?
    private var hasMoved = false

    init(itemCount: Int = 0, pinsOnTap: Bool = true, clock: @escaping () -> Date = Date.init) {
        self.itemCount = itemCount
        self.pinsOnTap = pinsOnTap
        self.clock = clock
    }

    var isOpen: Bool { phase != .closed }

    /// Hotkey went down. A second press while the ring is open closes it.
    mutating func press() -> Outcome {
        switch phase {
        case .closed:
            phase = .holding
            pressedAt = clock()
            hasMoved = false
            highlighted = nil
            return .open
        case .holding, .pinned:
            return finish(.close)
        }
    }

    /// Opens the ring already pinned (palette command).
    mutating func openPinned() -> Outcome {
        guard phase == .closed else { return .none }
        phase = .pinned
        highlighted = nil
        hasMoved = false
        return .open
    }

    /// Pointer offset from the ring centre in the y-down plane. Returns true when the highlight changed.
    @discardableResult
    mutating func pointerMoved(to offset: CGPoint) -> Bool {
        guard isOpen else { return false }
        let next = ActionRingGeometry.sector(for: offset, count: itemCount)
        if next != nil { hasMoved = true }
        guard next != highlighted else { return false }
        highlighted = next
        return true
    }

    /// Hotkey went up.
    mutating func release() -> Outcome {
        guard phase == .holding else { return .none }
        let elapsed = pressedAt.map { clock().timeIntervalSince($0) } ?? .infinity
        if elapsed < Self.tapThreshold, !hasMoved {
            if pinsOnTap {
                phase = .pinned
                return .pin
            }
            return finish(.close)
        }
        if let highlighted { return finish(.run(highlighted)) }
        return finish(.close)
    }

    mutating func escape() -> Outcome {
        isOpen ? finish(.close) : .none
    }

    /// A mouse click while pinned: on a highlighted slot it runs, anywhere else it closes.
    mutating func click() -> Outcome {
        guard phase == .pinned else { return .none }
        if let highlighted { return finish(.run(highlighted)) }
        return finish(.close)
    }

    /// A click outside the ring window.
    mutating func clickOutside() -> Outcome {
        isOpen ? finish(.close) : .none
    }

    private mutating func finish(_ outcome: Outcome) -> Outcome {
        phase = .closed
        highlighted = nil
        pressedAt = nil
        hasMoved = false
        return outcome
    }
}
