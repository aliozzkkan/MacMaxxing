import Foundation
import MacMaxxingCore
import SwiftUI

/// Canlı aktivite hapının boyut ayarları: çentikten aşağı taşma, kulakçık genişliği ve içerik ölçeği.
/// Enjekte edilebilir `UserDefaults` ile test edilir; değişince `didChange` bildirimi gönderilir.
struct LiveActivityAppearancePreferences: @unchecked Sendable {
    static let didChange = Notification.Name("LiveActivityAppearancePreferencesDidChange")

    static let extraHeightKey = "liveActivityExtraHeight"
    static let earWidthKey = "liveActivityEarWidth"
    static let contentScaleKey = "liveActivityContentScale"

    static let extraHeightRange: ClosedRange<Double> = 0...16
    static let earWidthRange: ClosedRange<Double> = 72...150
    static let contentScaleRange: ClosedRange<Double> = 0.7...1.3

    static var shared: LiveActivityAppearancePreferences { LiveActivityAppearancePreferences(defaults: .standard) }

    let defaults: UserDefaults

    /// Hapın çentik altına taştığı pay; 0 iken menü çubuğu (siyah şerit) ile aynı yükseklikte kalır.
    var extraHeight: CGFloat {
        get { CGFloat(value(Self.extraHeightKey, Self.extraHeightRange, fallback: Double(LiveActivityLayout.pillExtraHeight))) }
        nonmutating set { store(Double(newValue), Self.extraHeightKey, Self.extraHeightRange) }
    }

    var earWidth: CGFloat {
        get { CGFloat(value(Self.earWidthKey, Self.earWidthRange, fallback: Double(LiveActivityLayout.earWidth))) }
        nonmutating set { store(Double(newValue), Self.earWidthKey, Self.earWidthRange) }
    }

    /// Yazı ve simgelerin ölçeği; kulakçık genişliği değişmez, içerik sığacak şekilde küçülür/büyür.
    var contentScale: CGFloat {
        get { CGFloat(value(Self.contentScaleKey, Self.contentScaleRange, fallback: 1)) }
        nonmutating set { store(Double(newValue), Self.contentScaleKey, Self.contentScaleRange) }
    }

    var isDefault: Bool {
        [Self.extraHeightKey, Self.earWidthKey, Self.contentScaleKey].allSatisfy { defaults.object(forKey: $0) == nil }
    }

    func reset() {
        [Self.extraHeightKey, Self.earWidthKey, Self.contentScaleKey].forEach { defaults.removeObject(forKey: $0) }
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }

    private func value(_ key: String, _ range: ClosedRange<Double>, fallback: Double) -> Double {
        guard let stored = defaults.object(forKey: key) as? Double else { return fallback }
        return min(max(stored, range.lowerBound), range.upperBound)
    }

    private func store(_ value: Double, _ key: String, _ range: ClosedRange<Double>) {
        defaults.set(min(max(value, range.lowerBound), range.upperBound), forKey: key)
        NotificationCenter.default.post(name: Self.didChange, object: nil)
    }
}

/// Ayarlar > Özelleştirme'deki "Canlı aktivite görünümü" denetimleri.
struct LiveActivityAppearanceSettings: View {
    let textColor: Color
    private let preferences: LiveActivityAppearancePreferences
    @State private var extraHeight: Double
    @State private var earWidth: Double
    @State private var contentScale: Double

    init(textColor: Color, preferences: LiveActivityAppearancePreferences = .shared) {
        self.textColor = textColor
        self.preferences = preferences
        _extraHeight = State(initialValue: Double(preferences.extraHeight))
        _earWidth = State(initialValue: Double(preferences.earWidth))
        _contentScale = State(initialValue: Double(preferences.contentScale))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            row(
                title: L10n.tr("Çentik altına taşma"),
                subtitle: L10n.tr("0 pt'de hap menü çubuğunun siyah şeridiyle aynı yükseklikte kalır"),
                value: "\(Int(extraHeight.rounded())) pt"
            ) {
                Slider(value: Binding(get: { extraHeight }, set: {
                    extraHeight = $0.rounded(); preferences.extraHeight = CGFloat(extraHeight)
                }), in: LiveActivityAppearancePreferences.extraHeightRange, step: 1)
            }
            row(
                title: L10n.tr("Kulakçık genişliği"),
                subtitle: L10n.tr("Çentiğin iki yanındaki alanın genişliği"),
                value: "\(Int(earWidth.rounded())) pt"
            ) {
                Slider(value: Binding(get: { earWidth }, set: {
                    earWidth = $0.rounded(); preferences.earWidth = CGFloat(earWidth)
                }), in: LiveActivityAppearancePreferences.earWidthRange, step: 2)
            }
            row(
                title: L10n.tr("İçerik ölçeği"),
                subtitle: L10n.tr("Yazı ve simgeleri hapın içinde küçültür ya da büyütür"),
                value: "%\(Int((contentScale * 100).rounded()))"
            ) {
                Slider(value: Binding(get: { contentScale }, set: {
                    contentScale = ($0 * 20).rounded() / 20; preferences.contentScale = CGFloat(contentScale)
                }), in: LiveActivityAppearancePreferences.contentScaleRange, step: 0.05)
            }
            HStack {
                Spacer()
                Button(L10n.tr("Varsayılana dön")) {
                    preferences.reset()
                    extraHeight = Double(preferences.extraHeight)
                    earWidth = Double(preferences.earWidth)
                    contentScale = Double(preferences.contentScale)
                }
                .appInteractiveHover()
            }
        }
    }

    private func row<Control: View>(
        title: String, subtitle: String, value: String, @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(textColor)
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(textColor.opacity(0.6))
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 12)
            control().frame(width: 180)
            Text(value)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(textColor.opacity(0.8))
                .frame(width: 48, alignment: .trailing)
        }
    }
}
