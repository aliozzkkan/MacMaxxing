public struct AppWidgetPlacement: Codable, Equatable, Hashable, Sendable {
    public let column: Int
    public let row: Int

    public init(column: Int, row: Int) {
        self.column = column
        self.row = row
    }
}

public struct WidgetGridSpan: Equatable, Hashable, Sendable {
    public let columns: Int
    public let rows: Int

    public init(columns: Int, rows: Int) {
        self.columns = columns
        self.rows = rows
    }
}

public struct WidgetGridCell: Equatable, Hashable, Sendable, CustomStringConvertible {
    public let column: Int
    public let row: Int

    public init(column: Int, row: Int) {
        self.column = column
        self.row = row
    }

    public var description: String {
        "(\(column),\(row))"
    }
}

public struct WidgetGridDropMetrics: Equatable, Sendable {
    public let unitWidth: Double
    public let rowHeight: Double
    public let columnGap: Double
    public let rowGap: Double

    public init(unitWidth: Double, rowHeight: Double, columnGap: Double, rowGap: Double) {
        self.unitWidth = unitWidth
        self.rowHeight = rowHeight
        self.columnGap = columnGap
        self.rowGap = rowGap
    }
}

public enum WidgetGridLayout {
    public static let defaultCanvasSize = WidgetCanvasSize.default
    public static let rowCount = WidgetCanvasSize.default.rows
    public static let firstViewportColumnCount = WidgetCanvasSize.default.columns

    /// The size a widget gets when nothing is stored for it: a package's declared default,
    /// 2x2 for an unknown package.
    public static func defaultSize(
        for widget: DashboardWidgetID,
        packages: [WidgetPackageID: WidgetPackagePresentation]
    ) -> AppWidgetSize {
        switch widget {
        case .legacy:
            return .twoByTwo
        case .package(let id):
            return packages[id]?.defaultSize ?? .twoByTwo
        }
    }

    public static func span(for size: AppWidgetSize) -> WidgetGridSpan {
        switch size {
        case .oneByOne:
            return WidgetGridSpan(columns: 1, rows: 1)
        case .twoByOne:
            return WidgetGridSpan(columns: 2, rows: 1)
        case .threeByOne:
            return WidgetGridSpan(columns: 3, rows: 1)
        case .fourByOne:
            return WidgetGridSpan(columns: 4, rows: 1)
        case .twoByTwo:
            return WidgetGridSpan(columns: 2, rows: 2)
        case .threeByTwo:
            return WidgetGridSpan(columns: 3, rows: 2)
        case .fourByTwo:
            return WidgetGridSpan(columns: 4, rows: 2)
        case .twoByThree:
            return WidgetGridSpan(columns: 2, rows: 3)
        case .threeByThree:
            return WidgetGridSpan(columns: 3, rows: 3)
        case .fourByThree:
            return WidgetGridSpan(columns: 4, rows: 3)
        case .twoByFour:
            return WidgetGridSpan(columns: 2, rows: 4)
        case .fourByFour:
            return WidgetGridSpan(columns: 4, rows: 4)
        case .eightByFour:
            return WidgetGridSpan(columns: 8, rows: 4)
        }
    }

    public static func cells(placement: AppWidgetPlacement, span: WidgetGridSpan) -> [WidgetGridCell] {
        guard span.columns > 0, span.rows > 0 else {
            return []
        }

        // Corrupt stored placements can sit near Int.max; an overflowing range has no cells.
        let (endColumn, columnOverflow) = placement.column.addingReportingOverflow(span.columns)
        let (endRow, rowOverflow) = placement.row.addingReportingOverflow(span.rows)
        guard !columnOverflow, !rowOverflow else {
            return []
        }

        var result: [WidgetGridCell] = []
        for column in placement.column..<endColumn {
            for row in placement.row..<endRow {
                result.append(WidgetGridCell(column: column, row: row))
            }
        }
        return result
    }

    public static func occupiedColumnCount(
        placements: [DashboardWidgetID: AppWidgetPlacement],
        widgetSizes: [DashboardWidgetID: AppWidgetSize],
        packages: [WidgetPackageID: WidgetPackagePresentation] = [:]
    ) -> Int {
        var maxColumn = 0
        for (widget, placement) in placements {
            let size = widgetSizes[widget] ?? defaultSize(for: widget, packages: packages)
            let span = WidgetGridLayout.span(for: size)
            let (end, overflow) = placement.column.addingReportingOverflow(span.columns)
            maxColumn = max(maxColumn, overflow ? Int.max : end)
        }
        return maxColumn
    }

    public static func placement(
        forDropPointX x: Double,
        y: Double,
        span: WidgetGridSpan,
        canvasSize: WidgetCanvasSize,
        metrics: WidgetGridDropMetrics
    ) -> AppWidgetPlacement {
        let columnStride = max(1, metrics.unitWidth + metrics.columnGap)
        let rowStride = max(1, metrics.rowHeight + metrics.rowGap)
        let rawColumn = Int((max(0, x) / columnStride).rounded(.down))
        let rawRow = Int((max(0, y) / rowStride).rounded(.down))
        let spanColumns = max(1, span.columns)
        let spanRows = max(1, span.rows)
        let maxColumn = max(0, canvasSize.columns - spanColumns)
        let maxRow = max(0, canvasSize.rows - spanRows)

        return AppWidgetPlacement(
            column: min(max(0, rawColumn), maxColumn),
            row: min(max(0, rawRow), maxRow)
        )
    }

    /// Resolves a drag relative to the widget's original grid origin. Using the
    /// translation instead of the pointer location keeps the grabbed point from
    /// becoming the widget's new top-left corner.
    public static func placement(
        forDragTranslationX translationX: Double,
        y translationY: Double,
        from originalPlacement: AppWidgetPlacement,
        span: WidgetGridSpan,
        canvasSize: WidgetCanvasSize,
        metrics: WidgetGridDropMetrics
    ) -> AppWidgetPlacement {
        let columnStride = max(1, metrics.unitWidth + metrics.columnGap)
        let rowStride = max(1, metrics.rowHeight + metrics.rowGap)
        let translatedColumn = Double(originalPlacement.column) + translationX / columnStride
        let translatedRow = Double(originalPlacement.row) + translationY / rowStride
        let rawColumn = Int(translatedColumn.rounded())
        let rawRow = Int(translatedRow.rounded())
        let spanColumns = max(1, span.columns)
        let spanRows = max(1, span.rows)
        let maxColumn = max(0, canvasSize.columns - spanColumns)
        let maxRow = max(0, canvasSize.rows - spanRows)

        return AppWidgetPlacement(
            column: min(max(0, rawColumn), maxColumn),
            row: min(max(0, rawRow), maxRow)
        )
    }

    public static func canvasMetrics(
        availableWidth: Double,
        canvasSize: WidgetCanvasSize,
        columnGap: Double,
        rowGap: Double,
        minimumUnitWidth: Double
    ) -> WidgetGridDropMetrics {
        let columns = max(1, canvasSize.columns)
        let safeAvailableWidth = max(0, availableWidth)
        let safeColumnGap = max(0, columnGap)
        let safeRowGap = max(0, rowGap)
        let safeMinimumUnitWidth = max(1, minimumUnitWidth)
        let gapWidth = Double(max(0, columns - 1)) * safeColumnGap
        let fittedWidth = max(1, (safeAvailableWidth - gapWidth) / Double(columns))
        let minimumTotalWidth = Double(columns) * safeMinimumUnitWidth + gapWidth
        let unitWidth = minimumTotalWidth <= safeAvailableWidth
            ? max(safeMinimumUnitWidth, fittedWidth)
            : fittedWidth
        let rowHeight = unitWidth

        return WidgetGridDropMetrics(
            unitWidth: unitWidth,
            rowHeight: rowHeight,
            columnGap: safeColumnGap,
            rowGap: safeRowGap
        )
    }

    public static func canvasHeight(
        canvasSize: WidgetCanvasSize,
        metrics: WidgetGridDropMetrics
    ) -> Double {
        let rows = max(1, canvasSize.rows)
        let rowHeight = max(1, metrics.rowHeight)
        let rowGap = max(0, metrics.rowGap)
        return Double(rows) * rowHeight + Double(max(0, rows - 1)) * rowGap
    }

    public static func sanitizedPlacements(
        visibleWidgets: [DashboardWidgetID],
        widgetSizes: [DashboardWidgetID: AppWidgetSize],
        requestedPlacements: [DashboardWidgetID: AppWidgetPlacement],
        canvasSize: WidgetCanvasSize = .default,
        preferredWidget: DashboardWidgetID? = nil,
        packages: [WidgetPackageID: WidgetPackagePresentation] = [:]
    ) -> [DashboardWidgetID: AppWidgetPlacement] {
        var occupied: Set<WidgetGridCell> = []
        var placements: [DashboardWidgetID: AppWidgetPlacement] = [:]
        let orderedWidgets = WidgetGridLayout.orderedVisibleWidgets(
            visibleWidgets: visibleWidgets,
            preferredWidget: preferredWidget
        )

        for widget in orderedWidgets {
            let size = widgetSizes[widget] ?? defaultSize(for: widget, packages: packages)
            let span = WidgetGridLayout.span(for: size)
            let requested = requestedPlacements[widget]
            let placement: AppWidgetPlacement

            if let requested, isValid(requested, span: span, occupied: occupied, canvasSize: canvasSize) {
                placement = requested
            } else if let available = firstAvailablePlacement(for: span, occupied: occupied, canvasSize: canvasSize) {
                placement = available
            } else {
                continue
            }

            placements[widget] = placement
            for cell in cells(placement: placement, span: span) {
                occupied.insert(cell)
            }
        }

        return placements
    }

    /// Moves one widget while preserving every non-conflicting widget in place.
    /// Widgets covered by the dragged widget are relocated to the closest free
    /// grid position instead of being repacked from the canvas's top-left edge.
    public static func placementsByMovingWidget(
        _ movedWidget: DashboardWidgetID,
        to targetPlacement: AppWidgetPlacement,
        visibleWidgets: [DashboardWidgetID],
        widgetSizes: [DashboardWidgetID: AppWidgetSize],
        currentPlacements: [DashboardWidgetID: AppWidgetPlacement],
        canvasSize: WidgetCanvasSize = .default,
        packages: [WidgetPackageID: WidgetPackagePresentation] = [:]
    ) -> [DashboardWidgetID: AppWidgetPlacement] {
        guard visibleWidgets.contains(movedWidget) else {
            return sanitizedPlacements(
                visibleWidgets: visibleWidgets,
                widgetSizes: widgetSizes,
                requestedPlacements: currentPlacements,
                canvasSize: canvasSize,
                packages: packages
            )
        }

        let movedSpan = span(for: widgetSizes[movedWidget] ?? defaultSize(for: movedWidget, packages: packages))
        guard isValid(targetPlacement, span: movedSpan, occupied: [], canvasSize: canvasSize) else {
            return sanitizedPlacements(
                visibleWidgets: visibleWidgets,
                widgetSizes: widgetSizes,
                requestedPlacements: currentPlacements,
                canvasSize: canvasSize,
                packages: packages
            )
        }

        let targetCells = Set(cells(placement: targetPlacement, span: movedSpan))
        var result: [DashboardWidgetID: AppWidgetPlacement] = [movedWidget: targetPlacement]
        var occupied = targetCells
        var displaced: [DashboardWidgetID] = []

        for widget in visibleWidgets where widget != movedWidget {
            guard let placement = currentPlacements[widget] else {
                displaced.append(widget)
                continue
            }
            let widgetSpan = span(for: widgetSizes[widget] ?? defaultSize(for: widget, packages: packages))
            let widgetCells = Set(cells(placement: placement, span: widgetSpan))
            if widgetCells.isDisjoint(with: targetCells),
               isValid(placement, span: widgetSpan, occupied: occupied, canvasSize: canvasSize) {
                result[widget] = placement
                occupied.formUnion(widgetCells)
            } else {
                displaced.append(widget)
            }
        }

        // Larger displaced widgets get first choice so a small widget cannot
        // fragment the only remaining area that can accommodate them.
        displaced.sort { lhs, rhs in
            let lhsSpan = span(for: widgetSizes[lhs] ?? defaultSize(for: lhs, packages: packages))
            let rhsSpan = span(for: widgetSizes[rhs] ?? defaultSize(for: rhs, packages: packages))
            let lhsArea = lhsSpan.columns * lhsSpan.rows
            let rhsArea = rhsSpan.columns * rhsSpan.rows
            if lhsArea != rhsArea { return lhsArea > rhsArea }
            return (visibleWidgets.firstIndex(of: lhs) ?? 0) < (visibleWidgets.firstIndex(of: rhs) ?? 0)
        }

        for widget in displaced {
            let widgetSpan = span(for: widgetSizes[widget] ?? defaultSize(for: widget, packages: packages))
            let origin = currentPlacements[widget] ?? targetPlacement
            guard let placement = nearestAvailablePlacement(
                for: widgetSpan,
                to: origin,
                occupied: occupied,
                canvasSize: canvasSize
            ) else {
                // Retain the established repair behavior for malformed or
                // over-capacity layouts where a stable relocation is impossible.
                var requested = currentPlacements
                requested[movedWidget] = targetPlacement
                return sanitizedPlacements(
                    visibleWidgets: visibleWidgets,
                    widgetSizes: widgetSizes,
                    requestedPlacements: requested,
                    canvasSize: canvasSize,
                    preferredWidget: movedWidget,
                    packages: packages
                )
            }
            result[widget] = placement
            occupied.formUnion(cells(placement: placement, span: widgetSpan))
        }

        return result
    }

    public static func nearestAvailablePlacement(
        for span: WidgetGridSpan,
        to origin: AppWidgetPlacement,
        occupied: Set<WidgetGridCell>,
        canvasSize: WidgetCanvasSize
    ) -> AppWidgetPlacement? {
        guard span.columns > 0, span.rows > 0 else { return nil }

        var candidates: [AppWidgetPlacement] = []
        for row in canvasSize.rowRange {
            for column in canvasSize.columnRange {
                let candidate = AppWidgetPlacement(column: column, row: row)
                if isValid(candidate, span: span, occupied: occupied, canvasSize: canvasSize) {
                    candidates.append(candidate)
                }
            }
        }

        return candidates.min { lhs, rhs in
            let lhsDistance = abs(lhs.column - origin.column) + abs(lhs.row - origin.row)
            let rhsDistance = abs(rhs.column - origin.column) + abs(rhs.row - origin.row)
            if lhsDistance != rhsDistance { return lhsDistance < rhsDistance }
            if lhs.row != rhs.row { return lhs.row < rhs.row }
            return lhs.column < rhs.column
        }
    }

    private static func orderedVisibleWidgets(
        visibleWidgets: [DashboardWidgetID],
        preferredWidget: DashboardWidgetID?
    ) -> [DashboardWidgetID] {
        var widgets = visibleWidgets
        if let preferredWidget { moveToFront(preferredWidget, in: &widgets) }
        return widgets
    }

    private static func moveToFront(_ widget: DashboardWidgetID, in widgets: inout [DashboardWidgetID]) {
        guard let index = widgets.firstIndex(of: widget) else {
            return
        }

        widgets.remove(at: index)
        widgets.insert(widget, at: 0)
    }

    /// `start + length <= limit` without trapping on overflow (overflow means it does not fit).
    private static func fits(start: Int, length: Int, limit: Int) -> Bool {
        let (end, overflow) = start.addingReportingOverflow(length)
        return !overflow && end <= limit
    }

    public static func isValid(
        _ placement: AppWidgetPlacement,
        span: WidgetGridSpan,
        occupied: Set<WidgetGridCell>,
        canvasSize: WidgetCanvasSize
    ) -> Bool {
        guard span.columns > 0,
              span.rows > 0,
              placement.column >= 0,
              placement.row >= 0,
              Self.fits(start: placement.column, length: span.columns, limit: canvasSize.columns),
              Self.fits(start: placement.row, length: span.rows, limit: canvasSize.rows) else {
            return false
        }

        for cell in cells(placement: placement, span: span) where occupied.contains(cell) {
            return false
        }
        return true
    }

    public static func firstAvailablePlacement(
        for span: WidgetGridSpan,
        occupied: Set<WidgetGridCell>,
        canvasSize: WidgetCanvasSize
    ) -> AppWidgetPlacement? {
        guard span.columns > 0,
              span.rows > 0,
              span.columns <= canvasSize.columns,
              span.rows <= canvasSize.rows else {
            return nil
        }

        for row in canvasSize.rowRange {
            for column in canvasSize.columnRange {
                let placement = AppWidgetPlacement(column: column, row: row)
                if isValid(placement, span: span, occupied: occupied, canvasSize: canvasSize) {
                    return placement
                }
            }
        }

        return nil
    }

}
