import AppKit
import MacMaxxingCore
import ApplicationServices
import SwiftUI

@MainActor
final class NotchNotificationsFeature: AppFeature {
    nonisolated static let featureID = "notch-notifications"

    let id = NotchNotificationsFeature.featureID
    var title: String { L10n.tr("Bildirimler çentikte (deneysel)") }
    var summary: String {
        L10n.tr("Deneysel: macOS'un ekranda gösterdiği bildirim afişlerini okuyup çentikte gösterir. Hiçbir şey saklanmaz veya gönderilmez.")
    }
    let symbol = "bell.badge"
    let category: FeatureCategory = .island
    let defaultEnabled = false
    var requirements: [FeatureRequirement] { [.accessibility] }

    private var context: FeatureContext?
    private var settings: NotchNotificationsSettings?
    private var controller: NotchNotificationsController?
    private var presenter: NotchNotificationCardPresenter?
    private let resolver = NotificationAppResolver()
    private var trustToken: NSObjectProtocol?

    private func ensureSettings(defaults: UserDefaults) -> NotchNotificationsSettings {
        if let settings { return settings }
        let created = NotchNotificationsSettings(store: FeatureDefaults(featureID: id, defaults: defaults))
        settings = created
        return created
    }

    func start(context: FeatureContext) {
        self.context = context
        let settings = ensureSettings(defaults: context.defaults)
        let controller = NotchNotificationsController(
            settings: settings, center: context.liveActivities,
            source: SystemNotificationBannerSource(), apps: resolver
        )
        let presenter = NotchNotificationCardPresenter(controller: controller, apps: resolver)
        controller.onOpenCard = { [weak presenter] in presenter?.show() }
        controller.onCloseCard = { [weak presenter] in presenter?.hide() }
        self.controller = controller
        self.presenter = presenter
        _ = controller.start()
        // Accessibility being revoked posts this; no polling.
        trustToken = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                if AXIsProcessTrusted() {
                    self.startIfTrusted()
                    // The trust state can lag the notification; check again shortly.
                    for delay in [0.5, 2.0] {
                        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                            MainActor.assumeIsolated { self?.startIfTrusted() }
                        }
                    }
                } else {
                    self.controller?.stop()
                }
            }
        }
    }

    private func startIfTrusted() {
        guard let controller, AXIsProcessTrusted() else { return }
        _ = controller.start()
    }

    func stop() {
        if let trustToken { DistributedNotificationCenter.default().removeObserver(trustToken) }
        trustToken = nil
        controller?.stop()
        presenter?.hide()
        controller = nil
        presenter = nil
        context = nil
    }

    func settingsContent() -> AnyView? {
        let settings = ensureSettings(defaults: context?.defaults ?? .standard)
        return AnyView(NotchNotificationsSettingsView(settings: settings, resolver: resolver))
    }
}

private struct NotchNotificationsSettingsView: View {
    @ObservedObject var settings: NotchNotificationsSettings
    let resolver: NotificationAppResolver
    @State private var query = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Label(L10n.tr("Deneysel: macOS bu bilgiyi resmi olarak vermez. Özellik, ekranda görünen bildirim afişlerini Erişilebilirlik üzerinden okur; macOS güncellemeleriyle çalışmayabilir. Hiçbir bildirim diske yazılmaz veya gönderilmez, en fazla son 10 tanesi bellekte tutulur."),
                  systemImage: "flask")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
            if settings.structureUnrecognized {
                Label(L10n.tr("Bu macOS sürümünde bildirim yapısı tanınamadı"), systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.orange)
            }
            Group {
                Toggle(L10n.tr("Önizleme metnini gizle"), isOn: $settings.hidePreview)
                Toggle(L10n.tr("Odak açıkken gösterme"), isOn: $settings.suppressDuringFocus)
                Picker(L10n.tr("Gösterim süresi"), selection: $settings.duration) {
                    ForEach(NotchNotificationsSettings.allowedDurations, id: \.self) { Text(verbatim: "\($0) \(L10n.tr("sn"))").tag($0) }
                }
                .pickerStyle(.segmented)
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))
            Text(L10n.tr("Sistem afişi de görünmeye devam eder; onu gizlemek mümkün değil ve yapılmaz. Yanıt alanı yoktur, çünkü Erişilebilirlik üzerinden güvenilir biçimde sunulamaz."))
                .font(.system(size: 11, weight: .regular, design: .rounded))
                .foregroundStyle(.secondary)
            exclusions
        }
        .padding(.horizontal, 14).padding(.bottom, 12)
    }

    private var exclusions: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.tr("Hariç tutulan uygulamalar")).font(.system(size: 12, weight: .semibold, design: .rounded))
            if settings.excludedApps.isEmpty {
                Text(L10n.tr("Hiçbiri")).font(.system(size: 11)).foregroundStyle(.secondary)
            }
            ForEach(settings.excludedApps, id: \.self) { name in
                HStack {
                    Text(name).font(.system(size: 12, weight: .medium, design: .rounded))
                    Spacer()
                    Button(L10n.tr("Kaldır")) { settings.toggleExclusion(name) }.controlSize(.small)
                }
            }
            Menu(L10n.tr("Uygulama ekle…")) {
                ForEach(candidates, id: \.name) { app in
                    Button(app.name) { settings.toggleExclusion(app.name) }
                }
            }
            .controlSize(.small)
        }
    }

    private var candidates: [InstalledAppInfo] {
        resolver.installedApps().filter { !settings.isExcluded($0.name) }
    }
}
