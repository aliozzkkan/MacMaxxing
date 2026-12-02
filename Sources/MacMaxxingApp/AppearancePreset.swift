import Foundation
import MacMaxxingCore

// MARK: - Değer

/// Bir görünüm setinin tek değeri. Türler uygulamanın `UserDefaults` içinde sakladığı türlerdir.
enum PresetValue: Codable, Equatable, Sendable {
    case bool(Bool)
    case int(Int)
    case double(Double)
    case string(String)

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let value = try? container.decode(Bool.self) { self = .bool(value) }
        else if let value = try? container.decode(Int.self) { self = .int(value) }
        else if let value = try? container.decode(Double.self) { self = .double(value) }
        else if let value = try? container.decode(String.self) { self = .string(value) }
        else { throw DecodingError.dataCorruptedError(in: container, debugDescription: "Desteklenmeyen değer") }
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case .bool(let value): try container.encode(value)
        case .int(let value): try container.encode(value)
        case .double(let value): try container.encode(value)
        case .string(let value): try container.encode(value)
        }
    }

    var anyValue: Any {
        switch self {
        case .bool(let value): return value
        case .int(let value): return value
        case .double(let value): return value
        case .string(let value): return value
        }
    }

    /// Doğrulanmış (tam türde) bir değerden; desteklenmeyen tür nil.
    init?(validated value: Any) {
        switch value {
        case let value as Bool: self = .bool(value)
        case let value as Int: self = .int(value)
        case let value as Double: self = .double(value)
        case let value as String: self = .string(value)
        default: return nil
        }
    }
}

// MARK: - Set

struct AppearancePreset: Identifiable, Equatable, Sendable {
    var id: String
    var name: String
    var isBuiltIn: Bool
    var values: [String: PresetValue]
}

/// Bir setin değiştirebileceği görünüm anahtarları. Yedek içe aktarma izin listesinin
/// (`SettingsTransferService`) alt kümesidir; düzen, widget ve hesap verisi içermez.
enum AppearancePresetKeys {
    static let ordered: [String] = [
        "dashboardOpacity", "detailPanelOpacity", "mediaPlayerOpacity",
        "dashboardBackgroundColor", "dashboardWidgetColor", "dashboardButtonColor", "dashboardBorderColor",
        "dashboardUsesDarkOverlay", "dashboardNotchConnectorStyle", "dashboardNotchConnectorWidth",
        "liquidGlassEnabled", "liquidGlassMaterial", "liquidGlassMorphTransition", "liquidGlassMinimalCards",
        "liquidGlassMediaArtworkTint", "liquidGlassSolidInLowPower", "liquidGlassIslandLayout",
        "liquidGlassPanelTheme", "liquidGlassTint",
        "interfaceTextSize", "widgetHoverEffect", "audioReactiveWaveform"
    ]
    static let allowed = Set(ordered)
}

// MARK: - Doğrulama

enum AppearancePresetValidator {
    static let maximumNameLength = 40
    static let maximumFileBytes = 64 * 1024

    struct Outcome: Equatable {
        var values: [String: PresetValue] = [:]
        var skippedCount = 0
    }

    /// Yalnızca izin listesindeki anahtarlar, uygulamanın sakladığı tam türde ve aralığa sıkıştırılmış
    /// olarak kabul edilir. Geçersiz değerler atlanır ve sayılır.
    @MainActor
    static func sanitize(_ raw: [String: Any]) -> Outcome {
        var outcome = Outcome()
        for (key, value) in raw {
            guard AppearancePresetKeys.allowed.contains(key),
                  let typed = SettingsTransferService.validatedPresetValue(value, forKey: key),
                  let normalized = normalize(typed, forKey: key),
                  let stored = PresetValue(validated: normalized) else {
                outcome.skippedCount += 1
                continue
            }
            outcome.values[key] = stored
        }
        return outcome
    }

    /// Metin değerlerinin bilinen seçeneklerden biri olduğunu denetler; renkleri normalleştirir.
    private static func normalize(_ value: Any, forKey key: String) -> Any? {
        guard let text = value as? String else { return value }
        switch key {
        case "dashboardBackgroundColor", "dashboardWidgetColor", "dashboardButtonColor", "dashboardBorderColor":
            return AppColorValue(rawValue: text)?.rawValue
        case "dashboardNotchConnectorStyle":
            return DashboardNotchConnectorStyle(rawValue: text)?.rawValue
        case "liquidGlassMaterial":
            return LiquidGlassMaterial(rawValue: text)?.rawValue
        case "liquidGlassPanelTheme":
            return LiquidGlassPanelTheme(rawValue: text)?.rawValue
        case "widgetHoverEffect":
            return WidgetHoverEffect(rawValue: text)?.rawValue
        case "interfaceTextSize":
            return IslandTextSize(rawValue: text)?.rawValue
        case "liquidGlassTint":
            let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard trimmed == "neutral" || trimmed == "accent" || AppColorValue(rawValue: trimmed) != nil else { return nil }
            return LiquidGlassTint(storageValue: trimmed).storageValue
        default:
            return text
        }
    }

    /// Kontrol karakterleri atılır, kenar boşlukları kırpılır, uzunluk sınırlanır; boşsa nil.
    static func sanitizedName(_ raw: String) -> String? {
        let cleaned = String(raw.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return nil }
        return String(cleaned.prefix(maximumNameLength))
    }
}

// MARK: - Hazır setler

enum BuiltInAppearancePresets {
    static let defaultID = "builtin.default"
    static let minimalID = "builtin.minimal"
    static let clearGlassID = "builtin.clear-glass"
    static let highContrastID = "builtin.high-contrast"

    /// Uygulamanın fabrika görünümü; "Varsayılan" setinin değerleri.
    @MainActor
    static func factoryValues() -> [String: PresetValue] {
        let settings = AppSettings.default
        let appearance = DashboardAppearance.default
        let glass = appearance.liquidGlass
        return [
            "dashboardOpacity": .double(settings.dashboardOpacity),
            "detailPanelOpacity": .double(settings.detailPanelOpacity),
            "mediaPlayerOpacity": .double(settings.mediaPlayerOpacity),
            "dashboardBackgroundColor": .string(appearance.backgroundColor.rawValue),
            "dashboardWidgetColor": .string(appearance.widgetColor.rawValue),
            "dashboardButtonColor": .string(appearance.buttonColor.rawValue),
            "dashboardBorderColor": .string(appearance.borderColor.rawValue),
            "dashboardUsesDarkOverlay": .bool(appearance.usesDarkOverlay),
            "dashboardNotchConnectorStyle": .string(appearance.notchConnectorStyle.rawValue),
            "dashboardNotchConnectorWidth": .int(appearance.notchConnectorWidthPercentage),
            "liquidGlassEnabled": .bool(glass.isEnabled),
            "liquidGlassMaterial": .string(glass.material.rawValue),
            "liquidGlassMorphTransition": .bool(glass.usesMorphTransition),
            "liquidGlassMinimalCards": .bool(glass.usesMinimalCards),
            "liquidGlassMediaArtworkTint": .bool(glass.usesMediaArtworkTint),
            "liquidGlassSolidInLowPower": .bool(glass.usesSolidInLowPowerMode),
            "liquidGlassIslandLayout": .bool(glass.usesIslandLayout),
            "liquidGlassPanelTheme": .string(glass.panelTheme.rawValue),
            "liquidGlassTint": .string(glass.glassTint.storageValue),
            "interfaceTextSize": .string(IslandTextSize.normal.rawValue),
            "widgetHoverEffect": .string(settings.widgetHoverEffect.rawValue),
            "audioReactiveWaveform": .bool(appearance.notchExtras.audioReactiveWaveform)
        ]
    }

    /// Adlar çağrı anında çevrilir; dil değişince liste güncel kalır.
    @MainActor
    static func all() -> [AppearancePreset] {
        let factory = factoryValues()
        func preset(_ id: String, _ name: String, _ overrides: [String: PresetValue]) -> AppearancePreset {
            AppearancePreset(id: id, name: name, isBuiltIn: true, values: factory.merging(overrides) { _, new in new })
        }
        return [
            preset(defaultID, L10n.tr("Varsayılan"), [:]),
            preset(minimalID, L10n.tr("Minimal"), [
                "liquidGlassMinimalCards": .bool(true),
                "liquidGlassMorphTransition": .bool(false),
                "liquidGlassMediaArtworkTint": .bool(false),
                "liquidGlassTint": .string("neutral"),
                "audioReactiveWaveform": .bool(false)
            ]),
            preset(clearGlassID, L10n.tr("Berrak cam"), [
                "liquidGlassEnabled": .bool(true),
                "liquidGlassMaterial": .string(LiquidGlassMaterial.clear.rawValue),
                "liquidGlassMorphTransition": .bool(true),
                "liquidGlassMinimalCards": .bool(false),
                "liquidGlassMediaArtworkTint": .bool(true)
            ]),
            preset(highContrastID, L10n.tr("Yüksek kontrast"), [
                "dashboardOpacity": .double(1),
                "detailPanelOpacity": .double(1),
                "mediaPlayerOpacity": .double(1),
                "dashboardBackgroundColor": .string("000000"),
                "dashboardWidgetColor": .string("141414"),
                "dashboardButtonColor": .string("FFFFFF"),
                "dashboardBorderColor": .string("FFFFFF"),
                "dashboardUsesDarkOverlay": .bool(true),
                "liquidGlassMaterial": .string(LiquidGlassMaterial.solid.rawValue),
                "liquidGlassMinimalCards": .bool(true),
                "liquidGlassMorphTransition": .bool(false),
                "liquidGlassMediaArtworkTint": .bool(false),
                "liquidGlassTint": .string("neutral"),
                "interfaceTextSize": .string(IslandTextSize.large.rawValue),
                "audioReactiveWaveform": .bool(false)
            ])
        ]
    }
}

// MARK: - Dosya biçimi (.mxpreset)

enum AppearancePresetFile {
    static let format = "MacMaxxingAppearancePreset"
    static let fileExtension = "mxpreset"

    enum FileError: Error, Equatable {
        case tooLarge, notAPreset, noValidValues
    }

    static func encode(_ preset: AppearancePreset) throws -> Data {
        let document: [String: Any] = [
            "format": format, "version": 1, "name": preset.name,
            "values": preset.values.mapValues(\.anyValue)
        ]
        return try JSONSerialization.data(withJSONObject: document, options: [.prettyPrinted, .sortedKeys])
    }

    /// Dosya içeriğini kesin biçimde doğrular. Bilinmeyen anahtarlar sessizce atlanır; hiç geçerli
    /// değer kalmayan dosya reddedilir. Yeni kimlik atanır; dosyadaki kimliğe güvenilmez.
    @MainActor
    static func decode(_ data: Data) throws -> (preset: AppearancePreset, skippedCount: Int) {
        guard data.count <= AppearancePresetValidator.maximumFileBytes else { throw FileError.tooLarge }
        guard let document = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              document["format"] as? String == format,
              (document["version"] as? NSNumber)?.intValue == 1,
              let name = (document["name"] as? String).flatMap(AppearancePresetValidator.sanitizedName),
              let raw = document["values"] as? [String: Any] else { throw FileError.notAPreset }
        let outcome = AppearancePresetValidator.sanitize(raw)
        guard !outcome.values.isEmpty else { throw FileError.noValidValues }
        let preset = AppearancePreset(id: UUID().uuidString, name: name, isBuiltIn: false, values: outcome.values)
        return (preset, outcome.skippedCount)
    }
}

// MARK: - Uygulama

extension Notification.Name {
    /// Görünüm değerleri yazılmadan hemen önce; ayar penceresindeki bekleyen düzenlemeler boşaltılır.
    static let appearanceValuesWillChange = Notification.Name("MacMaxxingAppearanceValuesWillChange")
    /// Görünüm değerleri yazıldıktan sonra; uygulama ayarları yeniden yükleyip tüm yüzeylere uygular.
    static let appearanceValuesDidChange = Notification.Name("MacMaxxingAppearanceValuesDidChange")
}

/// Görünüm anahtarlarını `UserDefaults`'a yazan ve okuyan tek yer. Set uygulama, bağlam profilleri
/// ve geri alma aynı yolu kullanır.
@MainActor
enum AppearanceValues {
    /// Anahtarların şu anki değerleri; kayıtlı olmayan ya da geçersiz anahtar fabrika değerini alır.
    static func current(in defaults: UserDefaults) -> [String: PresetValue] {
        let factory = BuiltInAppearancePresets.factoryValues()
        var result = factory
        for key in AppearancePresetKeys.ordered {
            guard let raw = defaults.object(forKey: key) else { continue }
            let outcome = AppearancePresetValidator.sanitize([key: raw])
            if let value = outcome.values[key] { result[key] = value }
        }
        return result
    }

    /// Yalnızca `keys` kapsamındaki değerlerin ham (kayıtlı) hâli; kayıt yoksa anahtar yok sayılır.
    static func stored(_ keys: some Sequence<String>, in defaults: UserDefaults) -> [String: PresetValue] {
        var result: [String: PresetValue] = [:]
        for key in keys {
            guard let raw = defaults.object(forKey: key),
                  let value = AppearancePresetValidator.sanitize([key: raw]).values[key] else { continue }
            result[key] = value
        }
        return result
    }

    /// Değerleri doğrulayıp yazar. `notify` açıkken ayar penceresi önce boşaltılır, ardından
    /// uygulama ayarları yeniden yükleyip uygular. Yazılan (doğrulanmış) değerleri döndürür.
    @discardableResult
    static func write(
        _ values: [String: PresetValue],
        removing removedKeys: Set<String> = [],
        to defaults: UserDefaults,
        notify: Bool
    ) -> [String: PresetValue] {
        if notify { NotificationCenter.default.post(name: .appearanceValuesWillChange, object: nil) }
        let raw = values.mapValues(\.anyValue)
        let accepted = AppearancePresetValidator.sanitize(raw).values
        for (key, value) in accepted { defaults.set(value.anyValue, forKey: key) }
        for key in removedKeys where AppearancePresetKeys.allowed.contains(key) { defaults.removeObject(forKey: key) }
        if notify { NotificationCenter.default.post(name: .appearanceValuesDidChange, object: nil) }
        return accepted
    }
}

// MARK: - Kullanıcı setleri

@MainActor
final class AppearancePresetStore {
    static let storageKey = "appearanceUserPresets"
    static let maximumUserPresets = 30

    private struct Stored: Codable {
        var id: String
        var name: String
        var values: [String: PresetValue]
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = AppPreferences.shared) {
        self.defaults = defaults
    }

    /// Kayıtlı kullanıcı setleri; her açılışta yeniden doğrulanır, bozuk kayıt atlanır.
    func userPresets() -> [AppearancePreset] {
        guard let data = defaults.data(forKey: Self.storageKey),
              let stored = try? JSONDecoder().decode([Stored].self, from: data) else { return [] }
        var seen = Set<String>()
        return stored.compactMap { item in
            guard seen.insert(item.id).inserted, let name = AppearancePresetValidator.sanitizedName(item.name) else { return nil }
            let values = AppearancePresetValidator.sanitize(item.values.mapValues(\.anyValue)).values
            guard !values.isEmpty else { return nil }
            return AppearancePreset(id: item.id, name: name, isBuiltIn: false, values: values)
        }
        .prefix(Self.maximumUserPresets).map { $0 }
    }

    func allPresets() -> [AppearancePreset] {
        BuiltInAppearancePresets.all() + userPresets()
    }

    func preset(withID id: String) -> AppearancePreset? {
        allPresets().first { $0.id == id }
    }

    @discardableResult
    func saveCurrentAppearance(named name: String) -> AppearancePreset? {
        add(AppearancePreset(
            id: UUID().uuidString, name: name, isBuiltIn: false, values: AppearanceValues.current(in: defaults)
        ))
    }

    @discardableResult
    func add(_ preset: AppearancePreset) -> AppearancePreset? {
        var presets = userPresets()
        guard presets.count < Self.maximumUserPresets,
              let name = AppearancePresetValidator.sanitizedName(preset.name) else { return nil }
        var added = preset
        added.name = name
        added.isBuiltIn = false
        if presets.contains(where: { $0.id == added.id }) { added.id = UUID().uuidString }
        presets.append(added)
        persist(presets)
        return added
    }

    @discardableResult
    func rename(_ id: String, to name: String) -> Bool {
        guard let clean = AppearancePresetValidator.sanitizedName(name) else { return false }
        var presets = userPresets()
        guard let index = presets.firstIndex(where: { $0.id == id }) else { return false }
        presets[index].name = clean
        persist(presets)
        return true
    }

    func delete(_ id: String) {
        persist(userPresets().filter { $0.id != id })
    }

    /// Set değerlerini görünüm anahtarlarına yazar.
    @discardableResult
    func apply(_ preset: AppearancePreset, notify: Bool = true) -> [String: PresetValue] {
        AppearanceValues.write(preset.values, to: defaults, notify: notify)
    }

    /// Setin tüm değerleri şu anki görünümle aynıysa true.
    func isApplied(_ preset: AppearancePreset) -> Bool {
        let current = AppearanceValues.current(in: defaults)
        return preset.values.allSatisfy { current[$0.key] == $0.value }
    }

    private func persist(_ presets: [AppearancePreset]) {
        let stored = presets.map { Stored(id: $0.id, name: $0.name, values: $0.values) }
        if stored.isEmpty {
            defaults.removeObject(forKey: Self.storageKey)
        } else if let data = try? JSONEncoder().encode(stored) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
