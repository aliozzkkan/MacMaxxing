import Foundation

/// Names the host and the extension share. The Mach service name carries the team id prefix, so
/// neither side hard-codes it: the extension reads it from its own Info.plist and the host from the
/// embedded extension's Info.plist.
public enum NetworkGuardIdentifiers {
    public static let extensionBundleIdentifier = "com.local.MacMaxxing.NetworkGuard"
    /// The Info.plist key (inside the `NetworkExtension` dictionary) that names the Mach service.
    public static let machServiceKey = "NEMachServiceName"
    /// The extension bundle inside the host app.
    public static let extensionRelativePath = "Contents/Library/SystemExtensions/\(extensionBundleIdentifier).systemextension"

    /// The Mach service named in an extension bundle's Info.plist, if any.
    public static func machServiceName(in infoDictionary: [String: Any]?) -> String? {
        guard let networkExtension = infoDictionary?["NetworkExtension"] as? [String: Any],
              let name = networkExtension[machServiceKey] as? String, !name.isEmpty
        else { return nil }
        return name
    }

    /// The embedded extension bundle of `appBundle`, when the build included one.
    public static func embeddedExtension(in appBundle: Bundle = .main) -> Bundle? {
        let url = appBundle.bundleURL.appendingPathComponent(extensionRelativePath, isDirectory: true)
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return Bundle(url: url)
    }
}

/// What the extension reports about itself (JSON over XPC).
public struct NetworkGuardStatus: Codable, Equatable, Sendable {
    public var rulesVersion: Int
    public var blockedCount: Int
    public var limitedCount: Int
    /// Connections dropped since the extension started.
    public var droppedFlows: Int
    /// Flows the proxy is relaying right now.
    public var proxiedFlows: Int

    public init(rulesVersion: Int, blockedCount: Int, limitedCount: Int, droppedFlows: Int, proxiedFlows: Int) {
        self.rulesVersion = rulesVersion
        self.blockedCount = blockedCount
        self.limitedCount = limitedCount
        self.droppedFlows = droppedFlows
        self.proxiedFlows = proxiedFlows
    }
}

/// The extension's XPC interface. Payloads are JSON (`NetworkGuardRules`, `NetworkGuardStatus`), so
/// the interface never changes when the models grow.
@objc(MXNetworkGuardXPC) public protocol NetworkGuardXPC {
    /// Replaces every rule; replies false when the data does not decode.
    func updateRules(_ data: Data, reply: @escaping @Sendable (Bool) -> Void)
    /// The rules the extension enforces now (`NetworkGuardRules` JSON).
    func currentRules(reply: @escaping @Sendable (Data) -> Void)
    /// `NetworkGuardStatus` JSON.
    func status(reply: @escaping @Sendable (Data) -> Void)
}
