import MacMaxxingCore
import SwiftUI

/// Ayarlar'daki "İzlenen ajanlar" satırı: her ajan için küçük bir anahtar, hepsi varsayılan açık.
struct AgentProviderToggles: View {
    let textColor: Color
    private let preferences: AgentProviderPreferences
    @State private var enabled: Set<AgentProvider>

    init(textColor: Color, preferences: AgentProviderPreferences = .shared) {
        self.textColor = textColor
        self.preferences = preferences
        _enabled = State(initialValue: preferences.enabledProviders)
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
        }
        .padding(.leading, 18)
    }
}
