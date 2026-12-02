import AppKit
import Foundation
import MacMaxxingCore

extension Notification.Name {
    /// Posted after a settings backup was written to the defaults.
    static let macMaxxingSettingsDidImport = Notification.Name("MacMaxxingSettingsDidImport")
}

/// Transfers appearance and widget layout without exporting account credentials or history.
/// Package widget preferences and per-instance settings are included (plan decision 10): no
/// package setting holds a secret, and package preferences are scrubbed like built-in content.
@MainActor
enum SettingsTransferService {
    private static let keys: Set<String> = [
        "refreshIntervalSeconds", "showsTopBarHandle", "keepsMediaPlayerVisible",
        "topCapsuleOffsetX", "topCapsuleOffsetY", "topCapsuleSizePercentage", "topCapsuleWidthAdjustment",
        "mediaPlayerOpacity", "theme", "dashboardOpacity", "detailPanelOpacity",
        "dashboardOffsetX", "dashboardOffsetY", "dashboardOpeningAnimation", "notchHiderEnabled",
        "dashboardBackgroundColor", "dashboardWidgetColor", "dashboardButtonColor", "dashboardBorderColor",
        "dashboardUsesDarkOverlay", "dashboardNotchConnectorStyle", "dashboardNotchConnectorWidth", "visibleWidgets", "widgetSizes", "widgetPlacements", "canvasSize",
        "dashboardTemplateID", "dashboardPages", "dashboardPagesV2", "activeDashboardPageID", "dashboardPageTransitionAxis",
        "capsuleMetric", "widgetHoverEffect", "hoverOpenDelayMilliseconds", "hoverCloseDelayMilliseconds",
        "browserMediaControlsEnabled", "screenshotShelfEnabled", "screenshotShelfReplacesSystemThumbnail",
        "liquidGlassEnabled", "liquidGlassMaterial", "liquidGlassMorphTransition", "liquidGlassMinimalCards",
        "liquidGlassMediaArtworkTint", "liquidGlassSolidInLowPower", "liquidGlassIslandLayout",
        "liquidGlassPanelTheme", "liquidGlassTint", "islandHomeLayout",
        "liveActivitiesEnabled", "enabledLiveActivities", "disabledLiveActivities",
        "systemHUDEnabled", "floatingPlayerEnabled", "lockScreenPlayerEnabled", "lockScreenWidgets",
        "audioReactiveWaveform", "interfaceTextSize",
        // MARK: Profiller ve setler
        "appearanceUserPresets", "contextProfilesEnabled", "contextProfileRules",
        "islandHideInFullscreen", "islandHideApps",
        packagePreferencesKey, packageSettingsKey
    ]
    private static let packagePreferencesKey = "packageWidgetPreferences"
    private static let packageSettingsKey = "packageWidgetSettings"
    private static let safeTextKeys = PackageMigrationTable.exportableTextPreferenceKeys

    private static func transferable(_ key: String) -> Bool {
        keys.contains(key) || IslandCustomization.transferRules[key] != nil || key.hasPrefix("widget.preference.")
            && (key.hasSuffix(".size") || key.hasSuffix(".placement") || key.hasSuffix(".content"))
    }

    private static func scrubContent(_ raw: Data, existing: Data? = nil) -> Data? {
        guard var value = try? JSONDecoder().decode(WidgetPreferences.self, from: raw) else { return nil }
        let incomingText = value.textOptions.filter { safeTextKeys.contains($0.key) }
        if let existing, let original = try? JSONDecoder().decode(WidgetPreferences.self, from: existing) {
            value.textOptions = original.textOptions.merging(incomingText) { _, new in new }
        } else {
            value.textOptions = incomingText
        }
        return try? JSONEncoder().encode(value)
    }

    /// Package preferences (`[storedValue: WidgetPreferences]`) scrubbed per entry like
    /// built-in content (`scrubContent`); nil when the data is not readable.
    private static func scrubPackagePreferences(_ raw: Data, existing: Data? = nil) -> Data? {
        let decoder = JSONDecoder()
        guard let incoming = try? decoder.decode([String: WidgetPreferences].self, from: raw) else { return nil }
        let original = existing.flatMap { try? decoder.decode([String: WidgetPreferences].self, from: $0) } ?? [:]
        var result: [String: WidgetPreferences] = [:]
        for (key, preference) in incoming {
            var value = preference
            let incomingText = value.textOptions.filter { safeTextKeys.contains($0.key) }
            value.textOptions = (original[key]?.textOptions ?? [:]).merging(incomingText) { _, new in new }
            result[key] = value
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(result)
    }

    /// Package settings minus the values copied from free-text preferences (`.text`/`.appList`
    /// mappings outside `safeTextKeys`); nil when the data is not readable.
    static func scrubPackageSettings(
        _ raw: Data,
        privateKeys: Set<String> = PackageMigrationTable.nonExportableSettingKeys()
    ) -> Data? {
        guard var settings = try? JSONDecoder().decode([String: [String: JSONValue]].self, from: raw) else { return nil }
        for (instance, values) in settings {
            settings[instance] = values.filter { !privateKeys.contains($0.key) }
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try? encoder.encode(settings)
    }

    static func safeExportValues(from defaults: UserDefaults) -> [String: Any] {
        var values: [String: Any] = [:]
        for (key, raw) in defaults.dictionaryRepresentation() where transferable(key) {
            if key.hasSuffix(".content"), let data = raw as? Data {
                values[key] = scrubContent(data)
            } else if key == packagePreferencesKey, let data = raw as? Data {
                values[key] = scrubPackagePreferences(data)
            } else if key == packageSettingsKey, let data = raw as? Data {
                values[key] = scrubPackageSettings(data)
            } else { values[key] = raw }
        }
        return values
    }

    struct ImportResult {
        var accepted: [String: Any] = [:]
        /// Existing keys the import must delete so the imported values take effect.
        var removedKeys: Set<String> = []
        var skippedCount = 0
    }

    private static let legacyLayoutKeys = ["dashboardPages", "visibleWidgets", "widgetSizes", "widgetPlacements"]

    private enum ValueRule {
        case bool
        case int(ClosedRange<Int>)
        case double(ClosedRange<Double>)
        case string
        case stringArray
        case stringDictionary
        case data
    }

    private static let rules: [String: ValueRule] = [
        "refreshIntervalSeconds": .int(1...86_400),
        "showsTopBarHandle": .bool, "keepsMediaPlayerVisible": .bool,
        "topCapsuleOffsetX": .int(-5_000...5_000), "topCapsuleOffsetY": .int(-5_000...5_000),
        "topCapsuleSizePercentage": .int(1...1_000), "topCapsuleWidthAdjustment": .int(-5_000...5_000),
        "mediaPlayerOpacity": .double(0...1), "theme": .string,
        "dashboardOpacity": .double(0...1), "detailPanelOpacity": .double(0...1),
        "dashboardOffsetX": .int(-5_000...5_000), "dashboardOffsetY": .int(-5_000...5_000),
        "dashboardOpeningAnimation": .string, "notchHiderEnabled": .bool,
        "dashboardBackgroundColor": .string, "dashboardWidgetColor": .string,
        "dashboardButtonColor": .string, "dashboardBorderColor": .string,
        "dashboardUsesDarkOverlay": .bool, "visibleWidgets": .stringArray,
        "dashboardNotchConnectorStyle": .string,
        "dashboardNotchConnectorWidth": .int(DashboardAppearance.notchConnectorWidthRange),
        "widgetSizes": .stringDictionary, "widgetPlacements": .stringDictionary, "canvasSize": .string,
        "dashboardTemplateID": .string, "dashboardPages": .data, "dashboardPagesV2": .data, "activeDashboardPageID": .string,
        "dashboardPageTransitionAxis": .string, "capsuleMetric": .string, "widgetHoverEffect": .string,
        "hoverOpenDelayMilliseconds": .int(0...60_000), "hoverCloseDelayMilliseconds": .int(0...60_000),
        "browserMediaControlsEnabled": .bool, "screenshotShelfEnabled": .bool,
        "screenshotShelfReplacesSystemThumbnail": .bool,
        "liquidGlassEnabled": .bool, "liquidGlassMaterial": .string, "liquidGlassMorphTransition": .bool,
        "liquidGlassMinimalCards": .bool, "liquidGlassMediaArtworkTint": .bool,
        "liquidGlassSolidInLowPower": .bool, "liquidGlassIslandLayout": .bool,
        "liquidGlassPanelTheme": .string, "liquidGlassTint": .string, "islandHomeLayout": .data,
        "liveActivitiesEnabled": .bool, "enabledLiveActivities": .stringArray,
        "disabledLiveActivities": .stringArray, "systemHUDEnabled": .bool,
        "floatingPlayerEnabled": .bool, "lockScreenPlayerEnabled": .bool,
        "lockScreenWidgets": .stringArray, "audioReactiveWaveform": .bool,
        "interfaceTextSize": .string,
        "appearanceUserPresets": .data, "contextProfilesEnabled": .bool, "contextProfileRules": .data,
        "islandHideInFullscreen": .bool, "islandHideApps": .stringArray,
        packagePreferencesKey: .data, packageSettingsKey: .data
    ]

    private static func rule(for rule: IslandCustomization.TransferRule) -> ValueRule {
        switch rule {
        case .bool: return .bool
        case .string: return .string
        case .double(let range): return .double(range)
        }
    }

    private static func isBoolean(_ number: NSNumber) -> Bool {
        CFGetTypeID(number) == CFBooleanGetTypeID()
    }

    /// Returns the value in the exact type the app stores, or nil when it is not acceptable.
    private static func validated(_ raw: Any, rule: ValueRule) -> Any? {
        switch rule {
        case .bool:
            guard let number = raw as? NSNumber, isBoolean(number) else { return nil }
            return number.boolValue
        case .int(let range):
            guard let number = raw as? NSNumber, !isBoolean(number) else { return nil }
            let double = number.doubleValue
            guard double.isFinite, double == double.rounded(), double >= Double(range.lowerBound),
                  double <= Double(range.upperBound) else { return nil }
            return Int(double)
        case .double(let range):
            guard let number = raw as? NSNumber, !isBoolean(number) else { return nil }
            let double = number.doubleValue
            guard double.isFinite, range.contains(double) else { return nil }
            return double
        case .string:
            guard let text = raw as? String, text.utf8.count <= 4_096 else { return nil }
            return text
        case .stringArray:
            guard let array = raw as? [Any], array.count <= 512 else { return nil }
            let strings = array.compactMap { $0 as? String }
            return strings.count == array.count && strings.allSatisfy({ $0.utf8.count <= 256 }) ? strings : nil
        case .stringDictionary:
            guard let dictionary = raw as? [String: Any], dictionary.count <= 512 else { return nil }
            let strings = dictionary.compactMapValues { $0 as? String }
            return strings.count == dictionary.count ? strings : nil
        case .data:
            guard let data = raw as? Data, data.count <= 1_000_000 else { return nil }
            return data
        }
    }

    /// Görünüm seti değeri: izin listesindeki bir anahtar için uygulamanın sakladığı tam türde değer.
    /// Yedek içe aktarmanın aksine sayılar reddedilmez, aralığa sıkıştırılır; türü yanlış olan nil döner.
    static func validatedPresetValue(_ raw: Any, forKey key: String) -> Any? {
        guard transferable(key), let rule = rules[key] else { return nil }
        guard let number = raw as? NSNumber, !isBoolean(number), number.doubleValue.isFinite else {
            return validated(raw, rule: rule)
        }
        switch rule {
        case .int(let range):
            let clamped = min(max(number.doubleValue.rounded(), Double(range.lowerBound)), Double(range.upperBound))
            return Int(clamped)
        case .double(let range):
            return min(max(number.doubleValue, range.lowerBound), range.upperBound)
        default:
            return validated(raw, rule: rule)
        }
    }

    /// Filters an imported document down to well-typed, allowlisted values.
    /// Unknown keys are ignored silently; malformed values for known keys are counted.
    static func validatedImport(_ values: [String: Any], existing defaults: UserDefaults) -> ImportResult {
        var result = ImportResult()
        for (key, raw) in values where transferable(key) {
            if key.hasSuffix(".content") {
                guard let content = raw as? Data, content.count <= 1_000_000,
                      let scrubbed = scrubContent(content, existing: defaults.data(forKey: key)) else {
                    result.skippedCount += 1; continue
                }
                result.accepted[key] = scrubbed
            } else if key == packagePreferencesKey {
                guard let data = raw as? Data, data.count <= 1_000_000,
                      let scrubbed = scrubPackagePreferences(data, existing: defaults.data(forKey: key)) else {
                    result.skippedCount += 1; continue
                }
                result.accepted[key] = scrubbed
            } else if key == packageSettingsKey {
                guard let data = raw as? Data, data.count <= 1_000_000,
                      (try? JSONDecoder().decode([String: [String: JSONValue]].self, from: data)) != nil else {
                    result.skippedCount += 1; continue
                }
                result.accepted[key] = data
            } else if key.hasPrefix("widget.preference.") {
                guard let text = raw as? String, text.utf8.count <= 256 else { result.skippedCount += 1; continue }
                result.accepted[key] = text
            } else if let rule = rules[key], let value = validated(raw, rule: rule) {
                result.accepted[key] = value
            } else if let rule = IslandCustomization.transferRules[key].map(Self.rule(for:)), let value = validated(raw, rule: rule) {
                result.accepted[key] = value
            } else {
                result.skippedCount += 1
            }
        }
        // A backup from a version before package widgets only has the legacy pages. The saved
        // full layout is kept: on load it no longer matches the imported legacy pages, so those
        // win for built-ins and pages while the packages placed on a page the backup also has
        // stay (ledger T6). `PackageMigrationRunner` then migrates the imported built-ins.
        // Without readable legacy pages the saved full layout would override the import, so it goes.
        let importsReadablePages = (result.accepted["dashboardPages"] as? Data)
            .flatMap { try? JSONDecoder().decode([DashboardPage].self, from: $0) } != nil
        if result.accepted["dashboardPagesV2"] == nil, !importsReadablePages,
           legacyLayoutKeys.contains(where: { result.accepted[$0] != nil }) {
            result.removedKeys.insert("dashboardPagesV2")
        }
        return result
    }

    private static func appLists(in content: Data?) -> [String: String] {
        guard let content, let value = try? JSONDecoder().decode(WidgetPreferences.self, from: content) else { return [:] }
        return value.textOptions.filter {
            $0.key == ProductivityPreferences.awakeApps || $0.key == ProductivityPreferences.ignoredClipboardApps
        }
    }

    /// True when applying the accepted values would change the awake or clipboard-ignored app lists.
    static func changesAppLists(_ accepted: [String: Any], in defaults: UserDefaults) -> Bool {
        for (key, raw) in accepted where key.hasSuffix(".content") {
            guard let incoming = raw as? Data else { continue }
            let current = appLists(in: defaults.data(forKey: key))
            let proposed = appLists(in: incoming)
            for listKey in [ProductivityPreferences.awakeApps, ProductivityPreferences.ignoredClipboardApps]
            where (current[listKey] ?? "") != (proposed[listKey] ?? "") { return true }
        }
        return false
    }

    @discardableResult
    static func applyImportedValues(_ values: [String: Any], to defaults: UserDefaults) -> ImportResult {
        let result = validatedImport(values, existing: defaults)
        apply(result, to: defaults)
        return result
    }

    private static func apply(_ result: ImportResult, to defaults: UserDefaults) {
        for (key, value) in result.accepted { defaults.set(value, forKey: key) }
        for key in result.removedKeys { defaults.removeObject(forKey: key) }
    }

    static func exportSettings() {
        let values = safeExportValues(from: AppPreferences.shared)
        let document: [String: Any] = ["format": "MacMaxxingSettings", "version": 1, "values": values]
        guard let data = try? PropertyListSerialization.data(fromPropertyList: document, format: .xml, options: 0) else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "MacMaxxing-Ayarlar.plist"
        guard AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) }
        catch { showError(error.localizedDescription) }
    }

    static func importSettings() -> Bool {
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        guard AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK, let url = panel.url else { return false }
        do {
            let data = try BoundedFileReader.read(url, maximumBytes: 2_000_000)
            guard data.count <= 2_000_000,
                  let document = try PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
                  document["format"] as? String == "MacMaxxingSettings",
                  document["version"] as? Int == 1,
                  let values = document["values"] as? [String: Any] else {
                showError(L10n.tr("Bu dosya geçerli bir MacMaxxing ayar yedeği değil.")); return false
            }
            let result = validatedImport(values, existing: AppPreferences.shared)
            if changesAppLists(result.accepted, in: AppPreferences.shared), !confirmAppListChange() { return false }
            apply(result, to: AppPreferences.shared)
            if result.skippedCount > 0 { showSkippedNotice(result.skippedCount) }
            // An old backup's built-ins go through the same package migration as at launch.
            NotificationCenter.default.post(name: .macMaxxingSettingsDidImport, object: nil)
            return true
        } catch {
            showError(error.localizedDescription)
            return false
        }
    }

    private static func confirmAppListChange() -> Bool {
        let alert = AppThemedAlert()
        alert.messageText = L10n.tr("Uygulama listeleri değiştirilsin mi?")
        alert.informativeText = L10n.tr("Bu yedek, uyanık tutma veya panoya kaydetme dışı bırakma uygulama listelerini değiştiriyor. Yalnızca güvendiğin bir yedekse devam et.")
        alert.addButton(withTitle: L10n.tr("İçe aktar"))
        alert.addButton(withTitle: L10n.tr("Vazgeç"))
        return alert.runModal() == .alertFirstButtonReturn
    }

    private static func showSkippedNotice(_ count: Int) {
        let alert = AppThemedAlert()
        alert.messageText = L10n.tr("Bazı ayarlar atlandı")
        alert.informativeText = L10n.tr("\(count: count) geçersiz ayar değeri içe aktarılmadı.")
        alert.runModal()
    }

    private static func showError(_ message: String) {
        let alert = AppThemedAlert()
        alert.messageText = L10n.tr("Ayarlar aktarılamadı")
        alert.informativeText = message
        alert.runModal()
    }
}
