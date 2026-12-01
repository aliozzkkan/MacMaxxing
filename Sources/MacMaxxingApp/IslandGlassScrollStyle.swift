import AppKit
import SwiftUI

extension View {
    /// MacMaxxing'teki tum kaydirilabilir alanlar icin ortak scroll gorunumu.
    func appScrollStyle() -> some View {
        background(AppScrollConfigurator())
    }
}

private struct AppScrollConfigurator: NSViewRepresentable {
    func makeNSView(context: Context) -> AppScrollConfiguratorView {
        AppScrollConfiguratorView()
    }

    func updateNSView(_ nsView: AppScrollConfiguratorView, context: Context) {
        nsView.scheduleConfiguration()
    }
}

@MainActor
private final class AppScrollConfiguratorView: NSView {
    override func viewDidMoveToSuperview() {
        super.viewDidMoveToSuperview()
        scheduleConfiguration()
    }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        scheduleConfiguration()
    }

    func scheduleConfiguration() {
        DispatchQueue.main.async { [weak self] in
            self?.configureEnclosingScrollView()
        }
    }

    private func configureEnclosingScrollView() {
        guard let scrollView = enclosingScrollView() else {
            return
        }

        scrollView.scrollerStyle = .overlay
        scrollView.autohidesScrollers = true
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true

        if !(scrollView.verticalScroller is AppScroller) {
            let scroller = AppScroller()
            scroller.controlSize = .small
            scrollView.verticalScroller = scroller
        }
    }

    private func enclosingScrollView() -> NSScrollView? {
        var candidate = superview
        while let view = candidate {
            if let scrollView = view as? NSScrollView {
                return scrollView
            }
            candidate = view.superview
        }

        guard let contentView = window?.contentView else {
            return nil
        }

        let centerInWindow = convert(NSPoint(x: bounds.midX, y: bounds.midY), to: nil)
        return contentView
            .descendantScrollViews()
            .filter { scrollView in
                scrollView.convert(scrollView.bounds, to: nil).contains(centerInWindow)
            }
            .min { lhs, rhs in
                lhs.bounds.width * lhs.bounds.height < rhs.bounds.width * rhs.bounds.height
            }
    }
}

private extension NSView {
    func descendantScrollViews() -> [NSScrollView] {
        subviews.flatMap { child in
            let current = (child as? NSScrollView).map { [$0] } ?? []
            return current + child.descendantScrollViews()
        }
    }
}

@MainActor
private final class AppScroller: NSScroller {
    override class var isCompatibleWithOverlayScrollers: Bool {
        true
    }

    override func drawKnobSlot(in slotRect: NSRect, highlight flag: Bool) {
        guard knobProportion < 1 else {
            return
        }

        let trackRect = slotRect.insetBy(dx: 2.5, dy: 3)
        let trackPath = NSBezierPath(
            roundedRect: trackRect,
            xRadius: trackRect.width / 2,
            yRadius: trackRect.width / 2
        )
        NSColor.white.withAlphaComponent(flag ? 0.10 : 0.055).setFill()
        trackPath.fill()

        NSColor.white.withAlphaComponent(flag ? 0.16 : 0.09).setStroke()
        trackPath.lineWidth = 0.6
        trackPath.stroke()
    }

    override func drawKnob() {
        guard knobProportion < 1 else {
            return
        }

        let rawRect = rect(for: .knob)
        guard !rawRect.isEmpty else {
            return
        }

        let knobRect = rawRect.insetBy(dx: 2.5, dy: 1.5)
        let radius = max(2, knobRect.width / 2)
        let knobPath = NSBezierPath(roundedRect: knobRect, xRadius: radius, yRadius: radius)

        NSGraphicsContext.saveGraphicsState()
        let shadow = NSShadow()
        shadow.shadowColor = NSColor.black.withAlphaComponent(0.34)
        shadow.shadowBlurRadius = 7
        shadow.shadowOffset = NSSize(width: 0, height: -1)
        shadow.set()

        let gradient = NSGradient(colors: [
            NSColor.white.withAlphaComponent(0.52),
            NSColor(calibratedRed: 0.50, green: 1.0, blue: 0.68, alpha: 0.30)
        ])
        gradient?.draw(in: knobPath, angle: -90)
        NSGraphicsContext.restoreGraphicsState()

        NSColor.white.withAlphaComponent(0.42).setStroke()
        knobPath.lineWidth = 0.7
        knobPath.stroke()
    }
}
