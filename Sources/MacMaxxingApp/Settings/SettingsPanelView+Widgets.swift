import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

extension SettingsPanelView {
    var widgetSection: some View {
        settingsCard(title: L10n.tr("Widgetlar"), systemImage: "square.grid.2x2") {
            VStack(spacing: 10) {
                // Read so a host presentation change re-evaluates the package rows (keeping their identity).
                let _ = hostRevision
                ForEach(visibleWidgets.compactMap(\.packageID), id: \.self) { id in
                    VStack(spacing: 8) {
                        packageWidgetRow(id)
                        if expandedPackageSettings == id {
                            packageWidgetEditor(id)
                                .transition(.opacity.combined(with: .move(edge: .top)))
                        }
                    }
                }
            }
            // Package rows read installed records from the host; refresh them when those change
            // (not on every tile update, which would rebuild the rows constantly).
            .onReceive(packagePresentationChanges) { _ in hostRevision &+= 1 }
        }
    }

    // MARK: Package widgets

    var packagePresentationChanges: AnyPublisher<Void, Never> {
        guard let packageHost else { return Empty().eraseToAnyPublisher() }
        // @Published emits before the change lands; deliver on the next turn so rows read the new value.
        return packageHost.$presentations.removeDuplicates().dropFirst()
            .receive(on: RunLoop.main).map { _ in () }.eraseToAnyPublisher()
    }

    /// Only explicit removals here (row removal, page delete) are recorded, so a bundled
    /// package the user took off every page is not reinstalled at the next launch.
    func recordBundledPackageRemovals(before: [DashboardPage], after: [DashboardPage]) {
        removedBundledPackages = PackageWidgetHost.removedBundledPackages(
            previous: before,
            next: after,
            removed: removedBundledPackages,
            origin: { packageHost?.record(for: $0)?.origin }
        )
    }

    func packageWidgetRow(_ id: WidgetPackageID) -> some View {
        let presentation = packageHost?.record(for: id)?.envelope.manifest.presentation
        let title = presentation?.title ?? L10n.tr("Paket widget'ı")
        return HStack(spacing: 10) {
            Button {
                let before = dashboardPagesWithCurrentDraft
                visibleWidgets.removeAll { $0 == .package(id) }
                if expandedPackageSettings == id { expandedPackageSettings = nil }
                recordBundledPackageRemovals(before: before, after: dashboardPagesWithCurrentDraft)
            } label: {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
            }
            .buttonStyle(.plain)
            .appInteractiveHover()
            .foregroundStyle(Color.green)
            .accessibilityLabel(L10n.tr("\(title) görünürlüğü"))
            .help(L10n.tr("Widget'ı bu sayfadan kaldır"))

            Image(systemName: presentation?.systemImageName ?? "puzzlepiece.extension")
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(Color.green)
                .frame(width: 24, height: 24)
                .background(Circle().fill(controlSurfaceColor))

            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(primaryTextColor)
                Text(presentation == nil ? L10n.tr("Widget kullanılamıyor") : L10n.tr("paket widget'ı - bu sayfada"))
                    .font(.system(size: 10, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryTextColor)
            }

            Spacer(minLength: 0)

            // Also for a package that is not installed: its size and appearance stay editable.
            Button {
                withAnimation(.easeOut(duration: 0.16)) {
                    expandedPackageSettings = expandedPackageSettings == id ? nil : id
                }
            } label: {
                Image(systemName: expandedPackageSettings == id ? "slider.horizontal.3" : "gearshape")
            }
            .buttonStyle(.plain)
            .appInteractiveHover()
            .foregroundStyle(primaryTextColor.opacity(0.76))
            .accessibilityLabel(L10n.tr("\(title) ayarları"))
            .help(L10n.tr("Bu widget'ı özelleştir"))
        }
        .padding(12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Color.green.opacity(0.10))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(Color.green.opacity(0.22), lineWidth: 1)
        )
    }

    /// Edits the same `packageWidgetSettings` value as the right-click panel (through the draft,
    /// saved like every other setting here) and the shared appearance preferences under
    /// `widgetPreferences[.package(id)]`. "Varsayılana dön" drops both.
    func packageWidgetEditor(_ id: WidgetPackageID) -> some View {
        let envelope = packageHost?.record(for: id)?.envelope
        let widget = DashboardWidgetID.package(id)
        let instance = WidgetInstanceID(pageID: activeDashboardPageID, widget: widget)
        let key = instance.storageKey
        let canvas = WidgetCanvasSize(columns: canvasColumns, rows: canvasRows)
        let size = widgetSizes[widget]
            ?? WidgetGridLayout.defaultSize(for: widget, packages: packageHost?.presentations ?? [:])
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(verbatim: L10n.tr("Widget ayarları"))
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                Spacer()
                Button(L10n.tr("Varsayılana dön")) {
                    packageWidgetSettings[key] = nil
                    widgetPreferences[widget] = nil
                }
                .buttonStyle(.plain)
                .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 12) {
                ForEach(PackageWidgetSettingsSection.sections(isAvailable: envelope != nil), id: \.self) { item in
                    switch item {
                    case .size:
                        PackageWidgetSizePicker(
                            size: size,
                            allowedSizes: WidgetCatalog.allowedSizes(
                                for: widget,
                                canvasSize: canvas,
                                packages: packageHost?.presentations ?? [:]
                            ),
                            accent: dashboardButtonColor,
                            onSizeChanged: { widgetSizes[widget] = $0 }
                        )
                    case .appearance:
                        WidgetAppearanceSettingsSection(
                            preferences: packageAppearanceBinding(widget),
                            dashboardSurfaceColor: dashboardWidgetColor,
                            dashboardActionColor: dashboardButtonColor
                        )
                    case .content:
                        if let envelope {
                            packageContentSettings(envelope, instance: instance)
                        }
                    }
                }
            }
            .padding(14)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.black.opacity(0.86)))
            .environment(\.colorScheme, .dark)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(rowSurfaceColor))
    }

    func packageContentSettings(_ envelope: WidgetPackageEnvelope, instance: WidgetInstanceID) -> some View {
        let key = instance.storageKey
        let resolved = PackageWidgetSettings.resolved(manifest: envelope.manifest, stored: packageWidgetSettings[key])
        let model = PackageTileModel(
            title: PackageWidgetLocale.presentation(of: envelope).title,
            symbol: envelope.manifest.presentation.systemImageName,
            accent: PackageWidgetAccent.role(for: envelope.manifest.presentation),
            envelope: envelope,
            // The live script state when the instance runs, so recipes bound to it render here too.
            state: PackageWidgetSettings.mirroring(resolved, into: packageHost?.tiles[instance]?.state),
            status: .running,
            locale: PackageWidgetLocale.select(from: envelope.locales, languages: PackageWidgetLocale.currentLanguages)
        )
        return PackageWidgetTile(
            model: model,
            size: widgetSizes[instance.widget] ?? envelope.manifest.presentation.defaultSize,
            surface: .settings,
            onAction: { action, payload in
                guard let values = PackageWidgetSettings.applying(
                    action: action,
                    payload: payload,
                    to: packageWidgetSettings[key],
                    manifest: envelope.manifest
                ) else { return }
                packageWidgetSettings[key] = values
            },
            onOpenDetails: {}
        )
    }

    func packageAppearanceBinding(_ widget: DashboardWidgetID) -> Binding<WidgetPreferences> {
        Binding(
            get: { widgetPreferences[widget] ?? WidgetPreferences() },
            set: { widgetPreferences[widget] = WidgetPreferences.sanitized($0) }
        )
    }

    /// The widgets the settings list: every package widget of the page being edited.
    /// "Tüm widgetlar": bütün dashboard sayfalarındaki ve ada ana ekranındaki paket widgetlar.
    var manageableWidgets: [DashboardWidgetID] {
        Self.bulkAppearanceWidgets(pages: dashboardPagesWithCurrentDraft, islandHome: IslandModel.shared.homeLayout)
    }

    /// Toplu görünüm ayarlarının (opaklık, detay opaklığı) yazdığı paket widgetlar: önce sayfalar sırasıyla,
    /// sonra ada ana ekranı; her widget bir kez. Yerleşik widgetlar görünüm tercihi taşımadığından dışarıda kalır.
    static func bulkAppearanceWidgets(pages: [DashboardPage], islandHome: IslandHomeLayout) -> [DashboardWidgetID] {
        var seen = Set<DashboardWidgetID>()
        let fromPages = pages.flatMap(\.visibleWidgets)
        let fromHome = islandHome.packageIDs.map { DashboardWidgetID.package($0) }
        return (fromPages + fromHome).filter { $0.packageID != nil && seen.insert($0).inserted }
    }

    var bulkWidgetOpacityValues: [Int] {
        manageableWidgets.map { widget in
            WidgetAppearancePreferences.opacityPercentage(in: widgetPreferences[widget] ?? WidgetPreferences())
        }
    }

    var commonWidgetOpacityPercentage: Int? {
        guard let firstValue = bulkWidgetOpacityValues.first,
              bulkWidgetOpacityValues.allSatisfy({ $0 == firstValue }) else {
            return nil
        }
        return firstValue
    }

    var bulkWidgetOpacityTitle: String {
        commonWidgetOpacityPercentage.map { "%\($0)" } ?? L10n.tr("Karışık")
    }

    var bulkWidgetOpacityBinding: Binding<Double> {
        Binding(
            get: {
                if let commonWidgetOpacityPercentage {
                    return Double(commonWidgetOpacityPercentage)
                }
                let values = bulkWidgetOpacityValues
                guard !values.isEmpty else {
                    return Double(WidgetAppearancePreferences.defaultOpacityPercentage)
                }
                return Double(values.reduce(0, +)) / Double(values.count)
            },
            set: { opacity in
                let percentage = Int(opacity.rounded())
                for widget in manageableWidgets {
                    var preference = widgetPreferences[widget] ?? WidgetPreferences()
                    preference.integerOptions[WidgetAppearancePreferences.opacityPercentageKey] = percentage
                    widgetPreferences[widget] = preference
                }
            }
        )
    }

    var bulkWidgetDetailOpacityValues: [Int] {
        manageableWidgets.map { widget in
            WidgetAppearancePreferences.detailOpacityPercentage(in: widgetPreferences[widget] ?? WidgetPreferences())
        }
    }

    var commonWidgetDetailOpacityPercentage: Int? {
        guard let firstValue = bulkWidgetDetailOpacityValues.first,
              bulkWidgetDetailOpacityValues.allSatisfy({ $0 == firstValue }) else {
            return nil
        }
        return firstValue
    }

    var bulkWidgetDetailOpacityTitle: String {
        commonWidgetDetailOpacityPercentage.map { "%\($0)" } ?? L10n.tr("Karışık")
    }

    var bulkWidgetDetailOpacityBinding: Binding<Double> {
        Binding(
            get: {
                if let commonWidgetDetailOpacityPercentage {
                    return Double(commonWidgetDetailOpacityPercentage)
                }
                let values = bulkWidgetDetailOpacityValues
                guard !values.isEmpty else {
                    return Double(WidgetAppearancePreferences.defaultOpacityPercentage)
                }
                return Double(values.reduce(0, +)) / Double(values.count)
            },
            set: { opacity in
                let percentage = Int(opacity.rounded())
                for widget in manageableWidgets {
                    var preference = widgetPreferences[widget] ?? WidgetPreferences()
                    preference.integerOptions[WidgetAppearancePreferences.detailOpacityPercentageKey] = percentage
                    widgetPreferences[widget] = preference
                }
            }
        )
    }
}
