import Foundation

public enum DashboardPageTransitionAxis: String, CaseIterable, Codable, Equatable, Sendable {
    case horizontal
    case vertical

    public var title: String {
        switch self {
        case .horizontal: return L10n.tr("Sağdan sola")
        case .vertical: return L10n.tr("Yukarıdan aşağıya")
        }
    }
}

public struct DashboardPage: Codable, Equatable, Identifiable, Sendable {
    public enum NameKind: Codable, Equatable, Sendable {
        case custom
        case home
        case numbered(Int)
    }
    public var nameKind: NameKind
    public var displayName: String {
        switch nameKind {
        case .custom: return name
        case .home: return L10n.tr("Ana Sayfa")
        case .numbered(let number): return L10n.tr("Sayfa \(number)")
        }
    }
    public let id: UUID
    public var name: String
    public var visibleWidgets: [DashboardWidgetID]
    public var widgetSizes: [DashboardWidgetID: AppWidgetSize]
    public var widgetPlacements: [DashboardWidgetID: AppWidgetPlacement]
    public var canvasSize: WidgetCanvasSize
    public var dashboardTemplateID: String?

    public init(
        id: UUID = UUID(),
        name: String,
        nameKind: NameKind = .custom,
        visibleWidgets: [DashboardWidgetID],
        widgetSizes: [DashboardWidgetID: AppWidgetSize],
        widgetPlacements: [DashboardWidgetID: AppWidgetPlacement],
        canvasSize: WidgetCanvasSize,
        dashboardTemplateID: String? = nil
    ) {
        self.id = id
        self.name = name
        self.nameKind = nameKind
        self.visibleWidgets = visibleWidgets
        self.widgetSizes = widgetSizes
        self.widgetPlacements = widgetPlacements
        self.canvasSize = canvasSize
        self.dashboardTemplateID = dashboardTemplateID
    }

    private enum CodingKeys: String, CodingKey {
        case id, name, nameKind, visibleWidgets, widgetSizes, widgetPlacements, canvasSize, dashboardTemplateID
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(UUID.self, forKey: .id)
        name = try values.decode(String.self, forKey: .name)
        // Ids are read as plain strings so an id this version does not know
        // (a removed widget, a newer package) is dropped instead of failing the page.
        visibleWidgets = try values.decode([String].self, forKey: .visibleWidgets)
            .compactMap(DashboardWidgetID.init(storedValue:))
        widgetSizes = try Self.decodeWidgetDictionary(AppWidgetSize.self, from: values, forKey: .widgetSizes)
        widgetPlacements = try Self.decodeWidgetDictionary(AppWidgetPlacement.self, from: values, forKey: .widgetPlacements)
        canvasSize = try values.decode(WidgetCanvasSize.self, forKey: .canvasSize)
        dashboardTemplateID = try values.decodeIfPresent(String.self, forKey: .dashboardTemplateID)
        nameKind = try values.decodeIfPresent(NameKind.self, forKey: .nameKind)
            ?? Self.legacyNameKind(id: id, name: name)
    }

    /// Writes the current format: widget dictionaries become JSON objects keyed
    /// by `DashboardWidgetID.storedValue` (`"package:app.x"`).
    public func encode(to encoder: Encoder) throws {
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(id, forKey: .id)
        try values.encode(name, forKey: .name)
        try values.encode(nameKind, forKey: .nameKind)
        try values.encode(visibleWidgets.map(\.storedValue), forKey: .visibleWidgets)
        try values.encode(Self.storedDictionary(widgetSizes), forKey: .widgetSizes)
        try values.encode(Self.storedDictionary(widgetPlacements), forKey: .widgetPlacements)
        try values.encode(canvasSize, forKey: .canvasSize)
        try values.encodeIfPresent(dashboardTemplateID, forKey: .dashboardTemplateID)
    }

    /// The page as versions before downloadable widgets understand it: only
    /// built-in widgets, raw-value keyed dictionaries in Swift's synthesized
    /// key/value array form. Package widgets are left out so an older app reads
    /// a valid layout, except packages that replaced a built-in: those are written
    /// as that built-in (`LegacyPackageMapping`).
    public var legacyBuiltInRepresentation: some Encodable & Sendable {
        LegacyDashboardPage(
            id: id,
            name: name,
            nameKind: nameKind,
            visibleWidgets: LegacyPackageMapping.legacyWidgets(visibleWidgets),
            widgetSizes: LegacyPackageMapping.legacyDictionary(widgetSizes),
            widgetPlacements: LegacyPackageMapping.legacyDictionary(widgetPlacements),
            canvasSize: canvasSize,
            dashboardTemplateID: dashboardTemplateID
        )
    }

    private static func storedDictionary<Value>(_ dictionary: [DashboardWidgetID: Value]) -> [String: Value] {
        Dictionary(uniqueKeysWithValues: dictionary.map { ($0.key.storedValue, $0.value) })
    }

    /// Accepts both the current JSON-object form and the legacy key/value array
    /// form (`["calendar", {...}, ...]`), dropping keys that are not valid ids.
    private static func decodeWidgetDictionary<Value: Decodable>(
        _ valueType: Value.Type,
        from values: KeyedDecodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws -> [DashboardWidgetID: Value] {
        var result: [DashboardWidgetID: Value] = [:]
        if let keyed = try? values.decode([String: Value].self, forKey: key) {
            for (storedValue, value) in keyed {
                guard let widget = DashboardWidgetID(storedValue: storedValue) else { continue }
                result[widget] = value
            }
            return result
        }
        var pairs = try values.nestedUnkeyedContainer(forKey: key)
        while !pairs.isAtEnd {
            let storedValue = try pairs.decode(String.self)
            let value = try pairs.decode(Value.self)
            guard let widget = DashboardWidgetID(storedValue: storedValue) else { continue }
            result[widget] = value
        }
        return result
    }

    private static func legacyNameKind(id: UUID, name: String) -> NameKind {
        // Old versions persisted translated defaults without recording their origin.
        // Match only exact generated names; all other user text stays verbatim.
        for language in L10n.availableLanguages {
            if id == AppSettings.defaultDashboardPageID,
               name == L10n.localized("Ana Sayfa", preferredLanguages: [language]) {
                return .home
            }
            let format = L10n.localized("Sayfa %1$@", preferredLanguages: [language])
            for number in 1...AppSettings.maximumDashboardPageCount {
                if name == String(format: format, String(number)) { return .numbered(number) }
            }
        }
        return .custom
    }
}

/// Mirrors the `DashboardPage` encoding shipped before downloadable widgets.
private struct LegacyDashboardPage: Encodable, Sendable {
    let id: UUID
    let name: String
    let nameKind: DashboardPage.NameKind
    /// `LegacyWidgetRawValue` strings: the pre-package built-in ids the old keys hold.
    let visibleWidgets: [String]
    let widgetSizes: [String: AppWidgetSize]
    let widgetPlacements: [String: AppWidgetPlacement]
    let canvasSize: WidgetCanvasSize
    let dashboardTemplateID: String?

    private enum CodingKeys: String, CodingKey {
        case id, name, nameKind, visibleWidgets, widgetSizes, widgetPlacements, canvasSize, dashboardTemplateID
    }

    /// Same shape as the synthesized encoding (dictionaries as `[key, value, …]` arrays), but
    /// in a stable key order: an unchanged layout must encode to identical bytes so saving it
    /// again does not rewrite the preference.
    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(nameKind, forKey: .nameKind)
        try container.encode(visibleWidgets, forKey: .visibleWidgets)
        try Self.encodeOrdered(widgetSizes, in: &container, forKey: .widgetSizes)
        try Self.encodeOrdered(widgetPlacements, in: &container, forKey: .widgetPlacements)
        try container.encode(canvasSize, forKey: .canvasSize)
        try container.encodeIfPresent(dashboardTemplateID, forKey: .dashboardTemplateID)
    }

    private static func encodeOrdered<Value: Encodable>(
        _ dictionary: [String: Value],
        in container: inout KeyedEncodingContainer<CodingKeys>,
        forKey key: CodingKeys
    ) throws {
        var pairs = container.nestedUnkeyedContainer(forKey: key)
        for (widget, value) in dictionary.sorted(by: { $0.key < $1.key }) {
            try pairs.encode(widget)
            try pairs.encode(value)
        }
    }
}
