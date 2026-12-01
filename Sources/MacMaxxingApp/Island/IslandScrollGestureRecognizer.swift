import AppKit

/// Ada üzerindeki iki parmakla kaydırma hareketlerinin saf, test edilebilir tanıyıcısı.
/// Bir fiziksel harekette (başla → bitir) en fazla bir eylem üretir.
enum IslandScrollGestureAction: Sendable, Equatable {
    case openIsland, closeIsland, nextTab, previousTab, nextTrack, previousTrack
}

/// Hareketin başladığı bağlam; ilk örnekte kilitlenir.
enum IslandScrollGestureContext: Sendable, Equatable {
    /// Kapalı çentik: aşağı = aç, yatay = parça değiştir.
    case closedNotch
    /// Açık adanın üst kenarı: yukarı = kapat, yatay = sekme değiştir.
    case openTop
    /// Açık adanın gövdesi: yalnızca yatay = sekme değiştir.
    case openBody
}

struct IslandScrollSample: Sendable {
    var deltaX: CGFloat
    var deltaY: CGFloat
    var phase: NSEvent.Phase
    var momentumPhase: NSEvent.Phase
    var timestamp: TimeInterval
    var hasPreciseDeltas: Bool
    /// Sistem "doğal kaydırma" ayarı (`isDirectionInvertedFromDevice`).
    var isDirectionInverted: Bool
}

struct IslandScrollGestureRecognizer {
    static let verticalThreshold: CGFloat = 28
    static let horizontalThreshold: CGFloat = 40
    static let wheelNotchesToTrigger: CGFloat = 2
    /// Eksen kilidi için gereken en küçük toplam hareket.
    static let axisLockDistance: CGFloat = 8
    /// Fazsız (fare tekerleği) olaylar arasında hareketin bittiği boşluk.
    static let idleGap: TimeInterval = 0.4

    private enum Axis { case horizontal, vertical }

    private var accumulatedX: CGFloat = 0
    private var accumulatedY: CGFloat = 0
    private var axis: Axis?
    private var fired = false
    private var active = false
    private var context: IslandScrollGestureContext = .closedNotch
    private var lastTimestamp: TimeInterval = -.infinity

    init() {}

    mutating func reset() {
        accumulatedX = 0
        accumulatedY = 0
        axis = nil
        fired = false
        active = false
    }

    /// Yeni bir hareketin başlayıp başlamadığı; bağlam ancak o zaman değerlendirilir.
    func startsNewGesture(_ sample: IslandScrollSample) -> Bool {
        if !active { return true }
        if sample.phase.contains(.began) || sample.phase.contains(.mayBegin) { return true }
        return sample.phase.isEmpty && sample.timestamp - lastTimestamp > Self.idleGap
    }

    mutating func feed(_ sample: IslandScrollSample, context newContext: IslandScrollGestureContext) -> IslandScrollGestureAction? {
        // Eylemsizlik (momentum) kuyruğu hareketin parçası sayılmaz.
        guard sample.momentumPhase.isEmpty else { return nil }

        if startsNewGesture(sample) {
            reset()
            context = newContext
            active = true
        }
        lastTimestamp = sample.timestamp
        let ended = sample.phase.contains(.ended) || sample.phase.contains(.cancelled)
        defer { if ended { reset() } }
        guard !fired else { return nil }

        // Parmak uzayına çevir: sağa +x, aşağı +y (doğal kaydırmada delta zaten parmakla aynı yönde).
        let sign: CGFloat = sample.isDirectionInverted ? 1 : -1
        accumulatedX += sample.deltaX * sign
        accumulatedY += sample.deltaY * sign

        let precise = sample.hasPreciseDeltas
        if axis == nil {
            if !precise {
                axis = .vertical // fare tekerleği yalnızca dikey çalışır
            } else {
                let ax = abs(accumulatedX), ay = abs(accumulatedY)
                guard max(ax, ay) >= Self.axisLockDistance else { return nil }
                axis = ax > ay ? .horizontal : .vertical
            }
        }

        switch axis {
        case .vertical:
            let threshold = precise ? Self.verticalThreshold : Self.wheelNotchesToTrigger
            guard abs(accumulatedY) >= threshold else { return nil }
            fired = true
            let down = accumulatedY > 0
            switch context {
            case .closedNotch: return down ? .openIsland : nil
            case .openTop: return down ? nil : .closeIsland
            case .openBody: return nil
            }
        case .horizontal:
            guard precise, abs(accumulatedX) >= Self.horizontalThreshold else { return nil }
            fired = true
            let left = accumulatedX < 0
            switch context {
            case .closedNotch: return left ? .nextTrack : .previousTrack
            case .openTop, .openBody: return left ? .nextTab : .previousTab
            }
        case nil:
            return nil
        }
    }
}

/// Sekme adımlama: uçlarda sabitlenir.
enum IslandTabStepper {
    static func neighbour(of tab: IslandTab, forward: Bool, in tabs: [IslandTab] = IslandTab.allCases) -> IslandTab {
        guard let index = tabs.firstIndex(of: tab) else { return tab }
        let next = min(max(index + (forward ? 1 : -1), 0), tabs.count - 1)
        return tabs[next]
    }
}

/// Çentik / üst kapsül isabet alanı (saf geometri).
struct IslandGestureScreenProfile: Sendable, Equatable {
    var frame: CGRect
    var safeAreaTop: CGFloat
    var auxiliaryLeftWidth: CGFloat?
    var auxiliaryRightWidth: CGFloat?
    /// Çentiksiz ekranda görünen üst kapsülün ekran koordinatlarındaki çerçevesi.
    var handleFrame: CGRect?
}

enum IslandGestureGeometry {
    static let slop: CGFloat = 6

    static func hitRect(for screen: IslandGestureScreenProfile) -> CGRect? {
        if screen.safeAreaTop > 0, let left = screen.auxiliaryLeftWidth, let right = screen.auxiliaryRightWidth {
            let width = screen.frame.width - left - right
            guard width > 0 else { return nil }
            return CGRect(
                x: screen.frame.minX + left,
                y: screen.frame.maxY - screen.safeAreaTop,
                width: width,
                height: screen.safeAreaTop
            ).insetBy(dx: -slop, dy: -slop)
        }
        return screen.handleFrame?.insetBy(dx: -slop, dy: -slop)
    }

    /// Açık adada üst kenar bölgesi (kapatma hareketi için) — panel çerçevesinin üst şeridi.
    static func topZone(of panelFrame: CGRect, height: CGFloat = 44) -> CGRect {
        CGRect(x: panelFrame.minX, y: panelFrame.maxY - height, width: panelFrame.width, height: height)
    }
}
