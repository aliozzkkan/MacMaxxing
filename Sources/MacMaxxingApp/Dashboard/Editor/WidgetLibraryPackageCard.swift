import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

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
