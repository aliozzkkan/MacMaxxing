import MacMaxxingCore
import MacMaxxingWidgetFoundation
import MacMaxxingWidgetRuntime
import SwiftUI

private struct PackageWidgetHostKey: EnvironmentKey {
    static let defaultValue: PackageWidgetHost? = nil
}

extension EnvironmentValues {
    /// The running package host. Nil in previews and tests that draw no package widgets;
    /// package tiles then show the "not available" state.
    var packageWidgetHost: PackageWidgetHost? {
        get { self[PackageWidgetHostKey.self] }
        set { self[PackageWidgetHostKey.self] = newValue }
    }
}

enum PackageWidgetSurface: Equatable {
    case card
    case detail
    case settings
}

/// Draws one package instance. The host owns every pixel of the shell (surface, header,
/// inset, loading/error states); the package recipe only fills the content area.
struct PackageWidgetTile: View {
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    let model: PackageTileModel
    let size: AppWidgetSize
    let surface: PackageWidgetSurface
    let onAction: (String, JSONValue) -> Void
    let onOpenDetails: () -> Void
    /// The instance's appearance preferences (`widgetPreferences[.package(id)]`): its own
    /// surface and action colours, card opacity and content text size. Nil keeps the
    /// environment's colours and `fontScale`.
    var appearance: WidgetPreferences?
    var fontScale: Double = 1
    var onClose: (() -> Void)?
    /// The "İzinleri gözden geçir" button of a tile that waits for permission.
    var onReviewPermissions: (() -> Void)?

    var body: some View {
        surfaceBody.modifier(PackageWidgetAppearanceModifier(appearance: appearance))
    }

    @ViewBuilder
    private var surfaceBody: some View {
        switch surface {
        case .card: card
        case .detail: detail
        case .settings: settingsForm
        }
    }

    /// Content text scale: the appearance preference when given, else `fontScale`. Titles never scale.
    private var contentFontScale: Double {
        appearance.map { Double($0.fontSizePercentage) / 100 } ?? fontScale
    }

    private var accent: Color {
        let own = appearance.flatMap(WidgetAppearancePreferences.actionColor(in:))?.swiftUIColor
        return model.accent.color(actionColor: own ?? actionColor)
    }
    private var span: WidgetGridSpan { WidgetGridLayout.span(for: size) }

    // MARK: Card

    private var card: some View {
        Group {
            if span.rows == 1 && span.columns <= 2 {
                compactCard
            } else if span.rows == 1 {
                HStack(alignment: .center, spacing: WidgetSurfaceMetrics.contentSpacing) {
                    WidgetCompactHeader(
                        title: model.title,
                        systemImage: model.symbol,
                        accent: accent,
                        onOpenDetails: onOpenDetails
                    )
                    .layoutPriority(1)
                    content(view: model.envelope.views[size.rawValue], expanded: false)
                }
            } else {
                VStack(alignment: .leading, spacing: WidgetSurfaceMetrics.contentSpacing) {
                    WidgetCardHeader(
                        title: model.title,
                        systemImage: model.symbol,
                        accent: accent,
                        onOpenDetails: onOpenDetails
                    )
                    content(view: model.envelope.views[size.rawValue], expanded: span.rows >= 3)
                }
            }
        }
        .padding(WidgetSurfaceMetrics.safeContentInset(for: size))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.widgetContentExpanded, span.rows >= 3 && span.columns >= 3)
        .widgetCardSurface(accent: accent, intensity: 0)
    }

    // MARK: Compact chrome (1x1, 2x1)

    /// True when this size's recipe draws nothing (missing, a lone spacer) and the package runs normally:
    /// the host then shows the widget's icon and name itself.
    private var showsIconFace: Bool {
        guard model.status == .running, model.unavailable == nil else { return false }
        return model.envelope.views[size.rawValue]?.isBlank ?? false
    }

    /// 1x1 and 2x1 leave no room for a title: only an accent icon badge (which opens the details)
    /// and the recipe, which is centred in the rest of the tile. A blank recipe shows the icon large
    /// with the name as one small caption (1x1) or beside it (2x1).
    @ViewBuilder
    private var compactCard: some View {
        let isSquare = span.columns == 1
        let view = model.envelope.views[size.rawValue]
        if showsIconFace {
            if isSquare {
                Button(action: onOpenDetails) {
                    VStack(spacing: 5) {
                        Image(systemName: model.symbol)
                            .font(.system(size: 30, weight: .semibold))
                            .foregroundStyle(accent)
                            .minimumScaleFactor(0.5)
                        Text(verbatim: model.title)
                            .widgetTitleFont(size: 10, weight: .bold)
                            .lineLimit(1)
                            .minimumScaleFactor(0.55)
                            .foregroundStyle(WidgetInk.fg(0.6))
                            .padding(.horizontal, 3)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .widgetInteractiveHover(scale: 1.018, cornerRadius: 10)
                .help(L10n.tr("Widget detaylarını aç"))
                .accessibilityLabel(Text(verbatim: model.title))
            } else {
                Button(action: onOpenDetails) {
                    HStack(spacing: 10) {
                        PackageIconBadge(symbol: model.symbol, accent: accent, side: 34)
                        Text(verbatim: model.title)
                            .widgetTitleFont(size: 13, weight: .bold)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .foregroundStyle(WidgetInk.fg(0.78))
                        Spacer(minLength: 0)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .widgetInteractiveHover(scale: 1.018, cornerRadius: 10)
                .help(L10n.tr("Widget detaylarını aç"))
                .accessibilityLabel(Text(verbatim: model.title))
            }
        } else if isSquare {
            VStack(alignment: .leading, spacing: 2) {
                badgeButton(side: 20)
                content(view: view, expanded: false, alignment: .center)
            }
        } else {
            HStack(alignment: .center, spacing: 10) {
                badgeButton(side: 28)
                content(view: view, expanded: false, alignment: .leading)
            }
        }
    }

    private func badgeButton(side: CGFloat) -> some View {
        Button(action: onOpenDetails) {
            PackageIconBadge(symbol: model.symbol, accent: accent, side: side)
        }
        .buttonStyle(.plain)
        .widgetInteractiveHover(scale: 1.04, cornerRadius: 8)
        .help(L10n.tr("Widget detaylarını aç"))
        .accessibilityLabel(Text(verbatim: model.title))
    }

    // MARK: Detail

    private var detail: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: model.symbol)
                    .font(.system(size: 15, weight: .bold))
                    .foregroundStyle(WidgetSurfaceMetrics.headerIconColor)
                    .frame(width: 24)
                Text(model.title)
                    .widgetTitleFont(size: 17, weight: .bold)
                    .lineLimit(1)
                    .foregroundStyle(WidgetInk.fg(0.92))
                Spacer(minLength: 8)
                if let onClose {
                    Button(action: onClose) {
                        Image(systemName: "xmark")
                            .font(.system(size: 12, weight: .bold))
                            .frame(width: 30, height: 30)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(WidgetInk.fg(0.72))
                    .background(Circle().fill(WidgetInk.fg(0.08)))
                    .widgetInteractiveHover(cornerRadius: 999)
                    .help(L10n.tr("Kapat"))
                    .accessibilityLabel(L10n.tr("Kapat"))
                }
            }
            .background(AppWindowDragArea())
            content(view: model.envelope.views["detail"], expanded: true)
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .environment(\.widgetContentExpanded, true)
        .background(islandPopupBackground(accent: accent))
    }

    // MARK: Settings

    @ViewBuilder
    private var settingsForm: some View {
        if let view = model.envelope.views["settings"] {
            recipe(view)
        } else {
            Text(verbatim: L10n.tr("Bu widget'ın ek ayarı yok"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(WidgetInk.fg(0.5))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: Content states

    @ViewBuilder
    private func content(view: WidgetViewNode?, expanded: Bool, alignment: Alignment = .topLeading) -> some View {
        if let reason = model.unavailable, reason != .missing {
            unavailablePanel(reason, expanded: expanded)
        } else {
            statusContent(view: view, expanded: expanded, alignment: alignment)
        }
    }

    @ViewBuilder
    private func unavailablePanel(_ reason: PackageUnavailableReason, expanded: Bool) -> some View {
        let copy = PackageUnavailableCopy(reason)
        VStack(spacing: 6) {
            WidgetCardStatePanel(
                systemImage: copy.symbol,
                title: copy.title,
                detail: copy.detail,
                accent: .orange,
                expanded: expanded,
                compact: size == .oneByOne
            )
            if copy.offersPermissionReview, let onReviewPermissions {
                Button(action: onReviewPermissions) {
                    Text(verbatim: L10n.tr("İzinleri gözden geçir"))
                        .font(.system(size: size == .oneByOne ? 9 : 11, weight: .semibold, design: .rounded))
                        .lineLimit(size == .oneByOne ? 1 : nil)
                        .minimumScaleFactor(size == .oneByOne ? 0.6 : 1)
                        .padding(.horizontal, size == .oneByOne ? 4 : 10)
                        .padding(.vertical, 4)
                        .background { if surfaceStyle != .glass { Capsule().fill(WidgetInk.fg(0.12)) } }
                        .overlay { if surfaceStyle == .glass { Capsule().strokeBorder(WidgetInk.fg(0.12), lineWidth: 1) } }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .foregroundStyle(WidgetInk.fg(0.9))
                .widgetInteractiveHover(cornerRadius: 999)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    @ViewBuilder
    private func statusContent(view: WidgetViewNode?, expanded: Bool, alignment: Alignment = .topLeading) -> some View {
        switch model.status {
        case .starting:
            PackageWidgetLoadingView(accent: accent, compact: span.rows == 1 && surface == .card)
        case .running:
            if let view {
                recipe(view, alignment: alignment)
            } else {
                WidgetCardStatePanel(
                    systemImage: "rectangle.dashed",
                    title: L10n.tr("Bu boyut desteklenmiyor"),
                    accent: accent,
                    expanded: expanded,
                compact: size == .oneByOne
                )
            }
        case .failed(let message):
            WidgetCardStatePanel(
                systemImage: surfaceStyle == .glass ? "exclamationmark.circle" : "exclamationmark.triangle",
                title: message,
                accent: .orange,
                expanded: expanded,
                compact: size == .oneByOne
            )
        case .suspended(let until, _):
            WidgetCardStatePanel(
                systemImage: "pause.circle",
                title: L10n.tr("Widget geçici olarak durduruldu"),
                detail: L10n.tr("\(until.formatted(date: .omitted, time: .shortened)) sonra yeniden denenecek"),
                accent: .orange,
                expanded: expanded,
                compact: size == .oneByOne
            )
        }
    }

    private func recipe(_ node: WidgetViewNode, alignment: Alignment = .topLeading) -> some View {
        WidgetRecipeView(
            node: node,
            state: model.state,
            locale: model.locale,
            accent: model.accent,
            fontScale: contentFontScale,
            alignment: alignment,
            onAction: onAction
        )
    }
}

/// The small accent icon tile that stands in for the title on 1x1 and 2x1 tiles.
struct PackageIconBadge: View {
    let symbol: String
    let accent: Color
    let side: CGFloat
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    var body: some View {
        // Liquid Glass: a quiet monochrome symbol, no tinted tile.
        Image(systemName: symbol)
            .font(.system(size: side * 0.5, weight: .bold))
            .foregroundStyle(surfaceStyle == .glass ? AnyShapeStyle(WidgetInk.fg(0.6)) : AnyShapeStyle(WidgetSurfaceMetrics.headerIconColor))
            .frame(width: side, height: side)
            .background {
                if surfaceStyle != .glass {
                    RoundedRectangle(cornerRadius: side * 0.3, style: .continuous).fill(WidgetSurfaceMetrics.headerIconColor.opacity(0.16))
                }
            }
            .accessibilityHidden(true)
    }
}

/// The words and symbol of a tile whose package does not run.
struct PackageUnavailableCopy: Equatable {
    let symbol: String
    let title: String
    let detail: String?
    let offersPermissionReview: Bool

    init(_ reason: PackageUnavailableReason, languages: [String] = PackageWidgetLocale.currentLanguages) {
        switch reason {
        case .missing:
            symbol = "puzzlepiece.extension"
            title = L10n.tr("Widget kullanılamıyor")
            detail = nil
            offersPermissionReview = false
        case .revoked(let revocation):
            symbol = "nosign"
            title = L10n.tr("Widget iptal edildi")
            detail = Self.reasonText(revocation, languages: languages) ?? L10n.tr("Bu sürüm artık güvenli kabul edilmiyor.")
            offersPermissionReview = false
        case .needsPermission(let capabilities, let hosts):
            symbol = "lock.shield"
            title = L10n.tr("İzin gerekiyor")
            let names = (capabilities + hosts).joined(separator: ", ")
            detail = L10n.tr("Bu widget şunlar için onay istiyor: \(names)")
            offersPermissionReview = true
        case .hostUpdateRequired(let needs):
            symbol = "arrow.down.app"
            title = L10n.tr("MacMaxxing güncellemesi gerekiyor")
            detail = L10n.tr("Gerekli: \(needs.sorted().joined(separator: ", "))")
            offersPermissionReview = false
        }
    }

    /// The revocation reason in the user's language, then English, then any.
    static func reasonText(_ revocation: WidgetRevocation, languages: [String]) -> String? {
        for language in languages {
            let code = language.split(separator: "-").first.map(String.init) ?? language
            if let text = revocation.reason[language] ?? revocation.reason[code], !text.isEmpty { return text }
        }
        return revocation.reason["en"] ?? revocation.reason.sorted { $0.key < $1.key }.first?.value
    }
}

/// Applies a package instance's own colours and card opacity over the dashboard's.
private struct PackageWidgetAppearanceModifier: ViewModifier {
    let appearance: WidgetPreferences?

    func body(content: Content) -> some View {
        if let appearance {
            content
                .modifier(OptionalColorEnvironment(color: WidgetAppearancePreferences.surfaceColor(in: appearance)?.swiftUIColor, keyPath: \.widgetSurfaceColor))
                .modifier(OptionalColorEnvironment(color: WidgetAppearancePreferences.actionColor(in: appearance)?.swiftUIColor, keyPath: \.widgetActionColor))
                .environment(\.widgetSurfaceOpacity, Double(WidgetAppearancePreferences.opacityPercentage(in: appearance)) / 100)
                .environment(\.widgetDetailSurfaceOpacity, Double(WidgetAppearancePreferences.detailOpacityPercentage(in: appearance)) / 100)
        } else {
            content
        }
    }
}

private struct OptionalColorEnvironment: ViewModifier {
    let color: Color?
    let keyPath: WritableKeyPath<EnvironmentValues, Color>

    func body(content: Content) -> some View {
        if let color {
            content.environment(keyPath, color)
        } else {
            content
        }
    }
}

/// The host's loading state for package tiles.
struct PackageWidgetLoadingView: View {
    let accent: Color
    var compact = false

    var body: some View {
        HStack(spacing: 8) {
            ProgressView()
                .controlSize(.small)
                .tint(accent)
            if !compact {
                Text(verbatim: L10n.tr("Widget hazırlanıyor"))
                    .widgetFont(size: WidgetSurfaceMetrics.bodyFontSize, weight: .semibold, design: .rounded)
                    .lineLimit(1)
                    .foregroundStyle(WidgetInk.fg(0.5))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }
}

// MARK: - Host-connected views

/// A canvas tile bound to the running host.
struct PackageWidgetInstanceView: View {
    @Environment(\.packageWidgetHost) private var host
    let instance: WidgetInstanceID
    let size: AppWidgetSize
    /// `widgetPreferences[instance.widget]`: the instance's colours, opacity and text size.
    var appearance: WidgetPreferences?
    let onOpenDetails: () -> Void

    var body: some View {
        if let host {
            ObservedPackageWidgetTile(host: host, instance: instance, size: size, appearance: appearance, onOpenDetails: onOpenDetails)
        } else {
            PackageWidgetTile(
                model: .unavailable(instance.widget.packageID ?? WidgetPackageID(rawValue: "")),
                size: size,
                surface: .card,
                onAction: { _, _ in },
                onOpenDetails: onOpenDetails,
                appearance: appearance
            )
        }
    }
}

private struct ObservedPackageWidgetTile: View {
    @ObservedObject var host: PackageWidgetHost
    let instance: WidgetInstanceID
    let size: AppWidgetSize
    let appearance: WidgetPreferences?
    let onOpenDetails: () -> Void

    var body: some View {
        PackageWidgetTile(
            model: host.tiles[instance] ?? .unavailable(instance.widget.packageID ?? WidgetPackageID(rawValue: "")),
            size: size,
            surface: .card,
            onAction: { action, payload in host.send(action, payload: payload, to: instance) },
            onOpenDetails: onOpenDetails,
            appearance: appearance,
            onReviewPermissions: { host.requestPermissionReview(for: instance.widget.packageID ?? WidgetPackageID(rawValue: "")) }
        )
        .packageHostBridges(host: host, instance: instance)
    }
}

/// The detail popup for a package instance.
struct PackageWidgetDetailPopup: View {
    @Environment(\.packageWidgetHost) private var host
    let instance: WidgetInstanceID
    var appearance: WidgetPreferences?
    /// The instance's grid size; native details that depend on it (AI Usage) read it from here.
    var size: AppWidgetSize = .fourByFour
    let onClose: () -> Void

    var body: some View {
        if let host {
            ObservedPackageWidgetDetail(host: host, instance: instance, size: size, appearance: appearance, onClose: onClose)
        } else {
            PackageWidgetTile(
                model: .unavailable(instance.widget.packageID ?? WidgetPackageID(rawValue: "")),
                size: .fourByFour,
                surface: .detail,
                onAction: { _, _ in },
                onOpenDetails: {},
                appearance: appearance,
                onClose: onClose
            )
        }
    }
}

private struct ObservedPackageWidgetDetail: View {
    @ObservedObject var host: PackageWidgetHost
    let instance: WidgetInstanceID
    let size: AppWidgetSize
    let appearance: WidgetPreferences?
    let onClose: () -> Void

    var body: some View {
        if let native = OfficialPackageDetails.entry(for: instance, in: host) {
            OfficialDetailSurface(
                entry: native.entry,
                content: native.entry.make(OfficialDetailContext(
                    instance: instance,
                    title: native.model.title,
                    symbol: native.model.symbol,
                    sources: host.officialSources,
                    onClose: onClose,
                    settings: native.model.settings,
                    size: size,
                    updateSetting: { key, value in host.updateSetting(key, value: value, for: instance) }
                ))
            )
        } else {
            recipeDetail
        }
    }

    private var recipeDetail: some View {
        PackageWidgetTile(
            model: host.tiles[instance] ?? .unavailable(instance.widget.packageID ?? WidgetPackageID(rawValue: "")),
            size: .fourByFour,
            surface: .detail,
            onAction: { action, payload in host.send(action, payload: payload, to: instance) },
            onOpenDetails: {},
            appearance: appearance,
            onClose: onClose,
            onReviewPermissions: { host.requestPermissionReview(for: instance.widget.packageID ?? WidgetPackageID(rawValue: "")) }
        )
        .packageHostBridges(host: host, instance: instance)
    }
}

/// The right-click "Widget ayarları" panel for a package instance. Package settings go through
/// the host (the same `packageWidgetSettings` value the Settings window edits); appearance goes
/// to `widgetPreferences[instance.widget]` through `onPreferencesChanged`.
struct PackageWidgetSettingsPopup: View {
    @Environment(\.packageWidgetHost) private var host
    @Environment(\.widgetActionColor) private var actionColor
    let instance: WidgetInstanceID
    let size: AppWidgetSize
    let canvasSize: WidgetCanvasSize
    let preferences: WidgetPreferences
    let onPreferencesChanged: (WidgetPreferences) -> Void
    /// Drops the instance's package settings and appearance preferences in one save.
    let onReset: () -> Void
    let onClose: () -> Void
    let onSizeChanged: (AppWidgetSize) -> Void

    var body: some View {
        if let host {
            ObservedPackageWidgetSettings(
                host: host,
                instance: instance,
                size: size,
                canvasSize: canvasSize,
                accent: actionColor,
                preferences: preferences,
                onPreferencesChanged: onPreferencesChanged,
                onReset: onReset,
                onClose: onClose,
                onSizeChanged: onSizeChanged
            )
        } else {
            PackageWidgetSettingsContent(
                model: .unavailable(instance.widget.packageID ?? WidgetPackageID(rawValue: "")),
                size: size,
                allowedSizes: WidgetCatalog.allowedSizes(for: instance.widget, canvasSize: canvasSize),
                accent: actionColor,
                preferences: preferences,
                onAction: { _, _ in },
                onPreferencesChanged: onPreferencesChanged,
                onReset: onReset,
                onClose: onClose,
                onSizeChanged: onSizeChanged
            )
        }
    }
}

private struct ObservedPackageWidgetSettings: View {
    @ObservedObject var host: PackageWidgetHost
    let instance: WidgetInstanceID
    let size: AppWidgetSize
    let canvasSize: WidgetCanvasSize
    let accent: Color
    let preferences: WidgetPreferences
    let onPreferencesChanged: (WidgetPreferences) -> Void
    let onReset: () -> Void
    let onClose: () -> Void
    let onSizeChanged: (AppWidgetSize) -> Void

    var body: some View {
        PackageWidgetSettingsContent(
            model: host.tiles[instance] ?? .unavailable(instance.widget.packageID ?? WidgetPackageID(rawValue: "")),
            size: size,
            allowedSizes: WidgetCatalog.allowedSizes(for: instance.widget, canvasSize: canvasSize, packages: host.presentations),
            accent: accent,
            preferences: preferences,
            onAction: { action, payload in host.send(action, payload: payload, to: instance) },
            onPreferencesChanged: onPreferencesChanged,
            onReset: onReset,
            onClose: onClose,
            onSizeChanged: onSizeChanged
        )
        .packageHostBridges(host: host, instance: instance)
    }
}

struct PackageWidgetSettingsContent: View {
    @Environment(\.widgetSurfaceColor) private var dashboardSurfaceColor
    @Environment(\.widgetActionColor) private var dashboardActionColor

    let model: PackageTileModel
    let size: AppWidgetSize
    let allowedSizes: [AppWidgetSize]
    let accent: Color
    let onAction: (String, JSONValue) -> Void
    let onPreferencesChanged: (WidgetPreferences) -> Void
    let onReset: () -> Void
    let onClose: () -> Void
    let onSizeChanged: (AppWidgetSize) -> Void
    @State private var preferences: WidgetPreferences

    init(
        model: PackageTileModel,
        size: AppWidgetSize,
        allowedSizes: [AppWidgetSize],
        accent: Color,
        preferences: WidgetPreferences,
        onAction: @escaping (String, JSONValue) -> Void,
        onPreferencesChanged: @escaping (WidgetPreferences) -> Void,
        onReset: @escaping () -> Void,
        onClose: @escaping () -> Void,
        onSizeChanged: @escaping (AppWidgetSize) -> Void
    ) {
        self.model = model
        self.size = size
        self.allowedSizes = allowedSizes
        self.accent = accent
        self.onAction = onAction
        self.onPreferencesChanged = onPreferencesChanged
        self.onReset = onReset
        self.onClose = onClose
        self.onSizeChanged = onSizeChanged
        _preferences = State(initialValue: preferences)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(PackageWidgetSettingsSection.sections(isAvailable: model.isInstalled), id: \.self) { item in
                        switch item {
                        case .size:
                            section(title: L10n.tr("Boyut"), icon: "aspectratio") {
                                PackageWidgetSizePicker(size: size, allowedSizes: allowedSizes, accent: accent, onSizeChanged: onSizeChanged)
                            }
                        case .appearance:
                            section(title: L10n.tr("Görünüm"), icon: "rectangle.3.group") {
                                WidgetAppearanceSettingsSection(
                                    preferences: preferencesBinding,
                                    dashboardSurfaceColor: dashboardSurfaceColor,
                                    dashboardActionColor: dashboardActionColor
                                )
                            }
                        case .content:
                            section(title: L10n.tr("İçerik"), icon: "slider.horizontal.3") {
                                PackageWidgetTile(
                                    model: model,
                                    size: size,
                                    surface: .settings,
                                    onAction: onAction,
                                    onOpenDetails: {}
                                )
                            }
                        }
                    }
                }
                .padding(.trailing, 4)
            }
            .appScrollStyle()

            HStack {
                Button(L10n.tr("Varsayılana dön")) {
                    // Local state only: `onReset` saves the cleared appearance and settings together.
                    preferences = WidgetPreferences()
                    onReset()
                }
                .buttonStyle(.plain)
                .foregroundStyle(WidgetInk.fg(0.58))

                Spacer()

                Button(L10n.tr("Bitti"), action: onClose)
                    .buttonStyle(.plain)
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .foregroundStyle(.black.opacity(0.82))
                    .padding(.horizontal, 18)
                    .frame(height: 34)
                    .background(Capsule().fill(accent))
            }
        }
        .padding(20)
        .background(islandPopupBackground(accent: accent))
    }

    /// User edits save at once; a reset only updates the local copy (see "Varsayılana dön").
    private var preferencesBinding: Binding<WidgetPreferences> {
        Binding(
            get: { preferences },
            set: { value in
                preferences = value
                onPreferencesChanged(value)
            }
        )
    }

    private var header: some View {
        HStack(spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(accent.opacity(0.15))
                Image(systemName: model.symbol)
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(accent)
            }
            .frame(width: 46, height: 46)

            VStack(alignment: .leading, spacing: 3) {
                Text(model.title)
                    .font(.system(size: 19, weight: .bold, design: .rounded))
                    .lineLimit(1)
                    .foregroundStyle(.white)
                Text(verbatim: L10n.tr("Yalnızca bu widget’a uygulanır"))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(WidgetInk.fg(0.44))
            }

            Spacer()

            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 34, height: 34)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .foregroundStyle(WidgetInk.fg(0.72))
            .background(Circle().fill(WidgetInk.fg(0.08)))
            .accessibilityLabel(L10n.tr("Kapat"))
        }
    }

    private func section<Content: View>(title: String, icon: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(title, systemImage: icon)
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(WidgetInk.fg(0.72))
            content()
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(WidgetInk.fg(0.10), lineWidth: 1)
        )
    }
}

/// Size choice for a package: only the sizes the package declares (and the canvas fits).
struct PackageWidgetSizePicker: View {
    let size: AppWidgetSize
    let allowedSizes: [AppWidgetSize]
    let accent: Color
    let onSizeChanged: (AppWidgetSize) -> Void

    var body: some View {
        if allowedSizes.isEmpty {
            Text(verbatim: L10n.tr("Widget kullanılamıyor"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(WidgetInk.fg(0.5))
        } else {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 52), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(allowedSizes, id: \.self) { option in
                    Button {
                        onSizeChanged(option)
                    } label: {
                        Text(option.rawValue)
                            .font(.system(size: 11, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(option == size ? AnyShapeStyle(accent) : AnyShapeStyle(WidgetInk.fg(0.66)))
                            .frame(maxWidth: .infinity, minHeight: 30)
                            .background(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .strokeBorder(option == size ? AnyShapeStyle(accent) : AnyShapeStyle(WidgetInk.fg(0.14)), lineWidth: 1)
                            )
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .widgetInteractiveHover(scale: 1.02, cornerRadius: 10)
                    .accessibilityLabel(L10n.tr("\(option.rawValue) widget boyutu"))
                    .accessibilityAddTraits(option == size ? .isSelected : [])
                }
            }
        }
    }
}
