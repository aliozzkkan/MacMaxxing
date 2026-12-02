import Foundation
import MacMaxxingCore

/// A canned `host.fetch` answer from `test/fixtures.json`.
public struct DryRunFetchResponse: Decodable, Equatable, Sendable {
    public let status: Int
    public let body: String

    public init(status: Int, body: String) {
        self.status = status
        self.body = body
    }
}

/// Optional `test/fixtures.json` of a package: what capabilities and URLs answer during a dry run.
public struct DryRunFixtures: Decodable, Sendable {
    /// `"<capability>"` or `"<capability>.<method>"` → the value `host.call` resolves with.
    public let capabilities: [String: JSONValue]
    /// Full request URL → response.
    public let fetch: [String: DryRunFetchResponse]

    public init(capabilities: [String: JSONValue] = [:], fetch: [String: DryRunFetchResponse] = [:]) {
        self.capabilities = capabilities
        self.fetch = fetch
    }

    private enum CodingKeys: String, CodingKey { case capabilities, fetch }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        capabilities = try c.decodeIfPresent([String: JSONValue].self, forKey: .capabilities) ?? [:]
        fetch = try c.decodeIfPresent([String: DryRunFetchResponse].self, forKey: .fetch) ?? [:]
    }
}

public struct DryRunReport: Equatable, Codable, Sendable {
    public var loadMilliseconds: Int
    public var maxCallMilliseconds: Int
    public var peakGrowthBytes: UInt64
    public var stateBytes: Int
    public var findings: [WidgetCheckFinding]

    public init(
        loadMilliseconds: Int = 0,
        maxCallMilliseconds: Int = 0,
        peakGrowthBytes: UInt64 = 0,
        stateBytes: Int = 0,
        findings: [WidgetCheckFinding] = []
    ) {
        self.loadMilliseconds = loadMilliseconds
        self.maxCallMilliseconds = maxCallMilliseconds
        self.peakGrowthBytes = peakGrowthBytes
        self.stateBytes = stateBytes
        self.findings = findings
    }
}

/// Runs a package script once against a recording fake host and reports what a reviewer needs to know:
/// load time, slowest call, memory growth, state size, and anything that would fail or suspend the widget.
///
/// The script is loaded, then every `widget.every` callback is called once. `onAction` handlers are not
/// called. Capabilities without a fixture answer `null`; `host.fetch` without a fixture answers
/// `{status: 503, body: ""}`; storage is in memory. Code `call-time` also covers catastrophic regular
/// expressions: JavaScriptCore cannot interrupt a running regex, so the call ends late (about 2 s for the
/// usual `(a+)+$` attack) and is reported after the fact.
public enum WidgetScriptDryRun {
    public static func run(
        _ source: WidgetPackageDirectorySource,
        fixtures: DryRunFixtures?,
        limits: WidgetRuntimeLimits = .default,
        sampler: WidgetFootprintSampling = TaskInfoFootprintSampler()
    ) async -> DryRunReport {
        guard let script = source.script ?? source.envelope.script, !script.isEmpty else {
            return DryRunReport()
        }
        let envelope = WidgetPackageEnvelope(
            manifest: source.envelope.manifest,
            views: source.envelope.views,
            script: script,
            locales: source.envelope.locales
        )
        let phase = Phase()
        let findings = Findings()
        // Only this script runs here, so the footprint growth is its own: report it on the first strike.
        let watchdog = WidgetMemoryWatchdog(sampler: sampler, strikesToBlame: 1)
        let runtime = WidgetScriptRuntime(
            envelope: envelope,
            instance: WidgetInstanceID(pageID: UUID(), widget: .package(envelope.manifest.id)),
            settings: [:],
            bridge: RecordingBridge(fixtures: fixtures ?? DryRunFixtures()),
            trust: .community,
            limits: limits,
            watchdog: watchdog,
            log: { line in
                guard let range = line.range(of: "script failed: ") else { return }
                findings.add(Self.finding(for: String(line[range.upperBound...]), phase: phase.value))
            }
        )

        phase.value = .load
        await runtime.start()
        phase.value = .call
        await runtime.runTimerCallbacksOnce()
        let measured = await runtime.measurements()
        await runtime.stop()

        return DryRunReport(
            loadMilliseconds: measured.loadMilliseconds,
            maxCallMilliseconds: measured.maxCallMilliseconds,
            peakGrowthBytes: watchdog.peakGrowthBytes,
            stateBytes: measured.stateBytes,
            findings: findings.all
        )
    }

    private static func finding(for failure: String, phase: DryRunPhase) -> WidgetCheckFinding {
        let load = phase == .load
        switch failure {
        case "time limit exceeded":
            return WidgetCheckFinding(
                code: load ? "load-time" : "call-time",
                message: load
                    ? L10n.tr("Betik yüklenirken süre sınırı aşıldı")
                    : L10n.tr("Bir geri çağrı süre sınırını aştı"),
                path: "script.js"
            )
        case WidgetScriptEngine.memoryFailure:
            return WidgetCheckFinding(code: "memory", message: L10n.tr("Betik bellek sınırını aştı"), path: "script.js")
        case "state too large":
            return WidgetCheckFinding(code: "state-size", message: L10n.tr("Durum 256 KiB sınırını aştı"), path: "script.js")
        case _ where failure.hasPrefix("unhandled promise rejection"):
            return WidgetCheckFinding(
                code: "unhandled-rejection",
                message: L10n.tr("İşlenmeyen söz reddi: \(failure)"),
                path: "script.js"
            )
        default:
            return WidgetCheckFinding(
                code: load ? "load-error" : "call-error",
                message: load ? L10n.tr("Betik yüklenemedi: \(failure)") : L10n.tr("Geri çağrı hata verdi: \(failure)"),
                path: "script.js"
            )
        }
    }
}

private enum DryRunPhase: Sendable { case load, call }

private final class Phase: @unchecked Sendable {
    private let lock = NSLock()
    private var stored = DryRunPhase.load
    var value: DryRunPhase {
        get { lock.withLock { stored } }
        set { lock.withLock { stored = newValue } }
    }
}

private final class Findings: @unchecked Sendable {
    private let lock = NSLock()
    private var stored: [WidgetCheckFinding] = []

    func add(_ finding: WidgetCheckFinding) {
        lock.withLock {
            if !stored.contains(finding) { stored.append(finding) }
        }
    }

    var all: [WidgetCheckFinding] { lock.withLock { stored } }
}

/// The fake host of a dry run: fixture answers, in-memory storage, and a record of what the script asked for.
private final class RecordingBridge: WidgetHostBridge, @unchecked Sendable {
    private let fixtures: DryRunFixtures
    private let lock = NSLock()
    private var storage: JSONValue = .object([:])

    init(fixtures: DryRunFixtures) {
        self.fixtures = fixtures
    }

    func callCapability(_ name: String, method: String, arguments: JSONValue, userInitiated: Bool) async throws -> JSONValue {
        fixtures.capabilities["\(name).\(method)"] ?? fixtures.capabilities[name] ?? .null
    }

    func fetch(_ request: WidgetFetchRequest) async throws -> WidgetFetchResponse {
        if let canned = fixtures.fetch[request.url.absoluteString] {
            return WidgetFetchResponse(status: canned.status, body: canned.body)
        }
        return WidgetFetchResponse(status: 503, body: "")
    }

    func loadStorage() -> JSONValue {
        lock.withLock { storage }
    }

    func saveStorage(_ value: JSONValue) throws {
        lock.withLock { storage = value }
    }
}
