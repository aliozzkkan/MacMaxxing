import AppKit
import Foundation
import Security

/// Everything that touches the live system (bundle reading, code signature, running apps, Spotlight).
/// Kept apart from the pure scanner/policy so those stay testable on a fake home.
enum AppUninstallerSystem {
    static func readApp(at path: String) -> UninstallableApp? {
        guard path.hasSuffix(".app"), let bundle = Bundle(path: path),
              let id = bundle.bundleIdentifier, !id.isEmpty else { return nil }
        let fileName = ((path as NSString).lastPathComponent as NSString).deletingPathExtension
        let name = (bundle.object(forInfoDictionaryKey: "CFBundleDisplayName") as? String)
            ?? (bundle.object(forInfoDictionaryKey: "CFBundleName") as? String) ?? fileName
        return UninstallableApp(path: path, bundleID: id, name: name.isEmpty ? fileName : name, teamID: teamID(at: path))
    }

    private static func staticCode(at path: String) -> SecStaticCode? {
        var code: SecStaticCode?
        guard SecStaticCodeCreateWithPath(URL(fileURLWithPath: path) as CFURL, [], &code) == errSecSuccess else { return nil }
        return code
    }

    static func teamID(at path: String) -> String? {
        guard let code = staticCode(at: path) else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(code, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any] else { return nil }
        return dictionary[kSecCodeInfoTeamIdentifier as String] as? String
    }

    /// True for code signed by Apple itself (`anchor apple`); Mac App Store apps are not.
    static func isAppleSigned(_ path: String) -> Bool {
        guard let code = staticCode(at: path) else { return false }
        var requirement: SecRequirement?
        guard SecRequirementCreateWithString("anchor apple" as CFString, [], &requirement) == errSecSuccess,
              let requirement else { return false }
        return SecStaticCodeCheckValidity(code, SecCSFlags(rawValue: kSecCSBasicValidateOnly), requirement) == errSecSuccess
    }

    static func runningApps() -> [RunningAppInfo] {
        NSWorkspace.shared.runningApplications.map {
            RunningAppInfo(bundleID: $0.bundleIdentifier, path: $0.bundleURL?.path)
        }
    }

    static func lastUsed(at path: String) -> Date? {
        guard let item = MDItemCreate(nil, path as CFString),
              let value = MDItemCopyAttribute(item, kMDItemLastUsedDate) else { return nil }
        return value as? Date
    }

    static func makePolicy(home: String = NSHomeDirectory(), fileSystem: LeftoverFileSystem = RealLeftoverFileSystem()) -> AppUninstallPolicy {
        var policy = AppUninstallPolicy(home: home, fileSystem: fileSystem)
        policy.selfBundleID = Bundle.main.bundleIdentifier ?? policy.selfBundleID
        policy.selfBundlePath = Bundle.main.bundleURL.path
        policy.isAppleSigned = { isAppleSigned($0) }
        policy.runningApps = { runningApps() }
        return policy
    }

    /// `.app` bundles in /Applications and ~/Applications (one folder level deep for vendor folders).
    static func installedApps(home: String = NSHomeDirectory()) -> [UninstallableApp] {
        let fs = RealLeftoverFileSystem()
        var found: [String: UninstallableApp] = [:]
        for base in ["/Applications", home + "/Applications"] {
            for name in fs.contents(of: base).sorted() {
                let path = base + "/" + name
                if name.hasSuffix(".app") {
                    if let app = readApp(at: path) { found[path] = app }
                } else if !name.hasPrefix("."), fs.isDirectory(path), !fs.isSymlink(path) {
                    for child in fs.contents(of: path) where child.hasSuffix(".app") {
                        if let app = readApp(at: path + "/" + child) { found[path + "/" + child] = app }
                    }
                }
            }
        }
        return found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }
}
