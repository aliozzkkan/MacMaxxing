import Foundation

/// The OAuth "installed app" client Gemini CLI uses for its own login.
///
/// MacMaxxing does not ship these values. When a Gemini CLI session needs a token refresh they are
/// read from the user's installed `@google/gemini-cli-core` package, so the credentials stay with
/// the tool that owns the login. Without an installed CLI there is nothing to refresh with.
struct GeminiCLIOAuthClient: Equatable, Sendable {
    let id: String
    let secret: String

    /// Relative location of the module that defines the client inside the core package.
    static let modulePath = "dist/src/code_assist/oauth2.js"
    static let maximumModuleBytes = 512 * 1024

    private static let cache = OSAllocatedUnfairLockBox<GeminiCLIOAuthClient??>(nil)

    /// The client of the first installed Gemini CLI found; cached for the process lifetime.
    static func installed(fileManager: FileManager = .default) -> GeminiCLIOAuthClient? {
        if let cached = cache.value { return cached }
        let found = candidateModules(fileManager: fileManager).lazy.compactMap { url -> GeminiCLIOAuthClient? in
            guard let data = try? BoundedFileReader.read(url, maximumBytes: maximumModuleBytes) else { return nil }
            return parse(String(decoding: data, as: UTF8.self))
        }.first
        cache.value = .some(found)
        return found
    }

    /// Reads `OAUTH_CLIENT_ID` and `OAUTH_CLIENT_SECRET` string constants from the module source.
    static func parse(_ source: String) -> GeminiCLIOAuthClient? {
        guard let id = constant("OAUTH_CLIENT_ID", in: source),
              id.hasSuffix(".apps.googleusercontent.com"),
              let secret = constant("OAUTH_CLIENT_SECRET", in: source), !secret.isEmpty else { return nil }
        return GeminiCLIOAuthClient(id: id, secret: secret)
    }

    private static func constant(_ name: String, in source: String) -> String? {
        let pattern = "\\b\(name)\\s*=\\s*['\"]([A-Za-z0-9._-]{8,200})['\"]"
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: source, range: NSRange(source.startIndex..., in: source)),
              let range = Range(match.range(at: 1), in: source) else { return nil }
        return String(source[range])
    }

    /// Global npm prefixes (Homebrew, system, user prefix, nvm) and the Homebrew formula, in that order.
    static func candidateModules(fileManager: FileManager = .default,
                                 home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        var roots = [
            URL(fileURLWithPath: "/opt/homebrew/lib/node_modules"),
            URL(fileURLWithPath: "/usr/local/lib/node_modules"),
            home.appendingPathComponent(".npm-global/lib/node_modules")
        ]
        for formulaRoot in ["/opt/homebrew/Cellar/gemini-cli", "/usr/local/Cellar/gemini-cli"] {
            let versions = (try? fileManager.contentsOfDirectory(atPath: formulaRoot)) ?? []
            roots += versions.sorted().reversed().map {
                URL(fileURLWithPath: formulaRoot).appendingPathComponent($0).appendingPathComponent("libexec/lib/node_modules")
            }
        }
        let nvm = home.appendingPathComponent(".nvm/versions/node")
        let nodeVersions = (try? fileManager.contentsOfDirectory(atPath: nvm.path)) ?? []
        roots += nodeVersions.sorted().reversed().map { nvm.appendingPathComponent($0).appendingPathComponent("lib/node_modules") }

        return roots.flatMap { root in [
            root.appendingPathComponent("@google/gemini-cli-core").appendingPathComponent(modulePath),
            root.appendingPathComponent("@google/gemini-cli/node_modules/@google/gemini-cli-core").appendingPathComponent(modulePath)
        ] }.filter { fileManager.isReadableFile(atPath: $0.path) }
    }
}

/// Minimal lock-protected box (Swift 6 sendable static storage).
final class OSAllocatedUnfairLockBox<Value: Sendable>: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: Value
    init(_ value: Value) { stored = value }
    var value: Value {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}
