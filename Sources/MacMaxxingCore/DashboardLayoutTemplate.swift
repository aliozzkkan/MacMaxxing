import Foundation

public struct DashboardLayoutSlot: Identifiable, Equatable, Hashable, Sendable {
    public let id: String
    public let placement: AppWidgetPlacement
    public let size: AppWidgetSize

    public init(id: String, placement: AppWidgetPlacement, size: AppWidgetSize) {
        self.id = id
        self.placement = placement
        self.size = size
    }
}

public struct DashboardLayoutTemplate: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let summary: String
    public let canvasSize: WidgetCanvasSize
    public let slots: [DashboardLayoutSlot]

    public init(
        id: String,
        title: String,
        summary: String,
        canvasSize: WidgetCanvasSize,
        slots: [DashboardLayoutSlot]
    ) {
        self.id = id
        self.title = title
        self.summary = summary
        self.canvasSize = canvasSize
        self.slots = slots
    }
}

public enum DashboardLayoutTemplateCatalog {
    public static let all: [DashboardLayoutTemplate] = WidgetCanvasSize.allowed.flatMap(templates(for:))

    public static func template(id: String?) -> DashboardLayoutTemplate? {
        guard let id else { return nil }
        return all.first { $0.id == id }
    }

    public static func templates(for canvasSize: WidgetCanvasSize) -> [DashboardLayoutTemplate] {
        guard canvasSize.isAllowed else { return [] }

        var result = [
            balancedTemplate(for: canvasSize),
            stripTemplate(for: canvasSize)
        ]

        if canvasSize.columns.isMultiple(of: 4), canvasSize.rows == 3 {
            result.append(fullHeightTemplate(for: canvasSize))
        }
        if canvasSize.columns.isMultiple(of: 4), canvasSize.rows == 4 {
            result.append(showcaseTemplate(for: canvasSize))
            result.append(largeCardsTemplate(for: canvasSize))
        }

        return result
    }

    private static func balancedTemplate(for canvasSize: WidgetCanvasSize) -> DashboardLayoutTemplate {
        var slots: [DashboardLayoutSlot] = []
        var slotIndex = 0
        var row = 0

        while row + 2 <= canvasSize.rows {
            for (column, width) in horizontalSegments(totalColumns: canvasSize.columns, minimumWidth: 2) {
                slots.append(slot(
                    index: slotIndex,
                    column: column,
                    row: row,
                    size: twoRowSize(width: width)
                ))
                slotIndex += 1
            }
            row += 2
        }

        if row < canvasSize.rows {
            for (column, width) in horizontalSegments(totalColumns: canvasSize.columns, minimumWidth: 1) {
                slots.append(slot(
                    index: slotIndex,
                    column: column,
                    row: row,
                    size: oneRowSize(width: width)
                ))
                slotIndex += 1
            }
        }

        return DashboardLayoutTemplate(
            id: "\(canvasSize.rawValue)-balanced",
            title: L10n.tr("Dengeli"),
            summary: L10n.tr("Orta ve geniş kartlardan oluşan düzenli görünüm"),
            canvasSize: canvasSize,
            slots: slots
        )
    }

    private static func stripTemplate(for canvasSize: WidgetCanvasSize) -> DashboardLayoutTemplate {
        var slots: [DashboardLayoutSlot] = []
        var slotIndex = 0

        for row in canvasSize.rowRange {
            for (column, width) in horizontalSegments(totalColumns: canvasSize.columns, minimumWidth: 1) {
                slots.append(slot(
                    index: slotIndex,
                    column: column,
                    row: row,
                    size: oneRowSize(width: width)
                ))
                slotIndex += 1
            }
        }

        return DashboardLayoutTemplate(
            id: "\(canvasSize.rawValue)-strips",
            title: L10n.tr("Bilgi Şeritleri"),
            summary: L10n.tr("Çok sayıda kısa bilgi kartı için yoğun düzen"),
            canvasSize: canvasSize,
            slots: slots
        )
    }

    private static func fullHeightTemplate(for canvasSize: WidgetCanvasSize) -> DashboardLayoutTemplate {
        let slots = stride(from: 0, to: canvasSize.columns, by: 4).enumerated().map { index, column in
            slot(index: index, column: column, row: 0, size: .fourByThree)
        }
        return DashboardLayoutTemplate(
            id: "\(canvasSize.rawValue)-full-height",
            title: L10n.tr("Uzun Kartlar"),
            summary: L10n.tr("Ayrıntılı 4x3 widget kartları"),
            canvasSize: canvasSize,
            slots: slots
        )
    }

    private static func showcaseTemplate(for canvasSize: WidgetCanvasSize) -> DashboardLayoutTemplate {
        var slots: [DashboardLayoutSlot] = []
        for (index, column) in stride(from: 0, to: canvasSize.columns, by: 4).enumerated() {
            slots.append(slot(index: index, column: column, row: 0, size: .fourByThree))
            slots.append(slot(index: index + canvasSize.columns / 4, column: column, row: 3, size: .fourByOne))
        }
        return DashboardLayoutTemplate(
            id: "\(canvasSize.rawValue)-showcase",
            title: L10n.tr("Vitrin"),
            summary: L10n.tr("Üstte büyük detaylar, altta hızlı durum kartları"),
            canvasSize: canvasSize,
            slots: slots
        )
    }

    private static func largeCardsTemplate(for canvasSize: WidgetCanvasSize) -> DashboardLayoutTemplate {
        let slots = stride(from: 0, to: canvasSize.columns, by: 4).enumerated().map { index, column in
            slot(index: index, column: column, row: 0, size: .fourByFour)
        }
        return DashboardLayoutTemplate(
            id: "\(canvasSize.rawValue)-large",
            title: L10n.tr("Büyük Kartlar"),
            summary: L10n.tr("Az sayıda, yüksek ayrıntılı 4x4 widget"),
            canvasSize: canvasSize,
            slots: slots
        )
    }

    private static func horizontalSegments(totalColumns: Int, minimumWidth: Int) -> [(column: Int, width: Int)] {
        var widths: [Int] = []
        var remaining = totalColumns

        while remaining > 0 {
            if remaining <= 4, remaining >= minimumWidth {
                widths.append(remaining)
                break
            }
            if remaining == 5, minimumWidth == 2 {
                widths.append(contentsOf: [3, 2])
                break
            }
            let width = min(4, remaining)
            widths.append(width)
            remaining -= width
        }

        var column = 0
        return widths.map { width in
            defer { column += width }
            return (column, width)
        }
    }

    private static func oneRowSize(width: Int) -> AppWidgetSize {
        switch width {
        case 1: return .oneByOne
        case 2: return .twoByOne
        case 3: return .threeByOne
        default: return .fourByOne
        }
    }

    private static func twoRowSize(width: Int) -> AppWidgetSize {
        switch width {
        case 2: return .twoByTwo
        case 3: return .threeByTwo
        default: return .fourByTwo
        }
    }

    private static func slot(
        index: Int,
        column: Int,
        row: Int,
        size: AppWidgetSize
    ) -> DashboardLayoutSlot {
        DashboardLayoutSlot(
            id: "slot-\(index)",
            placement: AppWidgetPlacement(column: column, row: row),
            size: size
        )
    }
}
