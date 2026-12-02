import AppKit
import Foundation
import MacMaxxingCore

/// Uzun ömürlü `mediaremote-adapter stream` sürecini sarar (satır başına bir JSON çıktısı).
protocol NowPlayingStreamHandle: AnyObject, Sendable {
    func stop()
}

// @unchecked Sendable: değişken durum yalnızca sınıfın kendi kilidi/seri kuyruğu altında okunup yazılıyor.
final class MediaRemoteStreamProcess: NowPlayingStreamHandle, @unchecked Sendable {
    private let process = Process()
    private let lock = NSLock()
    private var buffer = Data()
    private var stopped = false
    private static let maximumBufferBytes = 24_000_000

    /// Süreç başlatılamazsa `nil`.
    static func launch(
        paths: MediaRemoteAdapterClient.RuntimePaths,
        onLine: @escaping @Sendable (Data) -> Void,
        onExit: @escaping @Sendable () -> Void
    ) -> MediaRemoteStreamProcess? {
        let stream = MediaRemoteStreamProcess()
        let pipe = Pipe()
        stream.process.executableURL = URL(fileURLWithPath: "/usr/bin/perl")
        stream.process.arguments = MediaRemoteAdapterClient.adapterArguments(paths: paths, command: ["stream", "--micros"])
        stream.process.standardOutput = pipe
        stream.process.standardError = FileHandle.nullDevice
        stream.process.standardInput = FileHandle.nullDevice
        pipe.fileHandleForReading.readabilityHandler = { [weak stream] handle in
            let chunk = handle.availableData
            guard let stream else { handle.readabilityHandler = nil; return }
            if chunk.isEmpty { handle.readabilityHandler = nil; return }
            stream.consume(chunk, onLine: onLine)
        }
        stream.process.terminationHandler = { _ in
            pipe.fileHandleForReading.readabilityHandler = nil
            onExit()
        }
        do {
            try stream.process.run()
        } catch {
            pipe.fileHandleForReading.readabilityHandler = nil
            return nil
        }
        return stream
    }

    private func consume(_ chunk: Data, onLine: @Sendable (Data) -> Void) {
        var lines: [Data] = []
        lock.withLock {
            buffer.append(chunk)
            while let newline = buffer.firstIndex(of: 0x0A) {
                let line = buffer.subdata(in: buffer.startIndex..<newline)
                buffer.removeSubrange(buffer.startIndex...newline)
                if !line.isEmpty { lines.append(line) }
            }
            if buffer.count > Self.maximumBufferBytes {
                buffer.removeAll()
                if process.isRunning { process.terminate() }
            }
        }
        for line in lines { onLine(line) }
    }

    func stop() {
        let shouldTerminate: Bool = lock.withLock {
            guard !stopped else { return false }
            stopped = true
            return true
        }
        if shouldTerminate, process.isRunning { process.terminate() }
    }
}

/// Çalan medya için tek ortak sağlayıcı. Ada, canlı etkinlik ve widget yeteneği aynı kaynağı okur:
/// tek bir uzun ömürlü adaptör akışı (`stream`) varsa durum ondan türetilir, süre yerelde ilerletilir;
/// akış yoksa/çalışmıyorsa kısa süreli önbellekli, tek uçuşlu yoklamaya düşer.
/// AppleScript zenginleştirmesi (Müzik/Spotify/tarayıcı) yalnızca ada paneli görünürken ve kaynak
/// uygulama ya da parça değiştiğinde çalışır.
// @unchecked Sendable: değişken durum yalnızca sınıfın kendi kilidi/seri kuyruğu altında okunup yazılıyor.
final class SharedNowPlayingProvider: @unchecked Sendable {
    static let shared = SharedNowPlayingProvider()

    // @unchecked Sendable: değişken durum yalnızca sınıfın kendi kilidi/seri kuyruğu altında okunup yazılıyor.
    struct Dependencies: @unchecked Sendable {
        var launchStream: @Sendable (
            _ onLine: @escaping @Sendable (Data) -> Void,
            _ onExit: @escaping @Sendable () -> Void
        ) -> (any NowPlayingStreamHandle)?
        var pollRead: @Sendable () -> NowPlayingSnapshot?
        var enrichment: @Sendable (NowPlayingSnapshot) -> NowPlayingSnapshot?
        var fallbackRead: @Sendable () -> NowPlayingSnapshot?
        var appName: @Sendable (String) -> String?
        var now: @Sendable () -> Date
        var scheduleRetry: @Sendable (_ delay: TimeInterval, _ work: @escaping @Sendable () -> Void) -> Void

        static let live = Dependencies(
            launchStream: { onLine, onExit in
                guard let paths = MediaRemoteAdapterClient.runtimePaths() else { return nil }
                return MediaRemoteStreamProcess.launch(paths: paths, onLine: onLine, onExit: onExit)
            },
            pollRead: { SystemNowPlayingReader.readDirect() },
            enrichment: { SystemNowPlayingReader.enrichment(for: $0) },
            fallbackRead: { SystemNowPlayingReader.readAppleScriptFallback() },
            appName: { MediaRemoteAdapterClient.applicationName(bundleIdentifier: $0) },
            now: Date.init,
            scheduleRetry: { delay, work in
                DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + delay, execute: work)
            }
        )
    }

    /// Yoklama yedeğinde ardışık okumaların birleştirildiği süre.
    static let pollCacheAge: TimeInterval = 1.2
    static let enrichmentRefresh: TimeInterval = 20
    static let fallbackRefresh: TimeInterval = 10
    static let maximumStreamFailures = 3
    static let streamBackoffCeiling: TimeInterval = 60
    /// Bu süreden kısa yaşayan akış süreçleri "başarısız" sayılır.
    static let minimumHealthyLifetime: TimeInterval = 10

    private let dependencies: Dependencies
    private let gate: SystemActivityGate
    private let lock = NSLock()
    private let pollLock = NSLock()

    private var state = NowPlayingStreamState()
    private var stream: (any NowPlayingStreamHandle)?
    private var streamGeneration = 0
    private var streamStartedAt = Date.distantPast
    private var lastExitedGeneration = -1
    private var failures = 0
    private var streamDisabledUntil = Date.distantPast
    private var wantsStream = false
    private var panelVisible = false

    private var pollCache: (snapshot: NowPlayingSnapshot?, at: Date)?
    private var enrichmentCache: (key: String, at: Date, enriched: Bool, snapshot: NowPlayingSnapshot?)?
    private var fallbackCache: (snapshot: NowPlayingSnapshot?, at: Date)?
    private var appNameCache: (bundleID: String, name: String?)?

    private var changeGeneration = 0
    private var changeWaiters: [UUID: CheckedContinuation<Void, Never>] = [:]
    private var gateObservation: SystemActivityGate.Observation?

    init(dependencies: Dependencies = .live, gate: SystemActivityGate = .shared) {
        self.dependencies = dependencies
        self.gate = gate
        gateObservation = gate.addObserver { [weak self] active in
            self?.activityChanged(active: active)
        }
    }

    // MARK: - Public

    var isStreaming: Bool { lock.withLock { stream != nil && state.hasReceivedData } }

    func setPanelVisible(_ visible: Bool) {
        let changed: Bool = lock.withLock {
            guard panelVisible != visible else { return false }
            panelVisible = visible
            return true
        }
        if changed, visible { notifyChange() }
    }

    /// Ortak okuma. Akış hazırsa bellekten (süre ilerletilmiş); değilse tek uçuşlu önbellekli yoklama.
    func read(forceFresh: Bool = false) -> NowPlayingSnapshot? {
        startStreamIfNeeded()
        let now = dependencies.now()
        if let live = streamSnapshot(now: now) {
            return enriched(live, now: now)
        }
        if lock.withLock({ stream != nil && state.hasReceivedData }) {
            // Akış çalışıyor ve "hiçbir şey çalmıyor" diyor.
            return fallbackWhenIdle(now: now)
        }
        return polled(now: now, forceFresh: forceFresh)
    }

    /// Bir sonraki değişikliğe (parça, durum, konum atlaması, panel açılışı) ya da süre dolana kadar
    /// bekler; ekran uykudayken bekler.
    func sleepUntilChange(for duration: Duration, tolerance: Duration? = nil) async throws {
        await gate.waitUntilActive()
        try Task<Never, Never>.checkCancellation()
        let generation = lock.withLock { changeGeneration }
        try await withThrowingTaskGroup(of: Void.self) { group in
            group.addTask { try await Task<Never, Never>.sleep(for: duration, tolerance: tolerance) }
            group.addTask { await self.waitForChange(after: generation) }
            group.addTask { await self.gate.waitForWake(after: self.gate.currentWakeGeneration) }
            _ = try await group.next()
            group.cancelAll()
        }
        try Task<Never, Never>.checkCancellation()
    }

    func stopForTesting() {
        stopStream()
    }

    // MARK: - Stream lifecycle

    private func startStreamIfNeeded() {
        let launch: Bool = lock.withLock {
            wantsStream = true
            guard stream == nil, gate.isActive else { return false }
            return dependencies.now() >= streamDisabledUntil
        }
        if launch { launchStream() }
    }

    private func launchStream() {
        let generation: Int = lock.withLock {
            streamGeneration += 1
            streamStartedAt = dependencies.now()
            state.reset()
            return streamGeneration
        }
        let handle = dependencies.launchStream(
            { [weak self] line in self?.receive(line, generation: generation) },
            { [weak self] in self?.streamExited(generation: generation) }
        )
        lock.withLock {
            guard generation == streamGeneration else { handle?.stop(); return }
            if let handle {
                // Süreç, atama gerçekleşmeden çıktıysa `streamExited` zaten işledi.
                if lastExitedGeneration != generation { stream = handle }
            } else {
                registerFailureLocked()
            }
        }
    }

    private func receive(_ line: Data, generation: Int) {
        let changed: Bool = lock.withLock {
            guard generation == streamGeneration else { return false }
            return state.apply(line: line, now: dependencies.now())
        }
        if changed { notifyChange() }
    }

    private func streamExited(generation: Int) {
        let retryDelay: TimeInterval? = lock.withLock {
            guard generation == streamGeneration else { return nil }
            lastExitedGeneration = generation
            stream = nil
            state.reset()
            let lived = dependencies.now().timeIntervalSince(streamStartedAt)
            if lived >= Self.minimumHealthyLifetime { failures = 0 } else { registerFailureLocked() }
            guard wantsStream, gate.isActive else { return nil }
            let until = streamDisabledUntil.timeIntervalSince(dependencies.now())
            if until > 0 { return until }
            return min(Self.streamBackoffCeiling, pow(2, Double(failures)))
        }
        notifyChange()
        if let retryDelay {
            dependencies.scheduleRetry(max(0.5, retryDelay)) { [weak self] in self?.startStreamIfNeeded() }
        }
    }

    private func registerFailureLocked() {
        failures += 1
        if failures >= Self.maximumStreamFailures {
            // Akış çalışmıyor: 10 dakika boyunca yoklamaya düş, sonra yeniden dene.
            streamDisabledUntil = dependencies.now().addingTimeInterval(600)
            failures = 0
        }
    }

    private func stopStream() {
        let handle: (any NowPlayingStreamHandle)? = lock.withLock {
            streamGeneration += 1
            let current = stream
            stream = nil
            state.reset()
            return current
        }
        handle?.stop()
    }

    private func activityChanged(active: Bool) {
        if active {
            lock.withLock {
                failures = 0
                pollCache = nil
            }
            let wanted = lock.withLock { wantsStream }
            if wanted { startStreamIfNeeded() }
            notifyChange()
        } else {
            stopStream()
        }
    }

    // MARK: - Reads

    private func streamSnapshot(now: Date) -> NowPlayingSnapshot? {
        let bundleID: String? = lock.withLock { stream != nil ? state.currentBundleIdentifier : nil }
        let name = bundleID.flatMap(cachedAppName)
        return lock.withLock {
            stream != nil ? state.snapshot(now: now, appNameForBundleID: { _ in name }) : nil
        }
    }

    private func cachedAppName(_ bundleID: String) -> String? {
        let hit: Bool = lock.withLock { appNameCache?.bundleID == bundleID }
        if hit { return lock.withLock { appNameCache?.name } }
        let resolved = dependencies.appName(bundleID)
        lock.withLock { appNameCache = (bundleID, resolved) }
        return resolved
    }

    private func enriched(_ live: NowPlayingSnapshot, now: Date) -> NowPlayingSnapshot {
        guard live.state == .playing || live.state == .paused else { return live }
        let key = "\(live.appName ?? "")|\(live.title ?? "")|\(live.artist ?? "")"
        let (needsEnrichment, cached): (Bool, NowPlayingSnapshot?) = lock.withLock {
            let sameTrack = enrichmentCache?.key == key
            if !sameTrack { enrichmentCache = (key, now, false, nil) }
            let entry = enrichmentCache!
            let stale = now.timeIntervalSince(entry.at) >= Self.enrichmentRefresh
            let needs = panelVisible && (!entry.enriched || stale)
            return (needs, entry.snapshot)
        }
        var enrichment = cached
        if needsEnrichment {
            enrichment = dependencies.enrichment(live)
            lock.withLock {
                if enrichmentCache?.key == key { enrichmentCache = (key, now, true, enrichment) }
            }
        }
        guard let enrichment else { return live }
        return SystemNowPlayingReader.merged(systemMedia: live, enrichment: enrichment)
    }

    private func fallbackWhenIdle(now: Date) -> NowPlayingSnapshot? {
        let (visible, cached): (Bool, (NowPlayingSnapshot?, Date)?) = lock.withLock {
            (panelVisible, fallbackCache.map { ($0.snapshot, $0.at) })
        }
        guard visible else { return nil }
        if let cached, now.timeIntervalSince(cached.1) < Self.fallbackRefresh { return cached.0 }
        let value = dependencies.fallbackRead()
        lock.withLock { fallbackCache = (value, now) }
        return value
    }

    private func polled(now: Date, forceFresh: Bool) -> NowPlayingSnapshot? {
        pollLock.lock()
        defer { pollLock.unlock() }
        let current = dependencies.now()
        if !forceFresh, let cache = lock.withLock({ pollCache }),
           current.timeIntervalSince(cache.at) < Self.pollCacheAge {
            return cache.snapshot
        }
        let value = dependencies.pollRead()
        lock.withLock { pollCache = (value, dependencies.now()) }
        return value
    }

    // MARK: - Change notifications

    private func notifyChange() {
        let released: [CheckedContinuation<Void, Never>] = lock.withLock {
            changeGeneration += 1
            let all = Array(changeWaiters.values)
            changeWaiters.removeAll()
            return all
        }
        for waiter in released { waiter.resume() }
    }

    private func waitForChange(after generation: Int) async {
        let id = UUID()
        await withTaskCancellationHandler {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                let resumeNow: Bool = lock.withLock {
                    if changeGeneration != generation { return true }
                    changeWaiters[id] = continuation
                    return false
                }
                if resumeNow { continuation.resume() }
            }
        } onCancel: {
            let continuation = lock.withLock { changeWaiters.removeValue(forKey: id) }
            continuation?.resume()
        }
    }
}
