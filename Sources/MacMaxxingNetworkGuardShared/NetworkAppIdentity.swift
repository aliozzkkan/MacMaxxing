import Darwin
import Foundation
import Security

/// The app a process belongs to. Helper processes (for example `Google Chrome Helper`, which runs
/// from inside `Google Chrome.app`) belong to the outermost app bundle on their path, so their
/// traffic and their rules are the app's.
public struct NetworkAppIdentity: Equatable, Hashable, Sendable {
    /// The app's bundle id, or the process name for a process outside any app bundle.
    public let id: String
    /// The app's display name (bundle name), or the process name.
    public let name: String
    /// The outermost `.app` bundle, when there is one.
    public let bundleURL: URL?

    public init(id: String, name: String, bundleURL: URL?) {
        self.id = id
        self.name = name
        self.bundleURL = bundleURL
    }

    /// The outermost `.app` directory on `path`, e.g. `/Applications/Google Chrome.app` for a helper
    /// deep inside it; `nil` when no component ends in `.app`.
    public static func outermostAppBundle(forExecutablePath path: String) -> URL? {
        var prefix = ""
        for component in path.split(separator: "/", omittingEmptySubsequences: true) {
            prefix += "/" + component
            if component.lowercased().hasSuffix(".app") {
                return URL(fileURLWithPath: prefix, isDirectory: true)
            }
        }
        return nil
    }

    /// The identity for an executable path and the process name `nettop` or the kernel reports.
    /// `bundleInfo` reads an app bundle's (id, name); injectable for tests.
    public static func resolve(
        executablePath: String?,
        processName: String,
        bundleInfo: (URL) -> (id: String?, name: String?) = NetworkAppIdentity.bundleInfo
    ) -> NetworkAppIdentity {
        if let path = executablePath, let app = outermostAppBundle(forExecutablePath: path) {
            let info = bundleInfo(app)
            let fallbackName = app.deletingPathExtension().lastPathComponent
            let name = (info.name?.isEmpty == false ? info.name : nil) ?? fallbackName
            return NetworkAppIdentity(id: info.id ?? name, name: name, bundleURL: app)
        }
        return NetworkAppIdentity(id: processName, name: processName, bundleURL: nil)
    }

    /// The bundle id and display name of an app bundle.
    public static func bundleInfo(_ url: URL) -> (id: String?, name: String?) {
        guard let bundle = Bundle(url: url) else { return (nil, nil) }
        let info = bundle.infoDictionary
        let name = (info?["CFBundleDisplayName"] as? String) ?? (info?["CFBundleName"] as? String)
        return (bundle.bundleIdentifier, name)
    }

    /// The executable path of a running process, `nil` when it exited or is not visible to us.
    public static func executablePath(pid: pid_t) -> String? {
        guard pid > 0 else { return nil }
        var buffer = [UInt8](repeating: 0, count: Int(MAXPATHLEN) * 4)
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(decoding: buffer.prefix(Int(length)), as: UTF8.self)
    }

    /// The identity of a running process.
    public static func resolve(pid: pid_t, processName: String) -> NetworkAppIdentity {
        resolve(executablePath: executablePath(pid: pid), processName: processName)
    }
}

// MARK: - Code signature based identity

/// What a validly signed running process says about itself (the signature, not the Info.plist).
public struct CodeSigningInfo: Equatable, Sendable {
    public let identifier: String
    public let teamIdentifier: String?

    public init(identifier: String, teamIdentifier: String?) {
        self.identifier = identifier
        self.teamIdentifier = teamIdentifier
    }
}

/// The parts of a kernel audit token that identify one process incarnation. `pidVersion` changes
/// on `exec` and when a pid is reused, so (pid, pidVersion) never names two different programs.
public struct AuditTokenIdentity: Hashable, Sendable {
    public let pid: pid_t
    public let pidVersion: UInt32

    public init(pid: pid_t, pidVersion: UInt32) {
        self.pid = pid
        self.pidVersion = pidVersion
    }

    /// Parses the raw `audit_token_t` bytes. libbsm's `audit_token_to_pid` is `val[5]` and
    /// `audit_token_to_pidversion` is `val[7]`.
    public init?(data: Data?) {
        guard let data, data.count == MemoryLayout<audit_token_t>.size else { return nil }
        var token = audit_token_t()
        withUnsafeMutableBytes(of: &token) { _ = data.copyBytes(to: $0) }
        let pid = pid_t(bitPattern: token.val.5)
        guard pid > 0 else { return nil }
        self.init(pid: pid, pidVersion: token.val.7)
    }
}

public enum CodeSignature {
    /// The designated requirement of the MacMaxxing host app. `nil` without a usable team id
    /// (ad-hoc development build), in which case nothing may be exempted.
    public static func hostRequirement(bundleIdentifier: String, team: String?) -> String? {
        guard let team, !team.isEmpty, !bundleIdentifier.isEmpty else { return nil }
        let teamOK = team.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber) }
        let idOK = bundleIdentifier.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "." || $0 == "-") }
        guard teamOK, idOK else { return nil }
        return "identifier \"\(bundleIdentifier)\" and anchor apple generic and certificate leaf[subject.OU] = \"\(team)\""
    }

    /// The running process an audit token names, as the kernel sees it.
    static func guest(auditToken: Data) -> SecCode? {
        let attributes = [kSecGuestAttributeAudit as String: auditToken] as CFDictionary
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, attributes, [], &code) == errSecSuccess else { return nil }
        return code
    }

    /// True when the process the token names passes dynamic validation against `requirement`.
    public static func satisfies(auditToken: Data, requirement: String) -> Bool {
        guard let code = guest(auditToken: auditToken) else { return false }
        var parsed: SecRequirement?
        guard SecRequirementCreateWithString(requirement as CFString, [], &parsed) == errSecSuccess,
              let parsed else { return false }
        return SecCodeCheckValidity(code, [], parsed) == errSecSuccess
    }

    /// The signing identifier and team of a process whose signature validates; `nil` for an
    /// unsigned process or one whose code does not match its signature.
    public static func signingInfo(auditToken: Data) -> CodeSigningInfo? {
        guard let code = guest(auditToken: auditToken),
              SecCodeCheckValidity(code, [], nil) == errSecSuccess else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var info: CFDictionary?
        guard SecCodeCopySigningInformation(staticCode, SecCSFlags(rawValue: kSecCSSigningInformation), &info) == errSecSuccess,
              let dictionary = info as? [String: Any],
              let identifier = dictionary[kSecCodeInfoIdentifier as String] as? String,
              !identifier.isEmpty else { return nil }
        return CodeSigningInfo(identifier: identifier, teamIdentifier: dictionary[kSecCodeInfoTeamIdentifier as String] as? String)
    }
}

extension NetworkAppIdentity {
    /// Directories ordinary users cannot plant bundles in; an unsigned process there keeps the
    /// bundle identity its Info.plist claims.
    static func isAdminControlledLocation(_ path: String) -> Bool {
        ["/Applications/", "/System/", "/Library/", "/usr/", "/opt/homebrew/"].contains { path.hasPrefix($0) }
    }

    /// Like `resolve(executablePath:processName:bundleInfo:)`, but prefers the process's validated
    /// code signature over the on-disk Info.plist, which anyone can forge.
    ///
    /// - A validly signed process keeps its app bundle id (so helpers still count as their app)
    ///   only when its signing identifier equals that id or extends it (`<id>.helper`); a
    ///   mismatch means the plist lies, and the identity becomes the signing identifier.
    /// - A process without a valid signature keeps the plist identity only when it runs from an
    ///   admin-controlled location (so rules for such legacy apps keep matching); anywhere else it
    ///   is keyed by its process name and cannot match a rule made for an app's bundle id.
    public static func resolve(
        executablePath: String?,
        processName: String,
        signing: CodeSigningInfo?,
        bundleInfo: (URL) -> (id: String?, name: String?) = NetworkAppIdentity.bundleInfo
    ) -> NetworkAppIdentity {
        let claimed = resolve(executablePath: executablePath, processName: processName, bundleInfo: bundleInfo)
        guard claimed.bundleURL != nil else { return claimed }
        if let signing {
            if signing.identifier == claimed.id || signing.identifier.hasPrefix(claimed.id + ".") { return claimed }
            return NetworkAppIdentity(id: signing.identifier, name: claimed.name, bundleURL: claimed.bundleURL)
        }
        if let executablePath, isAdminControlledLocation(executablePath) { return claimed }
        return NetworkAppIdentity(id: processName, name: processName, bundleURL: nil)
    }
}
