public enum WidgetCategory: String, CaseIterable, Equatable, Hashable, Sendable {
    case power
    case productivity
    case media
    case planning
    case tools

    public var title: String {
        switch self {
        case .power:
            return L10n.text(.categoryPower)
        case .productivity:
            return L10n.text(.categoryProductivity)
        case .media:
            return L10n.text(.categoryMedia)
        case .planning:
            return L10n.text(.categoryPlanning)
        case .tools:
            return L10n.text(.categoryTools)
        }
    }
}

public enum WidgetContextMenuAction: String, Equatable, Hashable, Sendable {
    case paste
    case settings
    case details

    public var title: String {
        switch self {
        case .paste:
            return L10n.text(.actionPaste)
        case .settings:
            return L10n.text(.actionWidgetSettings)
        case .details:
            return L10n.text(.actionDetails)
        }
    }
}

/// Size rules shared by every dashboard widget. A package declares its own sizes in its
/// manifest (`WidgetPackagePresentation.allowedSizes`).
public enum WidgetCatalog {
    /// Ortak boyutlar 4 sütuna kadar gider. Tam genişlikteki 8x4 düzeni
    /// yalnızca bunu bildiren paketlerin (ör. Medya) sunumudur.
    public static let allWidgetSizes = AppWidgetSize.allCases.filter { $0 != .eightByFour }

    /// Package sizes are declared by the package itself (`presentation.allowedSizes`). Without its
    /// presentation (not installed, or a caller that has no package lookup) every shared size is
    /// accepted so a stored package size is never discarded.
    public static func allowedSizes(
        for widget: DashboardWidgetID,
        packages: [WidgetPackageID: WidgetPackagePresentation] = [:]
    ) -> [AppWidgetSize] {
        switch widget {
        case .legacy: return allWidgetSizes
        case .package(let id): return declaredPackageSizes(packages[id])
        }
    }

    public static func allowedSizes(
        for widget: DashboardWidgetID,
        canvasSize: WidgetCanvasSize,
        packages: [WidgetPackageID: WidgetPackagePresentation] = [:]
    ) -> [AppWidgetSize] {
        let canvasSize = WidgetCanvasSize.sanitized(canvasSize)
        let fits: (AppWidgetSize) -> Bool = { size in
            let span = WidgetGridLayout.span(for: size)
            return span.columns <= canvasSize.columns && span.rows <= canvasSize.rows
        }
        let declared = allowedSizes(for: widget, packages: packages).filter(fits)
        // A canvas smaller than every declared size still needs a size to keep the placement.
        return declared.isEmpty ? allWidgetSizes.filter(fits) : declared
    }

    /// The package's declared sizes in catalog order (8x4 included when the package declares
    /// it), or every shared size when unknown.
    private static func declaredPackageSizes(_ presentation: WidgetPackagePresentation?) -> [AppWidgetSize] {
        guard let presentation else { return allWidgetSizes }
        let declared = Set(presentation.allowedSizes)
        let sizes = AppWidgetSize.allCases.filter(declared.contains)
        return sizes.isEmpty ? allWidgetSizes : sizes
    }

    public static func isDashboardCanvasWidget(_ widget: DashboardWidgetID) -> Bool {
        true
    }
}
