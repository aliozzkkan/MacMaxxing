import AppKit
import OSLog
import QuartzCore
import SwiftUI

#if DEBUG
enum LiquidGlassRefractionLog {
    static let logger = Logger(subsystem: "com.local.MacMaxxing", category: "glass")
}
#endif

/// Şeffaf Cam'ın kırılması. Sistem camının kırılma motoru pencere sunucusundadır ama büyük yüzeyde
/// 10 pt'lik bulanıklık onu örter; SwiftUI bu değerleri açmaz. Değerler camın `glassBackground`
/// filtresine doğrudan yazılır. Ekran kaydı izni gerekmez, çizimi sistem yapar.
///
/// Filtre genel bir API değildir: anahtarlar yoksa hiçbir şey yazılmaz ve yüzey sıradan sistem camı
/// olarak kalır. `testGlassFilterStillExposesTheTunedInputs` bir macOS sürümü bunu bozarsa uyarır.
@MainActor
enum LiquidGlassRefraction {
    static let filterName = "glassBackground"
    private static let blurRadius = 1.5
    private static let maximumBand = 34.0
    private static let refractionPerBandPoint = -3.2
    private static let aberration = 5.0

    /// Yüzeye göre değerler. Kırılma bandı kısa kenarı aşarsa görüntü dalgalanır; küçük yüzeyde daralır.
    static func values(for size: CGSize, blurIntensity: Double = 1) -> [String: Double] {
        let band = min(maximumBand, max(8, min(size.width, size.height) * 0.28))
        return [
            "inputBlurRadius": blurRadius * blurIntensity,
            "inputInnerRefractionHeight": band,
            "inputInnerRefractionAmount": band * refractionPerBandPoint,
            "inputAberrationAmount": aberration * band / maximumBand,
            "inputAberrationHeight": band,
            "inputAberrationOffset": 0,
            "inputAberrationAngle": 0
        ]
    }

    static func glassLayers(in root: CALayer) -> [CALayer] {
        var found: [CALayer] = []
        func walk(_ layer: CALayer) {
            if filter(of: layer) != nil { found.append(layer) }
            layer.sublayers?.forEach(walk)
        }
        walk(root)
        return found
    }

    private static func filter(of layer: CALayer) -> NSObject? {
        layer.filters?.lazy.compactMap { $0 as? NSObject }.first { ($0.value(forKey: "name") as? String) == filterName }
    }

    static func supports(_ layer: CALayer) -> Bool {
        guard let filter = filter(of: layer),
              let keys = filter.value(forKey: "inputKeys") as? [String] else { return false }
        return Set(values(for: .zero).keys).isSubset(of: keys)
    }

    /// Yalnızca farklı olan değerleri yazar; değişmeyen karede pencere sunucusuna iş düşmez.
    /// Bir şey yazıldıysa `true` döner: SwiftUI filtreyi yeniden kurmuş demektir.
    @discardableResult
    static func apply(to layer: CALayer) -> Bool {
        guard supports(layer), let filter = filter(of: layer) else { return false }
        let wanted = values(for: layer.bounds.size, blurIntensity: IslandCustomizationRuntime.current.glassBlurIntensity)
        let stale = wanted.filter { key, value in
            guard let current = filter.value(forKey: key) as? NSNumber else { return true }
            return abs(current.doubleValue - value) > 0.01
        }
        guard !stale.isEmpty else { return false }
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        for (key, value) in stale {
            layer.setValue(value, forKeyPath: "filters.\(filterName).\(key)")
        }
        CATransaction.commit()
        return true
    }
}

/// Core Animation kaydının "yerleşim bitti, veri henüz gönderilmedi" anı. iOS'ta genel olan
/// `addCommitHandler(_:for:)` macOS'ta başlıkta yoktur; seçici varsa kullanılır, yoksa hiçbir şey olmaz
/// ve cam eski davranışına (hareket bitince şeffaflaşma) döner.
enum LiquidGlassCommitPhase {
    private static let selector = NSSelectorFromString("addCommitHandler:forPhase:")
    private static let preCommit: Int32 = 1
    private typealias Function = @convention(c) (AnyClass, Selector, @escaping @convention(block) () -> Void, Int32) -> Void

    static var isAvailable: Bool { class_getClassMethod(CATransaction.self, selector) != nil }

    @discardableResult
    static func beforeCommit(_ handler: @escaping () -> Void) -> Bool {
        guard let method = class_getClassMethod(CATransaction.self, selector) else { return false }
        let function = unsafeBitCast(method_getImplementation(method), to: Function.self)
        function(CATransaction.self, selector, handler, preCommit)
        return true
    }
}

/// Katman ağacının ne zaman taranacağını seçer. Açılışta SwiftUI cam katmanını birkaç kez değiştirir;
/// seyrek taramada yeni katman bir saniyeye yakın varsayılan camla kalıyordu. Bu yüzden hareket sürerken
/// her turda taranır, sakinleşince seyreğe dönülür.
struct LiquidGlassScanSchedule {
    /// Son değişiklikten sonra her turda taranan süre; açılış yayının oturmasını kapsar.
    static let activeDuration = 1.5
    static let idleInterval = 0.5

    private var activeUntil = -Double.infinity
    private var nextIdleScan = -Double.infinity

    mutating func markActive(at time: Double) {
        activeUntil = time + Self.activeDuration
    }

    func isActive(at time: Double) -> Bool { time < activeUntil }

    mutating func shouldScan(at time: Double) -> Bool {
        if time < activeUntil { return true }
        guard time >= nextIdleScan else { return false }
        nextIdleScan = time + Self.idleInterval
        return true
    }
}

/// Bulunduğu penceredeki Şeffaf Cam yüzeylerini ayarlar. Sistem camı şekli her değiştiğinde filtresini
/// kendi değerlerine döndürür; kare kare büyüyen şekilde bu yarış kazanılamaz, o yüzden ada camı sabit
/// şekilde kurulur (`restingShape`). Bu denetim filtrenin ilk kurulduğu ve yenilendiği anları yakalar.
/// Ana döngü boşalmadan hemen önce çalışır; pencere görünmezken veya boştayken hiçbir şey yapmaz.
struct LiquidGlassRefractionTuner: NSViewRepresentable {
    func makeNSView(context: Context) -> TunerView { TunerView() }
    func updateNSView(_ nsView: TunerView, context: Context) { nsView.rescan() }

    final class TunerView: NSView {
        /// AppKit'in görünüm güncellemesinden sonra, Core Animation kaydından (2 000 000) hemen önce.
        private static let commitOrder: CFIndex = 1_999_999

        private var observer: CFRunLoopObserver?
        private var layers: [CALayer] = []
        private var schedule = LiquidGlassScanSchedule()
        private var wasVisible = false

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeObserver()
            layers = []
            wasVisible = false
            guard window != nil else { return }
            let observer = CFRunLoopObserverCreateWithHandler(
                kCFAllocatorDefault,
                CFRunLoopActivity.beforeWaiting.rawValue,
                true,
                TunerView.commitOrder
            ) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.runLoopWillWait() }
            }
            CFRunLoopAddObserver(CFRunLoopGetMain(), observer, .commonModes)
            self.observer = observer
            rescan()
        }

        private func removeObserver() {
            guard let observer else { return }
            CFRunLoopObserverInvalidate(observer)
            self.observer = nil
        }

        func rescan() {
            schedule.markActive(at: CACurrentMediaTime())
            scan()
        }

        private func scan() {
            guard let root = window?.contentView?.layer else { return }
            layers = LiquidGlassRefraction.glassLayers(in: root)
            applyToLayers()
        }

        private func applyToLayers() {
            let changed = layers.map(LiquidGlassRefraction.apply).contains(true)
            if changed { schedule.markActive(at: CACurrentMediaTime()) }
            #if DEBUG
            // Gerçek ekran kontrolü: sistem camı filtresini sıfırladıkça buraya düşer; sekme geçişinde
            // art arda gelen satırlar camın o süre boyunca varsayılan (derin) görünümde kaldığını gösterir.
            if changed { LiquidGlassRefractionLog.logger.debug("rewrite layers=\(self.layers.count, privacy: .public)") }
            #endif
        }

        private func runLoopWillWait() {
            let isVisible = window?.isVisible == true
            defer { wasVisible = isVisible }
            guard isVisible else { return }
            let now = CACurrentMediaTime()
            if !wasVisible { schedule.markActive(at: now) }
            if schedule.shouldScan(at: now) {
                scan()
            } else {
                applyToLayers()
            }
            if schedule.isActive(at: now) { applyAgainBeforeCommit() }
        }

        /// Şekli değişen cam, filtresini Core Animation kaydının yerleşim aşamasında, yani bu
        /// gözlemciden sonra sıfırlar; o karede ekrana varsayılan (derin) cam giderdi. Hareket sürerken
        /// değerler yerleşimden sonra, kayıt gönderilmeden hemen önce bir kez daha yazılır.
        private func applyAgainBeforeCommit() {
            LiquidGlassCommitPhase.beforeCommit { [weak self] in
                MainActor.assumeIsolated { self?.applyAfterLayout() }
            }
        }

        private func applyAfterLayout() {
            guard let root = window?.contentView?.layer else { return }
            layers = LiquidGlassRefraction.glassLayers(in: root)
            let changed = layers.map(LiquidGlassRefraction.apply).contains(true)
            #if DEBUG
            if changed { LiquidGlassRefractionLog.logger.debug("late rewrite layers=\(self.layers.count, privacy: .public)") }
            #endif
        }
    }
}
