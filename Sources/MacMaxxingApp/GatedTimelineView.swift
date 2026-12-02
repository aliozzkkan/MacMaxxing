import Combine
import SwiftUI

/// `SystemActivityGate` durumunu SwiftUI'ye taşır (ekran uykusu / oturum devre dışı).
@MainActor
final class SystemActivityObservable: ObservableObject {
    static let shared = SystemActivityObservable()
    @Published private(set) var isActive: Bool
    private var observation: SystemActivityGate.Observation?

    init(gate: SystemActivityGate = .shared) {
        isActive = gate.isActive
        observation = gate.addObserver { [weak self] active in
            Task { @MainActor in self?.isActive = active }
        }
    }
}

/// Belirli aralıkla tikleyen, ama `isPaused` iken (ya da `end` geçildiğinde) duran zaman çizelgesi.
/// Duraklatılmış çizelge yalnızca başlangıç anını üretir: görünüm bir kez çizilir, sonra bekler.
struct PausablePeriodicSchedule: TimelineSchedule {
    var interval: TimeInterval
    var isPaused = false
    var end: Date?

    func entries(from startDate: Date, mode: TimelineScheduleMode) -> Entries {
        Entries(start: startDate, interval: interval, isPaused: isPaused, end: end)
    }

    struct Entries: Sequence, IteratorProtocol {
        let start: Date
        let interval: TimeInterval
        let isPaused: Bool
        let end: Date?
        private var index = 0

        init(start: Date, interval: TimeInterval, isPaused: Bool, end: Date?) {
            self.start = start
            self.interval = Swift.max(interval, 0.05)
            self.isPaused = isPaused
            self.end = end
        }

        mutating func next() -> Date? {
            defer { index += 1 }
            if index == 0 { return start }
            if isPaused { return nil }
            let date = start.addingTimeInterval(Double(index) * interval)
            if let end, date > end.addingTimeInterval(interval) { return nil }
            return date
        }
    }
}

/// `TimelineView(.periodic)` yerine kullanılır: ekran/oturum uykudayken, `paused` iken ya da
/// `until` geçildiğinde tiklemez; böylece saat etiketi görünmüyor/çalışmıyorken CPU harcanmaz.
struct GatedTimelineView<Content: View>: View {
    let interval: TimeInterval
    var paused = false
    var until: Date?
    @ViewBuilder let content: (Date) -> Content
    @ObservedObject private var activity = SystemActivityObservable.shared

    var body: some View {
        TimelineView(PausablePeriodicSchedule(
            interval: interval,
            isPaused: paused || !activity.isActive,
            end: until
        )) { context in
            content(context.date)
        }
    }
}
