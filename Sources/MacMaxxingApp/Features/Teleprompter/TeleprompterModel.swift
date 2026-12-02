import AppKit
import Combine
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

struct TeleprompterDocument: Codable, Equatable, Sendable {
    var pages: [String]
    var currentPageIndex: Int
    var speed: Double
    var fontSize: Double
    var opacity: Double
    var playbackMode: TeleprompterPlaybackMode
    var speechLocale: String
    var fontFamily: TeleprompterFontFamily
    var textColor: TeleprompterTextColor
}

actor TeleprompterDocumentIO {
    static let shared = TeleprompterDocumentIO()
    static let maximumDocumentBytes = 32 * 1_024 * 1_024
    enum Loaded: Sendable { case text(String), document(TeleprompterDocument) }

    func read(_ url: URL) async throws -> Loaded {
        try Task.checkCancellation()
        let data = try BoundedFileReader.read(url, maximumBytes: Self.maximumDocumentBytes)
        try Task.checkCancellation()
        if url.pathExtension.lowercased() == "txt" {
            guard let text = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadInapplicableStringEncoding) }
            return .text(text)
        }
        return .document(try JSONDecoder().decode(TeleprompterDocument.self, from: data))
    }

    func write(_ document: TeleprompterDocument, to url: URL) async throws {
        try Task.checkCancellation()
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        let data = try encoder.encode(document)
        guard data.count <= Self.maximumDocumentBytes else { throw CocoaError(.fileReadTooLarge) }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try Task.checkCancellation()
        try data.write(to: url, options: .atomic)
    }
}

extension UTType {
    static let macMaxxingTeleprompter = UTType(exportedAs: "com.macmaxxing.teleprompter")
}

@MainActor
final class TeleprompterModel: ObservableObject {
    private enum Key {
        static let script = "teleprompter.script"
        static let speed = "teleprompter.speed"
        static let fontSize = "teleprompter.fontSize"
        static let opacity = "teleprompter.opacity"
        static let playbackMode = "teleprompter.playbackMode"
        static let speechLocale = "teleprompter.speechLocale"
        static let selectedMicUID = "teleprompter.selectedMicUID"
        static let hideFromScreenShare = "teleprompter.hideFromScreenShare"
        static let windowWidth = "teleprompter.windowWidth"
        static let windowHeight = "teleprompter.windowHeight"
        static let fontFamily = "teleprompter.fontFamily"
        static let textColor = "teleprompter.textColor"
        static let windowMode = "teleprompter.windowMode"
        static let selectedDisplayID = "teleprompter.selectedDisplayID"
        static let isMuted = "teleprompter.isMuted"
        static let pages = "teleprompter.pages"
        static let currentPageIndex = "teleprompter.currentPageIndex"
        static let autoDetectLanguage = "teleprompter.autoDetectLanguage"
        static let autoAdvancePages = "teleprompter.autoAdvancePages"
        static let pageCountdownSeconds = "teleprompter.pageCountdownSeconds"
        static let pageTransition = "teleprompter.pageTransition"
        static let externalDisplayMode = "teleprompter.externalDisplayMode"
        static let externalDisplayID = "teleprompter.externalDisplayID"
        static let autoStartCameraRecording = "teleprompter.autoStartCameraRecording"
    }

    @Published var script: String {
        didSet {
            defaults.set(script, forKey: Key.script)
            if pages.indices.contains(currentPageIndex) {
                pages[currentPageIndex] = script
                persistPages()
            }
        }
    }
    @Published var speed: Double {
        didSet {
            let sanitized = TeleprompterConfiguration.sanitizedSpeed(speed)
            if speed != sanitized { speed = sanitized }
            defaults.set(sanitized, forKey: Key.speed)
        }
    }
    @Published var fontSize: Double {
        didSet {
            let sanitized = TeleprompterConfiguration.sanitizedFontSize(fontSize)
            if fontSize != sanitized { fontSize = sanitized }
            defaults.set(sanitized, forKey: Key.fontSize)
        }
    }
    @Published var opacity: Double {
        didSet {
            let sanitized = TeleprompterConfiguration.sanitizedOpacity(opacity)
            if opacity != sanitized { opacity = sanitized }
            defaults.set(sanitized, forKey: Key.opacity)
        }
    }
    @Published var playbackMode: TeleprompterPlaybackMode {
        didSet { defaults.set(playbackMode.rawValue, forKey: Key.playbackMode) }
    }
    @Published var speechLocale: String {
        didSet { defaults.set(speechLocale, forKey: Key.speechLocale) }
    }
    @Published var selectedMicUID: String {
        didSet { defaults.set(selectedMicUID, forKey: Key.selectedMicUID) }
    }
    @Published var hideFromScreenShare: Bool {
        didSet { defaults.set(hideFromScreenShare, forKey: Key.hideFromScreenShare) }
    }
    @Published var windowWidth: Double {
        didSet {
            let value = TeleprompterConfiguration.sanitizedWindowWidth(windowWidth)
            if value != windowWidth { windowWidth = value }
            defaults.set(value, forKey: Key.windowWidth)
        }
    }
    @Published var windowHeight: Double {
        didSet {
            let value = TeleprompterConfiguration.sanitizedWindowHeight(windowHeight)
            if value != windowHeight { windowHeight = value }
            defaults.set(value, forKey: Key.windowHeight)
        }
    }
    @Published var fontFamily: TeleprompterFontFamily {
        didSet { defaults.set(fontFamily.rawValue, forKey: Key.fontFamily) }
    }
    @Published var textColor: TeleprompterTextColor {
        didSet { defaults.set(textColor.rawValue, forKey: Key.textColor) }
    }
    @Published var windowMode: TeleprompterWindowMode {
        didSet { defaults.set(windowMode.rawValue, forKey: Key.windowMode) }
    }
    @Published var selectedDisplayID: UInt32 {
        didSet { defaults.set(Int(selectedDisplayID), forKey: Key.selectedDisplayID) }
    }
    @Published var isMuted: Bool {
        didSet { defaults.set(isMuted, forKey: Key.isMuted) }
    }
    @Published var autoDetectLanguage: Bool {
        didSet { defaults.set(autoDetectLanguage, forKey: Key.autoDetectLanguage) }
    }
    @Published private(set) var detectedLanguageName: String?
    @Published var autoAdvancePages: Bool {
        didSet { defaults.set(autoAdvancePages, forKey: Key.autoAdvancePages) }
    }
    @Published var pageCountdownSeconds: Int {
        didSet { defaults.set(pageCountdownSeconds, forKey: Key.pageCountdownSeconds) }
    }
    @Published var pageTransition: TeleprompterPageTransition {
        didSet { defaults.set(pageTransition.rawValue, forKey: Key.pageTransition) }
    }
    @Published private(set) var pageCountdownRemaining: Int?
    @Published var externalDisplayMode: TeleprompterExternalDisplayMode {
        didSet { defaults.set(externalDisplayMode.rawValue, forKey: Key.externalDisplayMode) }
    }
    @Published var externalDisplayID: UInt32 {
        didSet { defaults.set(Int(externalDisplayID), forKey: Key.externalDisplayID) }
    }
    @Published var autoStartCameraRecording: Bool {
        didSet { defaults.set(autoStartCameraRecording, forKey: Key.autoStartCameraRecording) }
    }
    @Published private(set) var pages: [String] = [""]
    @Published private(set) var currentPageIndex = 0
    @Published var isRunning = false
    @Published var isFinished = false
    @Published private(set) var restartToken = 0
    @Published private(set) var readingProgress: Double = 0
    @Published private(set) var sessionStartedAt: Date?
    @Published private(set) var documentName = L10n.tr("Adsız metin")
    private var speechRecognizerStorage: TeleprompterSpeechRecognizer?

    var speechRecognizer: TeleprompterSpeechRecognizer {
        if let speechRecognizerStorage {
            return speechRecognizerStorage
        }

        let recognizer = TeleprompterSpeechRecognizer()
        speechRecognizerStorage = recognizer
        return recognizer
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = AppPreferences.shared) {
        self.defaults = defaults
        script = defaults.string(forKey: Key.script) ?? ""
        speed = TeleprompterConfiguration.sanitizedSpeed(
            defaults.object(forKey: Key.speed) as? Double ?? TeleprompterConfiguration.defaultSpeed
        )
        fontSize = TeleprompterConfiguration.sanitizedFontSize(
            defaults.object(forKey: Key.fontSize) as? Double ?? TeleprompterConfiguration.defaultFontSize
        )
        opacity = TeleprompterConfiguration.sanitizedOpacity(
            defaults.object(forKey: Key.opacity) as? Double ?? TeleprompterConfiguration.defaultOpacity
        )
        playbackMode = TeleprompterPlaybackMode(
            rawValue: defaults.string(forKey: Key.playbackMode) ?? ""
        ) ?? .classic
        speechLocale = defaults.string(forKey: Key.speechLocale) ?? Locale.current.identifier
        selectedMicUID = defaults.string(forKey: Key.selectedMicUID) ?? ""
        hideFromScreenShare = defaults.bool(forKey: Key.hideFromScreenShare)
        windowWidth = TeleprompterConfiguration.sanitizedWindowWidth(
            defaults.object(forKey: Key.windowWidth) as? Double
                ?? TeleprompterConfiguration.defaultWindowWidth
        )
        windowHeight = TeleprompterConfiguration.sanitizedWindowHeight(
            defaults.object(forKey: Key.windowHeight) as? Double
                ?? TeleprompterConfiguration.defaultWindowHeight
        )
        fontFamily = TeleprompterFontFamily(
            rawValue: defaults.string(forKey: Key.fontFamily) ?? ""
        ) ?? .sans
        textColor = TeleprompterTextColor(
            rawValue: defaults.string(forKey: Key.textColor) ?? ""
        ) ?? .yellow
        windowMode = TeleprompterWindowMode(
            rawValue: defaults.string(forKey: Key.windowMode) ?? ""
        ) ?? .notch
        selectedDisplayID = UInt32(max(0, defaults.integer(forKey: Key.selectedDisplayID)))
        isMuted = defaults.bool(forKey: Key.isMuted)
        autoDetectLanguage = defaults.object(forKey: Key.autoDetectLanguage) as? Bool ?? true
        detectedLanguageName = nil
        autoAdvancePages = defaults.object(forKey: Key.autoAdvancePages) as? Bool ?? true
        pageCountdownSeconds = defaults.object(forKey: Key.pageCountdownSeconds) as? Int ?? 3
        pageTransition = TeleprompterPageTransition(
            rawValue: defaults.string(forKey: Key.pageTransition) ?? ""
        ) ?? .smooth
        pageCountdownRemaining = nil
        externalDisplayMode = TeleprompterExternalDisplayMode(
            rawValue: defaults.string(forKey: Key.externalDisplayMode) ?? ""
        ) ?? .off
        externalDisplayID = UInt32(max(0, defaults.integer(forKey: Key.externalDisplayID)))
        autoStartCameraRecording = defaults.bool(forKey: Key.autoStartCameraRecording)
        if let data = defaults.data(forKey: Key.pages),
           let savedPages = try? JSONDecoder().decode([String].self, from: data),
           !savedPages.isEmpty {
            pages = savedPages
            currentPageIndex = min(
                max(0, defaults.integer(forKey: Key.currentPageIndex)),
                savedPages.count - 1
            )
            script = savedPages[currentPageIndex]
        } else {
            pages = [script]
        }
    }

    var hasScript: Bool {
        !script.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var hasNextPage: Bool { currentPageIndex + 1 < pages.count }

    func addPage() {
        pages.append("")
        selectPage(pages.count - 1)
    }

    func deleteCurrentPage() {
        guard pages.count > 1 else {
            script = ""
            return
        }
        pages.remove(at: currentPageIndex)
        currentPageIndex = min(currentPageIndex, pages.count - 1)
        script = pages[currentPageIndex]
        persistPages()
    }

    func selectPage(_ index: Int) {
        guard pages.indices.contains(index) else { return }
        currentPageIndex = index
        defaults.set(index, forKey: Key.currentPageIndex)
        script = pages[index]
    }

    func replaceDocument(with document: TeleprompterDocument, name: String) {
        let loadedPages = document.pages.isEmpty ? [""] : document.pages
        pages = loadedPages
        currentPageIndex = min(max(0, document.currentPageIndex), loadedPages.count - 1)
        speed = document.speed
        fontSize = document.fontSize
        opacity = document.opacity
        playbackMode = document.playbackMode
        speechLocale = document.speechLocale
        fontFamily = document.fontFamily
        textColor = document.textColor
        script = loadedPages[currentPageIndex]
        documentName = name
        persistPages()
        detectLanguageIfNeeded()
    }

    func replaceWithPlainText(_ text: String, name: String) {
        pages = [text]
        currentPageIndex = 0
        script = text
        documentName = name
        persistPages()
        detectLanguageIfNeeded()
    }

    func documentSnapshot() -> TeleprompterDocument {
        TeleprompterDocument(
            pages: pages,
            currentPageIndex: currentPageIndex,
            speed: speed,
            fontSize: fontSize,
            opacity: opacity,
            playbackMode: playbackMode,
            speechLocale: speechLocale,
            fontFamily: fontFamily,
            textColor: textColor
        )
    }

    func markDocumentSaved(as name: String) {
        documentName = name
    }

    func setPageCountdown(_ value: Int?) {
        pageCountdownRemaining = value
    }

    @discardableResult
    func advanceToNextPage() -> Bool {
        guard hasNextPage else { return false }
        selectPage(currentPageIndex + 1)
        return true
    }

    private func persistPages() {
        guard let data = try? JSONEncoder().encode(pages) else { return }
        defaults.set(data, forKey: Key.pages)
        defaults.set(currentPageIndex, forKey: Key.currentPageIndex)
    }

    func restart() {
        isFinished = false
        readingProgress = 0
        sessionStartedAt = Date()
        restartToken += 1
        isRunning = true
    }

    func startSpeechIfNeeded() {
        detectLanguageIfNeeded()
        guard playbackMode.requiresMicrophone, !isMuted else {
            speechRecognizerStorage?.stop()
            return
        }
        speechRecognizer.start(
            with: script,
            mode: playbackMode,
            speechLocale: speechLocale,
            selectedMicUID: selectedMicUID
        )
    }

    func stopSpeech() {
        speechRecognizerStorage?.stop()
    }

    func updateReadingProgress(_ progress: Double) {
        let value = min(1, max(0, progress))
        guard abs(value - readingProgress) >= 0.005 || value == 0 || value == 1 else { return }
        readingProgress = value
    }

    func detectLanguageIfNeeded() {
        guard autoDetectLanguage, let result = TeleprompterLanguageDetection.detect(in: script) else {
            detectedLanguageName = nil
            return
        }
        speechLocale = result.localeIdentifier
        detectedLanguageName = result.displayName
    }

    #if DEBUG
    var hasPreparedSpeechRecognizerForTesting: Bool {
        speechRecognizerStorage != nil
    }
    #endif
}
