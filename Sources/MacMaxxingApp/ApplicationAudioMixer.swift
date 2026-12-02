import AppKit
import CoreAudio
import SwiftUI
import MacMaxxingCore

private enum AudioProperties {
    static func address(_ selector: AudioObjectPropertySelector, scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }
    static func number<T: BitwiseCopyable>(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector, initial: T,
                          scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) throws -> T {
        var value = initial; var size = UInt32(MemoryLayout<T>.size); var key = address(selector, scope: scope)
        try check(AudioObjectGetPropertyData(object, &key, 0, nil, &size, &value))
        return value
    }
    static func string(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> String {
        var value: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size); var key = address(selector)
        try check(AudioObjectGetPropertyData(object, &key, 0, nil, &size, &value))
        return value?.takeRetainedValue() as String? ?? ""
    }
    static func objects(_ object: AudioObjectID, _ selector: AudioObjectPropertySelector) throws -> [AudioObjectID] {
        var key = address(selector); var size: UInt32 = 0
        try check(AudioObjectGetPropertyDataSize(object, &key, 0, nil, &size))
        guard size > 0 else { return [] }
        var values = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        try values.withUnsafeMutableBytes { try check(AudioObjectGetPropertyData(object, &key, 0, nil, &size, $0.baseAddress!)) }
        return values
    }
    static func check(_ status: OSStatus) throws {
        guard status == noErr else { throw NSError(domain: "MacMaxxing.Audio", code: Int(status), userInfo: [NSLocalizedDescriptionKey: L10n.tr("Ses işlemi tamamlanamadı. Sistem ses kaydı iznini ve çıkış cihazını kontrol edin.") + " (\(status))"]) }
    }
}

/// No blocking lock, allocation, or app/UI calls on the audio callback.
private final class AudioGainState: @unchecked Sendable {
    private let lock = NSLock()
    private var gain: Float = 1
    private var callbacks: UInt64 = 0
    func set(_ value: Float) { lock.lock(); gain = value; lock.unlock() }
    func sample() -> Float? {
        guard lock.try() else { return nil }
        let value = gain; callbacks &+= 1; lock.unlock(); return value
    }
    var count: UInt64 { lock.lock(); defer { lock.unlock() }; return callbacks }
}

@available(macOS 14.4, *)
private final class ApplicationAudioEngine {
    private var tap: AudioObjectID = 0
    private var device: AudioObjectID = 0
    private var callback: AudioDeviceIOProcID?
    private let state = AudioGainState()
    private(set) var processes: [AudioObjectID]
    let outputUID: String
    private(set) var sampleRate: Double = 0
    var callbackCount: UInt64 { state.count }
    func setGain(_ value: Double) { state.set(Float(MixerGain.clamp(value))) }

    init(processes: [AudioObjectID], output: AudioObjectID, gain: Double) throws {
        self.processes = processes
        outputUID = try AudioProperties.string(output, kAudioDevicePropertyDeviceUID)
        do {
            let sourceOutput = try AudioProperties.number(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultOutputDevice, initial: AudioObjectID(0))
            let sourceUID = try AudioProperties.string(sourceOutput, kAudioDevicePropertyDeviceUID)
            let description = CATapDescription(processes: processes, deviceUID: sourceUID, stream: 0)
            description.name = "MacMaxxing Application Audio"
            description.isPrivate = true
            description.muteBehavior = .mutedWhenTapped
            try AudioProperties.check(AudioHardwareCreateProcessTap(description, &tap))
            let tapFormat = try AudioProperties.number(tap, kAudioTapPropertyFormat, initial: AudioStreamBasicDescription())
            let outputFormat = try AudioProperties.number(output, kAudioDevicePropertyStreamFormat, initial: AudioStreamBasicDescription(), scope: kAudioObjectPropertyScopeOutput)
            sampleRate = outputFormat.mSampleRate
            // Unusual formats stay on the native output instead of risking distorted audio.
            guard tapFormat.mFormatID == kAudioFormatLinearPCM, outputFormat.mFormatID == kAudioFormatLinearPCM,
                  tapFormat.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  outputFormat.mFormatFlags & kAudioFormatFlagIsFloat != 0,
                  tapFormat.mBitsPerChannel == 32, outputFormat.mBitsPerChannel == 32,
                  tapFormat.mChannelsPerFrame == 2, outputFormat.mChannelsPerFrame == 2,
                  tapFormat.mSampleRate == outputFormat.mSampleRate else {
                throw NSError(domain: "MacMaxxing.Audio", code: 1, userInfo: [NSLocalizedDescriptionKey: L10n.tr("Bu çıkışın ses biçimi desteklenmiyor. Stereo bir çıkış seçin; uygulama normal ses çıkışında bırakıldı.")])
            }
            let config: [String: Any] = [
                kAudioAggregateDeviceUIDKey: "com.local.MacMaxxing.mixer.\(UUID().uuidString)",
                kAudioAggregateDeviceNameKey: "MacMaxxing Application Audio",
                kAudioAggregateDeviceIsPrivateKey: true,
                kAudioAggregateDeviceMainSubDeviceKey: outputUID,
                kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: outputUID]],
                kAudioAggregateDeviceTapListKey: [[kAudioSubTapUIDKey: description.uuid.uuidString, kAudioSubTapDriftCompensationKey: true]],
                kAudioAggregateDeviceTapAutoStartKey: true
            ]
            try AudioProperties.check(AudioHardwareCreateAggregateDevice(config as CFDictionary, &device))
            let state = self.state
            state.set(Float(MixerGain.clamp(gain)))
            let planar = tapFormat.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
            try AudioProperties.check(AudioDeviceCreateIOProcIDWithBlock(&callback, device, nil) { _, input, _, output, _ in
                let gain = state.sample() ?? 0
                AudioPCMTransfer.copy(input: input, output: output, gain: gain, planar: planar)
            })
            try AudioProperties.check(AudioDeviceStart(device, callback))
        } catch { stop(); throw error }
    }
    func stop() {
        if let callback { AudioDeviceStop(device, callback); AudioDeviceDestroyIOProcID(device, callback) }
        callback = nil
        if device != 0 { AudioHardwareDestroyAggregateDevice(device); device = 0 }
        if tap != 0 { AudioHardwareDestroyProcessTap(tap); tap = 0 }
    }
    deinit { stop() }
}

struct MixerApplication: Identifiable {
    let id: String
    let name: String
    let processes: [AudioObjectID]
    var volume: Double
    var output: String
}
struct MixerOutput: Identifiable {
    let id: String
    let name: String
    let object: AudioObjectID
    let sampleRate: Double
    let channels: UInt32
}

@MainActor
final class ApplicationAudioMixer: ObservableObject {
    static let shared = ApplicationAudioMixer()
    @Published private(set) var apps: [MixerApplication] = []
    @Published private(set) var outputs: [MixerOutput] = []
    @Published private(set) var message = ""
    private var engines: [String: AnyObject] = [:]
    private var lastCallbacks: [String: UInt64] = [:]
    private var timer: Timer?
    private var panel: NSPanel?
    /// Ada içindeki "Uygulama sesleri" sayfası görünür mü; görünürken yoklama çalışır.
    private var embeddedVisible = false
    private var defaultOutput: AudioObjectID = 0
    private var volumes: [String: Double] = [:]
    private var routes: [String: String] = [:]
    private let levelStore: AppAudioLevelStore
    /// Bu oturumda kayıtlı seviyesi zaten uygulanmış uygulamalar; uygulama sesi kesilince yeniden uygulanabilir.
    private var restoredIDs: Set<String> = []

    init(levelStore: AppAudioLevelStore = AppAudioLevelStore()) { self.levelStore = levelStore }

    /// Kayıtlı (hatırlanan) en az bir seviye var mı.
    var hasRememberedLevels: Bool { !levelStore.levels.isEmpty }

    /// Hatırlanan tüm seviyeleri siler ve çalışan ayarları normale döndürür.
    func resetRememberedLevels() {
        levelStore.resetAll()
        stopAll()
        objectWillChange.send()
    }

    func show() {
        if panel == nil {
            let panel = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 590, height: 470), styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
            panel.title = L10n.tr("Uygulama sesleri")
            panel.isReleasedWhenClosed = false
            panel.minSize = NSSize(width: 480, height: 320)
            AppWindowChrome.configure(panel)
            panel.contentView = AppWindowHostingView(rootView: AppWindowShell(
                title: L10n.tr("Uygulama sesleri"), symbol: "slider.horizontal.3",
                onClose: { [weak panel] in panel?.close() }
            ) { ApplicationMixerView(model: self) })
            self.panel = panel
        }
        refresh()
        ensureMonitoring()
        panel?.center(); NSApp.activate(ignoringOtherApps: true); panel?.makeKeyAndOrderFront(nil)
    }

    /// Testler ve önizleme için doğrudan uygulama listesi.
    func setAppsForPreview(_ apps: [MixerApplication], message: String = "") {
        self.apps = apps
        self.message = message
    }

    /// Ada sayfası görününce yoklamayı başlatır; kapanınca (başka bir kullanım yoksa) durdurur.
    func setEmbeddedVisible(_ visible: Bool) {
        guard visible != embeddedVisible else { return }
        embeddedVisible = visible
        if visible {
            refresh()
            ensureMonitoring()
        } else if panel?.isVisible != true && engines.isEmpty {
            timer?.invalidate(); timer = nil
        }
    }

    private func ensureMonitoring() {
        if timer == nil {
            timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
                guard SystemActivityGate.shared.isActive else { return }
                Task { @MainActor in self?.refresh() }
            }
            timer?.tolerance = 0.4
        }
    }

    func stopAll() {
        if #available(macOS 14.4, *) { for engine in engines.values { (engine as? ApplicationAudioEngine)?.stop() } }
        engines.removeAll(); lastCallbacks.removeAll(); volumes.removeAll(); routes.removeAll()
        timer?.invalidate(); timer = nil
        for index in apps.indices { apps[index].volume = 1; apps[index].output = "" }
    }

    func set(_ id: String, volume: Double? = nil, output: String? = nil) {
        guard #available(macOS 14.4, *), let app = apps.first(where: { $0.id == id }) else { return }
        ensureMonitoring()
        let gain = MixerGain.clamp(volume ?? app.volume)
        let route = output ?? app.output
        do {
            if gain == 1 && route.isEmpty {
                (engines.removeValue(forKey: id) as? ApplicationAudioEngine)?.stop()
            } else if let engine = engines[id] as? ApplicationAudioEngine, route == app.output {
                engine.setGain(gain)
            } else {
                (engines.removeValue(forKey: id) as? ApplicationAudioEngine)?.stop()
                let device = outputs.first(where: { $0.id == route })?.object ?? defaultOutput
                engines[id] = try ApplicationAudioEngine(processes: app.processes, output: device, gain: gain)
                lastCallbacks[id] = 0
            }
            volumes[id] = gain; routes[id] = route
            if volume != nil { levelStore.save(gain, for: id) }
            if let index = apps.firstIndex(where: { $0.id == id }) { apps[index].volume = gain; apps[index].output = route }
            message = ""
        } catch {
            (engines.removeValue(forKey: id) as? ApplicationAudioEngine)?.stop()
            volumes[id] = 1; routes[id] = ""
            if let index = apps.firstIndex(where: { $0.id == id }) { apps[index].volume = 1; apps[index].output = "" }
            message = error.localizedDescription
        }
    }

    func refresh() {
        guard #available(macOS 14.4, *) else { message = L10n.tr("Uygulama sesleri macOS 14.4 veya üzerini gerektirir."); return }
        if panel?.isVisible != true && !embeddedVisible && engines.isEmpty { timer?.invalidate(); timer = nil }
        do {
            let system = AudioObjectID(kAudioObjectSystemObject)
            let output = try AudioProperties.number(system, kAudioHardwarePropertyDefaultOutputDevice, initial: AudioObjectID(0))
            if defaultOutput != 0 && defaultOutput != output { stopAll(); message = L10n.tr("Ses cihazı değişti; normal ses çıkışına dönüldü.") }
            defaultOutput = output
            outputs = try AudioProperties.objects(system, kAudioHardwarePropertyDevices).compactMap { object in
                guard let streams = try? AudioProperties.number(object, kAudioDevicePropertyStreamFormat, initial: AudioStreamBasicDescription(), scope: kAudioObjectPropertyScopeOutput), streams.mChannelsPerFrame > 0,
                      let uid = try? AudioProperties.string(object, kAudioDevicePropertyDeviceUID), !uid.hasPrefix("com.local.MacMaxxing.mixer."),
                      let name = try? AudioProperties.string(object, kAudioObjectPropertyName) else { return nil }
                return MixerOutput(id: uid, name: name, object: object, sampleRate: streams.mSampleRate, channels: streams.mChannelsPerFrame)
            }
            var grouped: [String: (String, [AudioObjectID])] = [:]
            let running = NSWorkspace.shared.runningApplications.filter { $0.activationPolicy == .regular }
            for process in try AudioProperties.objects(system, kAudioHardwarePropertyProcessObjectList) {
                guard let pid = try? AudioProperties.number(process, kAudioProcessPropertyPID, initial: pid_t(0)) else { continue }
                let hasOutput = (try? AudioProperties.number(process, kAudioProcessPropertyIsRunningOutput, initial: UInt32(0))) == 1
                guard hasOutput || engines.values.contains(where: { ($0 as? ApplicationAudioEngine)?.processes.contains(process) == true }),
                      pid != ProcessInfo.processInfo.processIdentifier,
                      let bundle = try? AudioProperties.string(process, kAudioProcessPropertyBundleID), !bundle.isEmpty else { continue }
                let owner = running.filter { app in app.bundleIdentifier.map { bundle == $0 || bundle.hasPrefix($0 + ".") } ?? false }
                    .max { ($0.bundleIdentifier?.count ?? 0) < ($1.bundleIdentifier?.count ?? 0) }
                let id = owner?.bundleIdentifier ?? bundle
                let name = owner?.localizedName ?? NSRunningApplication(processIdentifier: pid)?.localizedName ?? bundle
                if grouped[id] == nil { grouped[id] = (name, []) }
                grouped[id]?.1.append(process)
            }
            for id in Array(engines.keys) {
                guard let engine = engines[id] as? ApplicationAudioEngine else { continue }
                let valid = grouped[id].map { Set($0.1) == Set(engine.processes) } ?? false
                let deviceExists = outputs.contains { $0.id == engine.outputUID && $0.sampleRate == engine.sampleRate && $0.channels == 2 }
                    && outputs.contains { $0.object == defaultOutput && $0.sampleRate == engine.sampleRate && $0.channels == 2 }
                let count = engine.callbackCount
                if !valid || !deviceExists || lastCallbacks[id] == count {
                    engine.stop(); engines.removeValue(forKey: id); volumes[id] = 1; routes[id] = ""
                    message = L10n.tr("Bir ses akışı değişti veya durdu; normal ses çıkışına dönüldü.")
                }
                lastCallbacks[id] = count
            }
            if panel?.isVisible == true || embeddedVisible || !engines.isEmpty { ensureMonitoring() }
            apps = grouped.map { id, value in MixerApplication(id: id, name: value.0, processes: value.1, volume: volumes[id] ?? 1, output: routes[id] ?? "") }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
            restoredIDs.formIntersection(grouped.keys)
            for app in apps where !restoredIDs.contains(app.id) {
                restoredIDs.insert(app.id)
                let remembered = levelStore.level(for: app.id)
                if remembered != 1, engines[app.id] == nil, app.volume == 1 { set(app.id, volume: remembered) }
            }
        } catch { stopAll(); message = error.localizedDescription }
    }

}

@MainActor
final class AudioOutputSafety {
    static let shared = AudioOutputSafety()
    struct OutputState { let current: AudioOutputIdentity; let available: Set<AudioObjectID> }
    private var previousOutput: AudioOutputIdentity?
    private var previousAvailable: Set<AudioObjectID> = []
    private let settingKey = "lowerVolumeOnOutputDisconnect.v1"
    private var timer: Timer?
    private var pendingCap: AudioVolumeRequestTicket?
    private let defaults: UserDefaults
    private let worker: AudioOutputVolumeWorker
    private let readState: () -> OutputState?

    init(defaults: UserDefaults = AppPreferences.shared, worker: AudioOutputVolumeWorker = .shared,
         readState: @escaping () -> OutputState? = {
             guard let current = AudioOutputVolumeIO.currentDevice(),
                   let available = try? AudioProperties.objects(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDevices) else { return nil }
             return OutputState(current: current, available: Set(available))
         }) {
        self.defaults = defaults; self.worker = worker; self.readState = readState
    }

    var isEnabled: Bool { defaults.bool(forKey: settingKey) }

    func availableOutputs() -> [MixerOutput] {
        let system = AudioObjectID(kAudioObjectSystemObject)
        guard let devices = try? AudioProperties.objects(system, kAudioHardwarePropertyDevices) else { return [] }
        return devices.compactMap { object in
            guard let format = try? AudioProperties.number(object, kAudioDevicePropertyStreamFormat,
                                                           initial: AudioStreamBasicDescription(), scope: kAudioObjectPropertyScopeOutput),
                  format.mChannelsPerFrame > 0,
                  let uid = try? AudioProperties.string(object, kAudioDevicePropertyDeviceUID),
                  !uid.hasPrefix("com.local.MacMaxxing.mixer."),
                  let name = try? AudioProperties.string(object, kAudioObjectPropertyName) else { return nil }
            return MixerOutput(id: uid, name: name, object: object, sampleRate: format.mSampleRate,
                               channels: format.mChannelsPerFrame)
        }
    }

    @discardableResult
    func selectOutput(_ uid: String) -> Bool {
        guard let output = availableOutputs().first(where: { $0.id == uid }) else { return false }
        var target = output.object
        var address = AudioProperties.address(kAudioHardwarePropertyDefaultOutputDevice)
        let status = AudioObjectSetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address,
                                                0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &target)
        guard status == noErr else { return false }
        ApplicationAudioMixer.shared.stopAll()
        poll()
        return true
    }

    func toggle() {
        defaults.set(!isEnabled, forKey: settingKey)
        configure()
    }

    func configure() {
        poll()
        timer?.invalidate()
        timer = nil
        guard isEnabled else { return }
        timer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            guard SystemActivityGate.shared.isActive else { return }
            Task { @MainActor in self?.poll() }
        }
        timer?.tolerance = 0.3
    }

    func poll() {
        guard let state = readState() else { pendingCap?.cancel(); return }
        let current = state.current
        let availableIDs = state.available
        if !isEnabled || previousOutput != current { pendingCap?.cancel() }
        if isEnabled, let previousOutput, previousOutput != current,
           !availableIDs.contains(previousOutput.object), previousAvailable.contains(previousOutput.object) {
            let ticket = AudioVolumeRequestTicket()
            pendingCap = ticket
            worker.submit(.cap(current, 25), ticket: ticket)
        }
        previousOutput = current
        previousAvailable = availableIDs
    }

    func shutdown() {
        timer?.invalidate(); timer = nil
        pendingCap?.cancel(); pendingCap = nil
    }
}

struct ApplicationMixerView: View {
    @ObservedObject var model: ApplicationAudioMixer
    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(L10n.tr("Ses ayarlamak sistem ses kaydı izni gerektirir. Ses kaydedilmez. Ayarlar hatırlanır ve uygulama yeniden ses çaldığında geri yüklenir."))
                .font(.caption).foregroundStyle(.secondary)
            if !model.message.isEmpty { Text(model.message).font(.callout).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true) }
            if model.apps.isEmpty {
                Text(L10n.tr("Ses bağlantısı olan uygulama bulunamadı. Bir uygulamada ses oynatın."))
                    .foregroundStyle(.secondary).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ScrollView {
                    VStack(spacing: 18) {
                        ForEach(model.apps) { app in
                            VStack(alignment: .leading, spacing: 7) {
                                HStack { Text(app.name).font(.headline); Spacer(); Text("\(Int((app.volume * 100).rounded()))%")
                                    if MixerGain.isBoosted(app.volume) { Text(L10n.tr("yükseltildi")).font(.caption2).foregroundStyle(.orange) } }
                                HStack {
                                    Button { model.set(app.id, volume: app.volume == 0 ? 1 : 0) } label: { Image(systemName: app.volume == 0 ? "speaker.slash" : "speaker.wave.2") }
                                        .accessibilityLabel(L10n.tr("Sesi aç / kapat"))
                                    Slider(value: Binding(get: { app.volume }, set: { model.set(app.id, volume: MixerGain.snap($0)) }), in: 0...MixerGain.maximum)
                                        .accessibilityLabel(app.name + L10n.tr(" ses seviyesi"))
                                }
                                Picker(L10n.tr("Ses çıkışı"), selection: Binding(get: { app.output }, set: { model.set(app.id, output: $0) })) {
                                    Text(L10n.tr("Sistem varsayılanı")).tag("")
                                    ForEach(model.outputs) { device in Text(device.name).tag(device.id) }
                                }
                            }
                            Divider()
                        }
                    }
                }
            }
            HStack {
                Button(L10n.tr("Yenile")) { model.refresh() }
                Button(L10n.tr("Hatırlanan seviyeleri sıfırla")) { model.resetRememberedLevels() }
                    .disabled(!model.hasRememberedLevels)
                Spacer()
                Button(L10n.tr("Tümünü normale döndür")) { model.stopAll() }
            }
        }.padding(20).frame(minWidth: 440, minHeight: 220)
    }
}
