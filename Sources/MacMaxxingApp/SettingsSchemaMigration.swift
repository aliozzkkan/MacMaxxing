import Foundation
import MacMaxxingCore

/// Tek tamsayılı `settingsSchemaVersion` anahtarı altında toplanan ayar göçleri.
///
/// Eskiden her göç kendi `hasMigrated*` bayrağını taşıyordu. Şimdi sürüm numarası okunur ve yalnızca
/// daha yüksek sürümlü adımlar çalışır. Eski bayraklar geriye uyumluluk için bir kez okunur:
/// bayrağı zaten `true` olan adım (ör. yeni kurulumdaki ilk açılış profili ya da eski sürümde çalışmış
/// göç) yeniden çalıştırılmaz. Bayraklar silinmez; sürüm anahtarı onların yerini alır.
enum SettingsSchemaMigration {
    static let versionKey = "settingsSchemaVersion"

    private struct Step {
        let version: Int
        let legacyFlag: String
        let run: (UserDefaults) -> Void
    }

    /// Sıra ve numaralar değişmez; yeni göç yalnızca sona eklenir.
    private static var steps: [Step] { [
        Step(version: 1, legacyFlag: "hasMigratedDashboardOffsetYToTwo", run: migrateDashboardOffsetY),
        Step(version: 2, legacyFlag: "hasMigratedDetailPanelOpacityToFull", run: migrateDetailPanelOpacity),
        Step(version: 3, legacyFlag: "hasMigratedUnifiedWidgetSurfaceColor", run: migrateWidgetSurfaceColor)
    ] }

    static var latestVersion: Int { steps.last?.version ?? 0 }

    /// Depolanmış sürüm; anahtar yoksa ya da bozuksa 0 (hiç göç çalışmadı).
    static func storedVersion(in defaults: UserDefaults) -> Int {
        max((defaults.object(forKey: versionKey) as? NSNumber)?.intValue ?? 0, 0)
    }

    /// Bekleyen adımları çalıştırır ve sürümü en güncele çeker. Geri alma yoktur: daha yeni bir
    /// uygulamanın yazdığı yüksek sürüm numarası düşürülmez.
    static func migrate(_ defaults: UserDefaults) {
        let current = storedVersion(in: defaults)
        guard current < latestVersion else { return }
        for step in steps where step.version > current {
            if defaults.bool(forKey: step.legacyFlag) { continue }
            step.run(defaults)
        }
        defaults.set(latestVersion, forKey: versionKey)
    }

    // MARK: Adımlar

    private static func migrateDashboardOffsetY(_ defaults: UserDefaults) {
        let stored = defaults.object(forKey: "dashboardOffsetY") as? Int ?? AppSettings.default.dashboardOffsetY
        if stored == 0 { defaults.set(AppSettings.defaultDashboardOffsetY, forKey: "dashboardOffsetY") }
    }

    private static func migrateDetailPanelOpacity(_ defaults: UserDefaults) {
        let stored = defaults.object(forKey: "detailPanelOpacity") as? Double ?? AppSettings.default.detailPanelOpacity
        if abs(stored - 0.82) < 0.000_001 {
            defaults.set(AppSettings.defaultDetailPanelOpacity, forKey: "detailPanelOpacity")
        }
    }

    /// Önceki varsayılan renk kullanıcı tercihi sayılmaz; yeni ortak yüzey Anlık Güç kartının
    /// koyu tonunu temel alır.
    private static func migrateWidgetSurfaceColor(_ defaults: UserDefaults) {
        let stored = defaults.string(forKey: "dashboardWidgetColor")
        if stored == nil || stored?.uppercased() == "1E2021" {
            defaults.set(DashboardAppearance.default.widgetColor.rawValue, forKey: "dashboardWidgetColor")
        }
    }
}
