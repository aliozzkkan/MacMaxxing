import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Liquid Glass library type: default-design SF with quiet weights; `.solid` keeps the rounded bold look.
func libraryFont(_ size: CGFloat, _ weight: Font.Weight, glass: Bool) -> Font {
    guard glass else { return .system(size: size, weight: weight, design: .rounded) }
    let quiet: Font.Weight = switch weight {
    case .bold, .heavy, .black: .medium
    case .semibold: .regular
    default: weight
    }
    return .system(size: size, weight: quiet)
}

/// The Widget Library: every installed or installable package, grouped by category. With a
/// `targetSlot` (a locked layout template) a card places its package into that slot.
/// The window follows the user's Liquid Glass settings (kind, tint, panel theme, Reduce Transparency, Low Power).
struct IslandWidgetEditorPopup: View {
    let settings: AppSettings
    let onClose: () -> Void
    let targetSlot: DashboardLayoutSlot?
    let packages: [WidgetLibraryPackageItem]
    var onPackageAdded: (WidgetPackageID) -> Void = { _ in }
    var onPackageRemoved: (WidgetPackageID) -> Void = { _ in }
    var onPackageSelected: (WidgetPackageID, DashboardLayoutSlot) -> Void = { _, _ in }
    var catalogState: WidgetLibraryCatalogState = .live
    var busyPackages: Set<WidgetPackageID> = []
    var statusText: String?
    /// The last widget-file refusal was the missing developer mode: show a button that opens the developer panel.
    var offersDeveloperPanel = false
    var developerModeEnabled = false
    var onOpenDeveloper: () -> Void = {}
    var onUpdatePackage: (WidgetPackageID) -> Void = { _ in }
    var onUpdateAll: () -> Void = {}
    var onRollbackPackage: (WidgetPackageID) -> Void = { _ in }
    var onReportPackage: (WidgetPackageID) -> Void = { _ in }
    var onOpenSource: (WidgetPackageID) -> Void = { _ in }
    /// Reads the catalog again; the offline, error and empty states offer it as their one action.
    var onRetryCatalog: () -> Void = {}

    @State private var selectedCategory: WidgetCategory?
    @State private var searchText = ""
    /// "Yeni widgetlar": packages not installed yet that are new (`WidgetLibraryPackageItem.isNew`).
    @State private var scope = WidgetLibraryScope.all
    @State private var sortOrder = WidgetMarketplacePreferences().librarySortOrder
    @State private var gridWidth: CGFloat = 0
    @FocusState private var searchFocused: Bool
    @FocusState private var focusedCard: WidgetPackageID?
    @StateObject private var systemAppearance = PanelSystemAppearanceModel()

    /// In slot mode only packages that have a size matching the slot are listed.
    private var listedPackages: [WidgetLibraryPackageItem] {
        guard let targetSlot else { return packages }
        return packages.filter { WidgetCatalog.allowedSizes(for: $0.widget, packages: [$0.id: $0.presentation]).contains(targetSlot.size) }
    }

    private var entryGroups: [WidgetLibraryEntryGroup] {
        WidgetLibraryListing.groups(packages: listedPackages)
    }

    private var chipCategories: [WidgetCategory] {
        WidgetLibraryFilter.categoryChips(for: listedPackages)
    }

    /// A chosen category that no longer has packages falls back to "Tümü".
    private var activeCategory: WidgetCategory? {
        selectedCategory.flatMap { chipCategories.contains($0) ? $0 : nil }
    }

    private var packagePresentations: [WidgetPackageID: WidgetPackagePresentation] {
        Dictionary(packages.map { ($0.id, $0.presentation) }, uniquingKeysWith: { first, _ in first })
    }

    private var visibleEntries: [WidgetLibraryPackageItem] {
        WidgetLibraryFilter.apply(
            WidgetLibraryListing.sorted(
                entryGroups.flatMap(\.packages),
                by: sortOrder,
                visibleWidgets: Set(settings.visibleWidgets)
            ),
            category: activeCategory,
            search: searchText,
            scope: scope
        )
    }

    /// The library always uses the quiet, outline-only card style; it adapts its ink to light and dark.
    private var glass: Bool { true }

    /// The library window is a plain, opaque surface (no Liquid Glass). It is light or dark with the panel
    /// theme setting, which by default follows the system appearance; glass on or off does not change it.
    private var isLight: Bool {
        settings.dashboardAppearance.liquidGlass.panelTheme.isLight(systemIsDark: systemAppearance.isDark)
    }

    private var activeCount: Int {
        settings.visibleWidgets.filter(WidgetCatalog.isDashboardCanvasWidget).count
    }

    private var updateCount: Int {
        WidgetLibraryListing.updateCount(packages)
    }

    private var libraryWidgetCount: Int {
        entryGroups.flatMap(\.packages).count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            header
            controlsRow
            categoryRow
            notices
            content
        }
        .padding(.horizontal, 24)
        .padding(.vertical, 20)
        .foregroundStyle(IslandTheme.Text.primary)
        .environment(\.widgetPanelIsLight, isLight)
        .preferredColorScheme(isLight ? .light : .dark)
        .background(AppWindowDragArea())
        .background(WidgetLibrarySurface(isLight: isLight))
        .background(searchShortcut)
        .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
        .environment(\.widgetCardSurfaceStyle, glass ? .glass : .solid)
        .onChange(of: scope) { _, _ in
            selectedCategory = nil
            searchText = ""
        }
        .ignoresSafeArea()
    }

    /// ⌘F focuses the search field.
    private var searchShortcut: some View {
        Button("") { searchFocused = true }
            .keyboardShortcut("f", modifiers: .command)
            .opacity(0)
            .frame(width: 0, height: 0)
            .accessibilityHidden(true)
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: L10n.tr("Widget Kütüphanesi"))
                    .font(libraryFont(24, .bold, glass: glass))
                    .foregroundStyle(IslandTheme.Text.primary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
                Text(targetSlot == nil ? L10n.tr("Panelini ihtiyacına göre düzenle") : L10n.tr("Seçtiğin boş alana bir widget yerleştir"))
                    .font(libraryFont(11, .semibold, glass: glass))
                    .foregroundStyle(IslandTheme.Text.tertiary)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .layoutPriority(-1)
            Spacer(minLength: 0)
            LibraryStatusChip(text: L10n.tr("\(activeCount) / \(libraryWidgetCount) aktif"), emphasized: true, glass: glass)
                .fixedSize()
            if updateCount > 0 {
                LibraryActionButton(
                    title: L10n.tr("Tümünü güncelle (\(updateCount))"), symbol: "arrow.triangle.2.circlepath",
                    glass: glass, primary: true, height: 32, action: onUpdateAll
                )
                .fixedSize()
                .help(L10n.tr("Bekleyen tüm güncellemeleri tek onayla kur"))
            }
            closeButton
        }
    }

    private var closeButton: some View {
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(WidgetInk.fg(0.76))
                .frame(width: 28, height: 28)
                .libraryOutline(glass: glass)
                .contentShape(Circle())
        }
        .buttonStyle(IslandButtonStyle())
        .accessibilityLabel(L10n.tr("Kapat"))
        .help(L10n.tr("Kapat"))
    }

    // MARK: Search, sort, scope

    private var controlsRow: some View {
        HStack(spacing: 10) {
            searchField
                .frame(minWidth: 150, maxWidth: 270)
            sortMenu
            LibrarySegmentedSwitch(
                segments: [
                    .init(value: .all, title: L10n.tr("Tümü"), symbol: "square.grid.2x2"),
                    .init(value: .newOnly, title: L10n.tr("Yeni widgetlar"), symbol: "sparkles")
                ],
                selection: $scope,
                glass: glass
            )
            .help(L10n.tr("Katalogdan indirilebilir widgetları göster"))
            Spacer(minLength: 0)
            if developerModeEnabled {
                ViewThatFits(in: .horizontal) {
                    developerButton(iconOnly: false)
                    developerButton(iconOnly: true)
                }
            }
        }
    }

    private func developerButton(iconOnly: Bool) -> some View {
        Button(action: onOpenDeveloper) {
            Group {
                if iconOnly {
                    Image(systemName: "hammer").frame(width: 34)
                } else {
                    Label(L10n.tr("Geliştirici panelini aç"), systemImage: "hammer").padding(.horizontal, 13)
                }
            }
            .font(libraryFont(11, .bold, glass: glass))
            .lineLimit(1)
            .frame(height: 34)
            .foregroundStyle(WidgetInk.fg(0.78))
            .libraryOutline(glass: glass)
            .contentShape(Capsule())
        }
        .buttonStyle(IslandButtonStyle())
        .fixedSize()
        .accessibilityLabel(L10n.tr("Geliştirici panelini aç"))
        .help(L10n.tr("Geliştirici panelini aç"))
    }

    private var searchField: some View {
        HStack(spacing: 9) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(IslandTheme.Text.tertiary)

            TextField("", text: $searchText, prompt: Text(L10n.tr("Widget ara")).foregroundStyle(IslandTheme.Text.tertiary))
                .textFieldStyle(.plain)
                .font(libraryFont(12, .semibold, glass: glass))
                .foregroundStyle(IslandTheme.Text.primary)
                .focused($searchFocused)
                .onKeyPress(.downArrow) {
                    guard let first = visibleEntries.first else { return .ignored }
                    focusedCard = first.id
                    return .handled
                }
                .accessibilityLabel(L10n.tr("Widget ara"))

            if !searchText.isEmpty {
                Button {
                    searchText = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(IslandTheme.Text.tertiary)
                }
                .buttonStyle(IslandButtonStyle())
                .accessibilityLabel(L10n.tr("Aramayı temizle"))
                .help(L10n.tr("Aramayı temizle"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 34)
        .libraryOutline(glass: glass, cornerRadius: 17)
    }

    private var sortMenu: some View {
        Menu {
            Picker(L10n.tr("Sırala"), selection: $sortOrder) {
                ForEach(WidgetLibrarySortOrder.allCases) { order in
                    Label(order.title, systemImage: order.symbol).tag(order)
                }
            }
            .pickerStyle(.inline)
            .labelsHidden()
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 10, weight: .semibold))
                Text(verbatim: sortOrder.title)
                    .font(libraryFont(11, .bold, glass: glass))
                    .lineLimit(1)
            }
            .foregroundStyle(WidgetInk.fg(0.78))
            .padding(.horizontal, 12)
            .frame(height: 34)
            .libraryOutline(glass: glass)
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help(L10n.tr("Sırala"))
        .accessibilityLabel(L10n.tr("Sırala"))
        .onChange(of: sortOrder) { _, order in
            WidgetMarketplacePreferences().librarySortOrder = order
        }
    }

    // MARK: Categories

    private var categoryRow: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                categoryButton(title: L10n.tr("Tümü"), icon: "square.grid.2x2", category: nil)
                ForEach(chipCategories, id: \.self) { category in
                    categoryButton(title: category.title, icon: icon(for: category), category: category)
                }
            }
            .padding(.vertical, 1)
        }
    }

    private func categoryButton(title: String, icon: String, category: WidgetCategory?) -> some View {
        let isSelected = activeCategory == category

        return Button(action: {
            selectedCategory = category
        }) {
            HStack(spacing: 7) {
                Image(systemName: icon)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(libraryFont(10, .bold, glass: glass))
                    .lineLimit(1)
            }
            .padding(.horizontal, 11)
            .frame(height: 30)
            .foregroundStyle(WidgetInk.fg(isSelected ? 0.96 : 0.6))
            .libraryOutline(glass: glass, selected: isSelected)
            .contentShape(Capsule())
        }
        .buttonStyle(IslandButtonStyle())
        .accessibilityLabel(L10n.tr("\(title) widget kategorisi"))
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .help(L10n.tr("\(title) widget kategorisini göster"))
    }

    // MARK: Notices

    @ViewBuilder
    private var notices: some View {
        if let note = catalogState.note, !listedPackages.isEmpty {
            HStack(spacing: 8) {
                Label {
                    Text(verbatim: note).lineLimit(2)
                } icon: {
                    Image(systemName: catalogState == .failed ? "exclamationmark.triangle" : "wifi.slash")
                }
                .font(libraryFont(10, .semibold, glass: glass))
                .foregroundStyle(Color.libraryWarning(isLight: isLight))
                Spacer(minLength: 0)
                Button(action: onRetryCatalog) {
                    Label(L10n.tr("Yeniden dene"), systemImage: "arrow.clockwise")
                        .font(libraryFont(10, .bold, glass: glass))
                        .lineLimit(1)
                        .foregroundStyle(WidgetInk.fg(0.78))
                }
                .buttonStyle(IslandButtonStyle())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .libraryOutline(glass: glass, cornerRadius: 12)
        }
        if let statusText {
            HStack(spacing: 10) {
                Text(verbatim: statusText)
                    .font(libraryFont(10, .semibold, glass: glass))
                    .lineLimit(2)
                    .foregroundStyle(IslandTheme.Text.secondary)
                if offersDeveloperPanel {
                    LibraryActionButton(
                        title: L10n.tr("Geliştirici panelini aç"), symbol: "hammer",
                        glass: glass, height: 26, action: onOpenDeveloper
                    )
                    .fixedSize()
                }
            }
        }
    }

    // MARK: Content and states

    private var content: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: true) {
                contentBody
            }
            .appScrollStyle()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .onChange(of: focusedCard) { _, id in
                if let id { withAnimation(.easeOut(duration: 0.15)) { proxy.scrollTo(id) } }
            }
        }
    }

    @ViewBuilder
    private var contentBody: some View {
        if listedPackages.isEmpty {
            if catalogState == .loading {
                LibrarySkeletonGrid()
            } else {
                emptyLibraryState
            }
        } else if visibleEntries.isEmpty {
            emptyFilterState
        } else {
            LazyVGrid(
                columns: [GridItem(.adaptive(minimum: 230, maximum: 280), spacing: 12)],
                alignment: .leading,
                spacing: 12
            ) {
                ForEach(visibleEntries) { item in
                    packageCard(for: item)
                        .id(item.id)
                }
            }
            .padding(.trailing, 5)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { gridWidth = $0 }
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { press in
                moveFocus(press.key)
            }
        }
    }

    private func moveFocus(_ key: KeyEquivalent) -> KeyPress.Result {
        let direction: WidgetLibraryNavigation.Direction
        switch key {
        case .leftArrow: direction = .left
        case .rightArrow: direction = .right
        case .upArrow: direction = .up
        case .downArrow: direction = .down
        default: return .ignored
        }
        let entries = visibleEntries
        let current = focusedCard.flatMap { id in entries.firstIndex { $0.id == id } }
        guard let index = WidgetLibraryNavigation.next(
            from: current, direction: direction, count: entries.count,
            columns: WidgetLibraryNavigation.columns(forWidth: gridWidth)
        ) else { return .ignored }
        focusedCard = entries[index].id
        return .handled
    }

    /// No package at all: the catalog is unreachable or broken, or the library simply is empty.
    @ViewBuilder
    private var emptyLibraryState: some View {
        switch catalogState {
        case .offline, .stale:
            LibraryStateView(
                symbol: "square.grid.2x2", accessory: "wifi.slash",
                title: L10n.tr("Katalog çevrimdışı"),
                message: L10n.tr("İnternete bağlanınca widget kataloğu yeniden okunur."),
                actionTitle: L10n.tr("Yeniden dene"), glass: glass, action: onRetryCatalog)
        case .failed:
            LibraryStateView(
                symbol: "square.grid.2x2", accessory: "exclamationmark.triangle",
                title: L10n.tr("Katalog okunamadı"),
                message: L10n.tr("Widget listesi şu an alınamadı. Biraz sonra yeniden dene."),
                actionTitle: L10n.tr("Yeniden dene"), glass: glass, action: onRetryCatalog)
        default:
            LibraryStateView(
                symbol: "square.grid.2x2", accessory: "plus",
                title: targetSlot == nil ? L10n.tr("Henüz widget yok") : L10n.tr("Bu alana uyan widget yok"),
                message: targetSlot == nil
                    ? L10n.tr("Katalogdaki widgetlar burada listelenir.")
                    : L10n.tr("Seçtiğin alanın boyutuna uygun bir widget bulunamadı."),
                actionTitle: targetSlot == nil ? L10n.tr("Yeniden dene") : nil, glass: glass, action: onRetryCatalog)
        }
    }

    /// Packages exist, but the search, category or scope hides all of them.
    @ViewBuilder
    private var emptyFilterState: some View {
        let onlyScope = scope == .newOnly
            && searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && activeCategory == nil
        if onlyScope {
            LibraryStateView(
                symbol: "tray", accessory: "checkmark",
                title: L10n.tr("Yeni widget yok"),
                message: L10n.tr("Katalogdaki her widget zaten kurulu."),
                actionTitle: L10n.tr("Tüm widgetları göster"), actionSymbol: "square.grid.2x2", glass: glass,
                action: { scope = .all })
        } else {
            LibraryStateView(
                symbol: "magnifyingglass", accessory: "questionmark",
                title: L10n.tr("Widget bulunamadı"),
                message: L10n.tr("Farklı bir kelime ara veya kategori seçimini değiştir."),
                actionTitle: L10n.tr("Aramayı temizle"), actionSymbol: "xmark.circle", glass: glass,
                action: {
                    searchText = ""
                    selectedCategory = nil
                })
        }
    }

    private func packageCard(for item: WidgetLibraryPackageItem) -> some View {
        let isVisible = settings.visibleWidgets.contains(item.widget)
        let isAddBlocked = targetSlot == nil && !isVisible && !canAdd(item)
        return WidgetLibraryPackageCard(
            item: item,
            isVisible: isVisible,
            isAddBlocked: isAddBlocked,
            size: isVisible ? settings.widgetSizes[item.widget] ?? item.presentation.defaultSize : item.presentation.defaultSize,
            slotSize: targetSlot?.size,
            accent: item.isCommunity ? .indigo : accentColor(for: item.category),
            surfaceColor: settings.dashboardAppearance.widgetColor.swiftUIColor,
            helpText: actionHelpText(isVisible: isVisible, isBlocked: isAddBlocked),
            onAdd: { onPackageAdded(item.id) },
            onRemove: { onPackageRemoved(item.id) },
            onSelectForSlot: {
                if let targetSlot { onPackageSelected(item.id, targetSlot) }
            },
            isBusy: busyPackages.contains(item.id),
            isFocused: focusedCard == item.id,
            onUpdate: { onUpdatePackage(item.id) },
            onRollback: { onRollbackPackage(item.id) },
            onReport: { onReportPackage(item.id) },
            onOpenSource: { onOpenSource(item.id) }
        )
        .focusable()
        .focusEffectDisabled()
        .focused($focusedCard, equals: item.id)
    }

    private func canAdd(_ item: WidgetLibraryPackageItem) -> Bool {
        WidgetGridLayout.firstAvailablePlacement(
            for: WidgetGridLayout.span(for: item.presentation.defaultSize),
            occupied: occupiedCells(),
            canvasSize: WidgetCanvasSize.sanitized(settings.canvasSize)
        ) != nil
    }

    private func occupiedCells() -> Set<WidgetGridCell> {
        DashboardWidgetVisibilityEdit.occupiedCells(
            placements: settings.widgetPlacements,
            widgetSizes: settings.widgetSizes,
            visibleWidgets: settings.visibleWidgets.filter(WidgetCatalog.isDashboardCanvasWidget),
            packages: packagePresentations
        )
    }

    private func actionHelpText(isVisible: Bool, isBlocked: Bool) -> String {
        if targetSlot != nil {
            return L10n.tr("Bu alana ekle")
        }
        if isBlocked {
            return L10n.tr("Canvas dolu. Yer açınca eklenebilir.")
        }
        return isVisible ? L10n.tr("Widgetı panelden kaldır") : L10n.tr("Widgetı panele ekle")
    }

    private func accentColor(for category: WidgetCategory) -> Color {
        switch category {
        case .power:
            return .orange
        case .productivity:
            return .cyan
        case .media:
            return .pink
        case .planning:
            return .purple
        case .tools:
            return .mint
        }
    }

    private func icon(for category: WidgetCategory) -> String {
        switch category {
        case .power:
            return "bolt.fill"
        case .productivity:
            return "doc.on.clipboard"
        case .media:
            return "music.note"
        case .planning:
            return "calendar"
        case .tools:
            return "slider.horizontal.3"
        }
    }
}

/// The status capsule shared by the library cells (also used by the update-all sheet).
struct WidgetLibraryBadge: View {
    let text: String
    let color: Color
    let emphasized: Bool
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle
    private var glass: Bool { surfaceStyle == .glass }

    var body: some View {
        if glass {
            LibraryStatusChip(text: text, emphasized: emphasized, glass: true)
        } else {
            Text(text)
                .font(libraryFont(9, .bold, glass: false))
                .lineLimit(1)
                .padding(.horizontal, 7)
                .frame(height: 20)
                .foregroundStyle(color.opacity(emphasized ? 0.9 : 0.48))
                .background { Capsule().fill(color.opacity(emphasized ? 0.13 : 0.055)) }
        }
    }
}

/// A package's Widget Library cell; community packages get the community (indigo) tint in the solid look.
/// In template-slot mode (`slotSize` set) the cell places the package into that slot.
struct WidgetLibraryPackageCard: View {
    let item: WidgetLibraryPackageItem
    let isVisible: Bool
    let isAddBlocked: Bool
    let size: AppWidgetSize
    let slotSize: AppWidgetSize?
    let accent: Color
    let surfaceColor: Color
    let helpText: String
    let onAdd: () -> Void
    let onRemove: () -> Void
    let onSelectForSlot: () -> Void
    var isBusy = false
    var isFocused = false
    var onUpdate: () -> Void = {}
    var onRollback: () -> Void = {}
    var onReport: () -> Void = {}
    var onOpenSource: () -> Void = {}
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle
    @Environment(\.widgetPanelIsLight) private var isLight
    private var glass: Bool { surfaceStyle == .glass }

    /// A package that is not running (revoked, newer MacMaxxing needed) cannot be added; removing stays possible.
    private var addDisabled: Bool {
        isAddBlocked || isBusy || (item.unavailable != nil && !isVisible)
    }

    private var addTitle: String {
        if slotSize != nil { return L10n.tr("Bu alana ekle") }
        if isVisible { return L10n.tr("Kaldır") }
        return item.isCatalogInstall ? L10n.tr("Kur ve ekle") : L10n.tr("Ekle")
    }

    private var addSymbol: String {
        if slotSize != nil { return "plus.square.fill" }
        if isVisible { return "minus" }
        return item.isCatalogInstall ? "arrow.down.circle" : "plus"
    }

    /// The status chips: Aktif / Yüklü, Resmî, Güncelleme var, İzin gerekli.
    private var hasStatusChips: Bool {
        item.isInstalled || item.isOfficial || item.updateOffer != nil || needsPermissions
    }

    private var needsPermissions: Bool {
        !item.capabilityNames.isEmpty || !item.networkHosts.isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 9) {
                ZStack {
                    if !glass {
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .fill(accent.opacity(isVisible ? 0.2 : 0.1))
                    }
                    Image(systemName: item.presentation.systemImageName)
                        .font(.system(size: 15, weight: glass ? .regular : .semibold))
                        .foregroundStyle(glass ? AnyShapeStyle(WidgetInk.fg(isVisible ? 0.85 : 0.6)) : AnyShapeStyle(accent.opacity(isVisible ? 1 : 0.72)))
                }
                .frame(width: 36, height: 36)

                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: item.presentation.title)
                        .font(libraryFont(13, .bold, glass: glass))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .foregroundStyle(WidgetInk.fg(0.92))
                    Text(verbatim: item.isCommunity ? L10n.tr("Topluluk") : item.category.title)
                        .font(libraryFont(9, .bold, glass: glass))
                        .lineLimit(1)
                        .foregroundStyle(glass ? AnyShapeStyle(WidgetInk.fg(0.45)) : AnyShapeStyle(accent.opacity(0.72)))
                }

                Spacer(minLength: 0)
            }

            if hasStatusChips {
                LibraryFlowLayout(spacing: 5) {
                    if item.isInstalled {
                        WidgetLibraryBadge(
                            text: isVisible ? L10n.tr("Aktif") : L10n.tr("Yüklü"),
                            color: isVisible ? .green : .white, emphasized: isVisible)
                    }
                    if item.isOfficial {
                        WidgetLibraryBadge(text: L10n.tr("Resmî"), color: .cyan, emphasized: true)
                    }
                    if item.updateOffer != nil {
                        WidgetLibraryBadge(text: L10n.tr("Güncelleme var"), color: .green, emphasized: true)
                    }
                    if needsPermissions {
                        WidgetLibraryBadge(text: L10n.tr("İzin gerekli"), color: .orange, emphasized: false)
                    }
                }
            }

            WidgetLibraryPackageThumbnail(item: item, accent: accent, surfaceColor: surfaceColor)

            Text(verbatim: item.presentation.summary)
                .font(libraryFont(10, .semibold, glass: glass))
                .lineLimit(2)
                .minimumScaleFactor(0.72)
                .foregroundStyle(WidgetInk.fg(0.55))
                .frame(minHeight: 25, alignment: .topLeading)

            if item.isCommunity {
                communityNotice
            }

            permissionLines

            if let reason = item.unavailable {
                unavailableNotice(reason)
            }

            HStack(spacing: 8) {
                Text(verbatim: (slotSize ?? size).rawValue)
                    .font(libraryFont(10, .bold, glass: glass))
                    .foregroundStyle(WidgetInk.fg(0.66))
                    .padding(.horizontal, 10)
                    .frame(height: 30)
                    .libraryOutline(glass: glass)

                Spacer(minLength: 0)

                primaryButton
            }

            if isAddBlocked {
                Text(verbatim: L10n.tr("Canvas dolu. Yer açınca eklenebilir."))
                    .font(libraryFont(9, .semibold, glass: glass))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .foregroundStyle(Color.libraryWarning(isLight: isLight))
            }

            if let offer = item.updateOffer {
                updateButton(offer)
            }

            secondaryActions

            Spacer(minLength: 0)
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(cardBackground)
        .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .appInteractiveHover(scale: 1.012, cornerRadius: 18)
    }

    private var primaryButton: some View {
        let quiet = isVisible && slotSize == nil
        return Button(action: slotSize != nil ? onSelectForSlot : (isVisible ? onRemove : onAdd)) {
            Label(addTitle, systemImage: addSymbol)
                .font(libraryFont(10, .bold, glass: glass))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .padding(.horizontal, 11)
                .frame(height: 30)
                .foregroundStyle(glass
                    ? AnyShapeStyle(WidgetInk.fg(quiet ? 0.62 : 0.94))
                    : AnyShapeStyle(quiet ? Color.white.opacity(0.7) : Color.black.opacity(0.88)))
                .background {
                    if !glass {
                        Capsule().fill(addDisabled ? Color.white.opacity(0.08)
                            : (quiet ? Color.white.opacity(0.09) : accent.opacity(0.92)))
                    }
                }
                .overlay {
                    if glass {
                        Capsule().strokeBorder(WidgetInk.fg(!addDisabled && !quiet ? 0.46 : 0.16), lineWidth: 0.75)
                    }
                }
                .background {
                    if glass, !addDisabled, !quiet { Capsule().fill(WidgetInk.fg(0.10)) }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(IslandButtonStyle())
        .disabled(addDisabled)
        .opacity(addDisabled ? 0.68 : 1)
        .accessibilityLabel(isAddBlocked
            ? L10n.tr("\(item.presentation.title) widgetı canvas dolu olduğu için eklenemez")
            : (isVisible
                ? L10n.tr("\(item.presentation.title) widgetını kaldır")
                : L10n.tr("\(item.presentation.title) widgetını ekle")))
        .help(helpText)
    }

    /// Minimal glass card: a faint neutral fill and a thin top-lit edge. Solid look keeps its tinted card.
    @ViewBuilder
    private var cardBackground: some View {
        if glass {
            LibraryGlassCardSurface(selected: isVisible, focused: isFocused)
        } else {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(item.isCommunity ? Color(red: 0.058, green: 0.030, blue: 0.095).opacity(0.7) : Color.black.opacity(0.26))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(accent.opacity(isVisible ? 0.055 : 0.022))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .stroke(accent.opacity(isVisible ? 0.22 : 0.1), lineWidth: 0.75)
                )
                .overlay {
                    if isFocused {
                        RoundedRectangle(cornerRadius: 18, style: .continuous)
                            .strokeBorder(Color.white.opacity(0.7), lineWidth: 1.5)
                    }
                }
        }
    }

    private var communityNotice: some View {
        VStack(alignment: .leading, spacing: 5) {
            Label {
                Text(verbatim: L10n.tr("Topluluk widget'ı — kendi sorumluluğunuzda"))
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: "person.2.fill")
            }
            .font(libraryFont(9, .bold, glass: glass))
            .foregroundStyle(Color.libraryWarning(isLight: isLight))

            if item.sourceURL != nil {
                Button(action: onOpenSource) {
                    Label(L10n.tr("Kaynak kodunu görüntüle"), systemImage: "arrow.up.right.square")
                        .font(libraryFont(9, .bold, glass: glass))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                .buttonStyle(IslandButtonStyle())
                .foregroundStyle(glass ? AnyShapeStyle(WidgetInk.fg(0.7)) : AnyShapeStyle(accent.opacity(0.95)))
                .help(item.sourceURL?.absoluteString ?? "")
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background { if !glass { RoundedRectangle(cornerRadius: 10, style: .continuous).fill(Color.orange.opacity(0.08)) } }
    }

    @ViewBuilder
    private var permissionLines: some View {
        if needsPermissions {
            VStack(alignment: .leading, spacing: 3) {
                if !item.capabilityNames.isEmpty {
                    Label {
                        Text(verbatim: item.capabilityNames.joined(separator: ", "))
                            .lineLimit(2)
                            .truncationMode(.middle)
                    } icon: {
                        Image(systemName: "lock.shield")
                    }
                    .accessibilityLabel(L10n.tr("Yetenekler: \(item.capabilityNames.joined(separator: ", "))"))
                }
                if !item.networkHosts.isEmpty {
                    Label {
                        Text(verbatim: item.networkHosts.joined(separator: ", "))
                            .lineLimit(2)
                            .truncationMode(.middle)
                    } icon: {
                        Image(systemName: "globe")
                    }
                    .accessibilityLabel(L10n.tr("Alan adları: \(item.networkHosts.joined(separator: ", "))"))
                }
            }
            .font(libraryFont(9, .semibold, glass: glass))
            .foregroundStyle(WidgetInk.fg(0.52))
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func unavailableNotice(_ reason: PackageUnavailableReason) -> some View {
        let copy = PackageUnavailableCopy(reason)
        return VStack(alignment: .leading, spacing: 2) {
            Label {
                Text(verbatim: copy.title)
                    .fixedSize(horizontal: false, vertical: true)
            } icon: {
                Image(systemName: copy.symbol)
            }
            .font(libraryFont(9, .bold, glass: glass))
            if let detail = copy.detail {
                Text(verbatim: detail)
                    .font(libraryFont(9, .medium, glass: glass))
                    .lineLimit(3)
                    .foregroundStyle(WidgetInk.fg(0.55))
            }
        }
        .foregroundStyle(Color.libraryDanger(isLight: isLight))
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func updateButton(_ offer: WidgetUpdateOffer) -> some View {
        Button(action: onUpdate) {
            Label(
                offer.needsHostUpdate ? L10n.tr("MacMaxxing güncellemesi gerekiyor") : L10n.tr("Güncelle"),
                systemImage: offer.needsHostUpdate ? "arrow.down.app" : "arrow.triangle.2.circlepath"
            )
            .font(libraryFont(10, .bold, glass: glass))
            .lineLimit(1)
            .minimumScaleFactor(0.7)
            .frame(maxWidth: .infinity)
            .frame(height: 28)
            .foregroundStyle(glass
                ? AnyShapeStyle(WidgetInk.fg(offer.needsHostUpdate ? 0.45 : 0.88))
                : AnyShapeStyle(offer.needsHostUpdate ? Color.white.opacity(0.5) : Color.green.opacity(0.95)))
            .background { if !glass { Capsule().fill(Color.green.opacity(offer.needsHostUpdate ? 0.04 : 0.14)) } }
            .overlay {
                if glass { Capsule().strokeBorder(WidgetInk.fg(offer.needsHostUpdate ? 0.12 : 0.34), lineWidth: 0.75) }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(IslandButtonStyle())
        .disabled(offer.needsHostUpdate || isBusy)
        .help(offer.releaseNotes)
    }

    @ViewBuilder
    private var secondaryActions: some View {
        if item.canRollBack || item.canReport {
            HStack(spacing: 12) {
                if item.canRollBack {
                    linkButton(L10n.tr("Önceki sürüme dön"), symbol: "arrow.uturn.backward", action: onRollback)
                        .disabled(isBusy)
                }
                if item.canReport {
                    linkButton(L10n.tr("Şikâyet et"), symbol: "exclamationmark.bubble", action: onReport)
                }
                Spacer(minLength: 0)
            }
        }
    }

    private func linkButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(libraryFont(9, .bold, glass: glass))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .buttonStyle(IslandButtonStyle())
        .foregroundStyle(WidgetInk.fg(0.58))
    }
}

/// Package scripts only run for placed instances and a library row has no running state to draw,
/// so the library shows the host-drawn 2x2 card shell with the package's symbol and summary.
struct WidgetLibraryPackageThumbnail: View {
    let item: WidgetLibraryPackageItem
    let accent: Color
    let surfaceColor: Color

    var body: some View {
        VStack(alignment: .leading, spacing: WidgetSurfaceMetrics.contentSpacing) {
            WidgetCardHeader(
                title: item.presentation.title,
                systemImage: item.presentation.systemImageName,
                accent: accent,
                onOpenDetails: {}
            )
            WidgetCardStatePanel(
                systemImage: item.presentation.systemImageName,
                title: item.presentation.summary,
                accent: accent
            )
        }
        .padding(WidgetSurfaceMetrics.safeContentInset(for: .twoByTwo))
        .frame(width: WidgetLibraryPreviewData.side, height: WidgetLibraryPreviewData.side, alignment: .topLeading)
        .widgetCardSurface(accent: accent, intensity: 0)
        .environment(\.widgetSurfaceColor, surfaceColor)
        .widgetOuterBoundary()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
        .frame(maxWidth: .infinity, minHeight: WidgetLibraryPreviewData.side, alignment: .center)
    }
}

@MainActor
enum WidgetLibraryPreviewData {
    static let side = CGFloat(
        (2 * NotchPanelLayout.dashboardGridRowHeight) + NotchPanelLayout.dashboardGridRowSpacing
    )
}
