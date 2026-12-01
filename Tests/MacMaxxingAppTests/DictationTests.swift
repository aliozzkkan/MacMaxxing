import AppKit
import Carbon
import SwiftUI
import XCTest
@testable import MacMaxxingApp

// MARK: - Fakes

@MainActor
private final class FakeDictationEngine: DictationEngine {
    var onEvent: (@MainActor (DictationEngineEvent) -> Void)?
    var starts: [DictationEngineConfiguration] = []
    var stopCount = 0
    var cancelCount = 0
    var answersStopImmediately = true

    func start(configuration: DictationEngineConfiguration) { starts.append(configuration) }
    func stop() {
        stopCount += 1
        if answersStopImmediately { onEvent?(.stopped) }
    }
    func cancel() { cancelCount += 1 }
    func emit(_ event: DictationEngineEvent) { onEvent?(event) }
}

private final class TestClock: @unchecked Sendable {
    var date = Date(timeIntervalSince1970: 1_000_000)
    func advance(_ seconds: TimeInterval) { date = date.addingTimeInterval(seconds) }
}

@MainActor
private final class HotkeyStub: HotkeyRegistrar {
    var onEvent: (@MainActor (UInt32, Bool) -> Void)?
    var registered: [UInt32: Hotkey] = [:]
    func register(_ hotkey: Hotkey, numericID: UInt32) -> Bool { registered[numericID] = hotkey; return true }
    func unregister(numericID: UInt32) { registered[numericID] = nil }
    func fire(_ hotkey: Hotkey, pressed: Bool) {
        for (id, value) in registered where value == hotkey { onEvent?(id, pressed) }
    }
}

@MainActor
private final class FakePresenter: DictationPresenting {
    var shown = 0
    var dismissed = 0
    var toasts: [(String, Bool)] = []
    func show(session: DictationSession, languages: [DictationLanguageOption]) { shown += 1 }
    func showToast(_ message: String, isWarning: Bool) { toasts.append((message, isWarning)) }
    func dismiss() { dismissed += 1 }
}

private struct StubTranscriber: DictationFileTranscribing {
    var result: Result<String, DictationFailure>
    func transcribe(url: URL, language: DictationLanguageOption, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        progress(0.5)
        return try result.get()
    }
}

private let turkish = DictationLanguageOption(id: "tr_TR", name: "Türkçe (Türkiye)")
private let english = DictationLanguageOption(id: "en_US", name: "English (United States)")

// MARK: - Session state machine

@MainActor
final class DictationSessionTests: LocalizedTestCase {
    private var engine = FakeDictationEngine()
    private var clock = TestClock()

    override func setUp() async throws {
        try await super.setUp()
        engine = FakeDictationEngine()
        clock = TestClock()
    }

    private func makeSession(_ options: DictationSession.Options = .init(), mic: String = "") -> DictationSession {
        DictationSession(engine: engine, language: turkish, microphoneUID: mic, options: options, now: { [clock] in clock.date })
    }

    func testStartConfiguresEngineAndBecomesListening() {
        let session = makeSession(mic: "built-in")
        XCTAssertEqual(session.state, .preparing)
        session.begin()
        XCTAssertEqual(engine.starts, [DictationEngineConfiguration(localeIdentifier: "tr_TR", languageName: "Türkçe (Türkiye)", microphoneUID: "built-in")])
        engine.emit(.started)
        XCTAssertEqual(session.state, .listening)
    }

    func testPartialsReplaceTheCurrentTaskText() {
        let session = makeSession()
        session.begin(); engine.emit(.started)
        engine.emit(.partial("merhaba"))
        engine.emit(.partial("merhaba dünya"))
        XCTAssertEqual(session.rawTranscript, "merhaba dünya")
    }

    func testRestartStitchesTranscripts() {
        let session = makeSession()
        session.begin(); engine.emit(.started)
        engine.emit(.partial("merhaba dünya"))
        engine.emit(.segmentRestarted)
        engine.emit(.partial("nasılsın"))
        engine.emit(.partial("nasılsın bugün"))
        engine.emit(.segmentRestarted)
        engine.emit(.segmentRestarted)
        engine.emit(.partial("iyiyim"))
        XCTAssertEqual(session.rawTranscript, "merhaba dünya nasılsın bugün iyiyim")
    }

    func testFinishDeliversText() {
        let session = makeSession()
        var delivered: String?
        session.onFinished = { delivered = $0 }
        session.begin(); engine.emit(.started)
        engine.emit(.partial("merhaba dünya"))
        session.finish()
        XCTAssertEqual(engine.stopCount, 1)
        XCTAssertEqual(session.state, .finished)
        XCTAssertEqual(delivered, "merhaba dünya")
    }

    func testFinishWaitsForLastWordsThenTimesOut() {
        engine.answersStopImmediately = false
        let session = makeSession()
        var delivered: String?
        session.onFinished = { delivered = $0 }
        session.begin(); engine.emit(.started)
        engine.emit(.partial("son"))
        session.finish()
        XCTAssertEqual(session.state, .finishing)
        engine.emit(.partial("son sözler"))
        clock.advance(1)
        session.tick()
        XCTAssertEqual(session.state, .finishing)
        clock.advance(1.5)
        session.tick()
        XCTAssertEqual(session.state, .finished)
        XCTAssertEqual(delivered, "son sözler")
    }

    func testFinishWhilePreparingFinishesOnceStarted() {
        let session = makeSession()
        var delivered: String?
        session.onFinished = { delivered = $0 }
        session.begin()
        session.finish()
        XCTAssertEqual(session.state, .preparing)
        engine.emit(.started)
        XCTAssertEqual(session.state, .finished)
        XCTAssertEqual(delivered, "")
    }

    func testCancelStopsEverythingAndIgnoresLaterEvents() {
        let session = makeSession()
        var cancelled = false
        var finished = false
        session.onCancelled = { cancelled = true }
        session.onFinished = { _ in finished = true }
        session.begin(); engine.emit(.started)
        engine.emit(.partial("merhaba"))
        session.cancel()
        XCTAssertEqual(session.state, .cancelled)
        XCTAssertTrue(cancelled)
        XCTAssertGreaterThanOrEqual(engine.cancelCount, 1)
        engine.emit(.partial("geç gelen"))
        engine.emit(.stopped)
        XCTAssertEqual(session.rawTranscript, "merhaba")
        XCTAssertFalse(finished)
        session.finish()
        XCTAssertEqual(session.state, .cancelled)
    }

    func testEngineFailureEndsInErrorState() {
        let session = makeSession()
        var failure: DictationFailure?
        session.onFailed = { failure = $0 }
        session.begin()
        let error = DictationFailure.onDeviceUnavailable(languageName: "Türkçe")
        engine.emit(.failed(error))
        XCTAssertEqual(session.state, .failed(error))
        XCTAssertEqual(failure, error)
        XCTAssertTrue(error.message.contains("Türkçe"))
    }

    func testFailureWhileFinishingStillDeliversText() {
        engine.answersStopImmediately = false
        let session = makeSession()
        var delivered: String?
        session.onFinished = { delivered = $0 }
        session.begin(); engine.emit(.started)
        engine.emit(.partial("kaybolmasın"))
        session.finish()
        engine.emit(.failed(.recognition("x")))
        XCTAssertEqual(session.state, .finished)
        XCTAssertEqual(delivered, "kaybolmasın")
    }

    func testSilenceShowsPausedAndSpeechResumes() {
        let session = makeSession()
        session.begin(); engine.emit(.started)
        clock.advance(1)
        session.tick()
        XCTAssertEqual(session.state, .listening)
        clock.advance(1)
        session.tick()
        XCTAssertEqual(session.state, .paused)
        engine.emit(.level(0.4))
        XCTAssertEqual(session.state, .listening)
        clock.advance(2)
        session.tick()
        XCTAssertEqual(session.state, .paused)
        engine.emit(.partial("tekrar"))
        XCTAssertEqual(session.state, .listening)
    }

    func testQuietLevelDoesNotCountAsSpeech() {
        let session = makeSession()
        session.begin(); engine.emit(.started)
        clock.advance(2)
        engine.emit(.level(0.01))
        session.tick()
        XCTAssertEqual(session.state, .paused)
    }

    func testAutoFinishAfterSilenceWithInjectedClock() {
        for (timeout, seconds) in [(DictationSilenceTimeout.twoSeconds, 2.0), (.fiveSeconds, 5.0)] {
            engine = FakeDictationEngine()
            clock = TestClock()
            let session = makeSession(.init(silenceTimeout: timeout))
            var delivered: String?
            session.onFinished = { delivered = $0 }
            session.begin(); engine.emit(.started)
            engine.emit(.partial("tamam bu kadar"))
            clock.advance(seconds - 0.5)
            session.tick()
            XCTAssertTrue(session.state.isRunning, "\(timeout)")
            clock.advance(0.6)
            session.tick()
            XCTAssertEqual(session.state, .finished, "\(timeout)")
            XCTAssertEqual(delivered, "tamam bu kadar")
        }
    }

    func testAutoFinishNeedsSomethingSaidAndCanBeOff() {
        let silent = makeSession(.init(silenceTimeout: .twoSeconds))
        silent.begin(); engine.emit(.started)
        clock.advance(30)
        silent.tick()
        XCTAssertEqual(silent.state, .paused)

        engine = FakeDictationEngine()
        let off = makeSession(.init(silenceTimeout: .off))
        off.begin(); engine.emit(.started)
        engine.emit(.partial("merhaba"))
        clock.advance(60)
        off.tick()
        XCTAssertEqual(off.state, .paused)
    }

    func testElapsedFollowsTheClock() {
        let session = makeSession()
        session.begin(); engine.emit(.started)
        clock.advance(75)
        session.tick()
        XCTAssertEqual(Int(session.elapsed), 75)
    }

    func testChangingLanguageRestartsEngineAndKeepsText() {
        let session = makeSession()
        var chosen: DictationLanguageOption?
        session.onLanguageChanged = { chosen = $0 }
        session.begin(); engine.emit(.started)
        engine.emit(.partial("merhaba"))
        session.changeLanguage(english)
        XCTAssertEqual(session.state, .preparing)
        XCTAssertEqual(engine.starts.last?.localeIdentifier, "en_US")
        XCTAssertEqual(chosen, english)
        engine.emit(.started)
        engine.emit(.partial("hello"))
        XCTAssertEqual(session.rawTranscript, "merhaba hello")
    }

    func testSpokenCommandsAppearInDisplayText() {
        let session = makeSession(.init(spokenCommands: true))
        session.begin(); engine.emit(.started)
        engine.emit(.partial("merhaba yeni satır nasılsın soru işareti"))
        XCTAssertEqual(session.displayText, "merhaba\nNasılsın?")
        let plainEngine = FakeDictationEngine()
        let plain = DictationSession(engine: plainEngine, language: turkish, options: .init(spokenCommands: false))
        plain.begin(); plainEngine.emit(.started)
        plainEngine.emit(.partial("merhaba nokta"))
        XCTAssertEqual(plain.displayText, "merhaba nokta")
    }
}

// MARK: - Spoken commands

final class DictationTextProcessorTests: LocalizedTestCase {
    private let turkishLocale = Locale(identifier: "tr_TR")
    private let englishLocale = Locale(identifier: "en_US")

    private func run(_ text: String, locale: Locale? = nil) -> String {
        DictationTextProcessor.process(text, enabled: true, locale: locale ?? englishLocale)
    }

    func testTable() {
        let cases: [(String, String)] = [
            ("merhaba nokta", "merhaba."),
            ("Merhaba Nokta", "Merhaba."),
            ("MERHABA NOKTA", "MERHABA."),
            ("nasılsın soru işareti", "nasılsın?"),
            ("nasılsın SORU İŞARETİ", "nasılsın?"),
            ("nasılsın Soru Isareti", "nasılsın?"),
            ("evet virgül", "evet,"),
            ("evet virgül yeni satır hayır", "evet,\nHayır"),
            ("giriş yeni paragraf devam", "giriş\n\nDevam"),
            ("giriş Yeni Satır devam", "giriş\nDevam"),
            ("hello period", "hello."),
            ("hello Period", "hello."),
            ("how are you question mark", "how are you?"),
            ("first part comma", "first part,"),
            ("first line new line second line", "first line\nSecond line"),
            ("intro NEW PARAGRAPH body", "intro\n\nBody"),
            ("hello, period", "hello."),
            ("merhaba, nokta", "merhaba."),
            ("nokta", "."),
            ("yeni satır", "\n"),
            ("one comma period", "one."),
            ("a. period", "a.")
        ]
        for (input, expected) in cases {
            XCTAssertEqual(run(input), expected, input)
        }
    }

    func testPunctuationWordsInTheMiddleOfASentenceStay() {
        let untouched = [
            "bu bir nokta atışı",
            "nokta atışı yaptı",
            "virgül kullanımı önemli",
            "a period of time",
            "the comma splice is common",
            "noktalama işareti",
            "periodic table",
            "commander in chief",
            "question marks everywhere",
            "soru işaretleri",
            "merhaba virgül nasılsın",
            "I need a period of rest"
        ]
        for text in untouched {
            XCTAssertEqual(run(text), text, text)
        }
    }

    func testTurkishCapitalizationAfterCommands() {
        XCTAssertEqual(run("ilk nokta. işte", locale: turkishLocale), "ilk. İşte")
        XCTAssertEqual(run("bir yeni satır iki", locale: turkishLocale), "bir\nİki")
    }

    func testCommandsOffLeavesTextAlone() {
        XCTAssertEqual(DictationTextProcessor.process("merhaba nokta", enabled: false), "merhaba nokta")
        XCTAssertEqual(DictationTextProcessor.process("a new line", enabled: false), "a new line")
    }

    func testEmptyAndWhitespace() {
        XCTAssertEqual(run(""), "")
        XCTAssertEqual(run("   "), "   ")
    }
}

// MARK: - Output routing

@MainActor
final class DictationOutputRouterTests: LocalizedTestCase {
    private final class Calls {
        var copied: [String] = []
        var shelved: [String] = []
        var inserted: [String] = []
    }

    private func router(canInsert: Bool = true, insertSucceeds: Bool = true, calls: Calls) -> DictationOutputRouter {
        DictationOutputRouter(environment: DictationOutputEnvironment(
            canInsert: { canInsert },
            insert: { text in calls.inserted.append(text); return insertSucceeds },
            copy: { calls.copied.append($0) },
            addToShelf: { calls.shelved.append($0) }))
    }

    func testRoutingTable() async {
        let calls = Calls()
        var outcome = await router(calls: calls).route("merhaba", to: .activeApp)
        XCTAssertEqual(outcome, .inserted)
        XCTAssertEqual(calls.inserted, ["merhaba"])
        XCTAssertTrue(calls.copied.isEmpty)
        XCTAssertNil(outcome.toastMessage)

        outcome = await router(calls: calls).route("panoya", to: .clipboard)
        XCTAssertEqual(outcome, .copied)
        XCTAssertEqual(calls.copied, ["panoya"])
        XCTAssertNotNil(outcome.toastMessage)

        outcome = await router(calls: calls).route("rafa", to: .shelf)
        XCTAssertEqual(outcome, .shelved)
        XCTAssertEqual(calls.shelved, ["rafa"])
    }

    func testFallsBackToCopyWithoutAccessibility() async {
        let calls = Calls()
        let outcome = await router(canInsert: false, calls: calls).route("metin", to: .activeApp)
        XCTAssertEqual(outcome, .copiedInstead(.accessibilityMissing))
        XCTAssertTrue(outcome.isFallback)
        XCTAssertTrue(calls.inserted.isEmpty)
        XCTAssertEqual(calls.copied, ["metin"])
        XCTAssertTrue(outcome.toastMessage?.contains("Erişilebilirlik") == true)
    }

    func testFallsBackToCopyWhenPasteFails() async {
        let calls = Calls()
        let outcome = await router(insertSucceeds: false, calls: calls).route("metin", to: .activeApp)
        XCTAssertEqual(outcome, .copiedInstead(.insertFailed))
        XCTAssertEqual(calls.inserted, ["metin"])
        XCTAssertEqual(calls.copied, ["metin"])
        XCTAssertNotNil(outcome.toastMessage)
    }

    func testEmptyTextGoesNowhere() async {
        let calls = Calls()
        for target in DictationOutputTarget.allCases {
            let outcome = await router(calls: calls).route("  \n ", to: target)
            XCTAssertEqual(outcome, .empty)
        }
        XCTAssertTrue(calls.copied.isEmpty && calls.shelved.isEmpty && calls.inserted.isEmpty)
    }
}

// MARK: - Languages

final class DictationLanguageTests: LocalizedTestCase {
    private let supported = ["tr-TR", "en-US", "en-GB", "de-DE", "fr-FR", "en-US"]
    private let onDevice: Set<String> = ["tr-TR", "en-US", "en-GB", "fr-FR"]

    private var options: [DictationLanguageOption] {
        DictationLanguageCatalog.options(supported: supported, hasOnDeviceModel: { onDevice.contains($0) },
                                         displayLocale: Locale(identifier: "tr"))
    }

    func testListKeepsOnlyOnDeviceLanguagesWithoutDuplicates() {
        let ids = options.map(\.id)
        XCTAssertEqual(Set(ids), ["tr_TR", "en_US", "en_GB", "fr_FR"])
        XCTAssertEqual(ids.count, 4)
        XCTAssertFalse(ids.contains("de_DE"))
    }

    func testNamesAreLocalizedAndSorted() {
        let names = options.map(\.name)
        XCTAssertTrue(names.contains { $0.hasPrefix("Türkçe") })
        XCTAssertTrue(names.contains { $0.hasPrefix("Fransızca") })
        XCTAssertEqual(names, names.sorted { $0.localizedCaseInsensitiveCompare($1) == .orderedAscending })
    }

    func testChipCode() {
        XCTAssertEqual(DictationLanguageOption(id: "tr_TR", name: "").chipCode, "TR")
        XCTAssertEqual(DictationLanguageOption(id: "en_GB", name: "").chipCode, "EN")
    }

    func testDefaultFollowsPreferredLanguage() {
        XCTAssertEqual(DictationLanguageCatalog.defaultOption(preferred: ["tr-TR", "en-US"], options: options)?.id, "tr_TR")
        XCTAssertEqual(DictationLanguageCatalog.defaultOption(preferred: ["fr"], options: options)?.id, "fr_FR")
        XCTAssertEqual(DictationLanguageCatalog.defaultOption(preferred: ["en-GB"], options: options)?.id, "en_GB")
        XCTAssertEqual(DictationLanguageCatalog.defaultOption(preferred: ["tr"], options: options)?.id, "tr_TR")
    }

    func testDefaultSkipsLanguagesWithoutModelThenUsesEnglish() {
        // German is supported by the system but has no on-device model: it must not be picked.
        XCTAssertEqual(DictationLanguageCatalog.defaultOption(preferred: ["de-DE", "tr-TR"], options: options)?.id, "tr_TR")
        XCTAssertEqual(DictationLanguageCatalog.defaultOption(preferred: ["de-DE", "ja-JP"], options: options)?.id, "en_US")
    }

    func testDefaultFallsBackToFirstWhenNoEnglishAndHandlesEmpty() {
        let only = [DictationLanguageOption(id: "fr_FR", name: "Fransızca")]
        XCTAssertEqual(DictationLanguageCatalog.defaultOption(preferred: ["ja"], options: only)?.id, "fr_FR")
        XCTAssertNil(DictationLanguageCatalog.defaultOption(preferred: ["tr"], options: []))
    }

    func testStoredChoiceWinsOnlyWhenStillAvailable() {
        XCTAssertEqual(DictationLanguageCatalog.resolve(storedID: "fr-FR", preferred: ["tr"], options: options)?.id, "fr_FR")
        XCTAssertEqual(DictationLanguageCatalog.resolve(storedID: "de_DE", preferred: ["tr"], options: options)?.id, "tr_TR")
        XCTAssertEqual(DictationLanguageCatalog.resolve(storedID: nil, preferred: ["tr"], options: options)?.id, "tr_TR")
    }
}

// MARK: - Settings

@MainActor
final class DictationSettingsTests: LocalizedTestCase {
    private func makeDefaults() throws -> UserDefaults {
        try XCTUnwrap(InMemoryTestDefaults(suiteName: "dictation-\(UUID().uuidString)"))
    }

    func testDefaults() throws {
        let model = DictationSettingsModel(store: FeatureDefaults(featureID: "dictation", defaults: try makeDefaults()))
        XCTAssertEqual(model.mode, .toggle)
        XCTAssertEqual(model.output, .activeApp)
        XCTAssertEqual(model.silenceTimeout, .off)
        XCTAssertTrue(model.spokenCommands)
        XCTAssertEqual(model.languageID, "")
        XCTAssertEqual(model.microphoneUID, "")
        XCTAssertEqual(model.hotkey, Hotkey(keyCode: UInt32(kVK_ANSI_D), modifiers: UInt32(controlKey | optionKey)))
        XCTAssertEqual(model.hotkey?.displayString, "⌃⌥D")
    }

    func testValuesPersist() throws {
        let defaults = try makeDefaults()
        let store = FeatureDefaults(featureID: "dictation", defaults: defaults)
        let model = DictationSettingsModel(store: store)
        model.languageID = "en_US"
        model.microphoneUID = "usb-mic"
        model.mode = .hold
        model.output = .shelf
        model.silenceTimeout = .fiveSeconds
        model.spokenCommands = false
        let custom = Hotkey(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey))
        model.setHotkey(custom)

        let reloaded = DictationSettingsModel(store: FeatureDefaults(featureID: "dictation", defaults: defaults))
        XCTAssertEqual(reloaded.languageID, "en_US")
        XCTAssertEqual(reloaded.microphoneUID, "usb-mic")
        XCTAssertEqual(reloaded.mode, .hold)
        XCTAssertEqual(reloaded.output, .shelf)
        XCTAssertEqual(reloaded.silenceTimeout, .fiveSeconds)
        XCTAssertFalse(reloaded.spokenCommands)
        XCTAssertEqual(reloaded.hotkey, custom)
        XCTAssertTrue(defaults.dictionaryRepresentation().keys.contains { $0.hasPrefix("feature.dictation.") })
    }

    func testClearedHotkeyStaysCleared() throws {
        let defaults = try makeDefaults()
        let model = DictationSettingsModel(store: FeatureDefaults(featureID: "dictation", defaults: defaults))
        model.setHotkey(nil)
        let reloaded = DictationSettingsModel(store: FeatureDefaults(featureID: "dictation", defaults: defaults))
        XCTAssertNil(reloaded.hotkey)
    }

    func testResettingLanguageToAutoRemovesStoredValue() throws {
        let defaults = try makeDefaults()
        let model = DictationSettingsModel(store: FeatureDefaults(featureID: "dictation", defaults: defaults))
        model.languageID = "tr_TR"
        model.languageID = ""
        XCTAssertNil(defaults.object(forKey: "feature.dictation.language"))
    }

    func testResolvedLanguageUsesLoadedList() throws {
        let model = DictationSettingsModel(store: FeatureDefaults(featureID: "dictation", defaults: try makeDefaults()))
        XCTAssertNil(model.resolvedLanguage(preferred: ["tr"]))
        model.setLanguages([turkish, english])
        XCTAssertEqual(model.resolvedLanguage(preferred: ["tr-TR"]), turkish)
        model.languageID = "en_US"
        XCTAssertEqual(model.resolvedLanguage(preferred: ["tr-TR"]), english)
    }

    func testSettingsEnumTitlesAreLocalized() {
        XCTAssertEqual(DictationOutputTarget.activeApp.title, "Etkin uygulamaya yaz")
        XCTAssertEqual(DictationTriggerMode.hold.title, "Basılı tut ve konuş")
        XCTAssertEqual(DictationSilenceTimeout.twoSeconds.seconds, 2)
        XCTAssertNil(DictationSilenceTimeout.off.seconds)
    }
}

// MARK: - Transcript tail

final class DictationTranscriptTailTests: XCTestCase {
    func testShortTextIsOneLine() {
        let tail = DictationTranscriptTail.make(from: "merhaba dünya")
        XCTAssertEqual(tail.lines, ["merhaba dünya"])
        XCTAssertFalse(tail.hasEarlier)
    }

    func testEmptyText() {
        XCTAssertEqual(DictationTranscriptTail.make(from: "").lines, [])
        XCTAssertEqual(DictationTranscriptTail.make(from: "  \n ").lines, [])
    }

    func testLongTextKeepsOnlyTheLastTwoLinesWithinWidth() {
        let words = (1...200).map { "kelime\($0)" }
        let tail = DictationTranscriptTail.make(from: words.joined(separator: " "), maxLines: 2, charactersPerLine: 40)
        XCTAssertEqual(tail.lines.count, 2)
        XCTAssertTrue(tail.hasEarlier)
        XCTAssertTrue(tail.lines.allSatisfy { $0.count <= 40 })
        XCTAssertTrue(tail.lines.last?.hasSuffix("kelime200") == true)
        // No word is cut: every visible word is intact.
        let visible = tail.lines.joined(separator: " ").split(separator: " ").map(String.init)
        XCTAssertTrue(visible.allSatisfy { words.contains($0) })
    }

    func testBreaksStartNewLines() {
        let tail = DictationTranscriptTail.make(from: "bir\n\nüç dört", maxLines: 2, charactersPerLine: 40)
        XCTAssertEqual(tail.lines, ["", "üç dört"])
        XCTAssertTrue(tail.hasEarlier)
    }

    func testWordLongerThanALineIsSplit() {
        let tail = DictationTranscriptTail.make(from: String(repeating: "a", count: 100), maxLines: 2, charactersPerLine: 30)
        XCTAssertEqual(tail.lines.count, 2)
        XCTAssertTrue(tail.lines.allSatisfy { $0.count <= 30 })
        XCTAssertTrue(tail.hasEarlier)
    }

    func testStitcher() {
        var stitcher = DictationTranscriptStitcher()
        stitcher.update("  bir iki ")
        XCTAssertEqual(stitcher.text, "bir iki")
        stitcher.commitCurrent()
        stitcher.commitCurrent()
        stitcher.update("üç")
        XCTAssertEqual(stitcher.text, "bir iki üç")
    }
}

// MARK: - Feature wiring (hotkey behaviours)

@MainActor
final class DictationFeatureTests: LocalizedTestCase {
    private var registrar = HotkeyStub()
    private var engines: [FakeDictationEngine] = []
    private var presenter = FakePresenter()
    private var shelved: [String] = []
    private var copied: [String] = []
    private var inserted: [String] = []
    private var defaults: UserDefaults!
    private var feature: DictationFeature!
    private let hotkey = Hotkey(keyCode: UInt32(kVK_ANSI_D), modifiers: UInt32(controlKey | optionKey))

    override func setUp() async throws {
        try await super.setUp()
        registrar = HotkeyStub()
        engines = []
        presenter = FakePresenter()
        shelved = []; copied = []; inserted = []
        defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "dictation-feature-\(UUID().uuidString)"))
        feature = DictationFeature(
            engineFactory: { [unowned self] in
                let engine = FakeDictationEngine()
                engines.append(engine)
                return engine
            },
            presenter: presenter,
            languageLoader: { [turkish, english] in [turkish, english] },
            outputEnvironment: { [unowned self] _ in
                DictationOutputEnvironment(canInsert: { true },
                                           insert: { [unowned self] in inserted.append($0); return true },
                                           copy: { [unowned self] in copied.append($0) },
                                           addToShelf: { [unowned self] in shelved.append($0) })
            })
        var context = FeatureContext.testing(defaults: defaults)
        context.hotkeys = GlobalHotkeyCenter(registrar: registrar)
        feature.start(context: context)
        feature.settings.setLanguages([turkish, english])
    }

    override func tearDown() async throws {
        feature.stop()
        try await super.tearDown()
    }

    private func press() { registrar.fire(hotkey, pressed: true) }
    private func release() { registrar.fire(hotkey, pressed: false) }

    func testMetadata() {
        XCTAssertEqual(feature.id, "dictation")
        XCTAssertEqual(feature.title, "Sesten yazıya")
        XCTAssertEqual(feature.category, .productivity)
        XCTAssertFalse(feature.defaultEnabled)
        XCTAssertEqual(feature.requirements, [.microphone, .speechRecognition])
        XCTAssertEqual(feature.paletteCommands().map(\.title), ["Dikteyi başlat", "Dikteyi bitir", "Ses dosyasını yazıya çevir…"])
        XCTAssertTrue(FeatureRegistry.makeAll().contains { $0.id == "dictation" })
    }

    func testDefaultHotkeyIsRegistered() {
        XCTAssertEqual(registrar.registered.values.first, hotkey)
    }

    func testToggleModeStartsOnFirstPressAndFinishesOnSecond() async {
        feature.settings.output = .clipboard
        press()
        XCTAssertEqual(engines.count, 1)
        XCTAssertNotNil(engines[0].starts.first)
        engines[0].emit(.started)
        engines[0].emit(.partial("merhaba dünya"))
        release()
        XCTAssertTrue(feature.isDictating, "Bırakmak aç/kapat modunda bitirmemeli")
        XCTAssertEqual(engines[0].stopCount, 0)
        press()
        XCTAssertEqual(engines[0].stopCount, 1)
        await feature.routingTask?.value
        XCTAssertEqual(copied, ["merhaba dünya"])
        XCTAssertFalse(feature.isDictating)
    }

    func testHoldModeStartsOnPressAndFinishesOnRelease() async {
        feature.settings.mode = .hold
        feature.settings.output = .shelf
        press()
        engines[0].emit(.started)
        engines[0].emit(.partial("basılı tutarak"))
        press()
        XCTAssertEqual(engines.count, 1, "Basılıyken ikinci basış yeni dikte başlatmamalı")
        XCTAssertEqual(engines[0].stopCount, 0)
        release()
        XCTAssertEqual(engines[0].stopCount, 1)
        await feature.routingTask?.value
        XCTAssertEqual(shelved, ["basılı tutarak"])
    }

    func testHoldReleasedBeforeMicrophoneIsReadyStillFinishes() async {
        feature.settings.mode = .hold
        feature.settings.output = .clipboard
        press()
        release()
        XCTAssertEqual(engines[0].stopCount, 0)
        engines[0].emit(.started)
        XCTAssertEqual(engines[0].stopCount, 1)
        await feature.routingTask?.value
        XCTAssertEqual(feature.lastOutcome, .empty)
        XCTAssertEqual(presenter.toasts.count, 1)
    }

    func testDefaultOutputInsertsIntoTheActiveApp() async {
        press()
        engines[0].emit(.started)
        engines[0].emit(.partial("yaz bunu"))
        press()
        await feature.routingTask?.value
        XCTAssertEqual(inserted, ["yaz bunu"])
        XCTAssertEqual(feature.lastOutcome, .inserted)
        XCTAssertTrue(presenter.toasts.isEmpty)
    }

    func testSettingsAreReadWhenTheNextDictationStarts() {
        feature.settings.languageID = "en_US"
        feature.settings.microphoneUID = "usb"
        press()
        XCTAssertEqual(engines[0].starts.first, DictationEngineConfiguration(
            localeIdentifier: "en_US", languageName: "English (United States)", microphoneUID: "usb"))
    }

    func testPaletteCommandsStartAndFinish() async {
        feature.settings.output = .clipboard
        let commands = feature.paletteCommands()
        commands[0].action()
        XCTAssertTrue(feature.isDictating)
        engines[0].emit(.started)
        engines[0].emit(.partial("palette"))
        commands[1].action()
        await feature.routingTask?.value
        XCTAssertEqual(copied, ["palette"])
    }

    func testStopCancelsARunningDictation() {
        press()
        engines[0].emit(.started)
        feature.stop()
        XCTAssertGreaterThanOrEqual(engines[0].cancelCount, 1)
        XCTAssertFalse(feature.isDictating)
        XCTAssertTrue(registrar.registered.isEmpty)
    }

    func testChangingTheHotkeyReRegisters() {
        let custom = Hotkey(keyCode: UInt32(kVK_ANSI_K), modifiers: UInt32(cmdKey | shiftKey))
        feature.settings.setHotkey(custom)
        XCTAssertEqual(registrar.registered.count, 1)
        XCTAssertEqual(registrar.registered.values.first, custom)
        press()
        XCTAssertTrue(engines.isEmpty)
        registrar.fire(custom, pressed: true)
        XCTAssertEqual(engines.count, 1)
    }

    func testFailureLeavesTheErrorVisible() {
        press()
        engines[0].emit(.failed(.recognizerUnavailable))
        XCTAssertFalse(feature.isDictating)
        XCTAssertEqual(presenter.shown, 1)
        XCTAssertEqual(feature.session?.state, .failed(.recognizerUnavailable))
    }
}

// MARK: - File transcription model

@MainActor
final class DictationFileTranscriptionModelTests: LocalizedTestCase {
    private func waitForPhaseChange(_ model: DictationFileTranscriptionModel) async {
        for _ in 0..<200 where model.phase == .working { try? await Task.sleep(for: .milliseconds(10)) }
    }

    func testSuccessfulTranscriptionOffersCopyShelfAndSave() async {
        let url = URL(fileURLWithPath: "/tmp/Toplantı kaydı.m4a")
        let model = DictationFileTranscriptionModel(url: url, language: turkish,
                                                    transcriber: StubTranscriber(result: .success("  Merhaba dünya.  ")))
        var copied: String?
        var shelved: String?
        var saved: (String, URL)?
        model.onCopy = { copied = $0 }
        model.onAddToShelf = { shelved = $0 }
        model.onSave = { text, source in saved = (text, source); return URL(fileURLWithPath: "/tmp/x.txt") }
        model.start()
        await waitForPhaseChange(model)
        XCTAssertEqual(model.phase, .done)
        XCTAssertEqual(model.text, "Merhaba dünya.")
        XCTAssertEqual(model.progress, 1)
        model.copy(); model.addToShelf(); model.save()
        XCTAssertEqual(copied, "Merhaba dünya.")
        XCTAssertEqual(shelved, "Merhaba dünya.")
        XCTAssertEqual(saved?.0, "Merhaba dünya.")
        XCTAssertEqual(saved?.1, url)
        XCTAssertEqual(DictationFileTranscriptionModel.suggestedFileName(for: url), "Toplantı kaydı.txt")
    }

    func testFailureIsShownWithItsMessage() async {
        let failure = DictationFailure.onDeviceUnavailable(languageName: "Türkçe")
        let model = DictationFileTranscriptionModel(url: URL(fileURLWithPath: "/tmp/a.mp3"), language: turkish,
                                                    transcriber: StubTranscriber(result: .failure(failure)))
        model.start()
        await waitForPhaseChange(model)
        XCTAssertEqual(model.phase, .failed(failure.message))
        model.copy()
        XCTAssertNil(model.note)
    }
}

// MARK: - Rendering

@MainActor
final class DictationRenderTests: LocalizedTestCase {
    private func brightPixels(_ rep: NSBitmapImageRep, x: Range<Int>, y: Range<Int>) -> Int {
        var count = 0
        for column in x where column >= 0 && column < rep.pixelsWide {
            for row in y where row >= 0 && row < rep.pixelsHigh {
                guard let color = rep.colorAt(x: column, y: row)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.5 else { continue }
                if color.redComponent + color.greenComponent + color.blueComponent > 0.9 { count += 1 }
            }
        }
        return count
    }

    private func assertEmptyMargin(_ rep: NSBitmapImageRep, band: Int, file: StaticString = #filePath, line: UInt = #line, _ label: String) {
        let w = rep.pixelsWide, h = rep.pixelsHigh
        XCTAssertEqual(brightPixels(rep, x: 0..<band, y: 0..<h), 0, "\(label): sol kenar", file: file, line: line)
        XCTAssertEqual(brightPixels(rep, x: (w - band)..<w, y: 0..<h), 0, "\(label): sağ kenar", file: file, line: line)
        XCTAssertEqual(brightPixels(rep, x: 0..<w, y: 0..<band), 0, "\(label): üst kenar", file: file, line: line)
        XCTAssertEqual(brightPixels(rep, x: 0..<w, y: (h - band)..<h), 0, "\(label): alt kenar", file: file, line: line)
    }

    private func makeSession(_ prepare: (DictationSession, FakeDictationEngine) -> Void) -> DictationSession {
        let engine = FakeDictationEngine()
        let session = DictationSession(engine: engine, language: turkish)
        session.begin()
        prepare(session, engine)
        return session
    }

    private var longText: String {
        (1...60).map { "uzunkelime\($0)" }.joined(separator: " ") + " ve burada bitiyor"
    }

    func testCapsuleRendersInEveryStateInsideItsBounds() throws {
        let languages = [turkish, english]
        let states: [(String, DictationSession)] = [
            ("hazırlanıyor", makeSession { _, _ in }),
            ("dinliyor boş", makeSession { _, engine in engine.emit(.started) }),
            ("dinliyor uzun", makeSession { _, engine in
                engine.emit(.started)
                for step in 0..<28 { engine.emit(.level(Float(step % 7) / 7)) }
                engine.emit(.partial(self.longText))
            }),
            ("dinliyor kısa", makeSession { _, engine in engine.emit(.started); engine.emit(.partial("merhaba")) }),
            ("bitiriyor", makeSession { session, engine in
                engine.answersStopImmediately = false
                engine.emit(.started); engine.emit(.partial("son sözler")); session.finish()
            }),
            ("bitti", makeSession { session, engine in engine.emit(.started); engine.emit(.partial("tamam")); session.finish() }),
            ("iptal", makeSession { session, engine in engine.emit(.started); session.cancel() }),
            ("hata", makeSession { _, engine in
                engine.emit(.failed(DictationFailure(message: PermissionCenter.microphoneDeniedMessage, permission: .microphone)))
            }),
            ("hata modelsiz", makeSession { _, engine in engine.emit(.failed(.onDeviceUnavailable(languageName: "Türkçe (Türkiye)"))) })
        ]
        let size = DictationCapsuleView.size
        for (label, session) in states {
            let rep = try renderTestBitmap(
                AnyView(DictationCapsuleView(session: session, languages: languages).background(Color.black)),
                size: NSSize(width: size.width + 20, height: size.height + 20), scale: 1,
                appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2)
            XCTAssertGreaterThan(brightPixels(rep, x: 0..<rep.pixelsWide, y: 0..<rep.pixelsHigh), 150, "\(label): kapsül boş çizildi")
            assertEmptyMargin(rep, band: 8, label)
            // Long text must stop before the right padding.
            XCTAssertEqual(brightPixels(rep, x: (rep.pixelsWide - 10 - 18)..<(rep.pixelsWide - 10 - 4), y: 10 + 50..<(10 + 82)), 0,
                           "\(label): metin sağ kenara taştı")
        }
    }

    func testCapsuleSizeIsFixedAcrossStates() {
        for session in [makeSession { _, _ in }, makeSession { _, engine in engine.emit(.started); engine.emit(.partial(self.longText)) }] {
            let host = NSHostingView(rootView: DictationCapsuleView(session: session))
            XCTAssertEqual(host.fittingSize.width, DictationCapsuleView.size.width, accuracy: 0.5)
            XCTAssertEqual(host.fittingSize.height, DictationCapsuleView.size.height, accuracy: 0.5)
        }
    }

    func testToastRenders() throws {
        let size = DictationToastView.size
        for (message, warning) in [("Panoya kopyalandı.", false),
                                   (DictationOutcome.copiedInstead(.accessibilityMissing).toastMessage ?? "", true)] {
            let rep = try renderTestBitmap(
                AnyView(DictationToastView(message: message, isWarning: warning).background(Color.black)),
                size: NSSize(width: size.width + 20, height: size.height + 20), scale: 1,
                appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2)
            XCTAssertGreaterThan(brightPixels(rep, x: 0..<rep.pixelsWide, y: 0..<rep.pixelsHigh), 100)
            assertEmptyMargin(rep, band: 8, message)
        }
    }

    func testFileTranscriptionWindowFitsAtMinimumAndDefaultSizes() throws {
        let long = (1...250).map { "kelime\($0)" }.joined(separator: " ")
        let url = URL(fileURLWithPath: "/tmp/çok uzun bir toplantı kaydı dosya adı örneği 2026-11-05 final son hali.m4a")
        let sizes = [DictationFileTranscriptionView.minimumSize, DictationFileTranscriptionView.defaultSize]
        for size in sizes {
            for state in ["çalışıyor", "bitti", "hata"] {
                let transcriber: StubTranscriber
                switch state {
                case "hata": transcriber = StubTranscriber(result: .failure(.onDeviceUnavailable(languageName: "Türkçe (Türkiye)")))
                default: transcriber = StubTranscriber(result: .success(long))
                }
                let model = DictationFileTranscriptionModel(url: url, language: turkish, transcriber: transcriber)
                if state != "çalışıyor" {
                    model.start()
                    for _ in 0..<200 where model.phase == .working { RunLoop.main.run(until: Date().addingTimeInterval(0.01)) }
                }
                let view = AppWindowShell(title: "Ses dosyasını yazıya çevir", symbol: "waveform.badge.mic", onClose: {}) {
                    DictationFileTranscriptionView(model: model)
                }
                let rep = try renderTestBitmap(AnyView(view.background(Color.black)),
                                               size: NSSize(width: size.width, height: size.height), scale: 1,
                                               appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.3)
                let label = "\(Int(size.width))x\(Int(size.height)) \(state)"
                XCTAssertGreaterThan(brightPixels(rep, x: 0..<rep.pixelsWide, y: 0..<rep.pixelsHigh), 300, "\(label): boş çizildi")
                // The content keeps clear of the left and right edges (padding is 22 pt).
                let h = rep.pixelsHigh, w = rep.pixelsWide
                XCTAssertEqual(brightPixels(rep, x: 0..<10, y: 40..<(h - 40)), 0, "\(label): sol taşma")
                XCTAssertEqual(brightPixels(rep, x: (w - 10)..<w, y: 40..<(h - 40)), 0, "\(label): sağ taşma")
                XCTAssertEqual(brightPixels(rep, x: 40..<(w - 40), y: (h - 8)..<h), 0, "\(label): alt taşma")
                model.cancel()
            }
        }
    }
}
