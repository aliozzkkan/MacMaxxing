import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

/// Where `dev.tools` copies results to and pastes input from. Tests use a fake.
@MainActor
protocol DevToolsPasteboard: AnyObject {
    func string() -> String?
    /// Writes `string`; `concealed` also marks it as a secret so clipboard managers skip it.
    /// Returns the pasteboard change count right after the write.
    @discardableResult func setString(_ string: String, concealed: Bool) -> Int
    var changeCount: Int { get }
    func clear()
}

@MainActor
final class SystemDevToolsPasteboard: DevToolsPasteboard {
    func string() -> String? { NSPasteboard.general.string(forType: .string) }

    var changeCount: Int { NSPasteboard.general.changeCount }

    @discardableResult
    func setString(_ string: String, concealed: Bool) -> Int {
        let board = NSPasteboard.general
        board.clearContents()
        board.setString(string, forType: .string)
        if concealed {
            // nspasteboard.org markers: clipboard managers (MacMaxxing's own included) skip these items.
            board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"))
            board.setData(Data(), forType: NSPasteboard.PasteboardType("org.nspasteboard.TransientType"))
        }
        return board.changeCount
    }

    func clear() { NSPasteboard.general.clearContents() }
}

/// `dev.tools` — developer utilities as pure functions (`DevTools`). No permission, no network, no
/// state; nothing leaves the device. Inputs over 256 KiB are refused.
///
/// Every tool method takes `{input}` and returns `{ok: true, output, …}` or `{ok: false, error: <code>}`
/// (`tooLarge`, `invalidBase64`, `notText`, `invalidJSON` + `line`/`column`, `invalidJWT`, `invalidURL`,
/// `invalidTime`, `emptyInput`, `qrTooLong`, `qrFailed`, `unknownAlgorithm`):
/// - `base64Encode({input, urlSafe?})`, `base64Decode({input})` (either alphabet, padding optional).
/// - `jsonFormat({input, minify?})` pretty (two spaces) or minified; key order and number text are kept.
/// - `hash({input, algorithm?: md5|sha1|sha256|sha512})` lowercase hex (default sha256).
/// - `jwtDecode({input})` → `header`, `payload` (pretty JSON), `times: [{name, iso}]` (`exp`/`iat`/`nbf`,
///   UTC), `expired`, `unverified: true` — the signature is never verified.
/// - `urlEncode({input})`, `urlDecode({input})`.
/// - `uuid({count?: 1…20, uppercase?})` random version 4 UUIDs, one per line.
/// - `timestamp({input, timeZone?})` epoch ↔ ISO 8601 (blank input = now) → `fromEpoch`, `epoch`, `epochMs`,
///   `utc`, `local`.
/// - `qr({input})` → `handle`: a PNG content handle for the `image` node (input up to 1 500 bytes).
/// - `caseConvert({input, style?: camel|snake|kebab})` → `camel`, `snake`, `kebab` (per line).
/// - `password({length?: 4…128 (20), upper?, lower?, digits?, symbols? (all true), excludeAmbiguous? (false),
///   count?: 1…10})` → `output` (one per line), `entropyBits`, `strength` (`weak|fair|strong|veryStrong`);
///   at least one character of every enabled class; error `noCharset` when no class is on.
/// - `passphrase({words?: 3…10 (5), separator? ("-"), capitalize?, includeNumber?})` → same result shape,
///   from an embedded ~1.7k-word list. Generated secrets are never stored or logged.
/// - `copy({text, concealed?, clearAfter?: 0…600 s})` — `concealed` also sets the nspasteboard
///   Concealed/Transient types; `clearAfter` empties the pasteboard later if nothing else changed it.
/// - `copy({text})` writes to the pasteboard and `paste()` reads it — only while a user action is
///   handled, and only for first-party packages: reading the pasteboard has no consent category here.
final class DevToolsCapability: WidgetCapability, @unchecked Sendable {
    static let name = "dev.tools"
    static let version = 1
    static let permission: WidgetPackageCapability? = nil
    static let userActionMethods: Set<String> = ["copy", "paste"]

    private let content: WidgetContentStore
    private let pasteboard: @MainActor () -> any DevToolsPasteboard
    private let clock: @Sendable () -> Date
    private let lock = NSLock()
    private var lastQR: (text: String, handle: String)?
    private let sleeper: @Sendable (Double) async -> Void
    /// The newest scheduled `clearAfter` task (kept so tests can await it).
    private(set) var pendingClear: Task<Void, Never>?

    init(
        content: WidgetContentStore,
        pasteboard: @escaping @MainActor () -> any DevToolsPasteboard = { SystemDevToolsPasteboard() },
        clock: @escaping @Sendable () -> Date = { Date() },
        sleeper: @escaping @Sendable (Double) async -> Void = { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) }
    ) {
        self.sleeper = sleeper
        self.content = content
        self.pasteboard = pasteboard
        self.clock = clock
    }

    func start() async {}
    func stop() async {}

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        if Self.userActionMethods.contains(method) { throw WidgetCapabilityError.unavailable(Self.name) }
        return try await run(method, arguments)
    }

    func invoke(method: String, arguments: JSONValue, from instance: WidgetInstanceID) async throws -> JSONValue {
        if Self.userActionMethods.contains(method) {
            guard instance.widget.packageID?.isOfficial == true else { throw WidgetCapabilityError.unavailable(Self.name) }
            return try await pasteboardMethod(method, arguments)
        }
        return try await run(method, arguments)
    }

    // MARK: Pasteboard

    private func pasteboardMethod(_ method: String, _ arguments: JSONValue) async throws -> JSONValue {
        let pasteboard = self.pasteboard
        switch method {
        case "copy":
            guard let text = arguments["text"]?.stringValue else {
                throw OfficialStatusCapabilityError.invalidArguments("text must be a string")
            }
            guard text.utf8.count <= DevTools.maximumInputBytes else { return Self.failure("tooLarge") }
            let concealed = try OfficialStatusJSON.bool(arguments, key: "concealed", default: false)
            let clearAfter = try OfficialStatusJSON.clampedInteger(arguments, key: "clearAfter", default: 0, range: 0...600)
            let count = await MainActor.run { pasteboard().setString(text, concealed: concealed) }
            if clearAfter > 0 { scheduleClear(after: Double(clearAfter), changeCount: count) }
            return .object(["ok": .bool(true)])
        default:
            let text = await MainActor.run { pasteboard().string() }
            guard let text, !text.isEmpty else { return Self.failure("emptyInput") }
            guard text.utf8.count <= DevTools.maximumInputBytes else { return Self.failure("tooLarge") }
            return .object(["ok": .bool(true), "text": .string(text)])
        }
    }

    /// Empties the pasteboard after `seconds`, but only when nothing else was copied in the meantime.
    private func scheduleClear(after seconds: Double, changeCount: Int) {
        let pasteboard = self.pasteboard
        let sleeper = self.sleeper
        let task = Task { @MainActor in
            await sleeper(seconds)
            let board = pasteboard()
            if board.changeCount == changeCount { board.clear() }
        }
        lock.withLock { pendingClear = task }
    }

    // MARK: Tools

    private func run(_ method: String, _ arguments: JSONValue) async throws -> JSONValue {
        let known: Set<String> = [
            "base64Encode", "base64Decode", "jsonFormat", "hash", "jwtDecode", "urlEncode", "urlDecode",
            "uuid", "timestamp", "qr", "caseConvert", "password", "passphrase"
        ]
        guard known.contains(method) else { throw WidgetCapabilityError.unknownMethod(method) }
        let input = arguments["input"]?.stringValue ?? ""
        guard input.utf8.count <= DevTools.maximumInputBytes else { return Self.failure("tooLarge") }
        do {
            switch method {
            case "base64Encode":
                let urlSafe = try OfficialStatusJSON.bool(arguments, key: "urlSafe", default: false)
                return Self.success(DevTools.base64Encode(input, urlSafe: urlSafe))
            case "base64Decode":
                return Self.success(try DevTools.base64Decode(input))
            case "jsonFormat":
                let minify = try OfficialStatusJSON.bool(arguments, key: "minify", default: false)
                return Self.success(try DevTools.jsonFormat(input, minify: minify))
            case "hash":
                let algorithm = arguments["algorithm"]?.stringValue ?? "sha256"
                return Self.success(try DevTools.hash(input, algorithm: algorithm), ["algorithm": .string(algorithm)])
            case "jwtDecode":
                let result = try DevTools.jwtDecode(input, now: clock())
                return Self.success(result.header + "\n\n" + result.payload, [
                    "header": .string(result.header),
                    "payload": .string(result.payload),
                    "times": .array(result.times.map { .object(["name": .string($0.name), "iso": .string($0.iso)]) }),
                    "expired": result.expired.map(JSONValue.bool) ?? .null,
                    "unverified": .bool(true)
                ])
            case "urlEncode":
                return Self.success(DevTools.urlEncode(input))
            case "urlDecode":
                return Self.success(try DevTools.urlDecode(input))
            case "uuid":
                let count = try OfficialStatusJSON.clampedInteger(arguments, key: "count", default: 1, range: 1...20)
                let uppercase = try OfficialStatusJSON.bool(arguments, key: "uppercase", default: false)
                return Self.success((0..<count).map { _ in DevTools.uuid(uppercase: uppercase) }.joined(separator: "\n"))
            case "timestamp":
                let zone = arguments["timeZone"]?.stringValue.flatMap(TimeZone.init(identifier:)) ?? .current
                let result = try DevTools.timestamp(input, now: clock(), timeZone: zone)
                let output = result.fromEpoch ? result.local + "\n" + result.utc : String(result.epochSeconds) + "\n" + String(result.epochMilliseconds)
                return Self.success(output, [
                    "fromEpoch": .bool(result.fromEpoch),
                    "epoch": .number(Double(result.epochSeconds)),
                    "epochMs": .number(Double(result.epochMilliseconds)),
                    "utc": .string(result.utc),
                    "local": .string(result.local)
                ])
            case "qr":
                return try await qr(input)
            case "password":
                return try passwordResult(arguments)
            case "passphrase":
                return try passphraseResult(arguments)
            default:
                let result = DevTools.caseConvert(input)
                let style = arguments["style"]?.stringValue ?? "snake"
                let chosen = style == "camel" ? result.camel : (style == "kebab" ? result.kebab : result.snake)
                return Self.success(chosen, [
                    "camel": .string(result.camel), "snake": .string(result.snake), "kebab": .string(result.kebab)
                ])
            }
        } catch let failure as DevTools.Failure {
            return Self.failure(failure)
        }
    }

    private func passwordResult(_ arguments: JSONValue) throws -> JSONValue {
        var options = DevTools.PasswordOptions()
        options.length = try OfficialStatusJSON.clampedInteger(arguments, key: "length", default: 20, range: DevTools.PasswordOptions.lengthRange)
        options.upper = try OfficialStatusJSON.bool(arguments, key: "upper", default: true)
        options.lower = try OfficialStatusJSON.bool(arguments, key: "lower", default: true)
        options.digits = try OfficialStatusJSON.bool(arguments, key: "digits", default: true)
        options.symbols = try OfficialStatusJSON.bool(arguments, key: "symbols", default: true)
        options.excludeAmbiguous = try OfficialStatusJSON.bool(arguments, key: "excludeAmbiguous", default: false)
        let count = try OfficialStatusJSON.clampedInteger(arguments, key: "count", default: 1, range: 1...10)
        let result = try DevTools.passwords(options, count: count)
        return Self.success(result.passwords.joined(separator: "\n"), [
            "entropyBits": .number(result.entropyBits), "strength": .string(result.strength.rawValue)
        ])
    }

    private func passphraseResult(_ arguments: JSONValue) throws -> JSONValue {
        let words = try OfficialStatusJSON.clampedInteger(arguments, key: "words", default: 5, range: 3...10)
        let separator = String((arguments["separator"]?.stringValue ?? "-").prefix(4))
        let capitalize = try OfficialStatusJSON.bool(arguments, key: "capitalize", default: false)
        let includeNumber = try OfficialStatusJSON.bool(arguments, key: "includeNumber", default: false)
        let result = try DevTools.passphrase(words: words, separator: separator, capitalize: capitalize, includeNumber: includeNumber)
        return Self.success(result.text, [
            "entropyBits": .number(result.entropyBits),
            "strength": .string(DevTools.PasswordStrength(entropyBits: result.entropyBits).rawValue)
        ])
    }

    private func qr(_ input: String) async throws -> JSONValue {
        let png = try DevTools.qrPNG(input)
        guard let image = NSImage(data: png) else { throw DevTools.Failure(code: "qrFailed") }
        let content = self.content
        let handle: String = await MainActor.run {
            // The same text keeps its handle while the store still holds the image.
            if let last = lock.withLock({ lastQR }), last.text == input, content.image(for: last.handle) != nil { return last.handle }
            let created = content.register(.image(image), owner: .capability(Self.name))
            lock.withLock { lastQR = (input, created) }
            return created
        }
        return Self.success("", ["handle": .string(handle)])
    }

    // MARK: Results

    private static func success(_ output: String, _ extra: [String: JSONValue] = [:]) -> JSONValue {
        var fields = extra
        fields["ok"] = .bool(true)
        fields["output"] = .string(output)
        return .object(fields)
    }

    private static func failure(_ code: String) -> JSONValue { failure(DevTools.Failure(code: code)) }

    private static func failure(_ failure: DevTools.Failure) -> JSONValue {
        var fields: [String: JSONValue] = ["ok": .bool(false), "error": .string(failure.code), "output": .string("")]
        if let line = failure.line { fields["line"] = .number(Double(line)) }
        if let column = failure.column { fields["column"] = .number(Double(column)) }
        return .object(fields)
    }
}
