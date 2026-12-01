import AppKit
import Foundation
import MacMaxxingCore
import SwiftUI
@preconcurrency import Translation

enum QuickTranslateSupport {
    /// Apple's on-device Translation needs macOS 15; on macOS 14 the Çevir button is hidden.
    static var isAvailable: Bool {
        if #available(macOS 15.0, *) { return true }
        return false
    }
}

enum QuickTranslateLayout {
    static let width: CGFloat = 320
    static let minimumHeight: CGFloat = 196
    static let maximumHeight: CGFloat = 330

    /// The popover grows with the amount of text, then scrolls.
    static func height(forCharacters count: Int) -> CGFloat {
        let extra = CGFloat(min(max(count - 60, 0), 400)) * 0.35
        return min(maximumHeight, minimumHeight + extra)
    }
}

@MainActor
final class QuickTranslateModel: ObservableObject {
    enum Phase: Equatable {
        case loading
        case translated(String)
        case needsDownload
        case failed(String)
        case unavailable
    }

    let sourceText: String
    @Published var phase: Phase = .loading
    @Published private(set) var target: String
    @Published private(set) var requestToken = 0
    @Published private(set) var isDownloading = false
    let detectedCode: String?
    var onTargetChanged: (String) -> Void = { _ in }

    init(sourceText: String, rememberedTarget: String?, systemLanguages: [String] = Locale.preferredLanguages) {
        self.sourceText = sourceText
        let detected = QuickTranslateLanguages.detect(sourceText)
        detectedCode = detected
        target = QuickTranslateLanguages.target(remembered: rememberedTarget, detected: detected, systemLanguages: systemLanguages)
    }

    /// For previews and render tests.
    init(sourceText: String, phase: Phase, target: String = "tr", detected: String? = "en") {
        self.sourceText = sourceText
        self.phase = phase
        self.target = target
        detectedCode = detected
    }

    var preferredHeight: CGFloat { QuickTranslateLayout.height(forCharacters: sourceText.count) }

    var detectedLabel: String {
        detectedCode.map { QuickTranslateLanguages.displayName($0) } ?? L10n.tr("Algılanan dil")
    }

    var translatedText: String? {
        if case .translated(let text) = phase { return text }
        return nil
    }

    func selectTarget(_ code: String) {
        guard code != target else { return }
        target = code
        phase = .loading
        onTargetChanged(code)
        requestToken += 1
    }

    func requestDownload() {
        isDownloading = true
        phase = .loading
        requestToken += 1
    }

    /// Main-actor half of a translation run: checks the language pair and says whether to go on.
    @available(macOS 15.0, *)
    func beginRun() async -> Bool {
        phase = .loading
        guard !isDownloading else { return true }
        do {
            switch try await LanguageAvailability().status(for: sourceText, to: Locale.Language(identifier: target)) {
            case .installed: return true
            case .supported:
                phase = .needsDownload
                return false
            case .unsupported:
                phase = .unavailable
                return false
            @unknown default: return true
            }
        } catch {
            phase = .failed(error.localizedDescription)
            return false
        }
    }

    func finishRun(_ outcome: QuickTranslateOutcome) {
        isDownloading = false
        switch outcome {
        case .translated(let text): phase = .translated(text)
        case .failed(let reason): phase = .failed(reason)
        }
    }
}

enum QuickTranslateOutcome: Sendable {
    case translated(String)
    case failed(String)
}

@available(macOS 15.0, *)
enum QuickTranslateRunner {
    /// The session is not Sendable; all calls on it happen here, off the main actor.
    nonisolated static func perform(session: sending TranslationSession, text: String, download: Bool) async -> QuickTranslateOutcome {
        do {
            if download { try await session.prepareTranslation() }
            let response = try await session.translate(text)
            return .translated(response.targetText)
        } catch {
            return .failed(error.localizedDescription)
        }
    }
}

/// Hidden SwiftUI host for `translationTask`; kept in the view tree for the lifetime of the popover.
@available(macOS 15.0, *)
private struct QuickTranslateHost: View {
    @ObservedObject var model: QuickTranslateModel
    @State private var configuration: TranslationSession.Configuration?

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .translationTask(configuration) { session in
                guard await model.beginRun() else { return }
                let outcome = await QuickTranslateRunner.perform(session: session, text: model.sourceText,
                                                                 download: model.isDownloading)
                model.finishRun(outcome)
            }
            .onAppear { restart() }
            .onChange(of: model.requestToken) { _, _ in restart() }
    }

    private func restart() {
        let source = model.detectedCode.map { Locale.Language(identifier: $0) }
        let next = TranslationSession.Configuration(source: source, target: Locale.Language(identifier: model.target))
        if let current = configuration, current == next {
            configuration?.invalidate()
        } else {
            configuration = next
        }
    }
}

struct QuickTranslateView: View {
    @ObservedObject var model: QuickTranslateModel
    var onCopy: () -> Void = {}
    var onReplace: () -> Void = {}
    var onClose: () -> Void = {}
    /// Render tests turn the translation host off; it needs a live window.
    var hostsTranslation = true

    private let shape = RoundedRectangle(cornerRadius: 22, style: .continuous)

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            header
            Text(model.sourceText)
                .font(.system(size: 12, weight: .regular, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(3)
                .frame(maxWidth: .infinity, alignment: .leading)
            Divider().opacity(0.5)
            resultArea
            footer
        }
        .padding(14)
        .frame(width: QuickTranslateLayout.width, height: model.preferredHeight, alignment: .topLeading)
        .background { SelectionGlassBackground(shape: shape) }
        .overlay { shape.strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75) }
        .clipShape(shape)
        .overlay(alignment: .topLeading) {
            if hostsTranslation, #available(macOS 15.0, *) { QuickTranslateHost(model: model) }
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            Text(model.detectedLabel)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Image(systemName: "arrow.right")
                .font(.system(size: 9, weight: .bold))
                .foregroundStyle(.tertiary)
            Menu {
                ForEach(QuickTranslateLanguages.codes, id: \.self) { code in
                    Button {
                        model.selectTarget(code)
                    } label: {
                        if code == model.target { Label(QuickTranslateLanguages.displayName(code), systemImage: "checkmark") }
                        else { Text(QuickTranslateLanguages.displayName(code)) }
                    }
                }
            } label: {
                Text(QuickTranslateLanguages.displayName(model.target))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .lineLimit(1)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.visible)
            .fixedSize()
            .help(L10n.tr("Hedef dil"))
            Spacer(minLength: 4)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 22, height: 22)
                    .contentShape(Rectangle())
            }
            .buttonStyle(IslandButtonStyle())
            .help(L10n.tr("Kapat"))
            .accessibilityLabel(L10n.tr("Kapat"))
        }
    }

    @ViewBuilder
    private var resultArea: some View {
        switch model.phase {
        case .loading:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text(model.isDownloading ? L10n.tr("Dil paketi indiriliyor…") : L10n.tr("Çevriliyor…"))
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        case .translated(let text):
            ScrollView {
                Text(text)
                    .font(.system(size: 14, weight: .medium, design: .rounded))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        case .needsDownload:
            message(symbol: "arrow.down.circle", text: L10n.tr("Bu dil çifti için çeviri paketi indirilmeli. İndirme cihazda yapılır, metniniz gönderilmez."),
                    actionTitle: L10n.tr("Dil paketini indir"), action: { model.requestDownload() })
        case .failed(let reason):
            message(symbol: "exclamationmark.triangle", text: L10n.tr("Çeviri yapılamadı: \(reason)"), actionTitle: nil, action: {})
        case .unavailable:
            message(symbol: "nosign", text: L10n.tr("Bu dil çifti cihaz üstü çeviride desteklenmiyor."), actionTitle: nil, action: {})
        }
    }

    private func message(symbol: String, text: String, actionTitle: String?, action: @escaping () -> Void) -> some View {
        VStack(spacing: 8) {
            Image(systemName: symbol).font(.system(size: 20, weight: .semibold)).foregroundStyle(.secondary)
            Text(text)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(4)
            if let actionTitle {
                Button(actionTitle, action: action)
                    .buttonStyle(IslandButtonStyle())
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            Spacer(minLength: 0)
            footerButton(L10n.tr("Kopyala"), symbol: "doc.on.doc", action: onCopy)
            footerButton(L10n.tr("Değiştir"), symbol: "arrow.left.arrow.right", action: onReplace)
        }
        .disabled(model.translatedText == nil)
        .opacity(model.translatedText == nil ? 0.45 : 1)
    }

    private func footerButton(_ title: String, symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .padding(.horizontal, 10)
                .frame(height: 28)
                .overlay(Capsule().strokeBorder(Color.white.opacity(0.25), lineWidth: 0.75))
                .contentShape(Capsule())
        }
        .buttonStyle(IslandButtonStyle())
        .help(title)
    }
}
