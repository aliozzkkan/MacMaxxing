import Combine
import MacMaxxingCore
import SwiftUI

/// Adanın vurgu rengi: Sistem (varsayılan) / albüm kapağından / özel. Ada ve now-playing yüzeyleri
/// `Color.accentColor` yerine bu rengi kullanır; kart yüzeyi rengi buradan tonlanmaz.
enum IslandAccent {
    /// Saf eşleme. Kapaktan türetilen renk yoksa (çalan parça ya da kapak yok) sistem rengine düşer.
    static func resolve(
        source: IslandAccentSource, custom: AppColorValue, artwork: Color?, system: Color = .accentColor
    ) -> Color {
        switch source {
        case .system: return system
        case .artwork: return artwork ?? system
        case .custom: return custom.swiftUIColor
        }
    }

    static func resolve(_ customization: IslandCustomization, artwork: Color?) -> Color {
        resolve(source: customization.accentSource, custom: customization.customAccent, artwork: artwork)
    }

    /// Ortam taşımayan yüzeyler (canlı aktivite hapı, kayan oynatıcı) için: kullanıcı Sistem dışında bir
    /// kaynak seçtiyse o rengi, yoksa `nil` (yüzey kendi varsayılan rengini korur).
    @MainActor
    static func override(artwork: Color? = IslandArtworkAccentObserver.shared.accent) -> Color? {
        let customization = IslandCustomizationRuntime.current
        switch customization.accentSource {
        case .system: return nil
        case .artwork: return artwork
        case .custom: return customization.customAccent.swiftUIColor
        }
    }
}

/// Çalan parçanın kapak rengini (zaten önbellekli `IslandModel.accent`) yalnızca değişince yayımlar;
/// ada kökü her model değişiminde yeniden çizilmez.
@MainActor
final class IslandArtworkAccentObserver: ObservableObject {
    static let shared = IslandArtworkAccentObserver()

    @Published private(set) var accent: Color?
    private var cancellable: AnyCancellable?

    private init() {
        accent = IslandModel.shared.accent
        cancellable = IslandModel.shared.$accent.removeDuplicates().sink { [weak self] value in
            MainActor.assumeIsolated { self?.accent = value }
        }
    }
}

private struct IslandAccentKey: EnvironmentKey {
    static let defaultValue = Color.accentColor
}

extension EnvironmentValues {
    /// Ada yüzeylerinin vurgu rengi (Sistem / albüm kapağı / özel).
    var islandAccent: Color {
        get { self[IslandAccentKey.self] }
        set { self[IslandAccentKey.self] = newValue }
    }
}

/// Ada köküne vurgu rengini yazar; tercih ya da kapak değişince canlı güncellenir.
struct IslandAccentProvider: ViewModifier {
    @ObservedObject private var customization = IslandCustomizationModel.shared
    @ObservedObject private var artwork = IslandArtworkAccentObserver.shared

    func body(content: Content) -> some View {
        let accent = IslandAccent.resolve(customization.value, artwork: artwork.accent)
        content
            .environment(\.islandAccent, accent)
            .environment(\.islandCustomization, customization.value)
    }
}

private struct IslandDisplayGlassMaterialKey: EnvironmentKey {
    static let defaultValue: LiquidGlassMaterial? = nil
}

extension EnvironmentValues {
    /// Panelin bulunduğu ekran için seçilmiş cam türü (`nil` = genel ayar).
    var islandDisplayGlassMaterial: LiquidGlassMaterial? {
        get { self[IslandDisplayGlassMaterialKey.self] }
        set { self[IslandDisplayGlassMaterialKey.self] = newValue }
    }
}

private struct IslandCustomizationKey: EnvironmentKey {
    static let defaultValue = IslandCustomization.default
}

extension EnvironmentValues {
    var islandCustomization: IslandCustomization {
        get { self[IslandCustomizationKey.self] }
        set { self[IslandCustomizationKey.self] = newValue }
    }
}
