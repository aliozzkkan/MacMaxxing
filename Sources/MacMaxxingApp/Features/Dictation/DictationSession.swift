import Foundation
import MacMaxxingCore

/// One dictation, from the first press to the finished text. Pure logic around an injected engine and clock.
@MainActor
final class DictationSession: ObservableObject {
    enum State: Equatable {
        case preparing, listening, paused, finishing, finished, cancelled
        case failed(DictationFailure)

        var isTerminal: Bool {
            switch self {
            case .finished, .cancelled, .failed: return true
            default: return false
            }
        }

        var isRunning: Bool { self == .listening || self == .paused }
    }

    struct Options: Equatable {
        var spokenCommands = true
        var silenceTimeout: DictationSilenceTimeout = .off
        var locale: Locale = .current
    }

    /// Input level at which the user counts as speaking.
    static let speechLevel: Float = 0.06
    /// Silence after which the state shows "duraklatıldı".
    static let pauseAfter: TimeInterval = 1.5
    /// How long a graceful stop waits for the last words.
    static let finishTimeout: TimeInterval = 2
    static let levelHistory = 28

    @Published private(set) var state: State = .preparing
    @Published private(set) var levels: [Float] = Array(repeating: 0, count: DictationSession.levelHistory)
    @Published private(set) var elapsed: TimeInterval = 0
    @Published private(set) var language: DictationLanguageOption
    @Published private(set) var rawTranscript = ""

    var onFinished: ((String) -> Void)?
    var onCancelled: (() -> Void)?
    var onFailed: ((DictationFailure) -> Void)?
    /// The user picked another language from the capsule.
    var onLanguageChanged: ((DictationLanguageOption) -> Void)?

    private let engine: DictationEngine
    private let now: () -> Date
    private let microphoneUID: String
    private var options: Options
    private var stitcher = DictationTranscriptStitcher()
    private var startedAt: Date?
    private var lastActivityAt: Date
    private var finishRequestedAt: Date?
    private var finishWhenReady = false

    init(engine: DictationEngine, language: DictationLanguageOption, microphoneUID: String = "",
         options: Options = Options(), now: @escaping () -> Date = Date.init) {
        self.engine = engine
        self.language = language
        self.microphoneUID = microphoneUID
        self.options = options
        self.now = now
        lastActivityAt = now()
        engine.onEvent = { [weak self] event in self?.handle(event) }
    }

    /// Text as shown and inserted: stitched transcript with spoken commands applied.
    var displayText: String {
        DictationTextProcessor.process(rawTranscript, enabled: options.spokenCommands, locale: options.locale)
    }

    var tail: DictationTranscriptTail { DictationTranscriptTail.make(from: displayText) }

    // MARK: Control

    func begin() {
        guard state == .preparing else { return }
        engine.start(configuration: configuration)
    }

    private var configuration: DictationEngineConfiguration {
        DictationEngineConfiguration(localeIdentifier: language.id, languageName: language.name, microphoneUID: microphoneUID)
    }

    /// Ends the dictation and delivers the text.
    func finish() {
        switch state {
        case .preparing:
            finishWhenReady = true
        case .listening, .paused:
            state = .finishing
            finishRequestedAt = now()
            engine.stop()
        default:
            break
        }
    }

    func cancel() {
        guard !state.isTerminal else { return }
        engine.cancel()
        state = .cancelled
        onCancelled?()
    }

    /// Switches the language while dictating; what was said so far is kept.
    func changeLanguage(_ option: DictationLanguageOption) {
        guard option != language, !state.isTerminal, state != .finishing else { return }
        language = option
        onLanguageChanged?(option)
        stitcher.commitCurrent()
        engine.cancel()
        state = .preparing
        startedAt = nil
        engine.start(configuration: configuration)
    }

    /// Driven by a timer in the app and by the injected clock in tests.
    func tick() {
        let current = now()
        if let startedAt, state.isRunning || state == .finishing {
            let value = max(0, current.timeIntervalSince(startedAt))
            if Int(value) != Int(elapsed) { elapsed = value }
        }
        switch state {
        case .listening, .paused:
            let silence = current.timeIntervalSince(lastActivityAt)
            let next: State = silence >= Self.pauseAfter ? .paused : .listening
            if next != state { state = next }
            if let limit = options.silenceTimeout.seconds, silence >= limit,
               !rawTranscript.isEmpty {
                finish()
            }
        case .finishing:
            if let requested = finishRequestedAt, current.timeIntervalSince(requested) >= Self.finishTimeout {
                complete()
            }
        default:
            break
        }
    }

    // MARK: Engine events

    private func handle(_ event: DictationEngineEvent) {
        guard !state.isTerminal else { return }
        switch event {
        case .started:
            guard state == .preparing else { return }
            if startedAt == nil { startedAt = now() }
            lastActivityAt = now()
            state = .listening
            if finishWhenReady {
                finishWhenReady = false
                finish()
            }
        case .partial(let text):
            stitcher.update(text)
            rawTranscript = stitcher.text
            if state != .finishing { markActivity() }
        case .segmentRestarted:
            stitcher.commitCurrent()
        case .level(let value):
            let clamped = min(1, max(0, value))
            levels.removeFirst()
            levels.append(clamped)
            if clamped >= Self.speechLevel, state != .finishing { markActivity() }
        case .stopped:
            if state == .finishing { complete() }
        case .failed(let failure):
            if state == .finishing {
                complete()
            } else {
                engine.cancel()
                state = .failed(failure)
                onFailed?(failure)
            }
        }
    }

    private func markActivity() {
        lastActivityAt = now()
        if state == .paused { state = .listening }
    }

    private func complete() {
        stitcher.commitCurrent()
        rawTranscript = stitcher.text
        engine.cancel()
        state = .finished
        onFinished?(displayText)
    }
}
