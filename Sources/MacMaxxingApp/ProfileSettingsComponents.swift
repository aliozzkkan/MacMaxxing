import AppKit
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

/// Görünüm setleri, bağlam profilleri ve gizleme kuralları ekranlarının ortak renk ve satır düzeni.
/// Renkler ayar penceresinin kendi paletiyle aynı oranlardan türetilir.
struct ProfileSettingsPalette {
    let colorScheme: ColorScheme
    var primary: Color { colorScheme == .dark ? .white : Color(red: 0.10, green: 0.12, blue: 0.15) }
    var secondary: Color { primary.opacity(0.52) }
    var row: Color { primary.opacity(0.07) }
    var separator: Color { primary.opacity(0.12) }
}

struct ProfileSettingsCard<Content: View>: View {
    let palette: ProfileSettingsPalette
    let title: String
    let systemImage: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(palette.primary)
            VStack(spacing: 0) { content() }
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }
}

struct ProfileSettingsRow<Accessory: View>: View {
    let palette: ProfileSettingsPalette
    let title: String
    let subtitle: String?
    @ViewBuilder let accessory: () -> Accessory

    var body: some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(palette.primary)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(palette.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 12)
            accessory()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .background(palette.row)
        .overlay(alignment: .bottom) { Rectangle().fill(palette.separator).frame(height: 1) }
    }
}

// MARK: - Uygulama seçimi

/// Paket kimliği listesi düzenleyicisi: çalışan uygulamalardan ya da `.app` dosyasından ekler.
/// "Şu uygulamalar öndeyken gizle" ve "öndeki uygulama" bağlam kuralı aynı bileşeni kullanır.
struct AppBundleListEditor: View {
    let palette: ProfileSettingsPalette
    @Binding var bundleIDs: [String]
    let limit: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(bundleIDs, id: \.self) { id in
                HStack(spacing: 8) {
                    Image(nsImage: AppBundleLookup.icon(for: id)).resizable().frame(width: 18, height: 18)
                    Text(verbatim: AppBundleLookup.name(for: id))
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(palette.primary)
                        .lineLimit(1)
                    Spacer(minLength: 6)
                    Button {
                        bundleIDs.removeAll { $0 == id }
                    } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(palette.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(L10n.tr("Uygulamayı listeden çıkar"))
                }
            }
            Menu {
                ForEach(AppBundleLookup.runningApps().filter { app in !bundleIDs.contains(app.bundleID) }, id: \.bundleID) { app in
                    Button(app.name) { add(app.bundleID) }
                }
                Divider()
                Button(L10n.tr("Uygulama seç…")) { chooseFromDisk() }
            } label: {
                Label(L10n.tr("Uygulama ekle"), systemImage: "plus")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(bundleIDs.count >= limit)
        }
    }

    private func add(_ id: String) {
        guard !bundleIDs.contains(where: { $0.caseInsensitiveCompare(id) == .orderedSame }) else { return }
        bundleIDs.append(id)
    }

    private func chooseFromDisk() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier { add(id) }
        }
    }
}

enum AppBundleLookup {
    struct RunningApp { let bundleID: String; let name: String }

    static func runningApps() -> [RunningApp] {
        let own = Bundle.main.bundleIdentifier
        return NSWorkspace.shared.runningApplications.compactMap { app in
            guard app.activationPolicy == .regular, let id = app.bundleIdentifier, id != own,
                  let name = app.localizedName else { return nil }
            return RunningApp(bundleID: id, name: name)
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func name(for bundleID: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return bundleID }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    static func icon(for bundleID: String) -> NSImage {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            return NSImage(systemSymbolName: "app", accessibilityDescription: nil) ?? NSImage()
        }
        return NSWorkspace.shared.icon(forFile: url.path)
    }
}

// MARK: - Uyarı

@MainActor
enum ProfileAlert {
    static func show(title: String, message: String) {
        let alert = AppThemedAlert()
        alert.messageText = title
        alert.informativeText = message
        alert.runModal()
    }
}
