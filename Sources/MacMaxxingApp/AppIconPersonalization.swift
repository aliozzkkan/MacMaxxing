import AppKit
import CoreImage
import CoreImage.CIFilterBuiltins
import MacMaxxingCore

/// Menü çubuğundaki durum öğesi için seçilebilir SF Symbol'ler (hepsi macOS 14'te vardır).
enum StatusItemSymbol: String, CaseIterable, Equatable, Sendable {
    case bolt
    case sparkle
    case notch
    case gauge
    case grid
    case drop

    static let `default`: StatusItemSymbol = .bolt

    var symbolName: String {
        switch self {
        case .bolt: return "bolt.fill"
        case .sparkle: return "sparkle"
        case .notch: return "rectangle.topthird.inset.filled"
        case .gauge: return "gauge.with.dots.needle.67percent"
        case .grid: return "circle.grid.3x3.fill"
        case .drop: return "drop.fill"
        }
    }

    var title: String {
        switch self {
        case .bolt: return L10n.tr("Şimşek")
        case .sparkle: return L10n.tr("Kıvılcım")
        case .notch: return L10n.tr("Çentik")
        case .gauge: return L10n.tr("Gösterge")
        case .grid: return L10n.tr("Nokta ızgara")
        case .drop: return L10n.tr("Damla")
        }
    }

    func image() -> NSImage? {
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: L10n.tr("Güç"))
        image?.isTemplate = true
        return image
    }
}

/// Uygulama simgesinin renk varyantları: özgün simgenin tonu Core Image ile döndürülür.
enum AppIconVariant: String, CaseIterable, Equatable, Sendable {
    case original
    case green
    case gold
    case red
    case pink
    case purple

    static let `default`: AppIconVariant = .original

    /// `CIHueAdjust` açısı (derece); özgün simgenin mavisinden başlar.
    var hueDegrees: Double {
        switch self {
        case .original: return 0
        case .green: return 75
        case .gold: return 150
        case .red: return 210
        case .pink: return 258
        case .purple: return 300
        }
    }

    var title: String {
        switch self {
        case .original: return L10n.tr("Mavi")
        case .green: return L10n.tr("Yeşil")
        case .gold: return L10n.tr("Altın")
        case .red: return L10n.tr("Kırmızı")
        case .pink: return L10n.tr("Pembe")
        case .purple: return L10n.tr("Mor")
        }
    }
}

/// Menü çubuğu simgesi ve uygulama simgesi rengi tercihi; UserDefaults'ta saklanır, varsayılan kaynak enjekte edilebilir.
struct AppIconPreferences: Equatable, Sendable {
    var statusSymbol: StatusItemSymbol = .default
    var appIcon: AppIconVariant = .default

    enum Key {
        static let statusSymbol = "statusItemSymbol"
        static let appIcon = "appIconVariant"
    }

    static func load(from defaults: UserDefaults = .standard) -> AppIconPreferences {
        AppIconPreferences(
            statusSymbol: defaults.string(forKey: Key.statusSymbol).flatMap(StatusItemSymbol.init(rawValue:)) ?? .default,
            appIcon: defaults.string(forKey: Key.appIcon).flatMap(AppIconVariant.init(rawValue:)) ?? .default
        )
    }

    func save(to defaults: UserDefaults = .standard) {
        if defaults.string(forKey: Key.statusSymbol) != statusSymbol.rawValue {
            defaults.set(statusSymbol.rawValue, forKey: Key.statusSymbol)
        }
        if defaults.string(forKey: Key.appIcon) != appIcon.rawValue {
            defaults.set(appIcon.rawValue, forKey: Key.appIcon)
        }
    }
}

/// Paketlenmiş simgeden renk varyantları üretir. Uygulama paketi diskte değiştirilmez
/// (imza bozulmasın); yalnızca çalışma anında `NSApp.applicationIconImage` değişir.
enum AppIconFactory {
    private static let context = CIContext(options: [.useSoftwareRenderer: false])

    /// Paketteki özgün simge (PNG, yoksa uygulama simgesi).
    @MainActor
    static var bundledSource: NSImage? {
        if let url = Bundle.main.url(forResource: "MacMaxxingIcon", withExtension: "png"),
           let image = NSImage(contentsOf: url) {
            return image
        }
        return originalApplicationIcon
    }

    /// İlk değişiklikten önce yakalanan özgün simge; varyant "özgün" iken geri yüklenir.
    @MainActor
    static var originalApplicationIcon: NSImage? = NSApp?.applicationIconImage

    static func image(from source: NSImage, variant: AppIconVariant) -> NSImage? {
        guard variant != .original else { return source }
        guard let cgSource = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let input = CIImage(cgImage: cgSource)
        let filter = CIFilter.hueAdjust()
        filter.inputImage = input
        filter.angle = Float(variant.hueDegrees * .pi / 180)
        guard let output = filter.outputImage,
              let rendered = context.createCGImage(output, from: input.extent) else { return nil }
        return NSImage(cgImage: rendered, size: source.size)
    }

    static func allVariants(from source: NSImage) -> [AppIconVariant: NSImage] {
        var result: [AppIconVariant: NSImage] = [:]
        for variant in AppIconVariant.allCases {
            if let image = image(from: source, variant: variant) { result[variant] = image }
        }
        return result
    }
}

extension Notification.Name {
    static let appIconPreferencesChanged = Notification.Name("MacMaxxing.appIconPreferencesChanged")
}

/// Tercihleri uygulayan ve değişiklikte menü çubuğu öğesini ile uygulama simgesini hemen güncelleyen köprü.
@MainActor
final class AppIconPersonalization {
    static let shared = AppIconPersonalization()

    private(set) var preferences: AppIconPreferences
    private let defaults: UserDefaults
    private weak var statusItem: NSStatusItem?
    private var observer: NSObjectProtocol?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.preferences = AppIconPreferences.load(from: defaults)
    }

    /// Açılışta bir kez çağrılır: durum öğesini bağlar, simgeleri uygular ve değişiklikleri dinler.
    func attach(statusItem: NSStatusItem) {
        self.statusItem = statusItem
        _ = AppIconFactory.originalApplicationIcon
        apply()
        guard observer == nil else { return }
        observer = NotificationCenter.default.addObserver(
            forName: .appIconPreferencesChanged, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.apply() }
        }
    }

    func update(_ change: (inout AppIconPreferences) -> Void) {
        var next = preferences
        change(&next)
        guard next != preferences else { return }
        preferences = next
        next.save(to: defaults)
        apply()
    }

    func reset() {
        update { $0 = AppIconPreferences() }
    }

    private func apply() {
        if let button = statusItem?.button, let image = preferences.statusSymbol.image() {
            button.image = image
        }
        applyApplicationIcon()
    }

    private var variantCache: [AppIconVariant: NSImage] = [:]

    private func applyApplicationIcon() {
        guard let source = AppIconFactory.bundledSource else { return }
        let variant = preferences.appIcon
        if variant == .original {
            if let original = AppIconFactory.originalApplicationIcon { NSApp.applicationIconImage = original }
            return
        }
        if variantCache[variant] == nil {
            variantCache[variant] = AppIconFactory.image(from: source, variant: variant)
        }
        if let image = variantCache[variant] { NSApp.applicationIconImage = image }
    }

    /// Ayarlardaki önizleme küçük resimleri.
    func previewImage(for variant: AppIconVariant) -> NSImage? {
        guard let source = AppIconFactory.bundledSource else { return nil }
        if variantCache[variant] == nil { variantCache[variant] = AppIconFactory.image(from: source, variant: variant) }
        return variantCache[variant]
    }
}
