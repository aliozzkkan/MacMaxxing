import Foundation
import MacMaxxingCore

// MARK: - Settings enums

/// Where the finished text goes.
enum DictationOutputTarget: String, CaseIterable, Sendable {
    case activeApp, clipboard, shelf

    var title: String {
        switch self {
        case .activeApp: return L10n.tr("Etkin uygulamaya yaz")
        case .clipboard: return L10n.tr("Panoya kopyala")
        case .shelf: return L10n.tr("Rafa ekle")
        }
    }
}

/// How the hotkey drives a dictation.
enum DictationTriggerMode: String, CaseIterable, Sendable {
    case toggle, hold

    var title: String {
        switch self {
        case .toggle: return L10n.tr("Aç / kapat")
        case .hold: return L10n.tr("Basılı tut ve konuş")
        }
    }
}

/// Finish automatically after this much silence (only once something was said).
enum DictationSilenceTimeout: String, CaseIterable, Sendable {
    case off, twoSeconds, fiveSeconds

    var seconds: TimeInterval? {
        switch self {
        case .off: return nil
        case .twoSeconds: return 2
        case .fiveSeconds: return 5
        }
    }

    var title: String {
        switch self {
        case .off: return L10n.tr("Kapalı")
        case .twoSeconds: return L10n.tr("2 sn")
        case .fiveSeconds: return L10n.tr("5 sn")
        }
    }
}

// MARK: - Failures

/// A user-presentable reason a dictation could not run.
struct DictationFailure: Equatable, Sendable, Error {
    var message: String
    /// Set when the System Settings pane for this permission helps.
    var permission: FeatureRequirement?

    static func onDeviceUnavailable(languageName: String) -> DictationFailure {
        DictationFailure(message: L10n.tr("“\(languageName)” için bu Mac'te cihaz içi tanıma modeli yok. Konuşma sunucuya gönderilmediği için dikte başlatılmadı; başka bir dil seçebilirsiniz."))
    }

    static var recognizerUnavailable: DictationFailure {
        DictationFailure(message: L10n.tr("Konuşma tanıma şu anda kullanılamıyor."))
    }

    static func audio(_ detail: String) -> DictationFailure {
        DictationFailure(message: L10n.tr("Ses girişi açılamadı: \(detail)"))
    }

    static func recognition(_ detail: String) -> DictationFailure {
        DictationFailure(message: L10n.tr("Konuşma tanıma durdu: \(detail)"))
    }
}

// MARK: - Engine contract

struct DictationEngineConfiguration: Equatable, Sendable {
    var localeIdentifier: String
    var languageName: String
    /// Empty = system default microphone.
    var microphoneUID: String
}

enum DictationEngineEvent: Equatable, Sendable {
    /// The microphone is open and recognition is running.
    case started
    /// Full text of the current recognition task (revised as the task goes on).
    case partial(String)
    /// The system ended the current task (time limit); a new one started without losing audio.
    case segmentRestarted
    /// Input level 0...1.
    case level(Float)
    /// Graceful stop finished; all text was delivered.
    case stopped
    case failed(DictationFailure)
}

/// The recognition backend. The real one uses the on-device speech recognizer; tests use a fake.
@MainActor
protocol DictationEngine: AnyObject {
    var onEvent: (@MainActor (DictationEngineEvent) -> Void)? { get set }
    func start(configuration: DictationEngineConfiguration)
    /// Ends the audio and delivers the remaining text, then reports `.stopped`.
    func stop()
    /// Drops everything silently.
    func cancel()
}

// MARK: - Transcript stitching

/// Joins the text of consecutive recognition tasks.
struct DictationTranscriptStitcher: Equatable {
    private(set) var committed: [String] = []
    private(set) var current = ""

    var text: String {
        (committed + [current]).filter { !$0.isEmpty }.joined(separator: " ")
    }

    mutating func update(_ partial: String) { current = partial.trimmingCharacters(in: .whitespacesAndNewlines) }

    mutating func commitCurrent() {
        if !current.isEmpty { committed.append(current) }
        current = ""
    }
}

// MARK: - Capsule transcript tail

/// The last lines of a long transcript for the small capsule.
struct DictationTranscriptTail: Equatable {
    var lines: [String]
    /// Older text exists above the visible lines.
    var hasEarlier: Bool

    static func make(from text: String, maxLines: Int = 2, charactersPerLine: Int = 44) -> DictationTranscriptTail {
        let width = max(8, charactersPerLine)
        var wrapped: [String] = []
        for paragraph in text.components(separatedBy: "\n") {
            var line = ""
            for rawWord in paragraph.split(separator: " ", omittingEmptySubsequences: true) {
                var word = String(rawWord)
                while word.count > width {
                    if !line.isEmpty { wrapped.append(line); line = "" }
                    wrapped.append(String(word.prefix(width)))
                    word = String(word.dropFirst(width))
                }
                if line.isEmpty {
                    line = word
                } else if line.count + 1 + word.count <= width {
                    line += " " + word
                } else {
                    wrapped.append(line)
                    line = word
                }
            }
            wrapped.append(line)
        }
        while wrapped.last?.isEmpty == true, wrapped.count > 1 { wrapped.removeLast() }
        while wrapped.first?.isEmpty == true, wrapped.count > 1 { wrapped.removeFirst() }
        let limit = max(1, maxLines)
        let isBlank = wrapped.allSatisfy(\.isEmpty)
        return DictationTranscriptTail(lines: isBlank ? [] : Array(wrapped.suffix(limit)),
                                       hasEarlier: !isBlank && wrapped.count > limit)
    }
}
