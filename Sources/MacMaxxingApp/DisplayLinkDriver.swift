import AppKit
import QuartzCore

/// 60 Hz'lik elle kurulmuş `Timer` yerine ekranın yenileme hızına bağlı `CADisplayLink` (macOS 14+).
/// Görünüm pencerede değilse (ya da bağlanamazsa) toleranslı zamanlayıcıya düşer. Gizlenince
/// `stop()` ile geçersiz kılınmalıdır.
@MainActor
final class DisplayLinkDriver: NSObject {
    private var link: CADisplayLink?
    private var fallbackTimer: Timer?
    private var handler: (@MainActor () -> Void)?

    var isRunning: Bool { link != nil || fallbackTimer != nil }

    func start(
        attachedTo view: NSView?,
        frameRates: CAFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60),
        handler: @escaping @MainActor () -> Void
    ) {
        stop()
        self.handler = handler
        if let view, view.window != nil {
            let link = view.displayLink(target: self, selector: #selector(step))
            link.preferredFrameRateRange = frameRates
            link.add(to: .main, forMode: .common)
            self.link = link
            return
        }
        let timer = Timer(timeInterval: 1.0 / 60.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.handler?() }
        }
        timer.tolerance = 1.0 / 240.0
        RunLoop.main.add(timer, forMode: .common)
        fallbackTimer = timer
    }

    func stop() {
        link?.invalidate()
        link = nil
        fallbackTimer?.invalidate()
        fallbackTimer = nil
        handler = nil
    }

    @objc private func step() {
        handler?()
    }
}
