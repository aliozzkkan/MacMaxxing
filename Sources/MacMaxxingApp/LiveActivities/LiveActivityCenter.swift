import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

/// Çentiğin solunda duran kimlik öğesi.
enum LiveActivityGlyph: Equatable {
    case symbol(String)
    case image(NSImage)

    static func == (lhs: LiveActivityGlyph, rhs: LiveActivityGlyph) -> Bool {
        switch (lhs, rhs) {
        case let (.symbol(a), .symbol(b)): return a == b
        case let (.image(a), .image(b)): return a === b
        default: return false
        }
    }
}

/// Çentiğin sağında duran durum öğesi.
enum LiveActivityTrailing: Equatable {
    case text(String)
    /// 0...1 arası halka; isteğe bağlı kısa etiketle.
    case ring(progress: Double, label: String?)
    /// Hedef tarihe geri sayım (ör. toplantı, zamanlayıcı).
    case countdown(to: Date)
    /// Çalan medya için animasyonlu dalga formu.
    case waveform(isPlaying: Bool)
    case symbol(String)
    /// İki satırlı kısa metin (ör. ajan adımı: araç adı + dosya adı).
    case twoLine(String, String?)
    /// Ajan adımı + oturumun değişen satır sayıları (+N −M).
    case agentStep(tool: String, target: String?, added: Int, removed: Int)
    /// Verilen andan beri geçen süre (ör. ekran kaydı); her saniye yenilenir.
    case elapsed(since: Date)
}

/// Panel kapalıyken çentiğin iki yanında gösterilen tek bir canlı olay.
struct LiveActivity: Identifiable, Equatable {
    let id: String
    let kind: LiveActivityKind
    /// Büyük değer önce gösterilir; aynı anda yalnızca en yüksek öncelikli aktivite görünür.
    var priority: Int
    var leading: LiveActivityGlyph
    var trailing: LiveActivityTrailing
    /// Vurgu rengi; `nil` ise uygulamanın vurgu rengi kullanılır.
    var tint: Color?
    /// Erişilebilirlik ve ipucu metni.
    var accessibilityLabel: String
    /// Bu tarihten sonra kendiliğinden kalkar (ör. "şarj takıldı" bildirimi).
    var expiresAt: Date?
    /// Üzerine gelince açılan karttaki satırlar (en yeni önce); boşsa kart açılmaz.
    var detailLines: [String] = []
    /// Ajan etkinliklerinde genişleyen kartın verisi; yalnızca sayılar, adlar ve dosya adları.
    var agentDetail: AgentCardDetail?
    /// Kulaklık bağlanma kartının verisi; doluysa kart hover beklemeden kendiliğinden açılır.
    var headphoneDetail: HeadphoneCardDetail?
    /// Doluysa hapa dokunmak adayı açmak yerine bunu çalıştırır (ör. kaydı durdur). Eşitliğe katılmaz.
    var tapAction: (@MainActor () -> Void)?

    static func == (lhs: LiveActivity, rhs: LiveActivity) -> Bool {
        lhs.id == rhs.id && lhs.kind == rhs.kind && lhs.priority == rhs.priority
            && lhs.leading == rhs.leading && lhs.trailing == rhs.trailing
            && lhs.tint == rhs.tint && lhs.accessibilityLabel == rhs.accessibilityLabel
            && lhs.expiresAt == rhs.expiresAt && lhs.detailLines == rhs.detailLines
            && lhs.agentDetail == rhs.agentDetail && lhs.headphoneDetail == rhs.headphoneDetail
    }
}

/// Çentiğin iki kulakçığında birlikte gösterilen aktiviteler: birincil sol, ikincil sağ.
struct LiveActivityPair: Equatable {
    var primary: LiveActivity
    var secondary: LiveActivity?
}

/// İki aktivite seçimi; saf mantık. Öncelik büyük olan sola gider. Eşit önceliklerde daha önce
/// gösterilenler (ve onların tarafları) korunur, sonra kimlik sırası belirler; böylece yerinde
/// güncelleme ya da eşitlik kulakçıkları yer değiştirtmez.
enum LiveActivityPairSelector {
    static func select(_ candidates: [LiveActivity], previous: [String] = [], sideBySide: Bool) -> LiveActivityPair? {
        func rank(_ id: String) -> Int { previous.firstIndex(of: id) ?? Int.max }
        let sorted = candidates.sorted { a, b in
            if a.priority != b.priority { return a.priority > b.priority }
            let (ra, rb) = (rank(a.id), rank(b.id))
            if ra != rb { return ra < rb }
            return a.id < b.id
        }
        guard let first = sorted.first else { return nil }
        guard sideBySide, sorted.count > 1 else { return LiveActivityPair(primary: first, secondary: nil) }
        return LiveActivityPair(primary: first, secondary: sorted[1])
    }
}

/// Canlı aktivitelerin tek kaynağı. Kaynaklar `post`/`end` çağırır; çentik sunumu
/// `visible` değerini izler. Ayarlarda kapalı olan türler hiç yayımlanmaz.
@MainActor
final class LiveActivityCenter: ObservableObject {
    static let shared = LiveActivityCenter()

    @Published private(set) var activities: [String: LiveActivity] = [:]
    /// Ayarlar uygulanana kadar hiçbir aktivite gösterilmez.
    private var preferences = NotchExtrasPreferences(liveActivitiesEnabled: false)
    private var expiryTask: Task<Void, Never>?
    private let sideBySide: LiveActivitySideBySidePreferences
    private var lastSideBySide: Bool
    private var lastPairIDs: [String] = []
    private var defaultsObserver: AnyCancellable?

    init(sideBySide: LiveActivitySideBySidePreferences = .shared) {
        self.sideBySide = sideBySide
        lastSideBySide = sideBySide.isEnabled
        defaultsObserver = NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self, self.sideBySide.isEnabled != self.lastSideBySide else { return }
                    self.lastSideBySide = self.sideBySide.isEnabled
                    self.objectWillChange.send()
                }
            }
    }

    private var candidates: [LiveActivity] {
        let now = Date()
        return activities.values
            .filter { preferences.isActive($0.kind) && ($0.expiresAt.map { $0 > now } ?? true) }
    }

    /// Gösterilecek aktivite: süresi dolmamış, türü açık, en yüksek öncelikli olan.
    var visible: LiveActivity? {
        candidates.max { $0.priority == $1.priority ? $0.id > $1.id : $0.priority < $1.priority }
    }

    /// Sol (birincil) ve sağ (ikincil) aktivite; yan yana kapalıysa ikincil `nil`. Salt okunur.
    var visiblePair: LiveActivityPair? {
        let enabled = sideBySide.isEnabled
        return LiveActivityPairSelector.select(candidates, previous: enabled ? lastPairIDs : [], sideBySide: enabled)
    }

    /// `visiblePair` değerini hesaplar ve tarafları bir sonraki seçim için hatırlar.
    func commitPair() -> LiveActivityPair? {
        let pair = visiblePair
        lastPairIDs = pair.map { [$0.primary.id] + ($0.secondary.map { [$0.id] } ?? []) } ?? []
        return pair
    }

    func update(preferences: NotchExtrasPreferences) {
        guard self.preferences != preferences else { return }
        self.preferences = preferences
        objectWillChange.send()
    }

    func isActive(_ kind: LiveActivityKind) -> Bool {
        preferences.isActive(kind)
    }

    func post(_ activity: LiveActivity) {
        guard activities[activity.id] != activity else { return }
        activities[activity.id] = activity
        scheduleExpiry()
    }

    func end(id: String) {
        guard activities.removeValue(forKey: id) != nil else { return }
        scheduleExpiry()
    }

    func endAll(kind: LiveActivityKind) {
        let ids = activities.values.filter { $0.kind == kind }.map(\.id)
        guard !ids.isEmpty else { return }
        ids.forEach { activities.removeValue(forKey: $0) }
        scheduleExpiry()
    }

    /// Kimliği verilen önekle başlayan, belirli türdeki aktiviteleri bitirir.
    func endAll(kind: LiveActivityKind, idPrefix: String) {
        let ids = activities.values.filter { $0.kind == kind && $0.id.hasPrefix(idPrefix) }.map(\.id)
        guard !ids.isEmpty else { return }
        ids.forEach { activities.removeValue(forKey: $0) }
        scheduleExpiry()
    }

    /// En yakın bitiş zamanında süresi dolanları temizler.
    private func scheduleExpiry() {
        expiryTask?.cancel()
        guard let next = activities.values.compactMap(\.expiresAt).min() else { return }
        expiryTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(0, next.timeIntervalSinceNow) + 0.05))
            guard !Task.isCancelled, let self else { return }
            let now = Date()
            self.activities = self.activities.filter { $0.value.expiresAt.map { $0 > now } ?? true }
            self.scheduleExpiry()
        }
    }
}
