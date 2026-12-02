import MacMaxxingCore
import SwiftUI

/// Ayarlar'daki canlı aktivite türlerinin anlamlı grupları. Her tür (yan bilgiler hariç; onun
/// anahtarı ayrı bir tercihtir) tam olarak bir gruba girer; test bunu korur, böylece yeni bir tür
/// anahtarsız kalmaz.
enum LiveActivitySettingsGroup: CaseIterable, Hashable {
    case mediaDevices
    case calendarTime
    case developerAI
    case communication
    case filesRecording
    case systemPrivacy

    var title: String {
        switch self {
        case .mediaDevices: return L10n.tr("Medya ve cihazlar")
        case .calendarTime: return L10n.tr("Takvim ve zaman")
        case .developerAI: return L10n.tr("Geliştirici ve AI")
        case .communication: return L10n.tr("İletişim")
        case .filesRecording: return L10n.tr("Dosyalar ve kayıt")
        case .systemPrivacy: return L10n.tr("Sistem ve gizlilik")
        }
    }

    var kinds: [LiveActivityKind] {
        switch self {
        case .mediaDevices: return [.media, .devices, .charging]
        case .calendarTime: return [.meetings, .timers]
        case .developerAI: return [.agents, .aiUsage, .builds]
        case .communication: return [.calls, .notifications]
        case .filesRecording: return [.downloads, .clipboard, .recording]
        case .systemPrivacy: return [.privacy, .systemAlerts, .resourceHogs]
        }
    }
}

/// Bir türün Ayarlar satırında gösterilen simgesi, açıklaması ve (varsa) ayrıca açık olması gereken özellik.
enum LiveActivityKindPresentation {
    static func symbol(for kind: LiveActivityKind) -> String {
        switch kind {
        case .media: return "music.note"
        case .charging: return "battery.100percent.bolt"
        case .devices: return "airpods"
        case .meetings: return "calendar.badge.clock"
        case .aiUsage: return "gauge.with.dots.needle.67percent"
        case .timers: return "timer"
        case .agents: return "sparkles"
        case .downloads: return "arrow.down.circle"
        case .recording: return "record.circle"
        case .builds: return "hammer"
        case .calls: return "phone"
        case .notifications: return "bell"
        case .ambient: return "clock"
        case .clipboard: return "doc.on.clipboard"
        case .privacy: return "mic"
        case .systemAlerts: return "exclamationmark.triangle"
        case .resourceHogs: return "flame"
        }
    }

    static func subtitle(for kind: LiveActivityKind) -> String {
        switch kind {
        case .media: return L10n.tr("Çalan parça, kapak ve dalga formu")
        case .charging: return L10n.tr("Kablo takılınca pil düzeyi ve kalan süre")
        case .devices: return L10n.tr("Kulaklık ve Bluetooth bağlantıları, Wi-Fi, VPN ve harici diskler")
        case .meetings: return L10n.tr("Toplantıdan önce geri sayım ve katıl bağlantısı")
        case .aiUsage: return L10n.tr("AI aboneliklerinde limit dolmaya yaklaşınca uyarı")
        case .timers: return L10n.tr("Odak zamanlayıcısı ve Uyanık Tut geri sayımı")
        case .agents: return L10n.tr("Çalışan AI ajanlarının adımları ve izin istekleri")
        case .downloads: return L10n.tr("Video, tarayıcı ve yerel ağ indirmeleri; gelen dosya onayları")
        case .recording: return L10n.tr("Ekran kaydı sürerken süre ve durdurma")
        case .builds: return L10n.tr("Xcode derlemesi sürerken ilerleme, bitince sonuç")
        case .calls: return L10n.tr("Görüşme sırasında süre, mikrofon ve kamera kontrolleri")
        case .notifications: return L10n.tr("Gelen bildirimler çentikte kısa bir hap olarak")
        case .ambient: return L10n.tr("Saat, tarih, sonraki etkinlik veya pil")
        case .clipboard: return L10n.tr("Kopyalama ve gelen AirDrop için kısa geri bildirim")
        case .privacy: return L10n.tr("Mikrofon veya kamera kullanımdayken gösterge")
        case .systemAlerts: return L10n.tr("Kritik pil, dolan disk ve aşırı ısınma uyarıları")
        case .resourceHogs: return L10n.tr("Bir uygulama uzun süre çok işlemci ya da bellek kullanınca uyarı")
        }
    }

    /// Türün hap üretebilmesi için `Özellikler` sayfasında ayrıca açık olması gereken özellik.
    static func requiredFeatureID(for kind: LiveActivityKind) -> String? {
        switch kind {
        case .builds: return XcodeBuildsFeature.featureID
        case .calls: return CallControlsFeature.featureID
        case .notifications: return NotchNotificationsFeature.featureID
        case .recording: return ScreenRecorderFeature.featureID
        default: return nil
        }
    }
}

/// "Çentik özellikleri" kartındaki canlı aktivite bölümü: ana anahtar, gruplanmış tür satırları ve
/// yerleşim seçeneği. Satırlar diğer ayar kartlarıyla aynı ölçüdedir; anahtarlar sağa hizalıdır.
struct LiveActivityKindSettings: View {
    @Binding var preferences: NotchExtrasPreferences
    let textColor: Color
    let accent: Color
    /// Gereken özelliğin izni eksikse Özellikler sayfasına geçmek için.
    var onShowFeatures: () -> Void = {}

    @ObservedObject private var features: FeatureCenter
    private let sideBySidePreferences: LiveActivitySideBySidePreferences
    private let ambientPreferences: IslandAmbientPreferences
    @State private var sideBySide: Bool
    @State private var ambientEnabled: Bool

    init(
        preferences: Binding<NotchExtrasPreferences>,
        textColor: Color,
        accent: Color,
        features: FeatureCenter = .shared,
        sideBySidePreferences: LiveActivitySideBySidePreferences = .shared,
        ambientPreferences: IslandAmbientPreferences = .shared,
        onShowFeatures: @escaping () -> Void = {}
    ) {
        _preferences = preferences
        self.textColor = textColor
        self.accent = accent
        self.features = features
        self.sideBySidePreferences = sideBySidePreferences
        self.ambientPreferences = ambientPreferences
        self.onShowFeatures = onShowFeatures
        _sideBySide = State(initialValue: sideBySidePreferences.isEnabled)
        _ambientEnabled = State(initialValue: ambientPreferences.isEnabled)
    }

    private var masterOn: Bool { preferences.liveActivitiesEnabled }
    private var secondaryText: Color { textColor.opacity(0.52) }
    private var rowSurface: Color { textColor.opacity(0.070) }
    private var separator: Color { textColor.opacity(0.12) }

    var body: some View {
        VStack(spacing: 0) {
            row(
                symbol: "capsule.inset.filled",
                title: L10n.tr("Canlı aktiviteler"),
                subtitle: L10n.tr("Panel kapalıyken olaylar çentiğin yanında küçük bir hap olarak görünür. Hangi türlerin görüneceğini aşağıdan seç."),
                emphasized: true
            ) {
                switchToggle(L10n.tr("Canlı aktiviteler"), isOn: Binding(
                    get: { preferences.liveActivitiesEnabled },
                    set: { preferences = preferences.updating(liveActivitiesEnabled: $0) }
                ))
            }

            Group {
                ForEach(LiveActivitySettingsGroup.allCases, id: \.self) { group in
                    groupHeader(group.title, count: enabledCount(in: group), total: group.kinds.count + extraCount(group))
                    ForEach(group.kinds, id: \.self) { kind in
                        kindRow(kind)
                        if kind == .agents, preferences.enabledLiveActivities.contains(.agents) {
                            AgentProviderToggles(textColor: textColor)
                                .padding(.leading, 40)
                                .padding(.trailing, 14)
                                .padding(.vertical, 10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(rowSurface)
                                .overlay(alignment: .bottom) { separator.frame(height: 1) }
                        }
                    }
                    if group == .calendarTime { ambientRow }
                }

                groupHeader(L10n.tr("Yerleşim"), count: nil, total: 0)
                row(
                    symbol: "rectangle.split.2x1",
                    title: L10n.tr("İki aktiviteyi yan yana göster"),
                    subtitle: L10n.tr("Aynı anda iki olay varsa çentiğin iki yanında ayrı haplar olarak görünür")
                ) {
                    switchToggle(L10n.tr("İki aktiviteyi yan yana göster"), isOn: Binding(
                        get: { sideBySide },
                        set: { sideBySide = $0; sideBySidePreferences.isEnabled = $0 }
                    ))
                }
            }
            .disabled(!masterOn)
            .opacity(masterOn ? 1 : 0.42)
            .animation(.easeOut(duration: 0.16), value: masterOn)

            // Kartın sonraki ayarları (ses göstergesi vb.) Yerleşim grubuna yapışık görünmesin.
            Color.clear.frame(height: 14)
        }
    }

    // MARK: Satırlar

    private func kindRow(_ kind: LiveActivityKind) -> some View {
        let missingFeature = LiveActivityKindPresentation.requiredFeatureID(for: kind)
            .flatMap { id in features.features.first { $0.id == id && !features.isEnabled(id) } }
        return row(
            symbol: LiveActivityKindPresentation.symbol(for: kind),
            title: kind.title,
            subtitle: LiveActivityKindPresentation.subtitle(for: kind),
            note: missingFeature.map { L10n.tr("Çalışması için \"\($0.title)\" özelliği de açık olmalı.") }
        ) {
            HStack(spacing: 10) {
                if let missingFeature {
                    Button(L10n.tr("Özelliği aç")) { enable(missingFeature) }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                        .appInteractiveHover()
                }
                switchToggle(kind.title, isOn: kindBinding(kind))
            }
        }
    }

    /// Yan bilgilerin anahtarı Ada ekranı ayarlarıyla aynı tercihi kullanır.
    private var ambientRow: some View {
        row(
            symbol: LiveActivityKindPresentation.symbol(for: .ambient),
            title: LiveActivityKind.ambient.title,
            subtitle: LiveActivityKindPresentation.subtitle(for: .ambient),
            note: L10n.tr("Hangi bilgilerin görüneceği Ada ekranı ayarlarında seçilir."),
            noteIsWarning: false
        ) {
            switchToggle(LiveActivityKind.ambient.title, isOn: Binding(
                get: { ambientEnabled },
                set: { isOn in
                    ambientEnabled = isOn
                    ambientPreferences.isEnabled = isOn
                    if isOn, !preferences.enabledLiveActivities.contains(.ambient) {
                        preferences = preferences.updating(
                            enabledLiveActivities: preferences.enabledLiveActivities.union([.ambient]))
                    }
                }
            ))
        }
    }

    private func row<Accessory: View>(
        symbol: String,
        title: String,
        subtitle: String,
        note: String? = nil,
        noteIsWarning: Bool = true,
        emphasized: Bool = false,
        @ViewBuilder accessory: () -> Accessory
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 26, height: 26)
                .background(RoundedRectangle(cornerRadius: 7, style: .continuous).fill(accent.opacity(0.14)))
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: emphasized ? .bold : .semibold, design: .rounded))
                    .foregroundStyle(textColor)
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(secondaryText)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
                if let note {
                    Text(note)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .foregroundStyle(noteIsWarning ? Color.orange.opacity(0.9) : textColor.opacity(0.4))
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            Spacer(minLength: 12)

            accessory()
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(rowSurface)
        .overlay(alignment: .bottom) { separator.frame(height: 1) }
        .contentShape(Rectangle())
    }

    private func groupHeader(_ title: String, count: Int?, total: Int) -> some View {
        HStack(spacing: 6) {
            Text(title)
                .font(.system(size: 11, weight: .bold, design: .rounded))
                .foregroundStyle(secondaryText)
            Spacer(minLength: 8)
            if let count {
                Text(L10n.tr("\(count)/\(total) açık"))
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(textColor.opacity(0.4))
            }
        }
        .padding(.horizontal, 14)
        .padding(.top, 16)
        .padding(.bottom, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityAddTraits(.isHeader)
    }

    private func switchToggle(_ label: String, isOn: Binding<Bool>) -> some View {
        Toggle(label, isOn: isOn)
            .labelsHidden()
            .toggleStyle(.switch)
            .appInteractiveHover(scale: 1.012)
    }

    // MARK: Durum

    private func kindBinding(_ kind: LiveActivityKind) -> Binding<Bool> {
        Binding(
            get: { preferences.enabledLiveActivities.contains(kind) },
            set: { isOn in
                var kinds = preferences.enabledLiveActivities
                if isOn { kinds.insert(kind) } else { kinds.remove(kind) }
                preferences = preferences.updating(enabledLiveActivities: kinds)
            }
        )
    }

    private func extraCount(_ group: LiveActivitySettingsGroup) -> Int { group == .calendarTime ? 1 : 0 }

    private func enabledCount(in group: LiveActivitySettingsGroup) -> Int {
        let base = group.kinds.filter { preferences.enabledLiveActivities.contains($0) }.count
        return base + (group == .calendarTime && ambientEnabled ? 1 : 0)
    }

    private func enable(_ feature: any AppFeature) {
        features.setEnabled(feature.id, true)
        if feature.requirements.contains(where: { !$0.isGranted }) { onShowFeatures() }
    }
}
