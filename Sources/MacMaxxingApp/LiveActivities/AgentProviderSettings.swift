import MacMaxxingCore
import SwiftUI

/// Ayarlar'daki "İzlenen ajanlar" satırı: her ajan için küçük bir anahtar, hepsi varsayılan açık.
struct AgentProviderToggles: View {
    let textColor: Color
    private let preferences: AgentProviderPreferences
    private let narration: AgentNarrationPreferences
    @State private var enabled: Set<AgentProvider>
    @State private var showsDescriptions: Bool

    init(textColor: Color, preferences: AgentProviderPreferences = .shared, narration: AgentNarrationPreferences = .shared) {
        self.textColor = textColor
        self.preferences = preferences
        self.narration = narration
        _enabled = State(initialValue: preferences.enabledProviders)
        _showsDescriptions = State(initialValue: narration.showsDescriptions)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(L10n.tr("İzlenen ajanlar"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(textColor.opacity(0.65))
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130), alignment: .leading)], alignment: .leading, spacing: 6) {
                ForEach(AgentProvider.allCases, id: \.self) { provider in
                    Toggle(provider.displayName, isOn: Binding(
                        get: { enabled.contains(provider) },
                        set: { isOn in
                            if isOn { enabled.insert(provider) } else { enabled.remove(provider) }
                            preferences.setEnabled(isOn, for: provider)
                        }
                    ))
                    .toggleStyle(.switch)
                    .controlSize(.small)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(textColor)
                    .appInteractiveHover(scale: 1.006)
                }
            }
            Toggle(isOn: Binding(
                get: { showsDescriptions },
                set: { showsDescriptions = $0; narration.showsDescriptions = $0 }
            )) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(L10n.tr("Ajanın açıklamalarını göster"))
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(textColor)
                    Text(L10n.tr("Ajanın kendi yazdığı kısa notlar (ör. \u{201C}Testleri çalıştırıyor\u{201D}). Komutların ve dosyaların içeriği hiçbir zaman gösterilmez."))
                        .font(.system(size: 10, weight: .medium, design: .rounded))
                        .foregroundStyle(textColor.opacity(0.55))
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            .toggleStyle(.switch)
            .controlSize(.small)
            .padding(.top, 4)
        }
        .padding(.leading, 18)
    }
}
