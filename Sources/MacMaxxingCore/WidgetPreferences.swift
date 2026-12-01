import Foundation

public enum WidgetDisplayDensity: String, Codable, CaseIterable, Equatable, Sendable {
    case compact
    case comfortable
    case detailed

    public var title: String {
        switch self {
        case .compact: return L10n.tr("Kompakt")
        case .comfortable: return L10n.tr("Dengeli")
        case .detailed: return L10n.tr("Detaylı")
        }
    }
}

public enum WidgetTextSizing {
    public static let optionKey = "fontSizePercentage"
    public static let defaultPercentage = 100
    public static let allowedPercentageRange = 80...160
    public static let step = 10

    public static func sanitized(_ percentage: Int) -> Int {
        min(max(percentage, allowedPercentageRange.lowerBound), allowedPercentageRange.upperBound)
    }
}

public enum WidgetAppearancePreferences {
    public static let surfaceColorKey = "surfaceColor"
    public static let actionColorKey = "actionColor"
    public static let opacityPercentageKey = "opacityPercentage"
    public static let detailOpacityPercentageKey = "detailOpacityPercentage"
    public static let defaultOpacityPercentage = 100
    public static let allowedOpacityPercentageRange = 0...100
    public static let opacityStep = 5

    public static func surfaceColor(in preferences: WidgetPreferences) -> AppColorValue? {
        preferences.textOptions[surfaceColorKey].flatMap(AppColorValue.init(rawValue:))
    }

    public static func actionColor(in preferences: WidgetPreferences) -> AppColorValue? {
        preferences.textOptions[actionColorKey].flatMap(AppColorValue.init(rawValue:))
    }

    public static func opacityPercentage(in preferences: WidgetPreferences) -> Int {
        let value = preferences.integer(opacityPercentageKey, default: defaultOpacityPercentage)
        return min(max(value, allowedOpacityPercentageRange.lowerBound), allowedOpacityPercentageRange.upperBound)
    }

    public static func detailOpacityPercentage(in preferences: WidgetPreferences) -> Int {
        let value = preferences.integer(detailOpacityPercentageKey, default: defaultOpacityPercentage)
        return min(max(value, allowedOpacityPercentageRange.lowerBound), allowedOpacityPercentageRange.upperBound)
    }

    public static func usesDashboardColors(in preferences: WidgetPreferences) -> Bool {
        surfaceColor(in: preferences) == nil && actionColor(in: preferences) == nil
    }
}

public enum WidgetSizeSelectorStyle: String, Codable, CaseIterable, Equatable, Sendable {
    case studio
    case quickPalette

    public var title: String {
        switch self {
        case .studio: return L10n.tr("Boyut Stüdyosu")
        case .quickPalette: return L10n.tr("Hızlı Palet")
        }
    }
}

public enum WidgetResizePreferences {
    public static let directResizeEnabledKey = "directResizeEnabled"
    public static let sizeSelectorStyleKey = "sizeSelectorStyle"
    public static let defaultDirectResizeEnabled = true
    public static let defaultSizeSelectorStyle = WidgetSizeSelectorStyle.studio

    public static func directResizeEnabled(in preferences: WidgetPreferences) -> Bool {
        preferences.boolean(directResizeEnabledKey, default: defaultDirectResizeEnabled)
    }

    public static func sizeSelectorStyle(in preferences: WidgetPreferences) -> WidgetSizeSelectorStyle {
        WidgetSizeSelectorStyle(
            rawValue: preferences.text(sizeSelectorStyleKey, default: defaultSizeSelectorStyle.rawValue)
        ) ?? defaultSizeSelectorStyle
    }
}

/// Her widget'in kendi ayarlarini tek ve geriye donuk uyumlu bir belgede tutar.
/// Sozluk tabanli secenekler yeni widgetlar eklendiginde AppSettings semasini
/// tekrar degistirmeden yeni ayarlar tanimlamamiza izin verir.
public struct WidgetPreferences: Codable, Equatable, Sendable {
    public var refreshIntervalSeconds: Int
    public var maximumRows: Int
    public var density: WidgetDisplayDensity
    public var booleanOptions: [String: Bool]
    public var integerOptions: [String: Int]
    public var textOptions: [String: String]

    public init(
        refreshIntervalSeconds: Int = 10,
        maximumRows: Int = 6,
        density: WidgetDisplayDensity = .comfortable,
        booleanOptions: [String: Bool] = [:],
        integerOptions: [String: Int] = [:],
        textOptions: [String: String] = [:]
    ) {
        self.refreshIntervalSeconds = min(max(refreshIntervalSeconds, 2), 3_600)
        self.maximumRows = min(max(maximumRows, 1), 100)
        self.density = density
        self.booleanOptions = booleanOptions
        self.integerOptions = integerOptions
        self.textOptions = textOptions
    }

    public func boolean(_ key: String, default defaultValue: Bool) -> Bool {
        booleanOptions[key] ?? defaultValue
    }

    public func integer(_ key: String, default defaultValue: Int) -> Int {
        integerOptions[key] ?? defaultValue
    }

    public func text(_ key: String, default defaultValue: String) -> String {
        textOptions[key] ?? defaultValue
    }

    public var fontSizePercentage: Int {
        WidgetTextSizing.sanitized(
            integer(WidgetTextSizing.optionKey, default: WidgetTextSizing.defaultPercentage)
        )
    }

    /// Only the shared rules apply: package settings carry their own schema.
    public static func sanitized(_ value: WidgetPreferences) -> WidgetPreferences {
        var integerOptions = value.integerOptions.mapValues { min(max($0, -100_000), 100_000) }
        if let fontSizePercentage = integerOptions[WidgetTextSizing.optionKey] {
            integerOptions[WidgetTextSizing.optionKey] = WidgetTextSizing.sanitized(fontSizePercentage)
        }
        if let opacityPercentage = integerOptions[WidgetAppearancePreferences.opacityPercentageKey] {
            integerOptions[WidgetAppearancePreferences.opacityPercentageKey] = min(
                max(opacityPercentage, WidgetAppearancePreferences.allowedOpacityPercentageRange.lowerBound),
                WidgetAppearancePreferences.allowedOpacityPercentageRange.upperBound
            )
        }
        if let detailOpacityPercentage = integerOptions[WidgetAppearancePreferences.detailOpacityPercentageKey] {
            integerOptions[WidgetAppearancePreferences.detailOpacityPercentageKey] = min(
                max(detailOpacityPercentage, WidgetAppearancePreferences.allowedOpacityPercentageRange.lowerBound),
                WidgetAppearancePreferences.allowedOpacityPercentageRange.upperBound
            )
        }

        var textOptions = value.textOptions.mapValues { String($0.prefix(256)) }
        for key in [ProductivityPreferences.awakeApps, ProductivityPreferences.ignoredClipboardApps] {
            if let apps = value.textOptions[key] {
                textOptions[key] = ProductivityPreferences.appIDs(apps).sorted().prefix(50).joined(separator: ",")
            }
        }
        if let hours = integerOptions[ProductivityPreferences.clipboardRetention] {
            integerOptions[ProductivityPreferences.clipboardRetention] = [0, 1, 24, 168].contains(hours) ? hours : 0
        }
        if let minutes = integerOptions[ProductivityPreferences.clipboardAutoClearMinutes] {
            integerOptions[ProductivityPreferences.clipboardAutoClearMinutes] = [0, 1, 5, 15].contains(minutes) ? minutes : 0
        }
        for colorKey in [WidgetAppearancePreferences.surfaceColorKey, WidgetAppearancePreferences.actionColorKey] {
            if let rawValue = textOptions[colorKey] {
                if let color = AppColorValue(rawValue: rawValue) {
                    textOptions[colorKey] = color.rawValue
                } else {
                    textOptions.removeValue(forKey: colorKey)
                }
            }
        }
        if let selectorStyle = textOptions[WidgetResizePreferences.sizeSelectorStyleKey] {
            textOptions[WidgetResizePreferences.sizeSelectorStyleKey] =
                WidgetSizeSelectorStyle(rawValue: selectorStyle)?.rawValue
                ?? WidgetResizePreferences.defaultSizeSelectorStyle.rawValue
        }

        return WidgetPreferences(
            refreshIntervalSeconds: value.refreshIntervalSeconds,
            maximumRows: value.maximumRows,
            density: value.density,
            booleanOptions: value.booleanOptions,
            integerOptions: integerOptions,
            textOptions: textOptions
        )
    }
}
