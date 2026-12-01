import Foundation
import IOKit
import IOKit.pwr_mgt

final class AwakeControlService {
    struct ActivationResult {
        let isActive: Bool
        let lidClosedModeEnabled: Bool
    }

    /// Clamshell sleep is kernel-wide state that outlives this process, unlike power assertions.
    /// The marker survives a crash or force quit so the next launch can restore lid sleep.
    static let clamshellSleepDisabledMarkerKey = "awakeControl.clamshellSleepDisabledByApp"

    private var assertionIDs: [IOPMAssertionID] = []
    private var clamshellSleepDisabled = false

    private let defaults: UserDefaults
    private let clamshellSleepController: (Bool) -> Bool

    private static let rootDomainServiceName = "IOPMrootDomain"
    private static let setClamshellSleepStateSelector: UInt32 = 12

    init(
        defaults: UserDefaults = .standard,
        clamshellSleepController: @escaping (Bool) -> Bool = AwakeControlService.setSystemClamshellSleepDisabled
    ) {
        self.defaults = defaults
        self.clamshellSleepController = clamshellSleepController
    }

    var isActive: Bool {
        !assertionIDs.isEmpty || clamshellSleepDisabled
    }

    deinit {
        deactivate()
    }

    /// Re-enables lid sleep left disabled by a session that ended without `deactivate()`.
    /// Returns true when a leftover state was found and restored.
    @discardableResult
    func restoreClamshellSleepIfLeftDisabled() -> Bool {
        guard !clamshellSleepDisabled, isClamshellMarkerSet else {
            return false
        }
        guard clamshellSleepController(false) else {
            return false
        }
        setClamshellMarker(false)
        return true
    }

    @discardableResult
    func activate(
        allowDisplaySleep: Bool,
        keepAwakeWithLidClosed: Bool,
        reason: String = "MacMaxxing Uyanik Tut"
    ) -> ActivationResult {
        if isActive {
            deactivate()
        }

        var assertionTypes: [(String, Bool)] = [
            (kIOPMAssertionTypePreventUserIdleSystemSleep, true)
        ]
        if !allowDisplaySleep {
            assertionTypes.append((kIOPMAssertionTypePreventUserIdleDisplaySleep, false))
        }
        var systemSleepAssertionCreated = false

        for (assertionType, preventsSystemSleep) in assertionTypes {
            var newAssertionID = IOPMAssertionID(0)
            let result = IOPMAssertionCreateWithName(
                assertionType as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason as CFString,
                &newAssertionID
            )

            if result == kIOReturnSuccess {
                assertionIDs.append(newAssertionID)
                if preventsSystemSleep {
                    systemSleepAssertionCreated = true
                }
            }
        }

        if keepAwakeWithLidClosed {
            // Mark before the change so a crash in between still leaves a recoverable trail.
            setClamshellMarker(true)
            clamshellSleepDisabled = clamshellSleepController(true)
            if !clamshellSleepDisabled {
                setClamshellMarker(false)
            }
        }
        guard systemSleepAssertionCreated else {
            deactivate()
            return ActivationResult(isActive: false, lidClosedModeEnabled: false)
        }

        return ActivationResult(
            isActive: isActive,
            lidClosedModeEnabled: keepAwakeWithLidClosed && clamshellSleepDisabled
        )
    }

    func deactivate() {
        guard isActive else {
            return
        }

        if clamshellSleepDisabled {
            // Keep the marker when the restore fails so the next launch retries it.
            if clamshellSleepController(false) {
                setClamshellMarker(false)
            }
            clamshellSleepDisabled = false
        }

        for assertionID in assertionIDs {
            IOPMAssertionRelease(assertionID)
        }
        assertionIDs = []
    }

    private var isClamshellMarkerSet: Bool {
        defaults.object(forKey: Self.clamshellSleepDisabledMarkerKey) as? Bool == true
    }

    private func setClamshellMarker(_ isSet: Bool) {
        defaults.set(isSet, forKey: Self.clamshellSleepDisabledMarkerKey)
    }

    private static func setSystemClamshellSleepDisabled(_ disabled: Bool) -> Bool {
        guard let matching = IOServiceMatching(rootDomainServiceName) else {
            return false
        }

        let service = IOServiceGetMatchingService(kIOMainPortDefault, matching)
        guard service != IO_OBJECT_NULL else {
            return false
        }
        defer { IOObjectRelease(service) }

        var connection = io_connect_t()
        let openResult = IOServiceOpen(service, mach_task_self_, 0, &connection)
        guard openResult == kIOReturnSuccess else {
            return false
        }
        defer { IOServiceClose(connection) }

        let input: [UInt64] = [disabled ? 1 : 0]
        var outputCount: UInt32 = 0
        let result = input.withUnsafeBufferPointer { buffer in
            IOConnectCallScalarMethod(
                connection,
                setClamshellSleepStateSelector,
                buffer.baseAddress,
                UInt32(buffer.count),
                nil,
                &outputCount
            )
        }

        return result == kIOReturnSuccess
    }
}
