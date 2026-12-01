import AppKit
import SwiftUI

/// Bağımsız pencerelerin ekrana göre boyutu. Tasarlanan boyut, ekran yetmediğinde
/// ekranla birlikte küçülür; büyük ekranlarda büyütülmez.
struct AppWindowSizing: Equatable {
    static let screenMargin: CGFloat = 24

    let defaultSize: NSSize
    let minimumSize: NSSize
    var maximumSize: NSSize?

    private func available(in visibleFrame: NSRect) -> NSSize {
        NSSize(
            width: max(0, visibleFrame.width - Self.screenMargin * 2),
            height: max(0, visibleFrame.height - Self.screenMargin * 2)
        )
    }

    func initialSize(for visibleFrame: NSRect) -> NSSize {
        let available = available(in: visibleFrame)
        return NSSize(
            width: min(defaultSize.width, available.width),
            height: min(defaultSize.height, available.height)
        )
    }

    func minimumSize(for visibleFrame: NSRect) -> NSSize {
        let available = available(in: visibleFrame)
        return NSSize(
            width: min(minimumSize.width, available.width),
            height: min(minimumSize.height, available.height)
        )
    }

    func initialFrame(in visibleFrame: NSRect) -> NSRect {
        let size = initialSize(for: visibleFrame)
        return NSRect(
            x: (visibleFrame.midX - size.width / 2).rounded(),
            y: (visibleFrame.midY - size.height / 2).rounded(),
            width: size.width,
            height: size.height
        )
    }

    /// Like `initialFrame(in:)`, but never lets the window's top edge rise above `topLimit`
    /// (the bottom of the open notch panel): the window moves down instead, and only climbs
    /// back over the panel when the screen is too short to fit it below.
    func initialFrame(in visibleFrame: NSRect, keepingBelow topLimit: CGFloat?) -> NSRect {
        var frame = initialFrame(in: visibleFrame)
        guard let topLimit else { return frame }
        let maxTop = topLimit - AppWindowPlacement.gap
        if frame.maxY > maxTop {
            frame.origin.y = max(visibleFrame.minY + Self.screenMargin, maxTop - frame.height).rounded()
        }
        return frame
    }

    /// `windowWillResize` için. Sınır pencerenin o anki ekranından hesaplanır;
    /// böylece küçük bir ekrana taşınan pencere de kullanılabilir kalır.
    func clamped(_ frameSize: NSSize, on visibleFrame: NSRect?) -> NSSize {
        let minimum = visibleFrame.map(minimumSize(for:)) ?? minimumSize
        let width = max(frameSize.width, minimum.width)
        let height = max(frameSize.height, minimum.height)
        guard let maximumSize else { return NSSize(width: width, height: height) }
        return NSSize(width: min(width, maximumSize.width), height: min(height, maximumSize.height))
    }
}

/// `minSize`/`contentMinSize` SwiftUI barındıran pencerelerde işe yaramaz: SwiftUI
/// yerleşimden sonra ikisini de kendi değeriyle ezer. Başka delegesi olmayan
/// pencereler sınırı buradan alır; pencere delegesini tutmadığı için sahibi saklamalıdır.
@MainActor
final class AppWindowSizeGuard: NSObject, NSWindowDelegate {
    private let sizing: AppWindowSizing

    init(sizing: AppWindowSizing) {
        self.sizing = sizing
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        sizing.clamped(frameSize, on: sender.screen?.visibleFrame)
    }
}

extension NSWindow {
    /// Pencereyi verilen ekrana sığacak boyutta ortalar.
    func place(_ sizing: AppWindowSizing, on screen: NSScreen?) {
        guard let visibleFrame = (screen ?? NSScreen.main)?.visibleFrame else {
            center()
            return
        }
        let topLimit = AppWindowPlacement.panelBottom(on: screen ?? NSScreen.main, excluding: self)
        setFrame(sizing.initialFrame(in: visibleFrame, keepingBelow: topLimit), display: false)
    }

    /// SwiftUI içeriğini pencerenin boyutuna dokundurmadan bağlar. Varsayılan
    /// `NSHostingController` pencereyi içeriğe göre yeniden boyutlandırır.
    func setSwiftUIContent<Content: View>(_ rootView: Content) {
        let currentFrame = frame
        let controller = NSHostingController(rootView: rootView)
        controller.sizingOptions = []
        contentViewController = controller
        setFrame(currentFrame, display: false)
    }
}

/// Where new windows open relative to the app's own panel at the top of the screen
/// (notch panel / island): below it, so they never start hidden under it.
@MainActor
enum AppWindowPlacement {
    nonisolated static let gap: CGFloat = 14

    /// The lowest bottom edge of this app's visible top-of-screen windows (notch panel, island,
    /// live activity), or nil when nothing of ours hangs from the top of `screen`.
    static func panelBottom(on screen: NSScreen?, excluding window: NSWindow? = nil) -> CGFloat? {
        guard let screen else { return nil }
        let frames = NSApp.windows.compactMap { candidate -> NSRect? in
            guard candidate !== window, candidate.isVisible,
                  candidate.level.rawValue >= NSWindow.Level.statusBar.rawValue else { return nil }
            return candidate.frame
        }
        return panelBottom(of: frames, screenFrame: screen.frame, visibleFrame: screen.visibleFrame)
    }

    /// Pure part of `panelBottom(on:)`: frames that touch the top of the visible area count.
    nonisolated static func panelBottom(of frames: [NSRect], screenFrame: NSRect, visibleFrame: NSRect) -> CGFloat? {
        frames
            .filter { $0.intersects(screenFrame) && $0.maxY >= visibleFrame.maxY - 8 && $0.minY < visibleFrame.maxY }
            .map(\.minY)
            .min()
    }

    /// Origin for a window of `size` centred under `anchor` (or the screen) and below the panel,
    /// kept inside `visibleFrame`.
    nonisolated static func origin(for size: NSSize, centeredOn midX: CGFloat, in visibleFrame: NSRect,
                       below topLimit: CGFloat?) -> NSPoint {
        let margin = AppWindowSizing.screenMargin
        let top = min(visibleFrame.maxY - margin, (topLimit ?? visibleFrame.maxY) - gap)
        let x = min(max(midX - size.width / 2, visibleFrame.minX + margin), visibleFrame.maxX - size.width - margin)
        let y = max(visibleFrame.minY + margin, top - size.height)
        return NSPoint(x: x.rounded(), y: y.rounded())
    }
}
