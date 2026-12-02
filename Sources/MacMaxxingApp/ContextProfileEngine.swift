import Foundation
import MacMaxxingCore

// MARK: - Koşullar

/// Bir bağlam kuralını tetikleyen durum.
enum ContextCondition: Codable, Hashable, Sendable {
    case onBattery
    case lowPowerMode
    case externalDisplayConnected
    case externalDisplayIsPrimary
    /// `name` boşsa herhangi bir odak; doluysa o adlı odak (büyük/küçük harf ve aksan duyarsız).
    case focusActive(name: String?)
    case frontmostApp(bundleIDs: [String])

    /// Kaynakların hangi sinyalleri izlemesi gerektiği.
    var signal: ContextSignals {
        switch self {
        case .onBattery: return .power
        case .lowPowerMode: return .lowPower
        case .externalDisplayConnected, .externalDisplayIsPrimary: return .displays
        case .focusActive: return .focus
        case .frontmostApp: return .frontmostApp
        }
    }

    func isSatisfied(by state: ContextConditionState) -> Bool {
        switch self {
        case .onBattery: return state.onBattery
        case .lowPowerMode: return state.lowPowerMode
        case .externalDisplayConnected: return state.externalDisplayConnected
        case .externalDisplayIsPrimary: return state.externalDisplayIsPrimary
        case .focusActive(let name):
            // Odak okunamıyorsa (izin yok) koşul asla sağlanmış sayılmaz.
            guard let focus = state.focus, focus.isActive else { return false }
            guard let wanted = name?.trimmingCharacters(in: .whitespacesAndNewlines), !wanted.isEmpty else { return true }
            guard let actual = focus.name else { return false }
            return actual.compare(wanted, options: [.caseInsensitive, .diacriticInsensitive]) == .orderedSame
        case .frontmostApp(let bundleIDs):
            guard let frontmost = state.frontmostBundleID else { return false }
            return bundleIDs.contains { $0.caseInsensitiveCompare(frontmost) == .orderedSame }
        }
    }
}

struct ContextSignals: OptionSet, Sendable {
    let rawValue: Int
    static let power = ContextSignals(rawValue: 1)
    static let lowPower = ContextSignals(rawValue: 2)
    static let displays = ContextSignals(rawValue: 4)
    static let focus = ContextSignals(rawValue: 8)
    static let frontmostApp = ContextSignals(rawValue: 16)
}

/// Koşulların o anki ölçümü. Kaynaklar bunu üretir; motor yalnızca bunu okur.
struct ContextConditionState: Equatable, Sendable {
    var onBattery = false
    var lowPowerMode = false
    var externalDisplayConnected = false
    var externalDisplayIsPrimary = false
    /// `nil`: Odak durumu okunamıyor (Tam Disk Erişimi ya da izin yok).
    var focus: FocusStatus?
    var frontmostBundleID: String?
}

// MARK: - Kural

struct ContextProfileRule: Codable, Equatable, Identifiable, Sendable {
    var id = UUID()
    var isEnabled = true
    var condition: ContextCondition
    /// Uygulanacak görünüm setinin kimliği; `nil` "değişiklik yok" demektir. Öncelikte yukarıdaki
    /// "değişiklik yok" kuralı, aşağıdaki kuralların eşleşmesini engeller.
    var presetID: String?
}

enum ContextProfileEvaluator {
    /// Sıralı listedeki ilk etkin ve koşulu sağlanan kural.
    static func firstMatch(_ rules: [ContextProfileRule], state: ContextConditionState) -> ContextProfileRule? {
        rules.first { $0.isEnabled && $0.condition.isSatisfied(by: state) }
    }

    /// Etkin kuralların ihtiyaç duyduğu sinyaller.
    static func requiredSignals(_ rules: [ContextProfileRule]) -> ContextSignals {
        rules.filter(\.isEnabled).reduce(into: ContextSignals()) { $0.formUnion($1.condition.signal) }
    }
}

// MARK: - Kaynak

/// Koşul ölçümlerini veren enjekte edilebilir kaynak. Canlı gerçekleme bildirimlere abone olur;
/// testler sahte bir kaynak verir.
@MainActor
protocol ContextConditionSource: AnyObject {
    var state: ContextConditionState { get }
    var onChange: (() -> Void)? { get set }
    /// Yalnızca `signals` kapsamındaki bildirimleri dinler; önceki aboneliklerin yerini alır.
    func start(watching signals: ContextSignals)
    func stop()
}

// MARK: - Kalıcı veri

/// Kurallar, ana anahtar ve etkin profilin geri alma kaydı.
@MainActor
struct ContextProfileStore {
    static let enabledKey = "contextProfilesEnabled"
    static let rulesKey = "contextProfileRules"
    static let activeKey = "contextProfileActiveState"
    static let maximumRules = 20

    /// Etkin profilin geri alma kaydı. Çökme ya da yeniden başlatma sonrasında da temel görünüm geri gelir.
    struct ActiveState: Codable, Equatable {
        var ruleID: UUID
        var presetID: String
        /// Profil uygulanmadan önceki değerler; anahtar yoksa o anahtar kayıtlı değildi.
        var base: [String: PresetValue]
        /// Profilin yazdığı değerler. Kullanıcı sonradan değiştirdiyse geri alınırken dokunulmaz.
        var applied: [String: PresetValue]
    }

    let defaults: UserDefaults

    var isEnabled: Bool {
        get { defaults.object(forKey: Self.enabledKey) as? Bool ?? false }
        nonmutating set { defaults.set(newValue, forKey: Self.enabledKey) }
    }

    var rules: [ContextProfileRule] {
        get {
            guard let data = defaults.data(forKey: Self.rulesKey),
                  let boxes = try? JSONDecoder().decode([LossyRule].self, from: data) else { return [] }
            return boxes.compactMap(\.rule).prefix(Self.maximumRules).map { $0 }
        }
        nonmutating set {
            if newValue.isEmpty { defaults.removeObject(forKey: Self.rulesKey); return }
            if let data = try? JSONEncoder().encode(Array(newValue.prefix(Self.maximumRules))) {
                defaults.set(data, forKey: Self.rulesKey)
            }
        }
    }

    var activeState: ActiveState? {
        get { defaults.data(forKey: Self.activeKey).flatMap { try? JSONDecoder().decode(ActiveState.self, from: $0) } }
        nonmutating set {
            if let newValue, let data = try? JSONEncoder().encode(newValue) {
                defaults.set(data, forKey: Self.activeKey)
            } else {
                defaults.removeObject(forKey: Self.activeKey)
            }
        }
    }

    /// Tek bir bozuk kuralın tüm listeyi silmemesi için kayıpsız çözücü.
    private struct LossyRule: Decodable {
        let rule: ContextProfileRule?
        init(from decoder: Decoder) throws {
            rule = try? ContextProfileRule(from: decoder)
        }
    }
}

// MARK: - Motor

/// Koşullar değiştikçe uygun görünüm setini uygular, koşul bitince temel görünüme döner.
/// Yoklama yapmaz: kaynak yalnızca bildirimle haber verir ve değişiklikler kısa süre birleştirilir.
@MainActor
final class ContextProfileEngine {
    private let store: ContextProfileStore
    private let presets: AppearancePresetStore
    private let source: ContextConditionSource
    private let defaults: UserDefaults
    private let notify: Bool
    private let debounce: Duration
    private var pending: Task<Void, Never>?
    private(set) var isRunning = false
    /// Ayarlar ekranının "şu an etkin" satırı için.
    private(set) var activeRuleID: UUID?

    init(
        defaults: UserDefaults = AppPreferences.shared,
        source: ContextConditionSource,
        presets: AppearancePresetStore? = nil,
        notify: Bool = true,
        debounce: Duration = .milliseconds(250)
    ) {
        self.defaults = defaults
        self.store = ContextProfileStore(defaults: defaults)
        self.presets = presets ?? AppearancePresetStore(defaults: defaults)
        self.source = source
        self.notify = notify
        self.debounce = debounce
        source.onChange = { [weak self] in self?.scheduleReevaluation() }
    }

    /// Ayarlar ya da kurallar değişince çağrılır: izlenecek sinyaller yeniden belirlenir ve durum yeniden değerlendirilir.
    func configurationDidChange() {
        let signals = store.isEnabled ? ContextProfileEvaluator.requiredSignals(store.rules) : []
        if signals.isEmpty {
            source.stop()
            isRunning = false
        } else {
            source.start(watching: signals)
            isRunning = true
        }
        reevaluate()
    }

    func stop() {
        pending?.cancel()
        source.stop()
        isRunning = false
    }

    private func scheduleReevaluation() {
        pending?.cancel()
        pending = Task { [weak self, debounce] in
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled else { return }
            self?.reevaluate()
        }
    }

    /// Şu anki ölçüme göre doğru profili uygular; değişiklik yoksa hiçbir şey yazmaz.
    func reevaluate() {
        let match = store.isEnabled
            ? ContextProfileEvaluator.firstMatch(store.rules, state: source.state)
            : nil
        // "Değişiklik yok" kuralı ya da silinmiş set: profil uygulanmaz, temel görünüme dönülür.
        let desired: (rule: ContextProfileRule, preset: AppearancePreset)? = match.flatMap { rule in
            rule.presetID.flatMap(presets.preset(withID:)).map { (rule, $0) }
        }
        let active = store.activeState
        if let desired, active?.ruleID == desired.rule.id, active?.presetID == desired.preset.id { return }
        guard desired != nil || active != nil else { activeRuleID = nil; return }
        transition(from: active, to: desired.map { ($0.rule.id, $0.preset) })
    }

    private func transition(from active: ContextProfileStore.ActiveState?, to desired: (UUID, AppearancePreset)?) {
        var current = AppearanceValues.stored(AppearancePresetKeys.ordered, in: defaults)
        var writes: [String: PresetValue] = [:]
        var removals: Set<String> = []

        // 1) Eski profili geri al; kullanıcının sonradan değiştirdiği anahtarlara dokunma.
        if let active {
            for (key, applied) in active.applied where current[key] == applied {
                if let base = active.base[key] {
                    current[key] = base
                    writes[key] = base
                    removals.remove(key)
                } else {
                    current[key] = nil
                    writes[key] = nil
                    removals.insert(key)
                }
            }
        }

        // 2) Yeni profili uygula; geri dönüş için o anki değerleri sakla.
        var newState: ContextProfileStore.ActiveState?
        if let (ruleID, preset) = desired {
            let validated = AppearancePresetValidator.sanitize(preset.values.mapValues(\.anyValue)).values
            let base = validated.keys.reduce(into: [String: PresetValue]()) { result, key in
                if let value = current[key] { result[key] = value }
            }
            for (key, value) in validated {
                writes[key] = value
                removals.remove(key)
            }
            newState = .init(ruleID: ruleID, presetID: preset.id, base: base, applied: validated)
        }

        if !writes.isEmpty || !removals.isEmpty {
            AppearanceValues.write(writes, removing: removals, to: defaults, notify: notify)
        }
        store.activeState = newState
        activeRuleID = newState?.ruleID
    }
}
