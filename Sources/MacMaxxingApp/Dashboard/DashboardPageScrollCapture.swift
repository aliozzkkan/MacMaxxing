import AppKit
import Charts
import Combine
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

struct DashboardPageScrollEventReader: NSViewRepresentable {
    let interaction: DashboardLayoutInteraction
    let isPopupOpen: Bool
    let preferredAxis: DashboardPageTransitionAxis
    let onPageOffset: (Int) -> Void

    func makeNSView(context: Context) -> DashboardPageScrollCaptureView {
        let view = DashboardPageScrollCaptureView()
        view.interaction = interaction
        view.isPopupOpen = isPopupOpen
        view.preferredAxis = preferredAxis
        view.onPageOffset = onPageOffset
        return view
    }

    func updateNSView(_ nsView: DashboardPageScrollCaptureView, context: Context) {
        nsView.interaction = interaction
        nsView.isPopupOpen = isPopupOpen
        nsView.preferredAxis = preferredAxis
        nsView.onPageOffset = onPageOffset
    }

    static func dismantleNSView(_ nsView: DashboardPageScrollCaptureView, coordinator: ()) {
        nsView.stopMonitoring()
    }
}

final class DashboardPageScrollCaptureView: NSView {
    weak var interaction: DashboardLayoutInteraction?
    var isPopupOpen = false
    private var scrollGate = DashboardPageScrollGate()
    var preferredAxis: DashboardPageTransitionAxis = .horizontal
    var onPageOffset: (Int) -> Void = { _ in }

    private var localMonitor: Any?
    private var accumulatedDelta: CGFloat = 0
    private var gestureHasTriggered = false
    private var cooldownUntil = Date.distantPast

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        removeMonitor()
        guard window != nil else { return }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
            self?.handle(event) ?? event
        }
    }

    func stopMonitoring() {
        removeMonitor()
    }

    private func removeMonitor() {
        if let localMonitor {
            NSEvent.removeMonitor(localMonitor)
            self.localMonitor = nil
        }
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window else { return event }
        let localPoint = convert(event.locationInWindow, from: nil)
        guard bounds.contains(localPoint) else { return event }

        guard scrollGate.allowsEvent(
            navigationAllowed: interaction?.allowsPageNavigation == true && !isPopupOpen,
            mouseButtonDown: NSEvent.pressedMouseButtons != 0,
            beginsGesture: event.phase == .began,
            isDiscreteWheel: event.phase.isEmpty && event.momentumPhase.isEmpty
        ) else {
            accumulatedDelta = 0
            gestureHasTriggered = false
            return event
        }

        if event.phase == .began {
            accumulatedDelta = 0
            gestureHasTriggered = false
        }

        let horizontal = CGFloat(event.scrollingDeltaX)
        let vertical = CGFloat(event.scrollingDeltaY)
        let preferredDelta: CGFloat
        switch preferredAxis {
        case .horizontal:
            // İki parmak sağ-sol önceliklidir. Klasik mouse tekerleğinde yatay
            // veri olmadığı için dikey tekerlek hareketi de sayfa değiştirebilir.
            preferredDelta = abs(horizontal) > abs(vertical) * 0.55 ? horizontal : vertical
        case .vertical:
            preferredDelta = abs(vertical) > abs(horizontal) * 0.55 ? vertical : horizontal
        }

        let normalizedDelta = event.hasPreciseScrollingDeltas ? preferredDelta : preferredDelta * 12
        if !gestureHasTriggered {
            accumulatedDelta += normalizedDelta
        }

        let threshold: CGFloat = event.hasPreciseScrollingDeltas ? 34 : 12
        let now = Date()
        if !gestureHasTriggered,
           now >= cooldownUntil,
           abs(accumulatedDelta) >= threshold {
            gestureHasTriggered = true
            cooldownUntil = now.addingTimeInterval(0.42)
            onPageOffset(accumulatedDelta < 0 ? 1 : -1)
            if event.phase.isEmpty && event.momentumPhase.isEmpty {
                // Klasik mouse tekerleği begin/end fazı göndermez. Cooldown
                // süresi dolduğunda sonraki tekerlek adımına izin ver.
                accumulatedDelta = 0
                gestureHasTriggered = false
            }
            // Eşik olayını widget içeriğine iletmeyerek aynı scroll'un hem
            // sayfayı hem de kart içeriğini hareket ettirmesini önlüyoruz.
            return nil
        }

        if event.phase == .ended || event.phase == .cancelled || event.momentumPhase == .ended {
            accumulatedDelta = 0
        }
        return event
    }
}
