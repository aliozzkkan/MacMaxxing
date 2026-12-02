import Foundation
import MacMaxxingNetworkGuardShared
import os
import Security

/// The object exported over XPC to the MacMaxxing app.
final class GuardXPCService: NSObject, NetworkGuardXPC, @unchecked Sendable { // Stateless; delegates to the thread-safe rule store.
    func updateRules(_ data: Data, reply: @escaping @Sendable (Bool) -> Void) {
        guard let rules = try? NetworkGuardRules.decode(data) else { reply(false); return }
        GuardRuleStore.shared.replace(with: rules)
        reply(true)
    }

    func currentRules(reply: @escaping @Sendable (Data) -> Void) {
        reply((try? GuardRuleStore.shared.current.encoded()) ?? Data())
    }

    func status(reply: @escaping @Sendable (Data) -> Void) {
        reply((try? JSONEncoder().encode(GuardRuleStore.shared.status())) ?? Data())
    }
}

/// Accepts only the MacMaxxing app signed by the same team as this extension.
final class GuardXPCListenerDelegate: NSObject, NSXPCListenerDelegate, @unchecked Sendable { // Immutable after init; XPC objects are not Sendable-annotated.
    private let service = GuardXPCService()

    func listener(_ listener: NSXPCListener, shouldAcceptNewConnection newConnection: NSXPCConnection) -> Bool {
        // Without a team id (ad-hoc build) an identifier-only requirement would let any local
        // binary with that identifier in; release builds refuse instead.
        guard let requirement = Self.clientRequirement() else { return false }
        newConnection.setCodeSigningRequirement(requirement)
        newConnection.exportedInterface = NSXPCInterface(with: NetworkGuardXPC.self)
        newConnection.exportedObject = service
        newConnection.resume()
        return true
    }

    static func clientRequirement() -> String? {
        if let requirement = CodeSignature.hostRequirement(bundleIdentifier: GuardRuleStore.hostBundleIdentifier, team: ownTeamIdentifier()) {
            return requirement
        }
        #if DEBUG
        return "identifier \"\(GuardRuleStore.hostBundleIdentifier)\""
        #else
        return nil
        #endif
    }

    /// The team id this process is signed with; nil for an unsigned or ad-hoc development build.
    static func ownTeamIdentifier() -> String? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }
}

enum GuardXPCServer {
    /// The listener and its delegate live for the whole process; the lock makes `start()` idempotent from any thread.
    private static let started = OSAllocatedUnfairLock<(listener: NSXPCListener, delegate: GuardXPCListenerDelegate)?>(
        uncheckedState: nil)

    /// Starts the Mach service once; does nothing when the Info.plist names none.
    static func start() {
        guard let name = NetworkGuardIdentifiers.machServiceName(in: Bundle.main.infoDictionary) else { return }
        started.withLockUnchecked { state in
            guard state == nil else { return }
            let delegate = GuardXPCListenerDelegate()
            let listener = NSXPCListener(machServiceName: name)
            listener.delegate = delegate
            listener.resume()
            state = (listener, delegate)
        }
    }
}
