import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

extension SettingsPanelView {
    var panelSection: some View {
        VStack(spacing: 14) {
            dashboardPagesCard

            settingsCard(title: L10n.tr("Panel"), systemImage: "rectangle.topthird.inset.filled") {
            settingRow(title: L10n.tr("Canvas boyutu"), subtitle: L10n.tr("Panelde widgetlar için ayrılan alan")) {
                VStack(alignment: .trailing, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(verbatim: L10n.tr("Sütun"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(secondaryTextColor)
                        Slider(
                            value: Binding(
                                get: { Double(canvasColumns) },
                                set: { canvasColumns = Int($0.rounded()) }
                            ),
                            in: Double(WidgetCanvasSize.allowedColumnRange.lowerBound)...Double(WidgetCanvasSize.allowedColumnRange.upperBound),
                            step: 1
                        )
                        .frame(width: 216)
                        .appInteractiveHover(scale: 1.006)
                        Text("\(canvasColumns)")
                            .font(.system(size: 12, weight: .semibold, design: .rounded))
                            .monospacedDigit()
                            .frame(width: 26, alignment: .trailing)
                    }

                    HStack(spacing: 8) {
                        Text(verbatim: L10n.tr("Satır"))
                            .font(.system(size: 11, weight: .medium, design: .rounded))
                            .foregroundStyle(secondaryTextColor)
                        Picker(L10n.tr("Satır"), selection: $canvasRows) {
                            ForEach([2, 3, 4], id: \.self) { value in
                                Text("\(value)").tag(value)
                            }
                        }
                        .labelsHidden()
                        .pickerStyle(.segmented)
                        .frame(width: 118)
                        .appInteractiveHover(scale: 1.012)
                    }
                }
                .onChange(of: canvasColumns) { _, _ in
                    discardTemplateIfCanvasChanged()
                }
                .onChange(of: canvasRows) { _, _ in
                    discardTemplateIfCanvasChanged()
                }
            }

            settingRow(title: L10n.tr("Yerleşim şablonu"), subtitle: L10n.tr("Hazır şablonda kutular sabit kalır; yalnızca içindeki widget değişir")) {
                Picker(L10n.tr("Yerleşim şablonu"), selection: $dashboardTemplateID) {
                    Text(verbatim: L10n.tr("Serbest düzen")).tag(String?.none)
                    ForEach(availableDashboardTemplates) { template in
                        Text(verbatim: L10n.templateAreas(title: template.title, count: template.slots.count))
                            .tag(Optional(template.id))
                    }
                }
                .labelsHidden()
                .frame(width: 250)
                .appInteractiveHover(scale: 1.008)
            }

            settingRow(title: L10n.tr("Dashboard konumu"), subtitle: L10n.tr("X: sola/sağa, Y: yukarı/aşağı hareket ettirir")) {
                VStack(alignment: .trailing, spacing: 8) {
                    dashboardOffsetControl(label: L10n.tr("X"), value: $dashboardOffsetX)
                    dashboardOffsetControl(label: L10n.tr("Y"), value: $dashboardOffsetY)

                    Button(L10n.tr("Ortala")) {
                        dashboardOffsetX = AppSettings.defaultDashboardOffsetX
                        dashboardOffsetY = AppSettings.defaultDashboardOffsetY
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .disabled(
                        dashboardOffsetX == AppSettings.defaultDashboardOffsetX
                            && dashboardOffsetY == AppSettings.defaultDashboardOffsetY
                    )
                }
            }

            settingRow(title: L10n.tr("Widget hover efekti"), subtitle: widgetHoverEffect.summary) {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(controlSurfaceColor)
                        .overlay {
                            Image(systemName: "rectangle.on.rectangle")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(primaryTextColor.opacity(0.72))
                        }
                        .frame(width: 42, height: 30)
                        .modifier(DashboardWidgetHoverModifier(
                            effect: widgetHoverEffect,
                            tint: dashboardButtonColor,
                            isHovering: true
                        ))

                    Picker(L10n.tr("Widget hover efekti"), selection: $widgetHoverEffect) {
                        ForEach(WidgetHoverEffect.allCases, id: \.self) { effect in
                            Text(effect.title).tag(effect)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 190)
                    .appInteractiveHover(scale: 1.008)
                }
            }
            }
        }
    }

    var dashboardPagesCard: some View {
        settingsCard(title: L10n.tr("Dashboard Sayfaları"), systemImage: "rectangle.stack") {
            settingRow(title: L10n.tr("Düzenlenen sayfa"), subtitle: L10n.tr("Widget ve canvas ayarları seçili sayfaya uygulanır")) {
                Picker(
                    L10n.tr("Düzenlenen sayfa"),
                    selection: Binding(
                        get: { activeDashboardPageID },
                        set: { switchDashboardPage(to: $0) }
                    )
                ) {
                    ForEach(dashboardPages) { page in
                        Text(page.displayName).tag(page.id)
                    }
                }
                .labelsHidden()
                .frame(width: 190)
            }

            settingRow(title: L10n.tr("Sayfa adı"), subtitle: L10n.tr("Ana ekrandaki sayfa göstergesinde görünür")) {
                TextField(L10n.tr("Sayfa adı"), text: activeDashboardPageNameBinding)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 190)
            }

            settingRow(title: L10n.tr("Geçiş yönü"), subtitle: L10n.tr("Trackpad veya mouse sürüklemesinin yönü")) {
                Picker(L10n.tr("Geçiş yönü"), selection: $dashboardPageTransitionAxis) {
                    ForEach(DashboardPageTransitionAxis.allCases, id: \.self) { axis in
                        Text(axis.title).tag(axis)
                    }
                }
                .labelsHidden()
                .pickerStyle(.segmented)
                .frame(width: 250)
            }

            settingRow(title: L10n.tr("Sayfa yönetimi"), subtitle: L10n.tr("Yeni sayfa boş oluşturulur; en fazla \(AppSettings.maximumDashboardPageCount) sayfa")) {
                HStack(spacing: 8) {
                    Button {
                        addDashboardPage()
                    } label: {
                        Label(L10n.tr("Boş sayfa ekle"), systemImage: "plus")
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(dashboardPages.count >= AppSettings.maximumDashboardPageCount)

                    Button(role: .destructive) {
                        deleteActiveDashboardPage()
                    } label: {
                        Image(systemName: "trash")
                    }
                    .buttonStyle(.bordered)
                    .disabled(dashboardPages.count <= 1)
                    .help(L10n.tr("Seçili sayfayı sil"))
                }
            }
        }
    }

    func dashboardOffsetControl(label: String, value: Binding<Int>) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(secondaryTextColor)
                .frame(width: 12)

            Button {
                value.wrappedValue = max(
                    value.wrappedValue - 1,
                    AppSettings.dashboardOffsetRange.lowerBound
                )
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(value.wrappedValue == AppSettings.dashboardOffsetRange.lowerBound)
            .accessibilityLabel(L10n.tr("\(label) konumunu 1 piksel azalt"))

            Slider(
                value: Binding(
                    get: { Double(value.wrappedValue) },
                    set: { value.wrappedValue = Int($0.rounded()) }
                ),
                in: Double(AppSettings.dashboardOffsetRange.lowerBound)...Double(AppSettings.dashboardOffsetRange.upperBound)
            )
            .frame(width: 130)
            .appInteractiveHover(scale: 1.006)

            Button {
                value.wrappedValue = min(
                    value.wrappedValue + 1,
                    AppSettings.dashboardOffsetRange.upperBound
                )
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(value.wrappedValue == AppSettings.dashboardOffsetRange.upperBound)
            .accessibilityLabel(L10n.tr("\(label) konumunu 1 piksel artır"))

            Text(verbatim: L10n.tr("\(value.wrappedValue) px"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(secondaryTextColor)
                .frame(width: 52, alignment: .trailing)
        }
    }

    var dashboardPagesWithCurrentDraft: [DashboardPage] {
        dashboardPages.map { page in
            guard page.id == activeDashboardPageID else { return page }
            return DashboardPage(
                id: page.id,
                name: page.name,
                nameKind: page.nameKind,
                visibleWidgets: visibleWidgets,
                widgetSizes: widgetSizes,
                widgetPlacements: widgetPlacements,
                canvasSize: WidgetCanvasSize(columns: canvasColumns, rows: canvasRows),
                dashboardTemplateID: dashboardTemplateID
            )
        }
    }

    var activeDashboardPageNameBinding: Binding<String> {
        Binding(
            get: { dashboardPages.first(where: { $0.id == activeDashboardPageID })?.displayName ?? "" },
            set: { newName in
                guard let index = dashboardPages.firstIndex(where: { $0.id == activeDashboardPageID }) else { return }
                dashboardPages[index].name = newName
                dashboardPages[index].nameKind = .custom
            }
        )
    }

    func switchDashboardPage(to pageID: UUID) {
        guard pageID != activeDashboardPageID,
              let page = dashboardPagesWithCurrentDraft.first(where: { $0.id == pageID }) else { return }
        dashboardPages = dashboardPagesWithCurrentDraft
        activeDashboardPageID = page.id
        loadDashboardPageDraft(page)
    }

    func addDashboardPage() {
        guard dashboardPages.count < AppSettings.maximumDashboardPageCount else { return }
        dashboardPages = dashboardPagesWithCurrentDraft
        let page = DashboardPage(
            name: L10n.tr("Sayfa \(dashboardPages.count + 1)"),
            nameKind: .numbered(dashboardPages.count + 1),
            visibleWidgets: [],
            widgetSizes: [:],
            widgetPlacements: [:],
            canvasSize: WidgetCanvasSize(columns: canvasColumns, rows: canvasRows)
        )
        dashboardPages.append(page)
        activeDashboardPageID = page.id
        loadDashboardPageDraft(page)
    }

    func deleteActiveDashboardPage() {
        guard dashboardPages.count > 1,
              let index = dashboardPages.firstIndex(where: { $0.id == activeDashboardPageID }) else { return }
        let before = dashboardPagesWithCurrentDraft
        dashboardPages = before
        dashboardPages.remove(at: index)
        recordBundledPackageRemovals(before: before, after: dashboardPages)
        let nextIndex = min(index, dashboardPages.count - 1)
        let page = dashboardPages[nextIndex]
        activeDashboardPageID = page.id
        loadDashboardPageDraft(page)
    }

    func loadDashboardPageDraft(_ page: DashboardPage) {
        visibleWidgets = page.visibleWidgets
        widgetSizes = page.widgetSizes
        widgetPlacements = page.widgetPlacements
        canvasColumns = page.canvasSize.columns
        canvasRows = page.canvasSize.rows
        dashboardTemplateID = page.dashboardTemplateID
        expandedPackageSettings = nil
    }

    var availableDashboardTemplates: [DashboardLayoutTemplate] {
        DashboardLayoutTemplateCatalog.templates(
            for: WidgetCanvasSize(columns: canvasColumns, rows: canvasRows)
        )
    }

    func discardTemplateIfCanvasChanged() {
        guard let template = DashboardLayoutTemplateCatalog.template(id: dashboardTemplateID),
              template.canvasSize == WidgetCanvasSize(columns: canvasColumns, rows: canvasRows) else {
            dashboardTemplateID = nil
            return
        }
    }
}
