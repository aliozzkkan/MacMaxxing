import AppKit

/// Dokunsal geri bildirim ve ince arayüz sesleri. Tüm `NSHapticFeedbackManager` çağrıları buradan geçer;
/// "Dokunsal geri bildirim", "Arayüz sesleri" ve "Sessiz kip" ayarları tek yerde uygulanır.
@MainActor
enum IslandFeedback {
    enum Cue: Equatable {
        case islandOpen, shelfDrop, timerEnd

        /// Sistem sesi adı; hepsi macOS'un kendi kısa ve hafif sesleridir.
        var soundName: String {
            switch self {
            case .islandOpen: return "Pop"
            case .shelfDrop: return "Tink"
            case .timerEnd: return "Glass"
            }
        }
    }

    /// Saf karar: ayar bu geri bildirime izin veriyor mu?
    static func allowsHaptic(_ customization: IslandCustomization) -> Bool { customization.hapticsActive }
    static func allowsSound(_ customization: IslandCustomization) -> Bool { customization.soundsActive }

    static func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern = .alignment) {
        guard allowsHaptic(IslandCustomizationRuntime.current) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    /// Son çalan ses; hızlı arka arkaya olaylarda üst üste binmesin.
    private static var lastPlayed: (cue: Cue, at: Date)?

    static func play(_ cue: Cue) {
        guard allowsSound(IslandCustomizationRuntime.current) else { return }
        let now = Date()
        if let lastPlayed, lastPlayed.cue == cue, now.timeIntervalSince(lastPlayed.at) < 0.4 { return }
        lastPlayed = (cue, now)
        guard let sound = NSSound(named: NSSound.Name(cue.soundName)) else { return }
        sound.volume = 0.5
        sound.play()
    }
}
