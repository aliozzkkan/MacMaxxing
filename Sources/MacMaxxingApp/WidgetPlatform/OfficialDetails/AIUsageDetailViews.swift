import AppKit
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SwiftUI

struct AIUsageProviderGroup: Identifiable {
    let name: String
    let subtitle: String?
    let rows: [OfficialWidgetRow]

    var id: String { name }

    var style: AIUsageProviderStyle {
        AIUsageProviderStyle(providerName: name)
    }

    var quotaRows: [AIUsageQuotaSnapshot] {
        rows.compactMap { row in
            guard let remaining = row.remainingPercent else { return nil }
            return AIUsageQuotaSnapshot(
                id: row.id,
                title: row.metricTitle ?? row.title,
                remainingPercent: remaining,
                resetText: row.resetAfterSeconds.map(aiUsageResetDuration),
                resetAfterSeconds: row.resetAfterSeconds
            )
        }
    }

    var supplementaryRows: [OfficialWidgetRow] {
        rows.filter { $0.remainingPercent == nil }
    }
}

struct AIUsageProviderStyle {
    let color: Color
    let icon: String

    init(providerName: String) {
        if providerName.localizedCaseInsensitiveContains("Claude") {
            color = Color(red: 1.00, green: 0.43, blue: 0.20)
            icon = "brain.head.profile"
        } else if providerName.localizedCaseInsensitiveContains("Windsurf") {
            color = Color(red: 0.28, green: 0.82, blue: 0.66)
            icon = "wind"
        } else if providerName.localizedCaseInsensitiveContains("Cursor") {
            color = Color.white.opacity(0.72)
            icon = "cursorarrow.rays"
        } else if providerName.localizedCaseInsensitiveContains("Copilot") {
            color = Color.white.opacity(0.86)
            icon = "chevron.left.forwardslash.chevron.right"
        } else if providerName.localizedCaseInsensitiveContains("Gemini") {
            color = Color(red: 0.36, green: 0.58, blue: 0.96)
            icon = "sparkle"
        } else if providerName.localizedCaseInsensitiveContains("Codex") {
            color = Color(red: 0.30, green: 0.82, blue: 0.38)
            icon = "chevron.left.forwardslash.chevron.right"
        } else {
            color = .mint
            icon = "sparkles"
        }
    }
}

@MainActor
enum AIUsageProviderIconAsset {
    /// Önce Mac'te kurulu uygulamanın gerçek ikonunu, yoksa paketteki harf işaretini döndürür.
    static func image(for providerName: String) -> NSImage? {
        if let appIcon = installedAppIcon(for: providerName) { return appIcon }
        guard let fileName = fileName(for: providerName) else { return nil }

        for directory in resourceDirectories() {
            let url = directory.appendingPathComponent(fileName, isDirectory: false)
            if let image = NSImage(contentsOf: url) {
                image.isTemplate = false
                return image
            }
        }
        return nil
    }

    /// Sağlayıcı anahtarı → aday uygulama (paket kimlikleri ve /Applications adları).
    private static let appCandidates: [(key: String, bundleIDs: [String], appNames: [String])] = [
        ("Codex", ["com.openai.codex", "com.openai.chat"], ["Codex", "ChatGPT"]),
        ("Claude", ["com.anthropic.claudefordesktop"], ["Claude"]),
        ("Windsurf", ["com.exafunction.windsurf"], ["Windsurf"]),
        ("Cursor", ["com.todesktop.230313mzl4w4u92"], ["Cursor"]),
        ("Copilot", ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders"], ["Visual Studio Code"]),
        ("Gemini", ["com.google.GeminiMacOS", "com.google.gemini"], ["Gemini"]),
    ]

    /// Anahtar başına önbellek; `.some(nil)` "kurulu değil" sonucunu da saklar.
    private static var appIconCache: [String: NSImage?] = [:]

    private static func installedAppIcon(for providerName: String) -> NSImage? {
        guard let candidate = appCandidates.first(where: { providerName.localizedCaseInsensitiveContains($0.key) })
        else { return nil }
        if let cached = appIconCache[candidate.key] { return cached }

        let workspace = NSWorkspace.shared
        var appURL = candidate.bundleIDs.lazy.compactMap { workspace.urlForApplication(withBundleIdentifier: $0) }.first
        if appURL == nil {
            let roots = ["/Applications", NSHomeDirectory() + "/Applications"]
            appURL = roots.lazy.flatMap { root in candidate.appNames.map { "\(root)/\($0).app" } }
                .first { FileManager.default.fileExists(atPath: $0) }
                .map { URL(fileURLWithPath: $0) }
        }
        let icon = appURL.map { workspace.icon(forFile: $0.path) }
        icon?.isTemplate = false
        appIconCache[candidate.key] = icon
        return icon
    }

    private static func fileName(for providerName: String) -> String? {
        if providerName.localizedCaseInsensitiveContains("Codex") { return "codex.svg" }
        if providerName.localizedCaseInsensitiveContains("Claude") { return "claude.svg" }
        if providerName.localizedCaseInsensitiveContains("Windsurf") { return "windsurf.svg" }
        if providerName.localizedCaseInsensitiveContains("Cursor") { return "cursor.svg" }
        if providerName.localizedCaseInsensitiveContains("Copilot") { return "copilot.svg" }
        if providerName.localizedCaseInsensitiveContains("Gemini") { return "gemini.svg" }
        return nil
    }

    private static func resourceDirectories() -> [URL] {
        var directories = [URL]()
        if let bundleResources = Bundle.main.resourceURL {
            directories.append(bundleResources.appendingPathComponent("AIProviderIcons", isDirectory: true))
        }

        // SwiftPM render testlerinde kaynaklar uygulama paketi içinde değildir.
        // Kaynak dosyadan proje köküne doğru yürüyerek aynı gerçek varlıkları buluruz.
        var sourceDirectory = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
        for _ in 0..<8 {
            let candidate = sourceDirectory
                .appendingPathComponent("Resources", isDirectory: true)
                .appendingPathComponent("AIProviderIcons", isDirectory: true)
            if FileManager.default.fileExists(atPath: candidate.path) {
                directories.append(candidate)
                break
            }
            sourceDirectory.deleteLastPathComponent()
        }
        return directories
    }
}

struct AIUsageProviderIcon: View {
    let providerName: String
    let size: CGFloat

    private var style: AIUsageProviderStyle {
        AIUsageProviderStyle(providerName: providerName)
    }

    var body: some View {
        Group {
            if let image = AIUsageProviderIconAsset.image(for: providerName) {
                Image(nsImage: image)
                    .resizable()
                    .renderingMode(.original)
                    .antialiased(true)
                    .scaledToFit()
            } else {
                Image(systemName: style.icon)
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(style.color)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

struct AIUsageQuotaSnapshot: Identifiable {
    let id: String
    let title: String
    let remainingPercent: Int
    let resetText: String?
    var resetAfterSeconds: Double? = nil
}

struct AIUsageTimelineEvent: Identifiable {
    let id: String
    let providerName: String
    let metric: String
    let resetText: String
    let position: Double
    let style: AIUsageProviderStyle
}

/// Detay sayfasından widgetta gösterilecek sağlayıcıları seçmek için; Ayarlar ve sağ tık paneliyle
/// aynı paket ayarını (`providers`) yazar. Sınır, widget örneğinin boyutundan gelir.
struct AIUsageProviderSelection {
    let settings: [String: JSONValue]
    let size: AppWidgetSize
    let onChange: ([AIUsageProviderID]) -> Void

    var limit: Int { AIUsageWidgetPreferences.providerLimit(for: size) }
    var selected: [AIUsageProviderID] { AIUsageWidgetPreferences.selectedProviders(in: settings, size: size) }

    func isDisabled(_ provider: AIUsageProviderID) -> Bool {
        AIUsageWidgetPreferences.toggleIsDisabled(provider, in: settings, size: size)
    }

    func binding(_ provider: AIUsageProviderID) -> Binding<Bool> {
        Binding(
            get: { selected.contains(provider) },
            set: { isSelected in
                guard let updated = AIUsageWidgetPreferences.updating(
                    settings, provider: provider, isSelected: isSelected, size: size
                ) else { return }
                onChange(updated)
            }
        )
    }
}

/// Detay sayfasındaki "Widget" düğmesinin açtığı seçim listesi.
struct AIUsageWidgetProviderList: View {
    let selection: AIUsageProviderSelection
    let accent: Color

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L10n.tr("Widgetta gösterilecek AI araçları"))
                .detailFont(size: 12, weight: .bold)
                .foregroundStyle(WidgetInk.fg(0.92))
            Text(L10n.tr("\(selection.size.rawValue.replacingOccurrences(of: "x", with: "×")) boyutunda en fazla \(selection.limit) araç gösterilir"))
                .detailFont(size: 10, weight: .medium)
                .foregroundStyle(WidgetInk.fg(0.44))
                .padding(.top, 2)
                .padding(.bottom, 8)

            ForEach(AIUsageProviderID.allCases, id: \.self) { provider in
                Divider().overlay(WidgetInk.fg(0.07))
                HStack(spacing: 8) {
                    AIUsageProviderIcon(providerName: provider.title, size: 14)
                    Text(provider.title)
                        .detailFont(size: 11, weight: .semibold)
                        .foregroundStyle(WidgetInk.fg(selection.isDisabled(provider) && !selection.selected.contains(provider) ? 0.38 : 0.86))
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Toggle("", isOn: selection.binding(provider))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .controlSize(.small)
                        .tint(accent)
                        .disabled(selection.isDisabled(provider))
                }
                .padding(.vertical, 6)
            }
        }
        .padding(14)
        .frame(width: 250)
        .background(Color(red: 0.11, green: 0.12, blue: 0.12))
        .environment(\.colorScheme, .dark)
    }
}

struct AIUsageCenterDetailView: View {
    let groups: [AIUsageProviderGroup]
    let statusText: String
    let accent: Color
    let providerSelection: AIUsageProviderSelection?
    let onClose: () -> Void

    @State private var selectedProvider: String?
    @State private var expandedProvider: String?
    @State private var showsWidgetProviders = false

    init(
        groups: [AIUsageProviderGroup],
        statusText: String,
        accent: Color,
        providerSelection: AIUsageProviderSelection? = nil,
        onClose: @escaping () -> Void
    ) {
        self.groups = groups
        self.statusText = statusText
        self.accent = accent
        self.providerSelection = providerSelection
        self.onClose = onClose
        _expandedProvider = State(initialValue: groups.first?.name)
    }

    private var visibleGroups: [AIUsageProviderGroup] {
        guard let selectedProvider else { return groups }
        return groups.filter { $0.name == selectedProvider }
    }

    private var timelineEvents: [AIUsageTimelineEvent] {
        let rawEvents: [AIUsageTimelineEvent] = visibleGroups.compactMap { group -> AIUsageTimelineEvent? in
            let candidates = group.quotaRows.compactMap { quota -> (AIUsageQuotaSnapshot, Double)? in
                guard quota.resetText != nil, let seconds = quota.resetAfterSeconds,
                      seconds.isFinite, seconds >= 0 else { return nil }
                return (quota, seconds / 86_400)
            }
            guard let earliest = candidates.min(by: { $0.1 < $1.1 }),
                  let resetText = earliest.0.resetText else { return nil }
            return AIUsageTimelineEvent(
                id: "\(group.id)-\(earliest.0.id)",
                providerName: group.name,
                metric: earliest.0.title,
                resetText: resetText,
                position: min(max(earliest.1 / 7.0, 0), 1),
                style: group.style
            )
        }
        .sorted { $0.position < $1.position }

        return rawEvents
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            HStack(spacing: 8) {
                providerPicker
                if let providerSelection {
                    widgetProviderMenu(providerSelection)
                }
            }
            AIUsageTimelinePanel(events: timelineEvents, accent: accent)
                .frame(height: 110)
            providerCards
                .frame(height: 172)
            statusBand
                .frame(height: 25)
        }
        .onChange(of: groups.map(\.id)) { _, providerIDs in
            if let selectedProvider, !providerIDs.contains(selectedProvider) {
                self.selectedProvider = nil
            }
            if let expandedProvider, !providerIDs.contains(expandedProvider) {
                self.expandedProvider = providerIDs.first
            }
        }
    }

    private var header: some View {
        WidgetDetailHeader(
            icon: "sparkles",
            title: L10n.tr("AI Kullanım Merkezi"),
            subtitle: L10n.tr("Sağlayıcı kotaları ve yenilenme zamanları"),
            statusTitle: statusText,
            statusIcon: "chart.bar.fill",
            tint: accent,
            onClose: onClose
        )
        .frame(height: 38)
    }

    private var providerPicker: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                providerButton(title: L10n.tr("Tümü"), group: nil)
                ForEach(groups) { group in
                    providerButton(title: group.name, group: group)
                }
            }
            .padding(3)
        }
        .frame(height: 32)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(DetailInsetFill(0.24))
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(WidgetInk.fg(0.09), lineWidth: 0.7)
                }
        )
    }

    /// Filtreden farklı olarak kalıcıdır: seçim widget kartını değiştirir, sınır widget boyutundan gelir.
    /// macOS `Menu` etiketin renklerini yok saydığı için düğme + açılır panel kullanılır.
    private func widgetProviderMenu(_ selection: AIUsageProviderSelection) -> some View {
        Button {
            showsWidgetProviders.toggle()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "rectangle.grid.2x2")
                    .font(.system(size: 9, weight: .bold))
                Text(L10n.tr("Widget \(selection.selected.count)/\(selection.limit)"))
                    .detailFont(size: 10, weight: .bold)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7, weight: .bold))
            }
            .foregroundStyle(showsWidgetProviders ? AnyShapeStyle(accent) : AnyShapeStyle(WidgetInk.fg(0.82)))
            .padding(.horizontal, 11)
            .frame(height: 28)
            .overlay {
                Capsule().stroke(showsWidgetProviders ? AnyShapeStyle(accent.opacity(0.62)) : AnyShapeStyle(WidgetInk.fg(0.12)), lineWidth: 0.8)
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .appInteractiveHover(scale: 1.01, cornerRadius: 999)
        .help(L10n.tr("Widgetta gösterilecek AI araçları"))
        .accessibilityLabel(L10n.tr("Widgetta gösterilecek AI araçları"))
        .popover(isPresented: $showsWidgetProviders, arrowEdge: .bottom) {
            AIUsageWidgetProviderList(selection: selection, accent: accent)
        }
    }

    private func providerButton(title: String, group: AIUsageProviderGroup?) -> some View {
        let providerName = group?.name
        let isSelected = selectedProvider == providerName

        return Button {
            withAnimation(.spring(response: 0.22, dampingFraction: 0.88)) {
                selectedProvider = providerName
                if let providerName {
                    expandedProvider = providerName
                }
            }
        } label: {
            HStack(spacing: 6) {
                if group != nil {
                    AIUsageProviderIcon(providerName: group?.name ?? title, size: 16)
                }
                Text(title)
                    .detailFont(size: 11.5, weight: .bold)
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? AnyShapeStyle(accent) : AnyShapeStyle(WidgetInk.fg(0.82)))
            .padding(.horizontal, 13)
            .frame(height: 26)
            .background {
                Capsule()
                    .fill(isSelected ? accent.opacity(0.12) : .clear)
                    .overlay {
                        Capsule().stroke(isSelected ? accent.opacity(0.62) : .clear, lineWidth: 0.8)
                    }
            }
        }
        .buttonStyle(.plain)
        .appInteractiveHover(scale: 1.01, cornerRadius: 999)
        .accessibilityLabel(L10n.tr("\(title) kullanımını göster"))
    }

    private var providerCards: some View {
        GeometryReader { proxy in
            let count = CGFloat(max(1, min(visibleGroups.count, 4)))
            let cardWidth = max(128, (proxy.size.width - ((count - 1) * 8)) / count)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(visibleGroups) { group in
                        AIUsageProviderSummaryCard(
                            group: group,
                            isExpanded: expandedProvider == group.name,
                            onSelect: {
                                withAnimation(.spring(response: 0.24, dampingFraction: 0.86)) {
                                    expandedProvider = group.name
                                }
                            }
                        )
                        .frame(width: cardWidth, height: proxy.size.height)
                    }
                }
            }
        }
    }

    private var statusBand: some View {
        HStack(spacing: 7) {
            Image(systemName: "bolt.fill")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(accent)
            if let event = timelineEvents.first {
                Text(L10n.tr("Çalışmaya devam edebilirsin. Sıradaki limit:"))
                    .foregroundStyle(WidgetInk.fg(0.42))
                Text(event.resetText)
                    .foregroundStyle(accent.opacity(0.94))
            } else {
                Text(groups.isEmpty ? statusText : L10n.tr("Kullanım verileri güncel."))
                    .foregroundStyle(WidgetInk.fg(0.48))
            }
        }
        .detailFont(size: 9, weight: .semibold)
        .lineLimit(1)
        .minimumScaleFactor(0.75)
        .frame(maxWidth: .infinity)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(DetailInsetFill(0.18))
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(WidgetInk.fg(0.07), lineWidth: 0.6)
                }
        )
        .accessibilityElement(children: .combine)
    }
}

private struct AIUsageProviderSummaryCard: View {
    let group: AIUsageProviderGroup
    let isExpanded: Bool
    let onSelect: () -> Void

    private var heroQuota: AIUsageQuotaSnapshot? { group.quotaRows.first }

    var body: some View {
        Button(action: onSelect) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 7) {
                    AIUsageProviderIcon(providerName: group.name, size: 18)
                        .frame(width: 26, height: 26)
                        .background(Circle().fill(group.style.color.opacity(0.14)))

                    VStack(alignment: .leading, spacing: 0) {
                        Text(group.name)
                            .detailFont(size: 12, weight: .bold)
                            .foregroundStyle(WidgetInk.fg(0.94))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                            .layoutPriority(1)
                        if let subtitle = group.subtitle {
                            Text(subtitle)
                                .detailFont(size: 9, weight: .semibold)
                                .foregroundStyle(WidgetInk.fg(0.5))
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(WidgetInk.fg(0.56))
                }

                if let heroQuota {
                    HStack(alignment: .center, spacing: 5) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(verbatim: L10n.tr("%\(heroQuota.remainingPercent)"))
                                .detailFont(size: 23, weight: .bold)
                                .monospacedDigit()
                                .minimumScaleFactor(0.72)
                                .fixedSize(horizontal: true, vertical: false)
                                .foregroundStyle(group.style.color)
                            Text(L10n.tr("kaldı"))
                                .detailFont(size: 9, weight: .semibold)
                                .foregroundStyle(WidgetInk.fg(0.52))
                        }
                        Spacer(minLength: 2)
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(heroQuota.title)
                                .foregroundStyle(group.style.color)
                            if let resetText = heroQuota.resetText {
                                Text(resetText)
                                    .foregroundStyle(WidgetInk.fg(0.5))
                            }
                        }
                        .detailFont(size: 9, weight: .bold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    }

                    AIUsageProgressBar(progress: Double(heroQuota.remainingPercent) / 100, color: group.style.color)
                        .frame(height: 5)
                }

                Divider().overlay(WidgetInk.fg(0.07))

                if isExpanded {
                    VStack(spacing: 3) {
                        ForEach(group.quotaRows.prefix(3)) { quota in
                            HStack(spacing: 5) {
                                Text(quota.title)
                                    .lineLimit(1)
                                Spacer(minLength: 2)
                                Text(L10n.tr("%\(quota.remainingPercent)"))
                                    .foregroundStyle(group.style.color)
                                    .monospacedDigit()
                            }
                            .detailFont(size: 10.5, weight: .semibold)
                            .foregroundStyle(WidgetInk.fg(0.62))
                        }

                        if let supplementary = group.supplementaryRows.first {
                            VStack(alignment: .leading, spacing: 0) {
                                Text(supplementary.title)
                                    .detailFont(size: 10, weight: .semibold)
                                    .foregroundStyle(WidgetInk.fg(0.6))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                Text(supplementary.value)
                                    .detailFont(size: 11, weight: .bold)
                                    .foregroundStyle(group.style.color)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                } else if let supplementary = group.supplementaryRows.first {
                    VStack(spacing: 5) {
                        VStack(alignment: .leading, spacing: 0) {
                            Text(supplementary.title)
                                .detailFont(size: 10.5, weight: .semibold)
                                .foregroundStyle(WidgetInk.fg(0.55))
                                .lineLimit(1)
                            Text(supplementary.value)
                                .detailFont(size: 11, weight: .bold)
                                .foregroundStyle(group.style.color)
                                .lineLimit(1)
                                .minimumScaleFactor(0.7)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)

                        Text((heroQuota?.remainingPercent ?? 100) < 30 ? L10n.tr("Yakında sıfırlanacak") : L10n.tr("İyi durumda"))
                            .detailFont(size: 9, weight: .bold)
                            .foregroundStyle(group.style.color)
                            .frame(maxWidth: .infinity)
                            .frame(height: 16)
                            .background(Capsule().fill(group.style.color.opacity(0.07)))
                            .overlay {
                                Capsule().stroke(group.style.color.opacity(0.18), lineWidth: 0.5)
                            }
                    }
                    .detailFont(size: 9, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.55))
                } else {
                    Text(L10n.tr("İyi durumda"))
                        .detailFont(size: 9, weight: .bold)
                        .foregroundStyle(group.style.color)
                        .frame(maxWidth: .infinity)
                }

                Spacer(minLength: 0)
            }
            .padding(9)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(.plain)
        .appInteractiveHover(scale: 1.008, cornerRadius: 14)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(DetailInsetFill(isExpanded ? 0.30 : 0.22))
                .overlay {
                    LinearGradient(
                        colors: [group.style.color.opacity(isExpanded ? 0.08 : 0.025), .clear],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(
                            isExpanded ? AnyShapeStyle(group.style.color.opacity(0.62)) : AnyShapeStyle(WidgetInk.fg(0.10)),
                            lineWidth: isExpanded ? 0.9 : 0.6
                        )
                }
        )
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.tr("\(group.name) kullanım özeti"))
    }
}

private struct AIUsageProgressBar: View {
    let progress: Double
    let color: Color

    var body: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(WidgetInk.fg(0.08))
                Capsule()
                    .fill(color.gradient)
                    .frame(width: proxy.size.width * min(max(progress, 0), 1))
            }
        }
    }
}

func aiUsageDisplayMetric(_ title: String) -> String {
    switch title.lowercased(with: Locale(identifier: "tr_TR")) {
    case "oturum": return "5 saatlik"
    case "session": return "5 saatlik"
    default: return title
    }
}

func aiUsageResetText(from detail: String?) -> String? {
    guard let detail else { return nil }
    let parts = detail.components(separatedBy: " · ")
    guard let resetPart = parts.first(where: { $0.localizedCaseInsensitiveContains("Sıfırlanma:") }) else {
        return nil
    }
    return resetPart
        .replacingOccurrences(of: "Sıfırlanma:", with: "", options: .caseInsensitive)
        .trimmingCharacters(in: .whitespacesAndNewlines)
}

func aiUsageResetDays(from resetText: String) -> Double? {
    let normalized = resetText.lowercased(with: Locale(identifier: "tr_TR"))
    if normalized.contains("<1 dk") { return 1.0 / 1_440.0 }
    if normalized.contains("yarın") { return 1 }

    let components = normalized.split(separator: " ")
    var days = 0.0
    for (index, component) in components.enumerated() where index > 0 {
        guard let value = Double(components[index - 1]) else { continue }
        if component.hasPrefix("gün") {
            days += value
        } else if component == "sa" || component.hasPrefix("saat") {
            days += value / 24.0
        } else if component.hasPrefix("dk") || component.hasPrefix("dakika") {
            days += value / 1_440.0
        }
    }
    return days > 0 ? days : nil
}

private func aiUsageResetDuration(_ seconds: Double) -> String {
    let minutes = max(0, Int(seconds / 60))
    if minutes < 1 { return L10n.tr("<1 dk") }
    if minutes < 60 { return L10n.tr("\(count: minutes) dk") }
    if minutes < 1_440 { return L10n.tr("\(count: minutes / 60) saat \(minutes % 60) dk") }
    return L10n.tr("\(count: minutes / 1_440) gün \((minutes % 1_440) / 60) saat")
}
