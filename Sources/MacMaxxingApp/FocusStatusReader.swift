import Foundation
import Intents
import MacMaxxingCore

/// Odak (Focus) durumu: etkin mi ve, okunabiliyorsa, adı.
struct FocusStatus: Equatable, Sendable {
    let isActive: Bool
    let name: String?

    init(isActive: Bool, name: String? = nil) {
        self.isActive = isActive
        self.name = name
    }
}

/// Odak durumunu en iyi çabayla okur; hiçbir zaman izin istemez ve çökmez.
///
/// 1. `INFocusStatusCenter`: kullanıcı daha önce izin verdiyse "odakta mı" bilgisini verir (ad yok).
/// 2. `~/Library/DoNotDisturb/DB/Assertions.json` + `ModeConfigurations.json`: okunabiliyorsa
///    (macOS bu klasörü Tam Disk Erişimi'ne bağlar) etkin odağı ve adını verir.
///
/// İkisi de çalışmıyorsa `nil` döner; çağıran tarafın satırı yalnızca bildiklerini göstermelidir.
enum FocusStatusReader {
    static func current() -> FocusStatus? {
        current(
            intentsFocus: intentsFocusState,
            readFile: { try? Data(contentsOf: URL(fileURLWithPath: $0)) },
            homeDirectory: NSHomeDirectory()
        )
    }

    /// Test edilebilir çekirdek: kaynaklar dışarıdan verilir.
    /// - Parameter intentsFocus: izin yoksa/okunamıyorsa `nil`, değilse "odakta mı".
    static func current(
        intentsFocus: () -> Bool?,
        readFile: (String) -> Data?,
        homeDirectory: String
    ) -> FocusStatus? {
        let fileStatus = parse(
            assertions: readFile(homeDirectory + "/Library/DoNotDisturb/DB/Assertions.json"),
            configurations: readFile(homeDirectory + "/Library/DoNotDisturb/DB/ModeConfigurations.json")
        )
        if let focused = intentsFocus() {
            guard focused else { return FocusStatus(isActive: false) }
            // Ad yalnızca dosya okunabiliyorsa bilinir.
            return FocusStatus(isActive: true, name: fileStatus?.isActive == true ? fileStatus?.name : nil)
        }
        return fileStatus
    }

    private static func intentsFocusState() -> Bool? {
        let center = INFocusStatusCenter.default
        // `requestAuthorization` asla çağrılmaz: izin yalnızca zaten verilmişse okunur.
        guard center.authorizationStatus == .authorized else { return nil }
        return center.focusStatus.isFocused
    }

    // MARK: Ayrıştırma

    /// `Assertions.json` (etkin odak kayıtları) ve `ModeConfigurations.json` (odak adları) içeriğinden durum.
    /// Etkin kayıt yoksa `isActive == false`; `assertions` okunamıyor/bozuksa `nil`.
    static func parse(assertions: Data?, configurations: Data?) -> FocusStatus? {
        guard let assertions,
              let root = (try? JSONSerialization.jsonObject(with: assertions)) as? [String: Any],
              let entries = root["data"] as? [[String: Any]]
        else { return nil }

        var activeModeID: String?
        var hasRecord = false
        for entry in entries {
            guard let records = entry["storeAssertionRecords"] as? [[String: Any]] else { continue }
            for record in records {
                hasRecord = true
                if activeModeID == nil,
                   let details = record["assertionDetails"] as? [String: Any],
                   let identifier = details["assertionDetailsModeIdentifier"] as? String,
                   !identifier.isEmpty
                {
                    activeModeID = identifier
                }
            }
        }
        guard hasRecord else { return FocusStatus(isActive: false) }
        guard let activeModeID else { return FocusStatus(isActive: true) }
        return FocusStatus(isActive: true, name: modeName(for: activeModeID, configurations: configurations))
    }

    static func modeName(for identifier: String, configurations: Data?) -> String? {
        if let configurations,
           let root = (try? JSONSerialization.jsonObject(with: configurations)) as? [String: Any],
           let entries = root["data"] as? [[String: Any]]
        {
            for entry in entries {
                guard let modes = entry["modeConfigurations"] as? [String: Any],
                      let configuration = modes[identifier] as? [String: Any],
                      let mode = configuration["mode"] as? [String: Any],
                      let name = mode["name"] as? String,
                      !name.trimmingCharacters(in: .whitespaces).isEmpty
                else { continue }
                return name
            }
        }
        return builtInName(for: identifier)
    }

    /// Sistem odaklarının yapılandırmada bulunamadığı durumlar için adları.
    static func builtInName(for identifier: String) -> String? {
        switch identifier {
        case "com.apple.donotdisturb.mode.default": return L10n.tr("Rahatsız Etmeyin")
        case "com.apple.sleep.sleep-mode", "com.apple.focus.sleep": return L10n.tr("Uyku")
        case "com.apple.focus.work": return L10n.tr("Çalışma")
        case "com.apple.focus.personal-time": return L10n.tr("Kişisel")
        case "com.apple.focus.driving": return L10n.tr("Sürüş")
        case "com.apple.focus.reading": return L10n.tr("Okuma")
        case "com.apple.focus.gaming": return L10n.tr("Oyun")
        case "com.apple.focus.mindfulness": return L10n.tr("Farkındalık")
        case "com.apple.focus.fitness": return L10n.tr("Fitness")
        default: return nil
        }
    }
}
