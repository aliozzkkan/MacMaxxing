import AppKit
import Foundation

/// Pano izleyen tüm tüketiciler (pano geçmişi yeteneği, canlı etkinlik kaynağı) için tek bir
/// zamanlayıcı. Tek uyanma, %50 tolerans; ekran/oturum uykudayken durur, uyanınca hemen bir tur atar.
@MainActor
final class SharedPasteboardTicker {
    static let shared = SharedPasteboardTicker()
    static let interval: TimeInterval = 1
    /// Uzun süre pano değişmezse aralık bu değere uzar.
    static let idleInterval: TimeInterval = 2
    static let idleAfter: TimeInterval = 600

    private let pasteboard: NSPasteboard
    private let gate: SystemActivityGate
    private var timer: Timer?
    private var handlers: [UUID: @MainActor () -> Void] = [:]
    private var lastChangeCount: Int
    private var lastChangeAt = Date()
    private var currentInterval: TimeInterval = SharedPasteboardTicker.interval
    private var gateObservation: SystemActivityGate.Observation?

    init(pasteboard: NSPasteboard = .general, gate: SystemActivityGate = .shared) {
        self.pasteboard = pasteboard
        self.gate = gate
        lastChangeCount = pasteboard.changeCount
    }

    var isRunning: Bool { timer != nil }
    var subscriberCount: Int { handlers.count }

    final class Subscription {
        private var cancelAction: (@MainActor () -> Void)?
        fileprivate init(cancel: @escaping @MainActor () -> Void) { cancelAction = cancel }
        @MainActor func cancel() { cancelAction?(); cancelAction = nil }
    }

    /// `handler` her turda çağrılır (değişiklik olsun olmasın); ağır işi çağıran `changeCount` ile
    /// süzmelidir. İlk abonelikte zamanlayıcı başlar, sonuncu bırakılınca durur.
    func subscribe(_ handler: @escaping @MainActor () -> Void) -> Subscription {
        let id = UUID()
        handlers[id] = handler
        if handlers.count == 1 { startTimer() }
        return Subscription { [weak self] in self?.unsubscribe(id) }
    }

    private func unsubscribe(_ id: UUID) {
        handlers.removeValue(forKey: id)
        if handlers.isEmpty { stopTimer() }
    }

    private func startTimer() {
        lastChangeCount = pasteboard.changeCount
        lastChangeAt = Date()
        currentInterval = Self.interval
        gateObservation = gate.addObserver { [weak self] active in
            Task { @MainActor in self?.activityChanged(active: active) }
        }
        if gate.isActive { scheduleTimer() }
    }

    private func stopTimer() {
        timer?.invalidate()
        timer = nil
        gateObservation?.cancel()
        gateObservation = nil
    }

    private func scheduleTimer() {
        timer?.invalidate()
        let timer = Timer(timeInterval: currentInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.tick() }
        }
        timer.tolerance = currentInterval / 2
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer
    }

    private func activityChanged(active: Bool) {
        guard !handlers.isEmpty else { return }
        if active {
            scheduleTimer()
            tick()
        } else {
            timer?.invalidate()
            timer = nil
        }
    }

    func tick(now: Date = Date()) {
        let count = pasteboard.changeCount
        if count != lastChangeCount {
            lastChangeCount = count
            lastChangeAt = now
            if currentInterval != Self.interval {
                currentInterval = Self.interval
                scheduleTimer()
            }
        } else if currentInterval == Self.interval,
                  now.timeIntervalSince(lastChangeAt) >= Self.idleAfter {
            currentInterval = Self.idleInterval
            scheduleTimer()
        }
        for handler in Array(handlers.values) { handler() }
    }
}
