import Foundation
import MacMaxxingCore
import SwiftUI

/// "İki aktiviteyi yan yana göster" anahtarı. Enjekte edilebilir `UserDefaults` ile test edilir;
/// varsayılan açıktır.
struct LiveActivitySideBySidePreferences: @unchecked Sendable {
    static let key = "liveActivitiesSideBySide"
    static var shared: LiveActivitySideBySidePreferences { LiveActivitySideBySidePreferences(defaults: .standard) }

    let defaults: UserDefaults

    var isEnabled: Bool {
        get { defaults.object(forKey: Self.key) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.key) }
    }
}

/// Ayarlar'daki canlı aktivite anahtarlarının yanında duran "yan yana" anahtarı.
struct LiveActivitySideBySideToggle: View {
    let textColor: Color
    private let preferences: LiveActivitySideBySidePreferences
    @State private var isOn: Bool

    init(textColor: Color, preferences: LiveActivitySideBySidePreferences = .shared) {
        self.textColor = textColor
        self.preferences = preferences
        _isOn = State(initialValue: preferences.isEnabled)
    }

    var body: some View {
        Toggle(L10n.tr("İki aktiviteyi yan yana göster"), isOn: Binding(
            get: { isOn },
            set: { isOn = $0; preferences.isEnabled = $0 }
        ))
        .toggleStyle(.switch)
        .font(.system(size: 12, weight: .medium, design: .rounded))
        .foregroundStyle(textColor)
        .appInteractiveHover(scale: 1.006)
    }
}
