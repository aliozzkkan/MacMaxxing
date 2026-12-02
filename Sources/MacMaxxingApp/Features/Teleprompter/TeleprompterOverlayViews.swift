import AppKit
import Combine
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

extension View {
    func teleprompterGlassSurface(
        cornerRadius: CGFloat,
        fillOpacity: Double
    ) -> some View {
        background {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(Color(red: 0.028, green: 0.043, blue: 0.058).opacity(0.84))
                .background(
                    GlassBackdropView(role: .thin)
                        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .fill(Color.white.opacity(fillOpacity))
                )
        }
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .stroke(
                    LinearGradient(
                        colors: [Color.white.opacity(0.20), Color.white.opacity(0.055)],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    ),
                    lineWidth: 0.8
                )
        }
        .shadow(color: Color.black.opacity(0.18), radius: 14, y: 6)
    }
}

struct TeleprompterOverlayView: View {
    @ObservedObject var model: TeleprompterModel
    @ObservedObject var speechRecognizer: TeleprompterSpeechRecognizer
    let onEdit: () -> Void
    let onClose: () -> Void
    let onReachedEnd: () -> Void

    private var trackingText: String {
        SpeechTextAlignment.trackingText(from: model.script)
    }

    var body: some View {
        VStack(spacing: 0) {
            TeleprompterScrollingTextView(
                text: trackingText,
                fontSize: model.fontSize,
                speed: model.speed,
                isRunning: model.isRunning,
                restartToken: model.restartToken,
                playbackMode: model.playbackMode,
                fontFamily: model.fontFamily,
                textColor: model.textColor,
                recognizedCharCount: speechRecognizer.recognizedCharCount,
                isSpeaking: speechRecognizer.isSpeaking,
                onJumpTo: { speechRecognizer.jumpTo(charOffset: $0) },
                onProgress: { model.updateReadingProgress($0) },
                onReachedEnd: onReachedEnd
            )
            .id(model.currentPageIndex)
            .transition(model.pageTransition == .smooth ? .opacity : .identity)
            .animation(.easeInOut(duration: 0.35), value: model.currentPageIndex)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .overlay {
                if let remaining = model.pageCountdownRemaining {
                    VStack(spacing: 6) {
                        Text(verbatim: L10n.tr("Sonraki sayfa"))
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                        Text("\(remaining)")
                            .font(.system(size: 52, weight: .heavy, design: .rounded))
                            .monospacedDigit()
                    }
                    .padding(24)
                    .background(.black.opacity(0.78), in: RoundedRectangle(cornerRadius: 20))
                }
            }

            HStack(spacing: 10) {
                Button {
                    if model.isFinished {
                        model.restart()
                        model.startSpeechIfNeeded()
                    } else {
                        model.isRunning.toggle()
                        if model.isRunning {
                            if model.playbackMode.requiresMicrophone {
                                speechRecognizer.resume()
                            }
                        } else {
                            speechRecognizer.stop()
                        }
                    }
                } label: {
                    Label(playbackButtonTitle, systemImage: model.isRunning ? "pause.fill" : "play.fill")
                        .padding(.horizontal, 10)
                        .frame(minHeight: 38)
                        .contentShape(Rectangle())
                }
                .keyboardShortcut(.space, modifiers: [])
                .fixedSize(horizontal: true, vertical: false)
                .help(model.isRunning ? L10n.tr("Kaydırmayı duraklat") : L10n.tr("Kaydırmayı sürdür"))
                Button {
                    model.restart()
                    model.startSpeechIfNeeded()
                } label: {
                    Label(L10n.tr("Başa dön"), systemImage: "backward.end.fill")
                        .padding(.horizontal, 10)
                        .frame(minHeight: 38)
                        .contentShape(Rectangle())
                }
                .fixedSize(horizontal: true, vertical: false)
                .help(L10n.tr("Metni baştan oynat"))
                Spacer(minLength: 4)
                Button {
                    model.isMuted.toggle()
                    if model.isMuted {
                        speechRecognizer.stop()
                    } else if model.isRunning {
                        model.startSpeechIfNeeded()
                    }
                } label: {
                    Image(systemName: model.isMuted ? "mic.slash.fill" : "mic.fill")
                        .font(.system(size: 17, weight: .bold))
                        .foregroundStyle(
                            model.playbackMode.requiresMicrophone
                                ? (speechRecognizer.isListening ? Color.green : Color.white)
                                : Color.white.opacity(0.45)
                        )
                        .frame(width: 36, height: 36)
                        .background(
                            Circle()
                                .fill(Color.white.opacity(0.10))
                                .overlay(
                                    Circle().stroke(Color.white.opacity(0.20), lineWidth: 1)
                                )
                        )
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .fixedSize()
                .layoutPriority(10)
                .disabled(!model.playbackMode.requiresMicrophone)
                .accessibilityLabel(microphoneAccessibilityLabel)
                .help(microphoneHelp)
                if model.playbackMode.requiresMicrophone {
                    HStack(spacing: 2) {
                        ForEach(Array(speechRecognizer.audioLevels.suffix(6).enumerated()), id: \.offset) { _, level in
                            Capsule()
                                .fill(speechRecognizer.isListening ? Color.green : Color.white.opacity(0.3))
                                .frame(width: 3, height: max(4, level * 24))
                        }
                    }
                    .frame(height: 26)
                    .layoutPriority(2)
                    .accessibilityLabel(speechRecognizer.isListening ? L10n.tr("Mikrofon dinliyor") : L10n.tr("Mikrofon kapalı"))
                }
                GatedTimelineView(interval: 1) { date in
                    Text(readingStatus(at: date))
                        .foregroundStyle(.white.opacity(0.68))
                        .lineLimit(1)
                        .minimumScaleFactor(0.72)
                        .monospacedDigit()
                }
                Button(action: onEdit) {
                    Image(systemName: "pencil")
                        .font(.system(size: 15, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .fixedSize()
                .accessibilityLabel(L10n.tr("Metni düzenle"))
                .help(L10n.tr("Metni ve ayarları düzenle"))
                Button(action: onClose) {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .frame(width: 38, height: 38)
                        .contentShape(Rectangle())
                }
                .fixedSize()
                .accessibilityLabel(L10n.tr("Teleprompter'ı kapat"))
                .help(L10n.tr("Teleprompter'ı kapat"))
            }
            .font(.system(size: 13, weight: .semibold, design: .rounded))
            .buttonStyle(.plain)
            .padding(.horizontal, 16)
            .frame(height: 54)
        }
        .foregroundStyle(.white.opacity(0.80))
        .background {
            ZStack {
                AppGlassMaterialView()
                Color.black.opacity(model.opacity)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 24, style: .continuous)
                .stroke(Color.white.opacity(0.14), lineWidth: 1)
        )
        .onExitCommand(perform: onClose)
        .onChange(of: speechRecognizer.recognizedCharCount) { _, count in
            guard model.playbackMode == .wordTracking else { return }
            let total = trackingText.count
            if total > 0, count >= total {
                onReachedEnd()
            }
        }
    }

    private var playbackButtonTitle: String {
        if model.isRunning { return L10n.tr("Duraklat") }
        if model.isFinished { return L10n.tr("Yeniden başlat") }
        return L10n.tr("Devam")
    }

    private var microphoneAccessibilityLabel: String {
        guard model.playbackMode.requiresMicrophone else { return L10n.tr("Bu mod mikrofon kullanmıyor") }
        return model.isMuted ? L10n.tr("Mikrofonu aç") : L10n.tr("Mikrofonu sessize al")
    }

    private var microphoneHelp: String {
        guard model.playbackMode.requiresMicrophone else { return L10n.tr("Klasik mod mikrofon kullanmaz") }
        return model.isMuted ? L10n.tr("Mikrofonu aç") : L10n.tr("Mikrofonu sessize al")
    }

    private func readingStatus(at date: Date) -> String {
        let progress = model.playbackMode == .wordTracking && !trackingText.isEmpty
            ? min(1, Double(speechRecognizer.recognizedCharCount) / Double(trackingText.count))
            : model.readingProgress
        let totalWords = trackingText.split(whereSeparator: \.isWhitespace).count
        let readWords = Int(Double(totalWords) * progress)
        let elapsed = max(1, date.timeIntervalSince(model.sessionStartedAt ?? date))
        let wordsPerMinute = Int(Double(readWords) / elapsed * 60)
        let remainingSeconds = wordsPerMinute > 0
            ? Int(Double(max(0, totalWords - readWords)) / Double(wordsPerMinute) * 60)
            : 0
        let eta = remainingSeconds > 0 ? " · ~\(remainingSeconds / 60):\(String(format: "%02d", remainingSeconds % 60))" : ""
        return L10n.tr("%\(Int(progress * 100)) · \(wordsPerMinute) k/d\(eta)")
    }
}

struct TeleprompterExternalDisplayView: View {
    @ObservedObject var model: TeleprompterModel
    @ObservedObject var speechRecognizer: TeleprompterSpeechRecognizer

    var body: some View {
        TeleprompterScrollingTextView(
            text: SpeechTextAlignment.trackingText(from: model.script),
            fontSize: max(model.fontSize, 30),
            speed: model.speed,
            isRunning: model.isRunning,
            restartToken: model.restartToken,
            playbackMode: model.playbackMode,
            fontFamily: model.fontFamily,
            textColor: model.textColor,
            recognizedCharCount: speechRecognizer.recognizedCharCount,
            isSpeaking: speechRecognizer.isSpeaking,
            onJumpTo: { speechRecognizer.jumpTo(charOffset: $0) },
            onProgress: { _ in },
            onReachedEnd: {}
        )
        .scaleEffect(
            x: model.externalDisplayMode.horizontalScale,
            y: model.externalDisplayMode.verticalScale
        )
        .padding(.horizontal, 60)
        .padding(.vertical, 40)
        .foregroundStyle(.white)
        .background(Color.black)
        .ignoresSafeArea()
    }
}
