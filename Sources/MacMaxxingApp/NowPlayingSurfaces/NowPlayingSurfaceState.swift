import AppKit
import Foundation
import MacMaxxingCore

/// Yüzen oynatıcının üç boyutu. Pencere boyutu içerikle birebir aynıdır; kırpma olmaz.
enum FloatingPlayerSize: String, CaseIterable, Equatable, Sendable {
    case mini
    case player
    case wide

    var title: String {
        switch self {
        case .mini: return L10n.tr("Mini")
        case .player: return L10n.tr("Oynatıcı")
        case .wide: return L10n.tr("Geniş")
        }
    }

    var contentSize: CGSize {
        switch self {
        case .mini: return CGSize(width: 136, height: 64)
        case .player: return CGSize(width: 320, height: 152)
        case .wide: return CGSize(width: 380, height: 268)
        }
    }

    /// Boyut düğmesi sırayla Mini → Oynatıcı → Geniş → Mini döner.
    var next: FloatingPlayerSize {
        switch self {
        case .mini: return .player
        case .player: return .wide
        case .wide: return .mini
        }
    }

    var showsTrackText: Bool { self != .mini }
    var showsQueue: Bool { self == .wide }
}

/// Oynatıcı yüzeylerinin ortak görünürlük kuralı: hiç parça çalmadıysa gizli.
enum NowPlayingSurfaceVisibility {
    static func hasTrack(_ snapshot: NowPlayingSnapshot?) -> Bool {
        guard let snapshot else { return false }
        switch snapshot.state {
        case .playing, .paused, .unknown: break
        case .unavailable: return false
        }
        let title = snapshot.title?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return !title.isEmpty
    }
}

/// Yüzen oynatıcının boyutunu ve konumunu hatırlar.
struct FloatingPlayerStateStore {
    static let sizeKey = "floatingPlayerSize"
    static let originXKey = "floatingPlayerOriginX"
    static let originYKey = "floatingPlayerOriginY"

    let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    var size: FloatingPlayerSize {
        get { defaults.string(forKey: Self.sizeKey).flatMap(FloatingPlayerSize.init(rawValue:)) ?? .player }
        nonmutating set { defaults.set(newValue.rawValue, forKey: Self.sizeKey) }
    }

    /// Kayıtlı pencere sol-alt köşesi; hiç kaydedilmediyse veya bozuksa `nil`.
    var origin: CGPoint? {
        get {
            guard defaults.object(forKey: Self.originXKey) != nil,
                  defaults.object(forKey: Self.originYKey) != nil
            else { return nil }
            let x = defaults.double(forKey: Self.originXKey)
            let y = defaults.double(forKey: Self.originYKey)
            guard x.isFinite, y.isFinite else { return nil }
            return CGPoint(x: x, y: y)
        }
        nonmutating set {
            if let newValue, newValue.x.isFinite, newValue.y.isFinite {
                defaults.set(Double(newValue.x), forKey: Self.originXKey)
                defaults.set(Double(newValue.y), forKey: Self.originYKey)
            } else {
                defaults.removeObject(forKey: Self.originXKey)
                defaults.removeObject(forKey: Self.originYKey)
            }
        }
    }
}

/// Pencere çerçevesi hesapları (saf; ekran listesi dışarıdan verilir).
enum FloatingPlayerPlacement {
    static let screenMargin: CGFloat = 24

    /// Kayıtlı konum varsa ve en az bir ekranda yeterince görünüyorsa onu, yoksa ana ekranın sağ altını kullanır.
    /// Taşan pencere ekrana geri çekilir.
    static func frame(
        size: CGSize,
        savedOrigin: CGPoint?,
        visibleFrames: [CGRect]
    ) -> CGRect {
        guard let primary = visibleFrames.first else {
            return CGRect(origin: savedOrigin ?? .zero, size: size)
        }
        if let savedOrigin {
            let proposed = CGRect(origin: savedOrigin, size: size)
            if let screen = visibleFrames.first(where: { $0.intersects(proposed) }) {
                return clamp(proposed, into: screen)
            }
        }
        let origin = CGPoint(
            x: primary.maxX - size.width - screenMargin,
            y: primary.minY + screenMargin
        )
        return CGRect(origin: origin, size: size)
    }

    /// Boyut değişince sol-üst köşe sabit kalır.
    static func resized(from current: CGRect, to size: CGSize, visibleFrames: [CGRect]) -> CGRect {
        let proposed = CGRect(
            x: current.minX,
            y: current.maxY - size.height,
            width: size.width,
            height: size.height
        )
        if let screen = visibleFrames.first(where: { $0.intersects(current) }) ?? visibleFrames.first {
            return clamp(proposed, into: screen)
        }
        return proposed
    }

    static func clamp(_ rect: CGRect, into bounds: CGRect) -> CGRect {
        var result = rect
        result.origin.x = min(max(result.origin.x, bounds.minX), max(bounds.minX, bounds.maxX - rect.width))
        result.origin.y = min(max(result.origin.y, bounds.minY), max(bounds.minY, bounds.maxY - rect.height))
        return result
    }
}

/// Yüzen ve kilit ekranı oynatıcısı sabit pencere boyutundadır; "Arayüz metin boyutu" bu üst sınıra kadar uygulanır.
enum NowPlayingSurfaceTextScale {
    static let maxScale: CGFloat = IslandTextSize.large.scale
}
