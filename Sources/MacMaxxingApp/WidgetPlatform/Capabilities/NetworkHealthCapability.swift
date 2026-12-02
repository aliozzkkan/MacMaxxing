import Foundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime

struct SpeedTestState: Equatable, Sendable {
    var latest: InternetSpeedMeasurement?
    var isTesting: Bool
    var currentMbps: Double?
    var lastError: String?
    /// True when no test ran for long enough that the dashboard should start one by itself.
    var shouldRunAutomatically: Bool
}

/// The speed test behind `network.health`. The live one wraps `InternetSpeedTestService`.
protocol InternetSpeedTesting: Sendable {
    func state() async -> SpeedTestState
    func start() async
    func cancel() async
    /// `onProgress` gets the current Mbps while a test runs; `onFinish` when it ended or was cancelled.
    func observe(onProgress: @escaping @Sendable (Double) -> Void, onFinish: @escaping @Sendable () -> Void) async
}

/// What the host's native Internet Health detail reads: the old card's lines and rows plus the
/// live speed-test state.
struct NetworkHealthReading: Equatable, Sendable {
    var snapshot: OfficialWidgetSnapshot
    /// False when even the ping failed (no connection).
    var isOnline: Bool
    var isTesting: Bool
    var currentDownloadMbps: Double?
}

/// `network.health` — ping, packet loss and the last speed test.
///
/// Methods:
/// - `snapshot()` → `{status: "good" | "weak" | "slow" | "offline", statusText, pingMs?, loss?,
///   download?, upload?, isTesting, progressMbps?, lastError?, measuredAt?}`. `pingMs` is the
///   average round trip to 1.1.1.1 in milliseconds, `loss` the packet loss percent; both are
///   missing when the ping failed. `download`/`upload` are Mbps of the last speed test
///   (`upload` stays missing: the test only measures download); `measuredAt` is epoch seconds and
///   `measuredText` its relative age ("5 dk önce").
/// - `startSpeedTest()` → `{started: Bool}` (`userActionMethods`); `cancelSpeedTest()` → `null`.
/// Event `progress` `{isTesting, progressMbps?}` while a test runs and once when it ended; at most
/// one per `progressInterval`, the latest value wins.
/// While the dashboard shows (the registry runs the capability only then) it checks every 60 s
/// whether the last speed test is old enough and starts one.
final class NetworkHealthCapability: WidgetCapability, @unchecked Sendable {
    static let name = "network.health"
    static let version = 1
    static let permission: WidgetPackageCapability? = .network
    static let runsOnlyWhileDashboardVisible = true
    static let userActionMethods: Set<String> = ["startSpeedTest"]

    private let runner: any ProcessRunning
    private let tester: any InternetSpeedTesting
    private let clock: @Sendable () -> Date
    private let automaticInterval: Duration
    private let progressInterval: TimeInterval
    private let events = EventSinkHolder()
    private let lock = NSLock()
    private var automaticLoop: Task<Void, Never>?
    private var cachedPing: (date: Date, ping: PingResult)?
    private var pendingProgress: JSONValue?
    private var lastProgressEmit = Date.distantPast
    private var flushScheduled = false

    struct PingResult: Equatable, Sendable {
        var pingMs: Double?
        var loss: Double?
    }

    init(
        runner: any ProcessRunning = SystemProcessRunner(),
        tester: any InternetSpeedTesting = LiveInternetSpeedTester(),
        clock: @escaping @Sendable () -> Date = Date.init,
        automaticInterval: Duration = .seconds(60),
        progressInterval: TimeInterval = 0.25
    ) {
        self.runner = runner
        self.tester = tester
        self.clock = clock
        self.automaticInterval = automaticInterval
        self.progressInterval = progressInterval
    }

    func attach(events sink: any WidgetCapabilityEventSink) {
        events.set(sink)
    }

    func start() async {
        await tester.observe(
            onProgress: { [weak self] mbps in
                self?.reportProgress(.object(["isTesting": .bool(true), "progressMbps": .number(mbps)]))
            },
            onFinish: { [weak self] in
                self?.reportProgress(.object(["isTesting": .bool(false)]))
            }
        )
        lock.withLock {
            guard automaticLoop == nil else { return }
            automaticLoop = Task { [weak self] in
                while !Task.isCancelled {
                    await self?.startAutomaticTestIfNeeded()
                    guard let interval = self?.automaticInterval else { return }
                    try? await Task.sleepWhileActive(for: interval)
                }
            }
        }
    }

    func stop() async {
        lock.withLock {
            automaticLoop?.cancel()
            automaticLoop = nil
            cachedPing = nil
        }
    }

    var isCheckingAutomatically: Bool { lock.withLock { automaticLoop != nil } }

    func invoke(method: String, arguments: JSONValue) async throws -> JSONValue {
        switch method {
        case "snapshot":
            return await snapshot()
        case "startSpeedTest":
            let state = await tester.state()
            guard !state.isTesting else { return .object(["started": .bool(false)]) }
            await tester.start()
            return .object(["started": .bool(true)])
        case "cancelSpeedTest":
            await tester.cancel()
            return .null
        default:
            throw WidgetCapabilityError.unknownMethod(method)
        }
    }

    /// The connection summary for the host's native official detail (typed, host-side only:
    /// scripts keep using `snapshot`). Starting a test goes through `startSpeedTest`.
    func latestReading() async -> NetworkHealthReading {
        let ping = await currentPing()
        let state = await tester.state()
        let isOnline = ping.pingMs != nil || ping.loss != nil
        return NetworkHealthReading(
            snapshot: Self.officialSnapshot(
                ping: isOnline ? ping : nil,
                speed: state.latest,
                isTesting: state.isTesting,
                lastError: state.lastError,
                now: clock()
            ),
            isOnline: isOnline,
            isTesting: state.isTesting,
            currentDownloadMbps: state.currentMbps
        )
    }

    /// The lines and rows the old Internet Health card carried.
    static func officialSnapshot(
        ping: PingResult?,
        speed: InternetSpeedMeasurement?,
        isTesting: Bool,
        lastError: String?,
        now: Date
    ) -> OfficialWidgetSnapshot {
        guard let ping else {
            return OfficialWidgetSnapshot(
                primaryText: isTesting ? L10n.tr("Hız ölçülüyor…") : L10n.tr("İnternet yok"),
                secondaryText: lastError ?? L10n.tr("Test adresine ulaşılamadı"),
                rows: speedRows(speed, now: now)
            )
        }
        let status = Self.status(for: ping).text
        var rows = [
            OfficialWidgetRow(id: "ping", title: L10n.tr("Ping"), value: ping.pingMs.map { String(format: "%.1f ms", $0) } ?? L10n.tr("Bilinmiyor")),
            OfficialWidgetRow(id: "packet-loss", title: L10n.tr("Paket kaybı"), value: ping.loss.map { String(format: "%.0f%%", $0) } ?? L10n.tr("Bilinmiyor"))
        ]
        rows.append(contentsOf: speedRows(speed, now: now))
        if let lastError, speed == nil {
            rows.append(OfficialWidgetRow(id: "speed-error", title: L10n.tr("Hız testi"), value: L10n.tr("Başarısız"), detail: lastError))
        }
        return OfficialWidgetSnapshot(
            primaryText: isTesting
                ? L10n.tr("Hız ölçülüyor…")
                : speed.map { formattedSpeed($0.downloadMbps) } ?? ping.pingMs.map { String(format: "%.0f ms", $0) } ?? status,
            secondaryText: isTesting ? L10n.tr("Fast.com testi devam ediyor") : status,
            rows: rows
        )
    }

    private static func speedRows(_ speed: InternetSpeedMeasurement?, now: Date) -> [OfficialWidgetRow] {
        guard let speed else { return [] }
        return [
            OfficialWidgetRow(id: "download-speed", title: L10n.tr("İndirme"), value: formattedSpeed(speed.downloadMbps), detail: speed.source),
            OfficialWidgetRow(id: "last-speed-test", title: L10n.tr("Son hız testi"), value: relativeAge(speed.timestamp, now: now), detail: formattedDataUsage(speed.bytesDownloaded))
        ]
    }

    private static func formattedSpeed(_ value: Double) -> String {
        String(format: value >= 100 ? "%.0f Mbps" : "%.1f Mbps", value)
    }

    private static func formattedDataUsage(_ bytes: Int) -> String {
        let megabytes = Double(max(0, bytes)) / 1_000_000
        return L10n.tr("Yaklaşık \(megabytes, specifier: "%.1f") MB indirildi")
    }

    private func startAutomaticTestIfNeeded() async {
        guard !Task.isCancelled else { return }
        let state = await tester.state()
        if state.shouldRunAutomatically, !state.isTesting { await tester.start() }
    }

    // MARK: Progress events

    /// Leading edge goes out at once, the rest collapses into one trailing event with the newest payload.
    private func reportProgress(_ payload: JSONValue) {
        let now = clock()
        enum Action { case emitNow, schedule(TimeInterval), none }
        let action = lock.withLock { () -> Action in
            pendingProgress = payload
            if flushScheduled { return .none }
            let wait = progressInterval - now.timeIntervalSince(lastProgressEmit)
            if wait <= 0 {
                lastProgressEmit = now
                pendingProgress = nil
                return .emitNow
            }
            flushScheduled = true
            return .schedule(wait)
        }
        switch action {
        case .emitNow:
            events.emit(Self.name, event: "progress", payload: payload)
        case .schedule(let wait):
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(wait))
                self?.flushProgress()
            }
        case .none:
            break
        }
    }

    private func flushProgress() {
        let payload = lock.withLock { () -> JSONValue? in
            flushScheduled = false
            lastProgressEmit = clock()
            defer { pendingProgress = nil }
            return pendingProgress
        }
        if let payload { events.emit(Self.name, event: "progress", payload: payload) }
    }

    // MARK: Snapshot

    private func snapshot() async -> JSONValue {
        let ping = await currentPing()
        let state = await tester.state()
        var fields: [String: JSONValue] = [
            "isTesting": .bool(state.isTesting),
            "status": .string(Self.status(for: ping).key),
            "statusText": .string(Self.status(for: ping).text)
        ]
        if let value = ping.pingMs { fields["pingMs"] = .number((value * 10).rounded() / 10) }
        if let value = ping.loss { fields["loss"] = .number(value.rounded()) }
        if let measurement = state.latest {
            fields["download"] = .number((measurement.downloadMbps * 10).rounded() / 10)
            fields["measuredAt"] = OfficialStatusJSON.number(measurement.timestamp)
            fields["measuredText"] = .string(Self.relativeAge(measurement.timestamp, now: clock()))
        }
        if state.isTesting, let current = state.currentMbps { fields["progressMbps"] = .number((current * 10).rounded() / 10) }
        if let error = state.lastError, !error.isEmpty { fields["lastError"] = .string(error) }
        return .object(fields)
    }

    private func currentPing() async -> PingResult {
        let now = clock()
        if let cached = lock.withLock({ cachedPing }), now.timeIntervalSince(cached.date) < 5 { return cached.ping }
        let pingPath = FileManager.default.isExecutableFile(atPath: "/sbin/ping") ? "/sbin/ping" : "/usr/bin/ping"
        let output = await runner.run(pingPath, arguments: ["-c", "3", "-W", "1000", "1.1.1.1"], timeout: 5)
        let result = Self.parsePing(output)
        lock.withLock { cachedPing = (now, result) }
        return result
    }

    static func parsePing(_ output: String?) -> PingResult {
        guard let output else { return PingResult(pingMs: nil, loss: nil) }
        let loss = capture(#"([0-9.]+)% packet loss"#, in: output).flatMap(Double.init)
        let average = capture(#"= [0-9.]+/([0-9.]+)/"#, in: output).flatMap(Double.init)
        return PingResult(pingMs: average, loss: loss)
    }

    static func relativeAge(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(now.timeIntervalSince(date)))
        if seconds < 60 { return L10n.tr("Şimdi") }
        if seconds < 3_600 { return L10n.tr("\(seconds / 60) dk önce") }
        if seconds < 86_400 { return L10n.tr("\(seconds / 3_600) saat önce") }
        return L10n.tr("\(seconds / 86_400) gün önce")
    }

    static func status(for ping: PingResult) -> (key: String, text: String) {
        guard ping.pingMs != nil || ping.loss != nil else { return ("offline", L10n.tr("İnternet yok")) }
        if (ping.loss ?? 100) >= 10 { return ("weak", L10n.tr("Bağlantı zayıf")) }
        if (ping.pingMs ?? 999) > 150 { return ("slow", L10n.tr("Bağlantı yavaş")) }
        return ("good", L10n.tr("Bağlantı iyi"))
    }

    private static func capture(_ pattern: String, in text: String) -> String? {
        guard let expression = try? NSRegularExpression(pattern: pattern),
              let match = expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1, let range = Range(match.range(at: 1), in: text) else { return nil }
        return String(text[range])
    }
}

/// Main-actor `InternetSpeedTestService` behind the `InternetSpeedTesting` protocol.
final class LiveInternetSpeedTester: InternetSpeedTesting, @unchecked Sendable {
    @MainActor private var service: InternetSpeedTestService?

    init() {}

    @MainActor private func current() -> InternetSpeedTestService {
        if let service { return service }
        let created = InternetSpeedTestService()
        service = created
        return created
    }

    func state() async -> SpeedTestState {
        await MainActor.run {
            let service = current()
            return SpeedTestState(
                latest: service.latestMeasurement,
                isTesting: service.isTesting,
                currentMbps: service.currentDownloadMbps,
                lastError: service.lastError,
                shouldRunAutomatically: service.shouldRunAutomatically
            )
        }
    }

    func start() async {
        await MainActor.run { current().start() }
    }

    func cancel() async {
        await MainActor.run { current().cancel() }
    }

    func observe(onProgress: @escaping @Sendable (Double) -> Void, onFinish: @escaping @Sendable () -> Void) async {
        await MainActor.run {
            let service = current()
            service.onProgress = { [weak service] in
                if let mbps = service?.currentDownloadMbps { onProgress(mbps) }
            }
            service.onStateChange = { [weak service] in
                if service?.isTesting == false { onFinish() }
            }
        }
    }
}
