import AppKit
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

/// Ayarlar > Görünüm: hazır ve kullanıcı görünüm setleri. Bir set uygulandığında panel, ada, widgetlar,
/// detay pencereleri ve kilit ekranı oynatıcısı aynı değerleri kullanır (`AppearanceValues` tek yazma noktasıdır).
struct AppearancePresetsSettingsView: View {
    let colorScheme: ColorScheme
    private let store = AppearancePresetStore()

    @State private var presets: [AppearancePreset] = []
    @State private var appliedIDs: Set<String> = []
    @State private var newName = ""
    @State private var renamingID: String?
    @State private var renameText = ""

    private var palette: ProfileSettingsPalette { .init(colorScheme: colorScheme) }

    var body: some View {
        ProfileSettingsCard(
            palette: palette, title: L10n.tr("Görünüm setleri"), systemImage: "paintpalette"
        ) {
            ForEach(presets) { preset in presetRow(preset) }
            saveRow
            ProfileSettingsRow(
                palette: palette,
                title: L10n.tr("Set dosyası"),
                subtitle: L10n.tr("Bir görünüm setini dosyadan içe aktar; yalnızca bilinen görünüm değerleri alınır")
            ) {
                Button(L10n.tr("Dosyadan içe aktar…")) { importFile() }
                    .buttonStyle(.bordered)
            }
        }
        .onAppear(perform: reload)
        .onReceive(NotificationCenter.default.publisher(for: .appearanceValuesDidChange)) { _ in reload() }
    }

    // MARK: Satırlar

    private func presetRow(_ preset: AppearancePreset) -> some View {
        let isApplied = appliedIDs.contains(preset.id)
        return ProfileSettingsRow(
            palette: palette,
            title: preset.name,
            subtitle: preset.isBuiltIn ? L10n.tr("Hazır set") : L10n.tr("Kendi setin")
        ) {
            HStack(spacing: 8) {
                if renamingID == preset.id {
                    TextField(L10n.tr("Set adı"), text: $renameText)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 150)
                        .onSubmit { commitRename(preset) }
                    Button(L10n.tr("Kaydet")) { commitRename(preset) }
                } else {
                    if isApplied {
                        Label(L10n.tr("Uygulanıyor"), systemImage: "checkmark.circle.fill")
                            .font(.system(size: 11, weight: .semibold, design: .rounded))
                            .foregroundStyle(palette.secondary)
                    }
                    Button(L10n.tr("Uygula")) {
                        store.apply(preset)
                        reload()
                    }
                    .disabled(isApplied)
                    if !preset.isBuiltIn {
                        Menu {
                            Button(L10n.tr("Yeniden adlandır")) { renamingID = preset.id; renameText = preset.name }
                            Button(L10n.tr("Dosyaya aktar…")) { exportFile(preset) }
                            Divider()
                            Button(L10n.tr("Sil"), role: .destructive) { store.delete(preset.id); presetsChanged() }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }
                        .menuStyle(.borderlessButton)
                        .fixedSize()
                        .accessibilityLabel(L10n.tr("Set işlemleri"))
                    }
                }
            }
            .buttonStyle(.bordered)
        }
    }

    private var saveRow: some View {
        ProfileSettingsRow(
            palette: palette,
            title: L10n.tr("Mevcut görünümü set olarak kaydet"),
            subtitle: L10n.tr("Renkler, cam ve yazı boyutu gibi görünüm ayarları bir sete kaydedilir")
        ) {
            HStack(spacing: 8) {
                TextField(L10n.tr("Set adı"), text: $newName)
                    .textFieldStyle(.roundedBorder)
                    .frame(width: 150)
                    .onSubmit(saveCurrent)
                Button(L10n.tr("Kaydet"), action: saveCurrent)
                    .buttonStyle(.bordered)
                    .disabled(AppearancePresetValidator.sanitizedName(newName) == nil
                        || presets.filter { !$0.isBuiltIn }.count >= AppearancePresetStore.maximumUserPresets)
            }
        }
    }

    // MARK: İşlemler

    private func reload() {
        presets = store.allPresets()
        appliedIDs = Set(presets.filter(store.isApplied).map(\.id))
    }

    /// Set listesi değişti (ekleme, silme, ad): bağlam profilleri de yeniden değerlendirilir.
    private func presetsChanged() {
        reload()
        NotificationCenter.default.post(name: .contextProfilesDidChange, object: nil)
    }

    private func saveCurrent() {
        guard store.saveCurrentAppearance(named: newName) != nil else { return }
        newName = ""
        presetsChanged()
    }

    private func commitRename(_ preset: AppearancePreset) {
        _ = store.rename(preset.id, to: renameText)
        renamingID = nil
        presetsChanged()
    }

    private func exportFile(_ preset: AppearancePreset) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: AppearancePresetFile.fileExtension) ?? .json]
        panel.nameFieldStringValue = preset.name + "." + AppearancePresetFile.fileExtension
        guard AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK, let url = panel.url else { return }
        do {
            try AppearancePresetFile.encode(preset).write(to: url, options: .atomic)
        } catch {
            ProfileAlert.show(title: L10n.tr("Set dışa aktarılamadı"), message: error.localizedDescription)
        }
    }

    private func importFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: AppearancePresetFile.fileExtension), .json].compactMap { $0 }
        panel.allowsMultipleSelection = false
        guard AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK, let url = panel.url else { return }
        do {
            let data = try BoundedFileReader.read(url, maximumBytes: AppearancePresetValidator.maximumFileBytes)
            let result = try AppearancePresetFile.decode(data)
            guard store.add(result.preset) != nil else {
                ProfileAlert.show(
                    title: L10n.tr("Set içe aktarılamadı"),
                    message: L10n.tr("Kayıtlı set sayısı sınıra ulaştı. Önce kullanmadığın bir seti sil.")
                )
                return
            }
            presetsChanged()
            let count = result.skippedCount
            if count > 0 {
                ProfileAlert.show(
                    title: L10n.tr("Bazı ayarlar atlandı"),
                    message: L10n.tr("\(count: count) geçersiz ayar değeri içe aktarılmadı.")
                )
            }
        } catch {
            ProfileAlert.show(
                title: L10n.tr("Set içe aktarılamadı"),
                message: L10n.tr("Bu dosya geçerli bir MacMaxxing görünüm seti değil.")
            )
        }
    }
}
