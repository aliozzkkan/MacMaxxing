import Accelerate
import CoreAudio
import Foundation
import MacMaxxingCore

// MARK: - Saf matematik (test edilebilir)

/// Sistem çıkışından gelen örnekleri 5 frekans bandının 0...1 düzeyine çevirir. Ses kaydedilmez; yalnız düzey hesaplanır.
final class AudioBandAnalyzer {
    static let bandCount = 5
    static let fftSize = 1024
    /// Hz cinsinden bant sınırları: bas, alt-orta, orta, üst-orta, tiz.
    static let bandEdges: [Double] = [20, 150, 500, 2_000, 6_000, 16_000]
    /// Yüksek bantlar müzikte daha az enerji taşır; görsel denge için küçük dB telafisi.
    static let bandTiltDB: [Float] = [0, 3, 6, 9, 12]
    static let floorDB: Float = -72
    static let ceilingDB: Float = -14

    private let log2n = vDSP_Length(10)
    private let setup: FFTSetup
    private var window = [Float](repeating: 0, count: AudioBandAnalyzer.fftSize)
    private var real = [Float](repeating: 0, count: AudioBandAnalyzer.fftSize / 2)
    private var imag = [Float](repeating: 0, count: AudioBandAnalyzer.fftSize / 2)
    private var windowed = [Float](repeating: 0, count: AudioBandAnalyzer.fftSize)

    init() {
        setup = vDSP_create_fftsetup(log2n, FFTRadix(kFFTRadix2))!
        vDSP_hann_window(&window, vDSP_Length(Self.fftSize), Int32(vDSP_HANN_DENORM))
    }
    deinit { vDSP_destroy_fftsetup(setup) }

    /// `samples` en az `fftSize` örnek içermelidir; son `fftSize` örnek kullanılır.
    func bandLevels(samples: [Float], sampleRate: Double) -> [Float] {
        let n = Self.fftSize
        guard samples.count >= n, sampleRate > 0 else { return [Float](repeating: 0, count: Self.bandCount) }
        let tail = samples.suffix(n)
        windowed = Array(tail)
        vDSP_vmul(windowed, 1, window, 1, &windowed, 1, vDSP_Length(n))
        var levels = [Float](repeating: 0, count: Self.bandCount)
        real.withUnsafeMutableBufferPointer { realPtr in
            imag.withUnsafeMutableBufferPointer { imagPtr in
                var split = DSPSplitComplex(realp: realPtr.baseAddress!, imagp: imagPtr.baseAddress!)
                windowed.withUnsafeBufferPointer { src in
                    src.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: n / 2) {
                        vDSP_ctoz($0, 2, &split, 1, vDSP_Length(n / 2))
                    }
                }
                vDSP_fft_zrip(setup, &split, 1, log2n, FFTDirection(FFT_FORWARD))
                let binWidth = sampleRate / Double(n)
                // vDSP gerçek FFT çıktısı gerçek DFT'nin 2 katıdır; Hann'lı sinüsün tepe kutusu A*n/4.
                // Bant gücü 3 kutuya sızar (karekök 1,5), bu yüzden 1,2247'ye bölünür: bant genliği ≈ A.
                let amplitudeScale = Float(2.0 / Double(n) / 1.2247)
                for band in 0..<Self.bandCount {
                    let lo = max(1, Int((Self.bandEdges[band] / binWidth).rounded(.up)))
                    let hi = min(n / 2 - 1, Int((Self.bandEdges[band + 1] / binWidth).rounded(.down)))
                    guard lo <= hi else { continue }
                    var power: Float = 0
                    for k in lo...hi {
                        let r = realPtr[k], i = imagPtr[k]
                        power += (r * r + i * i)
                    }
                    let amplitude = power.squareRoot() * amplitudeScale
                    levels[band] = Self.level(amplitude: amplitude, tiltDB: Self.bandTiltDB[band])
                }
            }
        }
        return levels
    }

    /// Genliği (tam ölçek = 1) 0...1 görsel düzeye çevirir; sessizlik tam 0 verir.
    static func level(amplitude: Float, tiltDB: Float = 0) -> Float {
        guard amplitude > 1e-7 else { return 0 }
        let db = 20 * log10(amplitude) + tiltDB
        return min(1, max(0, (db - floorDB) / (ceilingDB - floorDB)))
    }
}

/// Hızlı yükseliş, yavaş düşüş; kare süresine bağlı olduğundan hızdan bağımsız davranır.
enum AudioLevelSmoother {
    static let attack: Double = 0.045
    static let decay: Double = 0.20

    static func smooth(previous: [Float], target: [Float], dt: Double) -> [Float] {
        let count = target.count
        var result = [Float](repeating: 0, count: count)
        let up = Float(1 - exp(-dt / attack)), down = Float(1 - exp(-dt / decay))
        for i in 0..<count {
            let p = i < previous.count ? previous[i] : 0
            result[i] = p + (target[i] - p) * (target[i] > p ? up : down)
        }
        return result
    }
}

/// Canlı düzey ile hazır animasyon arasında seçim ve yeniden deneme kararları.
enum AudioLevelFallback {
    /// Bu süreden uzun tam sessizlik, izin verilmemiş (sıfır dolu tampon) kabul edilir.
    static let silenceSuspicionSeconds: Double = 4
    static let retryDelaySeconds: Double = 30
    static let idleStopSeconds: Double = 1.5

    /// Canlı düzey kullanılabiliyorsa onu, yoksa nil (hazır animasyon) döndürür.
    static func usableLevels(_ levels: [Float]?, silentFor: Double) -> [Float]? {
        guard let levels, levels.count == AudioBandAnalyzer.bandCount, silentFor < silenceSuspicionSeconds else { return nil }
        return levels
    }

    static func shouldAttemptStart(enabled: Bool, running: Bool, lastFailure: Double?, now: Double) -> Bool {
        guard enabled, !running else { return false }
        if let lastFailure, now - lastFailure < retryDelaySeconds { return false }
        return true
    }

    static func shouldStopIdle(lastPull: Double, now: Double) -> Bool { now - lastPull > idleStopSeconds }

    /// Çubuk yüksekliği (0...1): canlı düzey varsa o, yoksa verilen hazır animasyon değeri.
    static func barHeight(live: [Float]?, index: Int, canned: Double) -> Double {
        guard let live, index < live.count else { return canned }
        return 0.12 + 0.88 * Double(min(1, max(0, live[index])))
    }
}

// MARK: - Durum (ayarlar satırı için)

enum AudioLevelState: Equatable, Sendable {
    case off, idle, active, noSignal, unavailable
}

@MainActor
final class AudioLevelStatusModel: ObservableObject {
    static let shared = AudioLevelStatusModel()
    @Published fileprivate(set) var state: AudioLevelState = .off

    var summary: String {
        switch state {
        case .off: return ""
        case .idle: return L10n.tr("Müzik çalarken etkinleşir.")
        case .active: return L10n.tr("Etkin: dalga formu sesi canlı izliyor.")
        case .noSignal: return L10n.tr("Ses algılanamadı. Sistem Ayarları > Gizlilik ve Güvenlik > Ekran ve Sistem Ses Kaydı bölümünde MacMaxxing'e izin verin; o zamana dek hazır animasyon kullanılır.")
        case .unavailable: return L10n.tr("Bu Mac'te sistem sesi okunamadı; hazır animasyon kullanılıyor.")
        }
    }
}

// MARK: - İzleyici

/// Sistem çıkış sesinin bant düzeylerini Core Audio süreç dokunuşuyla (macOS 14.2+) okur.
/// Yalnızca bir görünüm düzeyleri çektiği sürece çalışır: `levels()` çağrısı başlatır, 1,5 sn çağrı gelmezse durur.
final class AudioLevelMonitor: @unchecked Sendable {
    static let shared = AudioLevelMonitor()
    static let analysisInterval: Double = 1.0 / 15

    private let queue = DispatchQueue(label: "MacMaxxing.AudioLevelMonitor", qos: .utility)
    private let lock = NSLock()
    private var enabled = false
    private var hasApplied = false
    private var running = false
    private var lastFailure: Double?
    private var lastPull: Double = 0
    private var levelsStore = [Float](repeating: 0, count: AudioBandAnalyzer.bandCount)
    private var silentSince: Double?
    private var lastPublishedState: AudioLevelState = .off
    // Yalnız `queue` üzerinde:
    private var engine: AnyObject?
    private var timer: DispatchSourceTimer?
    private var outputDeviceListener: AudioObjectPropertyListenerBlock?
    private var analyzer: AudioBandAnalyzer?
    private var snapshot = [Float](repeating: 0, count: AudioBandAnalyzer.fftSize)
    private var lastTick: Double = 0

    private static func now() -> Double { ProcessInfo.processInfo.systemUptime }

    /// Ayar değiştiğinde çağrılır. İlk uygulamadan sonra kapalıdan açığa geçiş izni sorar (tek seferlik kısa deneme).
    func setEnabled(_ value: Bool) {
        lock.lock()
        let wasEnabled = enabled, probe = hasApplied && value && !enabled
        enabled = value; hasApplied = true
        if probe { lastFailure = nil }
        lock.unlock()
        if !value { queue.async { self.stopLocked(); self.publish(.off) } }
        else if probe { queue.async { self.start() } }
        else if !wasEnabled { publish(.idle) }
    }

    /// Görünümlerin her karede çağırdığı hafif okuma. nil → hazır animasyonu kullan.
    func levels() -> [Float]? {
        let now = Self.now()
        lock.lock()
        lastPull = now
        let isEnabled = enabled, isRunning = running
        let attempt = AudioLevelFallback.shouldAttemptStart(enabled: isEnabled, running: isRunning, lastFailure: lastFailure, now: now)
        let silent = silentSince.map { now - $0 } ?? 0
        let current = levelsStore
        lock.unlock()
        guard isEnabled else { return nil }
        if attempt { queue.async { self.start() } }
        return isRunning ? AudioLevelFallback.usableLevels(current, silentFor: silent) : nil
    }

    private func publish(_ state: AudioLevelState) {
        lock.lock()
        guard state != lastPublishedState else { lock.unlock(); return }
        lastPublishedState = state; lock.unlock()
        Task { @MainActor in AudioLevelStatusModel.shared.state = state }
    }

    private func start() {
        lock.lock()
        let now = Self.now()
        let ok = AudioLevelFallback.shouldAttemptStart(enabled: enabled, running: running, lastFailure: lastFailure, now: now)
        lock.unlock()
        guard ok, #available(macOS 14.2, *) else {
            if #unavailable(macOS 14.2) { publish(.unavailable) }
            return
        }
        do {
            let engine = try AudioSystemLevelEngine()
            self.engine = engine
            analyzer = AudioBandAnalyzer()
            lock.lock(); running = true; lastPull = now; silentSince = now; levelsStore = [Float](repeating: 0, count: AudioBandAnalyzer.bandCount); lock.unlock()
            lastTick = now
            let timer = DispatchSource.makeTimerSource(queue: queue)
            timer.schedule(deadline: .now(), repeating: Self.analysisInterval, leeway: .milliseconds(15))
            timer.setEventHandler { [weak self] in self?.tick() }
            self.timer = timer
            timer.resume()
            installOutputDeviceListener()
            publish(.active)
        } catch {
            lock.lock(); lastFailure = now; lock.unlock()
            publish(.unavailable)
        }
    }

    private func tick() {
        guard #available(macOS 14.2, *), let engine = engine as? AudioSystemLevelEngine, let analyzer else { return }
        let now = Self.now()
        lock.lock(); let pull = lastPull; lock.unlock()
        if AudioLevelFallback.shouldStopIdle(lastPull: pull, now: now) { stopLocked(); publish(.idle); return }
        let rate = engine.copyLatest(into: &snapshot)
        let target = analyzer.bandLevels(samples: snapshot, sampleRate: rate)
        let dt = max(0.005, now - lastTick); lastTick = now
        lock.lock()
        levelsStore = AudioLevelSmoother.smooth(previous: levelsStore, target: target, dt: dt)
        let silent = target.allSatisfy { $0 == 0 }
        if silent { silentSince = silentSince ?? now } else { silentSince = nil }
        let suspicious = silent && (silentSince.map { now - $0 } ?? 0) >= AudioLevelFallback.silenceSuspicionSeconds
        lock.unlock()
        publish(suspicious ? .noSignal : .active)
    }

    private static func defaultOutputAddress() -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(
            mSelector: kAudioHardwarePropertyDefaultOutputDevice,
            mScope: kAudioObjectPropertyScopeGlobal,
            mElement: kAudioObjectPropertyElementMain
        )
    }

    /// Varsayılan çıkış aygıtı değişince (kulaklık takma, AirPlay vb.) dokunuşu yeni aygıt için yeniden kurar.
    /// Dinleyici `queue` üzerinde çalışır; ekleme ve kaldırma aynı blok ve kuyrukla yapılır.
    private func installOutputDeviceListener() {
        guard outputDeviceListener == nil else { return }
        let block: AudioObjectPropertyListenerBlock = { [weak self] _, _ in self?.rebuildEngineForNewOutput() }
        var address = Self.defaultOutputAddress()
        if AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block) == noErr {
            outputDeviceListener = block
        }
    }

    private func removeOutputDeviceListener() {
        guard let block = outputDeviceListener else { return }
        var address = Self.defaultOutputAddress()
        AudioObjectRemovePropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &address, queue, block)
        outputDeviceListener = nil
    }

    /// Yalnız `queue` üzerinde. Eski dokunuşu bırakıp yeni varsayılan çıkış için yenisini kurar.
    private func rebuildEngineForNewOutput() {
        guard engine != nil, #available(macOS 14.2, *) else { return }
        engine = nil // eski dokunuş ve toplu aygıt kapanır
        do {
            engine = try AudioSystemLevelEngine()
        } catch {
            let now = Self.now()
            lock.lock(); lastFailure = now; lock.unlock()
            stopLocked()
            publish(.unavailable)
        }
    }

    private func stopLocked() {
        removeOutputDeviceListener()
        timer?.cancel(); timer = nil
        engine = nil // deinit dokunuşu ve toplu aygıtı kapatır
        analyzer = nil
        lock.lock(); running = false; levelsStore = [Float](repeating: 0, count: AudioBandAnalyzer.bandCount); silentSince = nil; lock.unlock()
    }
}

// MARK: - Core Audio dokunuşu

/// Gerçek zamanlı iş parçacığında kilitsiz ayırma yapmayan, son örnekleri tutan halka.
private final class SampleRing: @unchecked Sendable {
    private let capacity = 8192
    private let storage: UnsafeMutablePointer<Float>
    private let lock = NSLock()
    private var writeIndex = 0
    init() { storage = .allocate(capacity: capacity); storage.initialize(repeating: 0, count: capacity) }
    deinit { storage.deallocate() }

    func write(_ list: UnsafePointer<AudioBufferList>, planar: Bool) {
        guard lock.try() else { return }
        defer { lock.unlock() }
        let buffers = UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: list))
        guard let first = buffers.first, let firstData = first.mData else { return }
        if planar {
            let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size
            let channels = buffers.count
            for f in 0..<frames {
                var sum: Float = 0
                for b in buffers { if let d = b.mData?.assumingMemoryBound(to: Float.self) { sum += d[f] } }
                put(sum / Float(channels))
            }
        } else {
            let channels = max(1, Int(first.mNumberChannels))
            let frames = Int(first.mDataByteSize) / MemoryLayout<Float>.size / channels
            let d = firstData.assumingMemoryBound(to: Float.self)
            for f in 0..<frames {
                var sum: Float = 0
                for c in 0..<channels { sum += d[f * channels + c] }
                put(sum / Float(channels))
            }
        }
    }
    @inline(__always) private func put(_ v: Float) { storage[writeIndex] = v; writeIndex = (writeIndex + 1) % capacity }

    func copyLatest(into out: inout [Float]) {
        lock.lock(); defer { lock.unlock() }
        let n = out.count
        var idx = (writeIndex - n + capacity) % capacity
        for i in 0..<n { out[i] = storage[idx]; idx = (idx + 1) % capacity }
    }
}

@available(macOS 14.2, *)
private final class AudioSystemLevelEngine {
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var callback: AudioDeviceIOProcID?
    private let ring = SampleRing()
    private(set) var sampleRate: Double = 48_000

    init() throws {
        do {
            func check(_ status: OSStatus) throws {
                guard status == noErr else { throw NSError(domain: "MacMaxxing.AudioLevel", code: Int(status)) }
            }
            func property<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, _ initial: T,
                                              scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) throws -> T {
                var value = initial; var size = UInt32(MemoryLayout<T>.size)
                var key = AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
                try check(AudioObjectGetPropertyData(object, &key, 0, nil, &size, &value))
                return value
            }
            let output = try property(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, AudioObjectID(0))
            var uidRef: Unmanaged<CFString>?
            var uidSize = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
            var uidKey = AudioObjectPropertyAddress(mSelector: kAudioDevicePropertyDeviceUID, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
            try check(AudioObjectGetPropertyData(output, &uidKey, 0, nil, &uidSize, &uidRef))
            guard let uid = uidRef?.takeRetainedValue() as String? else { throw NSError(domain: "MacMaxxing.AudioLevel", code: -1) }

            // Tüm süreçlerin karışımı; yalnızca dinler, sesi susturmaz ve hiçbir yere yazmaz.
            let description = CATapDescription(stereoGlobalTapButExcludeProcesses: [])
            description.name = "MacMaxxing Waveform Levels"
            description.isPrivate = true
            description.muteBehavior = .unmuted
            try check(AudioHardwareCreateProcessTap(description, &tap))
            let format = try property(tap, kAudioTapPropertyFormat, AudioStreamBasicDescription())
            guard format.mFormatID == kAudioFormatLinearPCM,
                  format.mFormatFlags & kAudioFormatFlagIsFloat != 0, format.mBitsPerChannel == 32 else {
                throw NSError(domain: "MacMaxxing.AudioLevel", code: -2)
            }
            if format.mSampleRate > 0 { sampleRate = format.mSampleRate }
            let planar = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
            let config: [String: Any] = [
                kAudioAggregateDeviceUIDKey: "com.local.MacMaxxing.levels.\(UUID().uuidString)",
                kAudioAggregateDeviceNameKey: "MacMaxxing Waveform Levels",
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceMainSubDeviceKey: uid,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
                kAudioAggregateDeviceTapAutoStartKey: true
            ]
            try check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &device))
            let ring = self.ring
            try check(AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil) { _, input, _, _, _ in
                ring.write(input, planar: planar)
            })
            try check(AudioDeviceStart(device, callback))
        } catch { stop(); throw error }
    }

    func copyLatest(into out: inout [Float]) -> Double { ring.copyLatest(into: &out); return sampleRate }

    private func stop() {
        if let callback { AudioDeviceStop(device, callback); AudioDeviceDestroyIOProcID(device, callback) }
        callback = nil
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
    deinit { stop() }
}
