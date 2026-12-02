import AppKit
import MacMaxxingCore
import SwiftUI

/// Ayarlar > Davranış: bağlam profilleri. Koşul doğru olunca seçilen görünüm seti uygulanır, koşul bitince
/// temel görünüme dönülür. Kurallar yukarıdan aşağıya denenir; ilk eşleşen kazanır.
struct ContextProfilesSettingsView: View {
    let colorScheme: ColorScheme
    private let store = ContextProfileStore(defaults: AppPreferences.shared)
    private let presetStore = AppearancePresetStore()

    @State private var isEnabled = false
    @State private var rules: [ContextProfileRule] = []
    @State private var presets: [AppearancePreset] = []
    @State private var focusAvailable = true

    private var palette: ProfileSettingsPalette { .init(colorScheme: colorScheme) }

    var body: some View {
        ProfileSettingsCard(
            palette: palette, title: L10n.tr("Bağlam profilleri"), systemImage: "wand.and.stars"
        ) {
            ProfileSettingsRow(
                palette: palette,
                title: L10n.tr("Bağlama göre görünümü değiştir"),
                subtitle: L10n.tr("Pil, ekran, Odak veya öndeki uygulamaya göre bir görünüm seti kendiliğinden uygulanır; koşul bitince eski görünüme dönülür")
            ) {
                Toggle("", isOn: Binding(get: { isEnabled }, set: { isEnabled = $0; store.isEnabled = $0; changed() }))
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityLabel(L10n.tr("Bağlam profilleri"))
            }
            if isEnabled {
                ForEach(Array(rules.enumerated()), id: \.element.id) { index, rule in
                    ruleRow(rule, index: index)
                }
                addRow
                if rules.contains(where: { if case .focusActive = $0.condition { return true } else { return false } }), !focusAvailable {
                    ProfileSettingsRow(
                        palette: palette,
                        title: L10n.tr("Odak durumu okunamıyor"),
                        subtitle: L10n.tr("Odak kuralları için macOS'ta Tam Disk Erişimi ya da Odak izni gerekebilir; o zamana kadar bu kurallar etkisiz kalır")
                    ) { EmptyView() }
                }
            }
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: .contextProfilesDidChange)) { _ in presets = presetStore.allPresets() }
    }

    // MARK: Satırlar

    private func ruleRow(_ rule: ContextProfileRule, index: Int) -> some View {
        ProfileSettingsRow(palette: palette, title: Self.title(for: rule.condition), subtitle: nil) {
            VStack(alignment: .trailing, spacing: 8) {
                HStack(spacing: 8) {
                    Picker(L10n.tr("Uygulanacak set"), selection: Binding(
                        get: { rule.presetID ?? "" },
                        set: { value in update(rule.id) { $0.presetID = value.isEmpty ? nil : value } }
                    )) {
                        Text(L10n.tr("Değişiklik yok")).tag("")
                        ForEach(presets) { Text($0.name).tag($0.id) }
                    }
                    .labelsHidden()
                    .frame(width: 170)
                    Toggle("", isOn: Binding(get: { rule.isEnabled }, set: { value in update(rule.id) { $0.isEnabled = value } }))
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityLabel(Self.title(for: rule.condition))
                    Button { move(index, by: -1) } label: { Image(systemName: "chevron.up") }
                        .disabled(index == 0)
                        .accessibilityLabel(L10n.tr("Önceliği artır"))
                    Button { move(index, by: 1) } label: { Image(systemName: "chevron.down") }
                        .disabled(index == rules.count - 1)
                        .accessibilityLabel(L10n.tr("Önceliği azalt"))
                    Button(role: .destructive) { remove(rule.id) } label: { Image(systemName: "trash") }
                        .accessibilityLabel(L10n.tr("Kuralı sil"))
                }
                .buttonStyle(.borderless)
                conditionDetail(rule)
            }
        }
    }

    @ViewBuilder
    private func conditionDetail(_ rule: ContextProfileRule) -> some View {
        switch rule.condition {
        case .focusActive(let name):
            TextField(L10n.tr("Odak adı (boşsa herhangi bir odak)"), text: Binding(
                get: { name ?? "" },
                set: { value in update(rule.id) { $0.condition = .focusActive(name: value.isEmpty ? nil : String(value.prefix(60))) } }
            ))
            .textFieldStyle(.roundedBorder)
            .frame(width: 250)
        case .frontmostApp(let ids):
            AppBundleListEditor(
                palette: palette,
                bundleIDs: Binding(
                    get: { ids },
                    set: { value in update(rule.id) { $0.condition = .frontmostApp(bundleIDs: IslandHidePreferences.sanitized(value)) } }
                ),
                limit: IslandHidePreferences.maximumApps
            )
        default:
            EmptyView()
        }
    }

    private var addRow: some View {
        ProfileSettingsRow(
            palette: palette,
            title: L10n.tr("Kural ekle"),
            subtitle: L10n.tr("Üstteki kural önceliklidir. \"Değişiklik yok\" seçilen kural, altındaki kuralların uygulanmasını engeller.")
        ) {
            Menu(L10n.tr("Koşul seç")) {
                ForEach(Self.templates, id: \.self) { condition in
                    Button(Self.title(for: condition)) { add(condition) }
                }
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(rules.count >= ContextProfileStore.maximumRules)
        }
    }

    // MARK: İşlemler

    private func reload() {
        isEnabled = store.isEnabled
        rules = store.rules
        presets = presetStore.allPresets()
        focusAvailable = FocusStatusReader.current() != nil
    }

    private func changed() {
        NotificationCenter.default.post(name: .contextProfilesDidChange, object: nil)
    }

    private func save(_ newRules: [ContextProfileRule]) {
        rules = newRules
        store.rules = newRules
        changed()
    }

    private func update(_ id: UUID, _ change: (inout ContextProfileRule) -> Void) {
        var copy = rules
        guard let index = copy.firstIndex(where: { $0.id == id }) else { return }
        change(&copy[index])
        save(copy)
    }

    private func move(_ index: Int, by offset: Int) {
        var copy = rules
        let target = index + offset
        guard copy.indices.contains(index), copy.indices.contains(target) else { return }
        copy.swapAt(index, target)
        save(copy)
    }

    private func remove(_ id: UUID) {
        save(rules.filter { $0.id != id })
    }

    private func add(_ condition: ContextCondition) {
        save(rules + [ContextProfileRule(condition: condition, presetID: BuiltInAppearancePresets.minimalID)])
    }

    // MARK: Metinler

    private static var templates: [ContextCondition] {
        [.onBattery, .lowPowerMode, .externalDisplayConnected, .externalDisplayIsPrimary,
         .focusActive(name: nil), .frontmostApp(bundleIDs: [])]
    }

    static func title(for condition: ContextCondition) -> String {
        switch condition {
        case .onBattery: return L10n.tr("Pil ile çalışırken")
        case .lowPowerMode: return L10n.tr("Düşük Güç Modu açıkken")
        case .externalDisplayConnected: return L10n.tr("Harici ekran bağlıyken")
        case .externalDisplayIsPrimary: return L10n.tr("Harici ekran ana ekranken")
        case .focusActive: return L10n.tr("Bir Odak modu açıkken")
        case .frontmostApp: return L10n.tr("Belirli uygulamalar öndeyken")
        }
    }
}
