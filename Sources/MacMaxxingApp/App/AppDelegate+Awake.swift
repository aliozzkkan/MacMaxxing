import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

extension AppDelegate {
    func startAwakeControl(duration: AwakeDurationOption, isUpdate: Bool = false) {
        awakeAutomationState.manualStart()
        let preferences = awakePreferences
        let allowDisplaySleep = preferences.boolean(
            AwakeWidgetPreferences.allowsDisplaySleepKey,
            default: AwakeWidgetPreferences.defaultAllowsDisplaySleep
        )
        let keepAwakeWithLidClosed = preferences.boolean(
            AwakeWidgetPreferences.keepsAwakeWithLidClosedKey,
            default: AwakeWidgetPreferences.defaultKeepsAwakeWithLidClosed
        )
        let activation = awakeControlService.activate(
            allowDisplaySleep: allowDisplaySleep,
            keepAwakeWithLidClosed: keepAwakeWithLidClosed
        )
        guard activation.isActive else {
            logStore.record("Uyanık tutma başlatılamadı")
            sendAwakeNotification(
                title: L10n.tr("Uyanık Tut başlatılamadı"),
                body: L10n.tr("macOS güç kontrolü etkinleştirilemedi.")
            )
            render()
            return
        }

        let now = Date()
        awakeSelectedDuration = duration
        awakeLidClosedModeEnabled = activation.lidClosedModeEnabled
        awakeMode = duration == .indefinite ? .indefinite : .timed
        awakeEndsAt = resolvedEndDate(for: duration, now: now)
        scheduleAwakeExpiration()
        configureAwakeRenderTimer()
        logStore.record(isUpdate ? "Uyanık tutma güncellendi: \(duration.title)" : "Uyanık tutma başladı: \(duration.title)")
        sendAwakeNotification(
            title: isUpdate ? L10n.tr("Uyanık Tut güncellendi") : L10n.tr("Uyanık Tut başladı"),
            body: awakeSessionNotificationBody
        )
        if keepAwakeWithLidClosed, !activation.lidClosedModeEnabled {
            logStore.record("Kapak kapalı modu kullanılamıyor; normal uyanık tutma devam ediyor")
            sendAwakeNotification(
                title: L10n.tr("Kapak modu kullanılamıyor"),
                body: L10n.tr("Mac normal şekilde uyanık tutuluyor; kapak kapatılırsa uyuyabilir.")
            )
        }
        liveActivitySources.awakeChanged(isActive: true, endsAt: awakeEndsAt)
        AwakeStatusStore.shared.update(isActive: true, endsAt: awakeEndsAt)
        render()
        systemAwakeCapability?.notifyChanged()
    }

    enum AwakeStopReason {
        case manual
        case expired
        case lowBattery(percent: Int)
        case configurationFailed
    }

    func stopAwakeControl(reason: AwakeStopReason) {
        awakeAutomationState.stopped()
        awakeControlService.deactivate()
        awakeMode = .off
        awakeEndsAt = nil
        liveActivitySources.awakeChanged(isActive: false, endsAt: nil)
        AwakeStatusStore.shared.update(isActive: false, endsAt: nil)
        awakeLidClosedModeEnabled = false
        awakeExpirationTask?.cancel()
        awakeExpirationTask = nil
        awakeRenderTimer?.invalidate()
        awakeRenderTimer = nil
        switch reason {
        case .manual:
            logStore.record("Uyanık tutma kapatıldı")
        case .expired:
            logStore.record("Uyanık tutma süresi doldu")
            sendAwakeNotification(title: L10n.tr("Uyanık Tut sona erdi"), body: L10n.tr("Seçilen süre doldu."))
        case .lowBattery(let percent):
            logStore.record("Uyanık tutma düşük pil nedeniyle kapatıldı: %\(percent)")
            sendAwakeNotification(
                title: L10n.tr("Uyanık Tut pilinizi korudu"),
                body: L10n.tr("Pil %\(percent) seviyesine düştüğü için oturum kapatıldı.")
            )
        case .configurationFailed:
            logStore.record("Uyanık tutma yeni ayarlarla sürdürülemedi")
            sendAwakeNotification(
                title: L10n.tr("Uyanık Tut durduruldu"),
                body: L10n.tr("Yeni güç ayarları uygulanamadı.")
            )
        }
        render()
        systemAwakeCapability?.notifyChanged()
    }

    func scheduleAwakeExpiration() {
        awakeExpirationTask?.cancel()
        awakeExpirationTask = nil

        guard let awakeEndsAt else {
            return
        }
        let seconds = max(1, Int(ceil(awakeEndsAt.timeIntervalSinceNow)))

        awakeExpirationTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(seconds))
            guard !Task.isCancelled else {
                return
            }

            await MainActor.run {
                self?.stopAwakeControl(reason: .expired)
            }
        }
    }

    func configureAwakeRenderTimer() {
        awakeRenderTimer?.invalidate()
        guard awakeMode == .timed else {
            awakeRenderTimer = nil
            return
        }

        awakeRenderTimer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.handleAwakeTick()
            }
        }
        awakeRenderTimer?.tolerance = 0.1
    }

    func handleAwakeTick() {
        if let awakeEndsAt, Date() >= awakeEndsAt {
            stopAwakeControl(reason: .expired)
        } else {
            render()
        }
    }

    func configureAwakeAutomation() {
        awakeAutomationTimer?.invalidate()
        awakeAutomationTimer = nil
        let p = awakePreferences
        let enabled = (
            p.boolean(ProductivityPreferences.awakePower, default: false)
            || p.boolean(ProductivityPreferences.awakeDisplay, default: false)
            || !ProductivityPreferences.appIDs(p.text(ProductivityPreferences.awakeApps, default: "")).isEmpty)
        guard enabled else {
            if awakeAutomationState.evaluate(matches: false, sessionActive: awakeMode != .off, safeToStart: true) == .stop {
                stopAwakeControl(reason: .manual)
            }
            _ = awakeAutomationState.evaluate(matches: false, sessionActive: awakeMode != .off, safeToStart: true)
            return
        }
        awakeAutomationTimer = Timer.scheduledTimer(withTimeInterval: 5, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.evaluateAwakeAutomation() }
        }
        awakeAutomationTimer?.tolerance = 1
        evaluateAwakeAutomation()
    }

    func evaluateAwakeAutomation() {
        let preferences = awakePreferences
        let enabled = true
        let hasRules = preferences.boolean(ProductivityPreferences.awakePower, default: false)
            || preferences.boolean(ProductivityPreferences.awakeDisplay, default: false)
            || !ProductivityPreferences.appIDs(preferences.text(ProductivityPreferences.awakeApps, default: "")).isEmpty
        let powerInfo = IOPSCopyPowerSourcesInfo()?.takeRetainedValue()
        let source = powerInfo.flatMap { IOPSGetProvidingPowerSourceType($0)?.takeUnretainedValue() as String? }
        let onPower = source == kIOPSACPowerValue
        let external = NSScreen.screens.contains {
            guard let id = $0.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? UInt32 else { return false }
            return CGDisplayIsBuiltin(id) == 0
        }
        let apps = Set(NSWorkspace.shared.runningApplications.compactMap(\.bundleIdentifier))
        let matches = ProductivityPreferences.matchesAwake(preferences, onPower: onPower, externalDisplay: external, runningApps: apps)
        var batteryPercent = currentMetrics?.batteryPercent
        if let powerInfo, let sources = IOPSCopyPowerSourcesList(powerInfo)?.takeRetainedValue() as? [CFTypeRef] {
            for source in sources {
                if let values = IOPSGetPowerSourceDescription(powerInfo, source)?.takeUnretainedValue() as? [String: Any],
                   let current = values[kIOPSCurrentCapacityKey] as? Int,
                   let maximum = values[kIOPSMaxCapacityKey] as? Int, maximum > 0 {
                    batteryPercent = current * 100 / maximum
                }
            }
        }
        let protected = preferences.boolean(AwakeWidgetPreferences.lowBatteryProtectionKey, default: true)
            && !onPower && (batteryPercent ?? 100) <= preferences.integer(AwakeWidgetPreferences.lowBatteryThresholdKey, default: 20)
        switch awakeAutomationState.evaluate(matches: enabled && hasRules && matches, sessionActive: awakeMode != .off, safeToStart: !protected) {
        case .none: break
        case .stop:
            stopAwakeControl(reason: .manual)
            // Ending a condition permits the next matching condition to activate again.
            _ = awakeAutomationState.evaluate(matches: false, sessionActive: false, safeToStart: true)
        case .start:
            startAwakeControl(duration: .indefinite)
            awakeAutomationState.startedAutomatically(success: awakeMode != .off)
        }
    }

    var awakePreferences: WidgetPreferences {
        // Keep Awake options and rules live in the `system.awake` capability config (they outlive the widget).
        AwakeOptions(config: capabilityConfigStore.config(for: SystemAwakeCapability.name)).preferences
    }

    /// Session state for `system.awake` (`mode` "automatic" while a rule owns the session).
    var awakeSessionStatus: AwakeSessionStatus {
        guard awakeMode != .off else { return .inactive }
        let remaining: Int? = awakeMode == .timed ? awakeEndsAt.map { max(1, Int(ceil($0.timeIntervalSinceNow))) } : nil
        return AwakeSessionStatus(
            isActive: true,
            mode: awakeAutomationState.ownsSession ? "automatic" : (awakeMode == .timed ? "timed" : "indefinite"),
            remainingSeconds: remaining,
            endsAt: awakeMode == .timed ? awakeEndsAt : nil
        )
    }

    func activateAwakeSession(minutes: Int?, indefinite: Bool) {
        let wasActive = awakeMode != .off
        startAwakeControl(duration: indefinite ? .indefinite : .custom(minutes: minutes ?? 15), isUpdate: wasActive)
    }

    func awakeOptionsChanged() {
        if awakeMode != .off { reconfigureActiveAwakeControl() }
        configureAwakeAutomation()
        systemAwakeCapability?.notifyChanged()
    }

    var awakeSessionNotificationBody: String {
        if let awakeEndsAt {
            return L10n.tr("Mac \(AwakeDurationOption.until(awakeEndsAt).title) uyanık tutulacak.")
        }
        return L10n.tr("Mac siz kapatana kadar uyanık tutulacak.")
    }

    func resolvedEndDate(for duration: AwakeDurationOption, now: Date) -> Date? {
        switch duration {
        case .indefinite:
            return nil
        case .until(let requestedDate):
            if requestedDate > now {
                return requestedDate
            }
            return Calendar.current.date(byAdding: .day, value: 1, to: requestedDate)
        default:
            return duration.seconds(from: now).map { now.addingTimeInterval(TimeInterval($0)) }
        }
    }

    func extendAwakeControl(by minutes: Int) {
        let seconds = max(1, minutes) * 60
        guard awakeMode != .indefinite else {
            return
        }
        guard awakeMode == .timed, let currentEnd = awakeEndsAt else {
            startAwakeControl(duration: .custom(minutes: minutes))
            return
        }

        let newEnd = currentEnd.addingTimeInterval(TimeInterval(seconds))
        awakeEndsAt = newEnd
        awakeSelectedDuration = .until(newEnd)
        AwakeStatusStore.shared.update(isActive: true, endsAt: newEnd)
        scheduleAwakeExpiration()
        configureAwakeRenderTimer()
        logStore.record("Uyanık tutma süresine \(minutes) dk eklendi")
        sendAwakeNotification(
            title: L10n.tr("Uyanık Tut uzatıldı"),
            body: L10n.tr("Oturuma \(count: minutes) dakika eklendi. Yeni bitiş: \(AwakeDurationOption.until(newEnd).title).")
        )
        render()
        systemAwakeCapability?.notifyChanged()
    }

    func reconfigureActiveAwakeControl() {
        let preferences = awakePreferences
        let keepAwakeWithLidClosed = preferences.boolean(
            AwakeWidgetPreferences.keepsAwakeWithLidClosedKey,
            default: AwakeWidgetPreferences.defaultKeepsAwakeWithLidClosed
        )
        let result = awakeControlService.activate(
            allowDisplaySleep: preferences.boolean(
                AwakeWidgetPreferences.allowsDisplaySleepKey,
                default: AwakeWidgetPreferences.defaultAllowsDisplaySleep
            ),
            keepAwakeWithLidClosed: keepAwakeWithLidClosed
        )
        guard result.isActive else {
            stopAwakeControl(reason: .configurationFailed)
            return
        }
        awakeLidClosedModeEnabled = result.lidClosedModeEnabled
        if keepAwakeWithLidClosed, !result.lidClosedModeEnabled {
            logStore.record("Kapak kapalı modu kullanılamıyor; normal uyanık tutma devam ediyor")
        }
    }

    func checkAwakeBatteryProtection(using metrics: PowerMetrics?) {
        guard awakeMode != .off,
              let metrics,
              !metrics.isConnected,
              let percent = metrics.batteryPercent else {
            return
        }
        let preferences = awakePreferences
        guard preferences.boolean(
            AwakeWidgetPreferences.lowBatteryProtectionKey,
            default: AwakeWidgetPreferences.defaultLowBatteryProtection
        ) else {
            return
        }
        let threshold = preferences.integer(
            AwakeWidgetPreferences.lowBatteryThresholdKey,
            default: AwakeWidgetPreferences.defaultLowBatteryThreshold
        )
        if percent <= threshold {
            stopAwakeControl(reason: .lowBattery(percent: percent))
        }
    }

    func sendAwakeNotification(title: String, body: String) {
        guard awakePreferences.boolean(
            AwakeWidgetPreferences.notificationsEnabledKey,
            default: AwakeWidgetPreferences.defaultNotificationsEnabled
        ) else {
            return
        }
        awakeNotificationService.send(title: title, body: body)
    }
}
