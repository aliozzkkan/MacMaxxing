import AppKit
import AVFoundation
import Foundation
import MacMaxxingCore
import Speech
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Transcriber

protocol DictationFileTranscribing: Sendable {
    /// Transcribes on this Mac only. `progress` reports 0...1.
    func transcribe(url: URL, language: DictationLanguageOption, progress: @escaping @Sendable (Double) -> Void) async throws -> String
}

private final class FileRecognitionBox: @unchecked Sendable {
    private let lock = NSLock()
    private var task: SFSpeechRecognitionTask?
    private var finished = false

    func set(_ task: SFSpeechRecognitionTask) {
        lock.lock(); defer { lock.unlock() }
        self.task = task
    }

    /// True for the first caller only.
    func claim() -> Bool {
        lock.lock(); defer { lock.unlock() }
        if finished { return false }
        finished = true
        return true
    }

    func cancel() {
        lock.lock()
        let current = task
        lock.unlock()
        current?.cancel()
    }
}

struct SpeechFileTranscriber: DictationFileTranscribing {
    func transcribe(url: URL, language: DictationLanguageOption, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        var status = SFSpeechRecognizer.authorizationStatus()
        if status == .notDetermined {
            status = await withCheckedContinuation { continuation in
                SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
            }
        }
        if let failure = PermissionCenter.speechFailure(for: status) {
            throw DictationFailure(message: failure.message, permission: failure.opensSettings ? .speechRecognition : nil)
        }
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: language.id)),
              recognizer.supportsOnDeviceRecognition else {
            throw DictationFailure.onDeviceUnavailable(languageName: language.name)
        }
        guard recognizer.isAvailable else { throw DictationFailure.recognizerUnavailable }

        let duration = (try? await AVURLAsset(url: url).load(.duration).seconds) ?? 0
        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = true
        request.requiresOnDeviceRecognition = true
        request.addsPunctuation = true
        request.taskHint = .dictation

        let box = FileRecognitionBox()
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<String, Error>) in
                let task = recognizer.recognitionTask(with: request) { result, error in
                    if let result {
                        if duration > 0, let last = result.bestTranscription.segments.last {
                            progress(min(0.99, (last.timestamp + last.duration) / duration))
                        }
                        if result.isFinal, box.claim() {
                            continuation.resume(returning: result.bestTranscription.formattedString)
                        }
                    } else if let error, box.claim() {
                        continuation.resume(throwing: error)
                    }
                }
                box.set(task)
            }
        } onCancel: {
            box.cancel()
        }
    }
}

// MARK: - Model

@MainActor
final class DictationFileTranscriptionModel: ObservableObject {
    enum Phase: Equatable {
        case working
        case done
        case failed(String)
    }

    let url: URL
    let language: DictationLanguageOption
    @Published private(set) var phase: Phase = .working
    @Published private(set) var progress: Double = 0
    @Published var text = ""
    @Published private(set) var note: String?

    var onCopy: (String) -> Void = { _ in }
    var onAddToShelf: (String) -> Void = { _ in }
    var onSave: (String, URL) -> URL? = { _, _ in nil }
    var onDismiss: () -> Void = {}

    private let transcriber: DictationFileTranscribing
    private var job: Task<Void, Never>?

    init(url: URL, language: DictationLanguageOption, transcriber: DictationFileTranscribing) {
        self.url = url
        self.language = language
        self.transcriber = transcriber
    }

    func start() {
        guard job == nil else { return }
        phase = .working
        progress = 0
        job = Task { [weak self] in
            guard let self else { return }
            do {
                let result = try await transcriber.transcribe(url: url, language: language) { [weak self] value in
                    Task { @MainActor in self?.progress = max(self?.progress ?? 0, value) }
                }
                guard !Task.isCancelled else { return }
                text = result.trimmingCharacters(in: .whitespacesAndNewlines)
                progress = 1
                phase = .done
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let message = (error as? DictationFailure)?.message ?? error.localizedDescription
                phase = .failed(message)
            }
        }
    }

    func cancel() {
        job?.cancel()
        job = nil
    }

    /// "Vazgeç": stops the job and closes the window.
    func dismiss() {
        cancel()
        onDismiss()
    }

    func copy() {
        guard !text.isEmpty else { return }
        onCopy(text)
        note = L10n.tr("Panoya kopyalandı.")
    }

    func addToShelf() {
        guard !text.isEmpty else { return }
        onAddToShelf(text)
        note = L10n.tr("Rafa eklendi.")
    }

    func save() {
        guard !text.isEmpty else { return }
        if let saved = onSave(text, url) { note = L10n.tr("Kaydedildi: \(saved.lastPathComponent)") }
    }

    /// `kayıt.m4a` -> `kayıt.txt`.
    static func suggestedFileName(for source: URL) -> String {
        source.deletingPathExtension().lastPathComponent + ".txt"
    }
}

// MARK: - View

struct DictationFileTranscriptionView: View {
    static let defaultSize = CGSize(width: 560, height: 460)
    static let minimumSize = CGSize(width: 440, height: 340)

    @ObservedObject var model: DictationFileTranscriptionModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "waveform").foregroundStyle(.white.opacity(0.6))
                Text(verbatim: model.url.lastPathComponent)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(verbatim: model.language.name)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .lineLimit(1)
                    .padding(.horizontal, 9).padding(.vertical, 4)
                    .overlay(Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.8))
            }

            switch model.phase {
            case .working:
                workingBody
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            case .done:
                TextEditor(text: $model.text)
                    .scrollContentBackground(.hidden)
                    .font(.system(size: 13, design: .rounded))
                    .padding(8)
                    .background(.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(.white.opacity(0.12), lineWidth: 0.8))
                    .frame(maxHeight: .infinity)
                HStack(spacing: 8) {
                    Button { model.copy() } label: { Label(L10n.tr("Kopyala"), systemImage: "doc.on.doc") }
                    Button { model.addToShelf() } label: { Label(L10n.tr("Rafa ekle"), systemImage: "tray.and.arrow.down") }
                    Button { model.save() } label: { Label(L10n.tr("Metin dosyası olarak kaydet"), systemImage: "square.and.arrow.down") }
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            }

            HStack(spacing: 6) {
                Image(systemName: "lock.fill").font(.system(size: 9))
                Text(model.note ?? L10n.tr("Konuşma yalnızca bu Mac'te işlenir."))
                    .lineLimit(1)
            }
            .font(.system(size: 10, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(0.5))
        }
        .padding(.horizontal, 22).padding(.vertical, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var workingBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            Spacer(minLength: 0)
            Text(L10n.tr("Ses yazıya çevriliyor…"))
                .font(.system(size: 14, weight: .semibold, design: .rounded))
            ProgressView(value: model.progress)
                .progressViewStyle(.linear)
            HStack {
                Text(verbatim: "\(Int(model.progress * 100))%")
                    .font(.system(size: 11, weight: .medium, design: .rounded)).monospacedDigit()
                    .foregroundStyle(.white.opacity(0.6))
                Spacer()
                Button(L10n.tr("Vazgeç")) { model.dismiss() }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Window

@MainActor
final class DictationFileTranscriptionController {
    private var window: NSPanel?
    private var model: DictationFileTranscriptionModel?

    /// Asks for an audio or video file, then shows the progress window.
    func chooseAndTranscribe(language: DictationLanguageOption, transcriber: DictationFileTranscribing = SpeechFileTranscriber(),
                             copy: @escaping (String) -> Void, addToShelf: @escaping (String) -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        let panel = NSOpenPanel()
        panel.title = L10n.tr("Ses dosyasını yazıya çevir")
        panel.prompt = L10n.tr("Seç")
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.allowedContentTypes = [.audio, .audiovisualContent]
        guard AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK, let url = panel.url else { return }
        show(url: url, language: language, transcriber: transcriber, copy: copy, addToShelf: addToShelf)
    }

    func show(url: URL, language: DictationLanguageOption, transcriber: DictationFileTranscribing,
              copy: @escaping (String) -> Void, addToShelf: @escaping (String) -> Void) {
        close()
        let model = DictationFileTranscriptionModel(url: url, language: language, transcriber: transcriber)
        model.onCopy = copy
        model.onAddToShelf = addToShelf
        model.onSave = { text, source in Self.save(text, suggestedName: DictationFileTranscriptionModel.suggestedFileName(for: source)) }
        model.onDismiss = { [weak self] in self?.close() }
        self.model = model

        let size = DictationFileTranscriptionView.defaultSize
        let window = NSPanel(contentRect: NSRect(origin: .zero, size: size),
                             styleMask: [.titled, .closable, .resizable, .utilityWindow],
                             backing: .buffered, defer: false)
        window.title = L10n.tr("Ses dosyasını yazıya çevir")
        window.minSize = NSSize(width: DictationFileTranscriptionView.minimumSize.width,
                                height: DictationFileTranscriptionView.minimumSize.height)
        window.isReleasedWhenClosed = false
        AppWindowChrome.configure(window)
        window.contentView = AppWindowHostingView(rootView: AppWindowShell(
            title: L10n.tr("Ses dosyasını yazıya çevir"), symbol: "waveform.badge.mic",
            onClose: { [weak self] in self?.close() }
        ) { DictationFileTranscriptionView(model: model) })
        window.setContentSize(size)
        window.center()
        self.window = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        model.start()
    }

    func close() {
        model?.cancel()
        window?.orderOut(nil)
        window?.contentView = nil
        window = nil
        model = nil
    }

    private static func save(_ text: String, suggestedName: String) -> URL? {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.plainText]
        panel.nameFieldStringValue = suggestedName
        panel.canCreateDirectories = true
        guard AppWindowChrome.runModal(for: panel, operation: { panel.runModal() }) == .OK, let destination = panel.url else { return nil }
        do {
            try Data(text.utf8).write(to: destination, options: .atomic)
            return destination
        } catch {
            return nil
        }
    }
}
