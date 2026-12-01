import AppKit
import MacMaxxingCore
import SwiftUI

/// Settings state shared between the feature and its SwiftUI controls; every change is saved at once.
@MainActor
final class SelectionBarPreferences: ObservableObject {
    @Published var settings: SelectionBarSettings {
        didSet { if settings != oldValue { settings.save(to: store) } }
    }
    let store: FeatureDefaults

    init(store: FeatureDefaults) {
        self.store = store
        settings = SelectionBarSettings.load(from: store)
    }

    func reload() { settings = SelectionBarSettings.load(from: store) }
}

@MainActor
final class SelectionBarFeature: AppFeature {
    let id = "selection-bar"
    var title: String { L10n.tr("Seçim eylem çubuğu") }
    var summary: String { L10n.tr("Metin seçince kopyala, ara, çevir, rafa ekle ve büyük/küçük harf gibi eylemleri içeren küçük cam çubuk gösterir.") }
    let symbol = "text.cursor"
    let category: FeatureCategory = .productivity
    let defaultEnabled = false
    var requirements: [FeatureRequirement] { [.accessibility] }

    private var context: FeatureContext?
    private var preferences: SelectionBarPreferences?
    private var controller: SelectionBarController?

    private func ensurePreferences(defaults: UserDefaults) -> SelectionBarPreferences {
        if let preferences { return preferences }
        let created = SelectionBarPreferences(store: FeatureDefaults(featureID: id, defaults: defaults))
        preferences = created
        return created
    }

    func start(context: FeatureContext) {
        stop()
        self.context = context
        let preferences = ensurePreferences(defaults: context.defaults)
        preferences.reload()
        let controller = SelectionBarController(context: context, preferences: preferences)
        self.controller = controller
        controller.start()
    }

    func stop() {
        controller?.stop()
        controller = nil
    }

    func settingsContent() -> AnyView? {
        AnyView(SelectionBarSettingsView(preferences: ensurePreferences(defaults: context?.defaults ?? .standard)))
    }
}

private struct SelectionBarSettingsView: View {
    @ObservedObject var preferences: SelectionBarPreferences
    @State private var draftName = ""
    @State private var draftSymbol = "star"
    @State private var draftKind = SelectionCustomAction.Kind.openURL
    @State private var draftTemplate = ""
    @State private var draftError: String?
    @State private var searchError: String?
    @State private var searchDraft = ""

    private let font = Font.system(size: 12, weight: .medium, design: .rounded)
    private let caption = Font.system(size: 10, weight: .medium, design: .rounded)

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            searchSection
            buttonsSection
            Divider().opacity(0.4)
            exclusionSection
            Divider().opacity(0.4)
            behaviourSection
            Divider().opacity(0.4)
            customSection
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
        .onAppear { searchDraft = preferences.settings.searchTemplate }
    }

    // MARK: Sections

    private var searchSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.tr("Arama adresi")).font(font)
            TextField("https://www.google.com/search?q={query}", text: $searchDraft)  // l10n:neutral
                .textFieldStyle(.roundedBorder)
                .font(.system(size: 11, design: .monospaced))
                .onSubmit(commitSearch)
            HStack {
                if let searchError {
                    Text(searchError).font(caption).foregroundStyle(.orange)
                } else {
                    Text(L10n.tr("{query} yerine seçilen metin yazılır.")).font(caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button(L10n.tr("Uygula"), action: commitSearch).controlSize(.small)
                Button(L10n.tr("Varsayılan")) {
                    searchDraft = SelectionBarSettings.defaultSearchTemplate
                    commitSearch()
                }.controlSize(.small)
            }
        }
    }

    private func commitSearch() {
        if let error = SelectionTemplate.validateURL(searchDraft) {
            searchError = SelectionTemplate.message(for: error)
        } else {
            searchError = nil
            preferences.settings.searchTemplate = searchDraft.trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    private var buttonsSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(L10n.tr("Gösterilen düğmeler")).font(font)
            ForEach(SelectionBarButton.allCases.filter { $0 != .more }, id: \.self) { button in
                if button != .translate || QuickTranslateSupport.isAvailable {
                    Toggle(isOn: Binding(
                        get: { preferences.settings.isVisible(button) },
                        set: { visible in
                            if visible { preferences.settings.hiddenButtons.remove(button.rawValue) }
                            else { preferences.settings.hiddenButtons.insert(button.rawValue) }
                        })) {
                        Label(button.title, systemImage: button.symbol).font(font)
                    }
                }
            }
        }
    }

    private var exclusionSection: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(L10n.tr("Çubuğun çıkmadığı uygulamalar")).font(font)
                Spacer()
                Menu(L10n.tr("Uygulama ekle")) {
                    ForEach(runningApps(), id: \.bundleID) { app in
                        Button(app.name) { preferences.settings.excludedBundleIDs.append(app.bundleID) }
                    }
                }
                .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
            }
            if preferences.settings.excludedBundleIDs.isEmpty {
                Text(L10n.tr("Hiçbir uygulama dışlanmadı.")).font(caption).foregroundStyle(.secondary)
            }
            ForEach(preferences.settings.excludedBundleIDs, id: \.self) { bundleID in
                HStack(spacing: 8) {
                    Text(appName(for: bundleID)).font(font).lineLimit(1)
                    Text(bundleID).font(caption).foregroundStyle(.secondary).lineLimit(1)
                    Spacer()
                    Button {
                        preferences.settings.excludedBundleIDs.removeAll { $0 == bundleID }
                    } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless)
                        .help(L10n.tr("Listeden çıkar"))
                }
            }
            Button(L10n.tr("Varsayılan listeye dön")) {
                preferences.settings.excludedBundleIDs = SelectionBarSettings.defaultExcludedBundleIDs
            }.controlSize(.small)
        }
    }

    private var behaviourSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Stepper(value: Binding(get: { preferences.settings.minimumLength },
                                   set: { preferences.settings.minimumLength = $0 }),
                    in: SelectionTriggerPolicy.lengthRange) {
                Text(L10n.tr("En az seçim uzunluğu: \(preferences.settings.minimumLength) karakter")).font(font)
            }
            Toggle(isOn: Binding(get: { preferences.settings.compatibilityMode },
                                 set: { preferences.settings.compatibilityMode = $0 })) {
                Text(L10n.tr("Uyumluluk modu")).font(font)
            }
            Text(L10n.tr("Erişilebilirlik metni vermeyen uygulamalarda seçimi ⌘C ile okur; panonuz geri yüklenir. Dışlanan uygulamalarda hiç çalışmaz."))
                .font(caption).foregroundStyle(.secondary)
        }
    }

    private var customSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.tr("Özel eylemler (\(preferences.settings.customActions.count)/\(SelectionCustomActionLimits.maximum))")).font(font)
            ForEach(preferences.settings.customActions) { action in
                HStack(spacing: 8) {
                    Image(systemName: action.symbol).frame(width: 18).foregroundStyle(.secondary)
                    Text(action.name).font(font).lineLimit(1)
                    Text(action.kind.title).font(caption).foregroundStyle(.secondary)
                    Spacer()
                    Button { preferences.settings.customActions.moveAction(id: action.id, by: -1) } label: { Image(systemName: "chevron.up") }
                        .buttonStyle(.borderless).help(L10n.tr("Yukarı taşı"))
                    Button { preferences.settings.customActions.moveAction(id: action.id, by: 1) } label: { Image(systemName: "chevron.down") }
                        .buttonStyle(.borderless).help(L10n.tr("Aşağı taşı"))
                    Button { preferences.settings.customActions.removeAction(id: action.id) } label: { Image(systemName: "minus.circle") }
                        .buttonStyle(.borderless).help(L10n.tr("Sil"))
                }
            }
            if preferences.settings.customActions.count < SelectionCustomActionLimits.maximum {
                HStack(spacing: 6) {
                    TextField(L10n.tr("Ad"), text: $draftName).textFieldStyle(.roundedBorder).frame(width: 110)
                    TextField(L10n.tr("Simge"), text: $draftSymbol).textFieldStyle(.roundedBorder).frame(width: 90)
                    Picker("", selection: $draftKind) {
                        ForEach(SelectionCustomAction.Kind.allCases, id: \.self) { Text($0.title).tag($0) }
                    }.labelsHidden().frame(width: 140)
                }
                TextField(templatePlaceholder, text: $draftTemplate).textFieldStyle(.roundedBorder)
                HStack {
                    if let draftError { Text(draftError).font(caption).foregroundStyle(.orange) }
                    Spacer()
                    Button(L10n.tr("Ekle"), action: addDraft).controlSize(.small)
                }
            }
        }
    }

    private var templatePlaceholder: String {
        switch draftKind {
        case .openURL: return "https://example.com/?q={query}"
        case .shortcut: return L10n.tr("Kısayol adı")
        case .copyTemplate: return L10n.tr("Örnek: > {query}")
        }
    }

    private func addDraft() {
        let symbol = draftSymbol.trimmingCharacters(in: .whitespaces)
        let action = SelectionCustomAction(name: draftName.trimmingCharacters(in: .whitespaces),
                                           symbol: NSImage(systemSymbolName: symbol, accessibilityDescription: nil) == nil ? "star" : symbol,
                                           kind: draftKind, template: draftTemplate)
        switch preferences.settings.customActions.addAction(action) {
        case nil:
            draftName = ""; draftTemplate = ""; draftError = nil
        case .full?:
            draftError = L10n.tr("En fazla 8 özel eylem eklenebilir.")
        case .invalid(let error)?:
            draftError = SelectionTemplate.message(for: error)
        }
    }

    // MARK: Apps

    private func runningApps() -> [(name: String, bundleID: String)] {
        let excluded = Set(preferences.settings.excludedBundleIDs)
        let own = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications
            .filter { $0.activationPolicy == .regular }
            .compactMap { app -> (name: String, bundleID: String)? in
                guard let id = app.bundleIdentifier, id != own, !excluded.contains(id) else { return nil }
                return (app.localizedName ?? id, id)
            }
            .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    private func appName(for bundleID: String) -> String {
        if let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) {
            return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
        }
        return bundleID.split(separator: ".").last.map(String.init) ?? bundleID
    }
}
