import AppKit
import MacMaxxingCore
import SwiftUI

/// "Araçlar" settings page: every registered feature, grouped by category.
struct FeatureSettingsView: View {
    let colorScheme: ColorScheme
    @ObservedObject var center: FeatureCenter = .shared
    @State private var permissionRevision = 0

    private var primary: Color { colorScheme == .dark ? .white : Color(red: 0.10, green: 0.12, blue: 0.15) }
    private var secondary: Color { primary.opacity(0.52) }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            CommandPaletteHotkeyCard(colorScheme: colorScheme)
            if center.features.isEmpty {
                Text(L10n.tr("Henüz eklenmiş araç yok. Yeni araçlar eklendikçe burada açıp kapatabilirsiniz."))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            ForEach(FeatureCategory.allCases, id: \.self) { category in
                let items = center.features.filter { $0.category == category }
                if !items.isEmpty {
                    VStack(alignment: .leading, spacing: 14) {
                        Text(category.title)
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                            .foregroundStyle(primary)
                        VStack(spacing: 10) {
                            ForEach(items, id: \.id) { feature in card(for: feature) }
                        }
                    }
                }
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            permissionRevision += 1
        }
    }

    private func card(for feature: any AppFeature) -> some View {
        let enabled = center.isEnabled(feature.id)
        return VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                Image(systemName: feature.symbol)
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(primary)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 3) {
                    Text(feature.title)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(primary)
                    Text(feature.summary)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(secondary)
                        .lineLimit(3)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                Toggle("", isOn: Binding(
                    get: { center.isEnabled(feature.id) },
                    set: { center.setEnabled(feature.id, $0) }
                ))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(feature.title)
            }
            .padding(.horizontal, 14).padding(.vertical, 12)

            ForEach(feature.requirements.filter { _ in permissionRevision >= 0 }.filter { !$0.isGranted }, id: \.self) { requirement in
                HStack(spacing: 10) {
                    Image(systemName: "lock.shield").foregroundStyle(.orange)
                    Text(L10n.tr("\(requirement.title) izni gerekiyor"))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(secondary)
                    Spacer()
                    Button(L10n.tr("İzin ver")) {
                        requirement.request()
                        permissionRevision += 1
                    }
                    .controlSize(.small)
                }
                .padding(.horizontal, 14).padding(.bottom, 10)
            }

            if enabled, let content = feature.settingsContent() {
                content
                    .padding(.horizontal, 14).padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(primary.opacity(0.070))
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}
