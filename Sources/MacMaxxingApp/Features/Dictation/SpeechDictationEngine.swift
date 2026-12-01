import AVFoundation
import CoreAudio
import Foundation
import MacMaxxingCore
import Speech

/// Owns the request the realtime audio tap appends to; swapping requests never drops a buffer.
final class DictationRequestSink: @unchecked Sendable {
    private let lock = NSLock()
    private var request: SFSpeechAudioBufferRecognitionRequest?

    /// Ends the previous request (if any) and continues with `newRequest`.
    func swap(to newRequest: SFSpeechAudioBufferRecognitionRequest?) {
        lock.lock()
        defer { lock.unlock() }
        request?.endAudio()
        request = newRequest
    }

    func append(_ buffer: AVAudioPCMBuffer) {
        lock.lock()
        defer { lock.unlock() }
        request?.append(buffer)
    }
}

/// On-device dictation: microphone -> `SFSpeechAudioBufferRecognitionRequest` with `requiresOnDeviceRecognition`.
/// It never falls back to server recognition; a language without an on-device model fails with an explanation.
@MainActor
final class SpeechDictationEngine: DictationEngine {
    var onEvent: (@MainActor (DictationEngineEvent) -> Void)?

    private static let maxRetries = 5
    private static let stopGrace: TimeInterval = 1.5

    private var configuration: DictationEngineConfiguration?
    private var recognizer: SFSpeechRecognizer?
    private var audioEngine: AVAudioEngine?
    private let sink = DictationRequestSink()
    private var task: SFSpeechRecognitionTask?
    private var configurationObserver: NSObjectProtocol?
    private var stopTimeout: DispatchWorkItem?
    private var generation = 0
    private var taskGeneration = 0
    private var retries = 0
    private var isStopping = false
    private var lastLevelAt: TimeInterval = 0
    private var pendingPeak: Float = 0

    // MARK: DictationEngine

    func start(configuration: DictationEngineConfiguration) {
        teardown()
        generation &+= 1
        self.configuration = configuration
        isStopping = false
        retries = 0
        authorize(generation: generation)
    }

    func stop() {
        guard audioEngine != nil, !isStopping else { return }
        isStopping = true
        removeAudio()
        sink.swap(to: nil)
        let expected = generation
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == expected else { return }
                self.finishStop()
            }
        }
        stopTimeout = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.stopGrace, execute: work)
    }

    func cancel() {
        generation &+= 1
        teardown()
    }

    // MARK: Authorization

    private func authorize(generation expected: Int) {
        let microphone = AVCaptureDevice.authorizationStatus(for: .audio)
        switch microphone {
        case .authorized:
            authorizeSpeech(generation: expected)
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { @Sendable granted in
                SpeechDictationEngine.runOnMain { [weak self] in
                    guard let self, self.generation == expected else { return }
                    if granted {
                        self.authorizeSpeech(generation: expected)
                    } else {
                        self.fail(DictationFailure(message: PermissionCenter.microphoneDeniedMessage, permission: .microphone))
                    }
                }
            }
        default:
            let failure = PermissionCenter.microphoneFailure(for: microphone)
            fail(DictationFailure(message: failure?.message ?? PermissionCenter.microphoneDeniedMessage,
                                  permission: failure?.opensSettings == false ? nil : .microphone))
        }
    }

    private func authorizeSpeech(generation expected: Int) {
        let status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            SFSpeechRecognizer.requestAuthorization { @Sendable newStatus in
                SpeechDictationEngine.runOnMain { [weak self] in
                    guard let self, self.generation == expected else { return }
                    self.handleSpeech(newStatus, generation: expected)
                }
            }
        } else {
            handleSpeech(status, generation: expected)
        }
    }

    private func handleSpeech(_ status: SFSpeechRecognizerAuthorizationStatus, generation expected: Int) {
        if let failure = PermissionCenter.speechFailure(for: status) {
            fail(DictationFailure(message: failure.message, permission: failure.opensSettings ? .speechRecognition : nil))
            return
        }
        begin(generation: expected)
    }

    // MARK: Pipeline

    private func begin(generation expected: Int) {
        guard generation == expected, let configuration else { return }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: configuration.localeIdentifier)) else {
            fail(.onDeviceUnavailable(languageName: configuration.languageName))
            return
        }
        // Never fall back to server recognition.
        guard recognizer.supportsOnDeviceRecognition else {
            fail(.onDeviceUnavailable(languageName: configuration.languageName))
            return
        }
        guard recognizer.isAvailable else {
            fail(.recognizerUnavailable)
            return
        }
        self.recognizer = recognizer

        let engine = AVAudioEngine()
        if !configuration.microphoneUID.isEmpty,
           let deviceID = TeleprompterAudioInputDevice.deviceID(forUID: configuration.microphoneUID),
           let unit = engine.inputNode.audioUnit {
            var device = deviceID
            AudioUnitSetProperty(unit, kAudioOutputUnitProperty_CurrentDevice, kAudioUnitScope_Global, 0,
                                 &device, UInt32(MemoryLayout<AudioDeviceID>.size))
            AudioUnitUninitialize(unit)
            AudioUnitInitialize(unit)
        }
        let hardware = engine.inputNode.outputFormat(forBus: 0)
        guard hardware.sampleRate > 0, hardware.channelCount > 0 else {
            fail(.audio(L10n.tr("Kullanılabilir bir mikrofon bulunamadı.")))
            return
        }
        // The recognizer needs mono audio; let the engine downmix multi-channel devices.
        let tapFormat: AVAudioFormat = hardware.channelCount > 1
            ? (AVAudioFormat(commonFormat: hardware.commonFormat, sampleRate: hardware.sampleRate, channels: 1,
                             interleaved: hardware.isInterleaved) ?? hardware)
            : hardware

        engine.inputNode.removeTap(onBus: 0)
        engine.inputNode.installTap(onBus: 0, bufferSize: 1024, format: tapFormat,
                                    block: Self.makeTapBlock(owner: self, sink: sink, generation: expected))
        audioEngine = engine
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.generation == expected, !self.isStopping else { return }
                self.restartAudio()
            }
        }
        startTask(restart: false)
        do {
            engine.prepare()
            try engine.start()
        } catch {
            fail(.audio(error.localizedDescription))
            return
        }
        onEvent?(.started)
    }

    private func startTask(restart: Bool) {
        guard let recognizer else { return }
        let request = SFSpeechAudioBufferRecognitionRequest()
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        request.taskHint = .dictation
        task?.cancel()
        sink.swap(to: request)
        taskGeneration &+= 1
        if restart { onEvent?(.segmentRestarted) }
        task = recognizer.recognitionTask(
            with: request,
            resultHandler: Self.makeResultHandler(owner: self, generation: generation, taskGeneration: taskGeneration))
    }

    /// The system ended the task (time limit, or silence): continue seamlessly with a new one.
    private func restartTask() {
        guard !isStopping, audioEngine != nil else { return }
        startTask(restart: true)
    }

    /// The input device changed: rebuild the audio engine, keep the transcript.
    private func restartAudio() {
        guard let configuration else { return }
        let expected = generation
        removeAudio()
        sink.swap(to: nil)
        task?.cancel()
        task = nil
        onEvent?(.segmentRestarted)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
            MainActor.assumeIsolated {
                guard let self, self.generation == expected, !self.isStopping else { return }
                self.configuration = configuration
                self.begin(generation: expected)
            }
        }
    }

    private func handleResult(text: String?, isFinal: Bool, errorCode: Int?, errorDescription: String?,
                              generation expected: Int, taskGeneration expectedTask: Int) {
        guard generation == expected, taskGeneration == expectedTask else { return }
        if let text, !text.isEmpty {
            retries = 0
            onEvent?(.partial(text))
        }
        if isFinal {
            isStopping ? finishStop() : restartTask()
            return
        }
        guard let errorCode else { return }
        if isStopping {
            finishStop()
        } else if Self.isTimeout(code: errorCode) {
            restartTask()
        } else if retries < Self.maxRetries {
            retries += 1
            let delay = min(Double(retries) * 0.4, 1.2)
            DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                MainActor.assumeIsolated {
                    guard let self, self.generation == expected else { return }
                    self.restartTask()
                }
            }
        } else {
            fail(.recognition(errorDescription ?? ""))
        }
    }

    /// 1110 = no speech detected / task time limit, 216 = converter hiccup between tasks.
    nonisolated private static func isTimeout(code: Int) -> Bool { code == 1110 || code == 216 || code == 203 }

    private func finishStop() {
        guard isStopping else { return }
        isStopping = false
        teardown()
        onEvent?(.stopped)
    }

    private func handleLevel(_ level: Float, generation expected: Int) {
        guard generation == expected, !isStopping else { return }
        pendingPeak = max(pendingPeak, level)
        let now = ProcessInfo.processInfo.systemUptime
        guard now - lastLevelAt >= 1.0 / 15.0 else { return }
        lastLevelAt = now
        onEvent?(.level(pendingPeak))
        pendingPeak = 0
    }

    private func fail(_ failure: DictationFailure) {
        teardown()
        onEvent?(.failed(failure))
    }

    // MARK: Teardown

    private func removeAudio() {
        stopTimeout?.cancel()
        stopTimeout = nil
        if let observer = configurationObserver {
            NotificationCenter.default.removeObserver(observer)
            configurationObserver = nil
        }
        if let engine = audioEngine {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
        }
        audioEngine = nil
    }

    private func teardown() {
        removeAudio()
        sink.swap(to: nil)
        task?.cancel()
        task = nil
        recognizer = nil
        isStopping = false
        pendingPeak = 0
    }

    // MARK: Off-main callbacks

    nonisolated private static func runOnMain(_ work: @escaping @MainActor @Sendable () -> Void) {
        DispatchQueue.main.async { MainActor.assumeIsolated { work() } }
    }

    /// Runs on the realtime audio thread: only Sendable values are captured.
    nonisolated private static func makeTapBlock(owner: SpeechDictationEngine, sink: DictationRequestSink,
                                                 generation: Int) -> @Sendable (AVAudioPCMBuffer, AVAudioTime) -> Void {
        { [weak owner] buffer, _ in
            sink.append(buffer)
            guard let samples = buffer.floatChannelData?[0] else { return }
            let count = Int(buffer.frameLength)
            var sum: Float = 0
            for index in 0..<count { sum += samples[index] * samples[index] }
            let rms = (sum / Float(max(count, 1))).squareRoot()
            let level = min(rms * 6, 1)
            runOnMain { [weak owner] in owner?.handleLevel(level, generation: generation) }
        }
    }

    nonisolated private static func makeResultHandler(owner: SpeechDictationEngine, generation: Int,
                                                      taskGeneration: Int) -> @Sendable (SFSpeechRecognitionResult?, (any Error)?) -> Void {
        { [weak owner] result, error in
            let text = result?.bestTranscription.formattedString
            let isFinal = result?.isFinal ?? false
            let code = error.map { ($0 as NSError).code }
            let description = error?.localizedDescription
            runOnMain { [weak owner] in
                owner?.handleResult(text: text, isFinal: isFinal, errorCode: code, errorDescription: description,
                                    generation: generation, taskGeneration: taskGeneration)
            }
        }
    }
}
