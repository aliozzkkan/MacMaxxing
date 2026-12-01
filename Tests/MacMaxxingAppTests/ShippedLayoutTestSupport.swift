import Foundation
import MacMaxxingCore

/// A widget key as the shipped 1.1.x app decodes it: strict, only the 30 built-in raw values.
struct ShippedWidgetKey: Decodable, Hashable, ExpressibleByStringLiteral {
    let rawValue: String

    init(stringLiteral value: String) { rawValue = value }

    init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        let value = try container.decode(String.self)
        guard LegacyWidgetRawValue.all.contains(value) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unknown built-in widget")
        }
        rawValue = value
    }
}

/// `DashboardPage` exactly as the shipped app decodes it (strict built-in keys, dictionaries as
/// key/value arrays). Decoding a legacy page written by this version proves an older app still
/// reads it.
struct ShippedDashboardPage: Decodable {
    let id: UUID
    let name: String
    let visibleWidgets: [ShippedWidgetKey]
    let widgetSizes: [ShippedWidgetKey: AppWidgetSize]
    let widgetPlacements: [ShippedWidgetKey: AppWidgetPlacement]
    let canvasSize: WidgetCanvasSize
    let dashboardTemplateID: String?
}
