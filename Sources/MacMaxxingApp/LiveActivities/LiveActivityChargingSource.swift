import Foundation
import IOKit.ps
import MacMaxxingCore
import SwiftUI

/// Şarj takıldı/çıktı ve düşük pil uyarısı. `IOPSNotificationCreateRunLoopSource` ile olay
/// güdümlüdür; yoklama yoktur.
@MainActor
final class LiveActivityChargingSource: LiveActivitySource {
    static let activityID = "charging.transient"
    static let lowBatteryID = "charging.low"
    static let transientDuration: TimeInterval = 4
    static let lowBatteryDuration: TimeInterval = 6
    static let lowBatteryThreshold = 20

    struct PowerState: Equatable {
        var percent: Int
        var onAC: Bool
    }

    enum Event: Equatable {
        case pluggedIn
        case unplugged
        case lowBattery
    }

    /// Önceki ve yeni duruma göre hangi olay doğar; saf, test edilebilir.
    static func event(previous: PowerState?, current: PowerState, lowWarned: Bool) -> (event: Event?, lowWarned: Bool) {
        var warned = lowWarned
        if current.onAC || current.percent > lowBatteryThreshold { warned = false }
        guard let previous else {
            // Açılışta mevcut durum bildirim sayılmaz; yine de zaten düşükse bir kez uyar.
            if !current.onAC, current.percent <= lowBatteryThreshold, !warned { return (.lowBattery, true) }
            return (nil, warned)
        }
        if !previous.onAC, current.onAC { return (.pluggedIn, warned) }
        if previous.onAC, !current.onAC { return (.unplugged, warned) }
        if !current.onAC, current.percent <= lowBatteryThreshold, !warned { return (.lowBattery, true) }
        return (nil, warned)
    }

    static func activity(for event: Event, state: PowerState, now: Date) -> LiveActivity {
        switch event {
        case .pluggedIn:
            return LiveActivity(
                id: activityID, kind: .charging, priority: 50,
                leading: .symbol("bolt.fill"), trailing: .text("%\(state.percent)"), tint: .green,
                accessibilityLabel: L10n.tr("Şarj takıldı, pil yüzde \(state.percent)"),
                expiresAt: now.addingTimeInterval(transientDuration)
            )
        case .unplugged:
            return LiveActivity(
                id: activityID, kind: .charging, priority: 50,
                leading: .symbol("powerplug.fill"), trailing: .text("%\(state.percent)"), tint: .white,
                accessibilityLabel: L10n.tr("Şarj çıkarıldı, pil yüzde \(state.percent)"),
                expiresAt: now.addingTimeInterval(transientDuration)
            )
        case .lowBattery:
            return LiveActivity(
                id: lowBatteryID, kind: .charging, priority: 50,
                leading: .symbol("battery.25percent"), trailing: .text("%\(state.percent)"), tint: .orange,
                accessibilityLabel: L10n.tr("Pil az, yüzde \(state.percent)"),
                expiresAt: now.addingTimeInterval(lowBatteryDuration)
            )
        }
    }

    private let center: LiveActivityCenter
    private let readState: () -> PowerState?
    private var runLoopSource: CFRunLoopSource?
    private var previous: PowerState?
    private var lowWarned = false

    init(center: LiveActivityCenter, readState: @escaping () -> PowerState? = LiveActivityChargingSource.readSystemState) {
        self.center = center
        self.readState = readState
    }

    func start() {
        guard runLoopSource == nil else { return }
        previous = nil
        lowWarned = false
        // İlk okuma temel durumu belirler.
        handleChange()
        let context = Unmanaged.passUnretained(self).toOpaque()
        guard let source = IOPSNotificationCreateRunLoopSource({ context in
            guard let context else { return }
            let owner = Unmanaged<LiveActivityChargingSource>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { owner.handleChange() }
        }, context)?.takeRetainedValue() else { return }
        runLoopSource = source
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
    }

    func stop() {
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .defaultMode)
            CFRunLoopSourceInvalidate(runLoopSource)
        }
        runLoopSource = nil
        previous = nil
        center.end(id: Self.activityID)
        center.end(id: Self.lowBatteryID)
    }

    func handleChange(now: Date = Date()) {
        guard let current = readState() else { return }
        let result = Self.event(previous: previous, current: current, lowWarned: lowWarned)
        lowWarned = result.lowWarned
        previous = current
        if current.onAC { center.end(id: Self.lowBatteryID) }
        guard let event = result.event else { return }
        center.post(Self.activity(for: event, state: current, now: now))
    }

    nonisolated static func readSystemState() -> PowerState? {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return nil }
        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  (description[kIOPSTypeKey] as? String) == kIOPSInternalBatteryType,
                  let current = description[kIOPSCurrentCapacityKey] as? Int,
                  let maximum = description[kIOPSMaxCapacityKey] as? Int, maximum > 0 else { continue }
            let onAC = (description[kIOPSPowerSourceStateKey] as? String) == kIOPSACPowerValue
            return PowerState(percent: min(100, max(0, Int((Double(current) / Double(maximum) * 100).rounded()))), onAC: onAC)
        }
        return nil
    }
}
