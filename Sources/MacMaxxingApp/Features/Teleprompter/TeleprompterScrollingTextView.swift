import AppKit
import Combine
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

struct TeleprompterScrollingTextView: NSViewRepresentable {
    let text: String
    let fontSize: Double
    let speed: Double
    let isRunning: Bool
    let restartToken: Int
    let playbackMode: TeleprompterPlaybackMode
    let fontFamily: TeleprompterFontFamily
    let textColor: TeleprompterTextColor
    let recognizedCharCount: Int
    let isSpeaking: Bool
    let onJumpTo: (Int) -> Void
    let onProgress: (Double) -> Void
    let onReachedEnd: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator()
    }

    func makeNSView(context: Context) -> TeleprompterLayoutScrollView {
        let scrollView = TeleprompterLayoutScrollView()
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = false
        scrollView.hasHorizontalScroller = false
        scrollView.borderType = .noBorder
        scrollView.autohidesScrollers = true
        scrollView.verticalScrollElasticity = .none
        scrollView.horizontalScrollElasticity = .none

        let textView = TeleprompterClickableTextView()
        textView.drawsBackground = false
        textView.isEditable = false
        textView.isSelectable = false
        textView.isRichText = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.minSize = .zero
        textView.maxSize = NSSize(
            width: CGFloat.greatestFiniteMagnitude,
            height: CGFloat.greatestFiniteMagnitude
        )
        textView.textContainerInset = NSSize(width: 2, height: 56)
        textView.textContainer?.widthTracksTextView = false
        textView.textContainer?.heightTracksTextView = false
        textView.textContainer?.lineFragmentPadding = 0
        scrollView.documentView = textView
        context.coordinator.attach(scrollView: scrollView, textView: textView)
        return scrollView
    }

    func updateNSView(_ scrollView: TeleprompterLayoutScrollView, context: Context) {
        context.coordinator.update(
            text: text,
            fontSize: fontSize,
            speed: speed,
            isRunning: isRunning,
            restartToken: restartToken,
            playbackMode: playbackMode,
            fontFamily: fontFamily,
            textColor: textColor,
            recognizedCharCount: recognizedCharCount,
            isSpeaking: isSpeaking,
            onJumpTo: onJumpTo,
            onProgress: onProgress,
            onReachedEnd: onReachedEnd
        )
    }

    static func dismantleNSView(_ nsView: TeleprompterLayoutScrollView, coordinator: Coordinator) {
        coordinator.shutdown()
    }

    @MainActor
    final class Coordinator {
        private weak var scrollView: TeleprompterLayoutScrollView?
        private weak var textView: TeleprompterClickableTextView?
        private let displayDriver = DisplayLinkDriver()
        private var speed = TeleprompterConfiguration.defaultSpeed
        private var previousText = ""
        private var previousFontSize: Double = 0
        private var previousRestartToken = -1
        private var playbackMode: TeleprompterPlaybackMode = .classic
        private var fontFamily: TeleprompterFontFamily = .sans
        private var textColor: TeleprompterTextColor = .yellow
        private var recognizedCharCount = 0
        private var renderedRecognizedCharCount = 0
        private var scrollState = TeleprompterScrollState()
        private var lastTickTime: TimeInterval?
        private var didSignalEnd = false
        private var onReachedEnd: () -> Void = {}
        private var onProgress: (Double) -> Void = { _ in }
        private var isLayingOutText = false
        private var isLayoutReady = false
        private var lastRecognitionProgressAt: TimeInterval?
        private var smoothedRecognitionInterval: TimeInterval = 0.16
        private var wordTrackingTargetOffset: Double = 0

        func attach(scrollView: TeleprompterLayoutScrollView, textView: TeleprompterClickableTextView) {
            self.scrollView = scrollView
            self.textView = textView
            scrollView.onContentSizeChanged = { [weak self] in
                self?.layoutText(preservingVisibleOffset: true)
            }
            scrollView.onManualScroll = { [weak self] in
                self?.synchronizeToVisibleScrollPosition()
            }
        }

        func update(
            text: String,
            fontSize: Double,
            speed: Double,
            isRunning: Bool,
            restartToken: Int,
            playbackMode: TeleprompterPlaybackMode,
            fontFamily: TeleprompterFontFamily,
            textColor: TeleprompterTextColor,
            recognizedCharCount: Int,
            isSpeaking: Bool,
            onJumpTo: @escaping (Int) -> Void,
            onProgress: @escaping (Double) -> Void,
            onReachedEnd: @escaping () -> Void
        ) {
            self.speed = TeleprompterConfiguration.sanitizedSpeed(speed)
            self.onReachedEnd = onReachedEnd
            self.onProgress = onProgress
            textView?.onCharacterClicked = onJumpTo
            let previousRecognizedCharCount = self.recognizedCharCount
            let recognitionProgressChanged = previousRecognizedCharCount != recognizedCharCount
            let needsFullTextUpdate = text != previousText
                || fontSize != previousFontSize
                || self.playbackMode != playbackMode
                || self.fontFamily != fontFamily
                || self.textColor != textColor
            self.playbackMode = playbackMode
            self.fontFamily = fontFamily
            self.textColor = textColor
            self.recognizedCharCount = recognizedCharCount
            if recognitionProgressChanged {
                updateRecognitionCadence()
            }
            if needsFullTextUpdate {
                previousText = text
                previousFontSize = fontSize
                updateText(text, fontSize: fontSize, recognizedCharCount: recognizedCharCount)
            } else if recognitionProgressChanged {
                updateHighlight(in: text, recognizedCharCount: recognizedCharCount)
            }
            if restartToken != previousRestartToken {
                previousRestartToken = restartToken
                scrollToTop()
            }
            let shouldUseTimer = playbackMode == .classic
                || (playbackMode == .voiceActivated && isSpeaking)
            if playbackMode == .wordTracking {
                if needsFullTextUpdate || recognitionProgressChanged {
                    updateWordTrackingTarget()
                }
                if isRunning {
                    startTimer()
                } else {
                    stopTimer()
                }
            } else if isRunning && shouldUseTimer {
                startTimer()
            } else {
                stopTimer()
            }
        }

        private func updateText(_ text: String, fontSize: Double, recognizedCharCount: Int) {
            guard let textView else { return }
            isLayoutReady = false
            let paragraph = NSMutableParagraphStyle()
            paragraph.lineSpacing = max(5, fontSize * 0.28)
            paragraph.alignment = .center
            let attributed = NSMutableAttributedString(
                string: text,
                attributes: [
                    .font: resolvedFont(size: fontSize),
                    .foregroundColor: playbackMode == .wordTracking
                        ? NSColor.white.withAlphaComponent(0.34)
                        : NSColor.white,
                    .paragraphStyle: paragraph
                ]
            )
            if playbackMode == .wordTracking, !text.isEmpty {
                let safeCount = SpeechTextAlignment.utf16Offset(
                    in: text,
                    characterOffset: recognizedCharCount
                )
                if safeCount > 0 {
                    attributed.addAttribute(
                        .foregroundColor,
                        value: resolvedTextColor,
                        range: NSRange(location: 0, length: safeCount)
                    )
                }
            }
            textView.textStorage?.setAttributedString(attributed)
            renderedRecognizedCharCount = recognizedCharCount
            layoutText(preservingVisibleOffset: false)
        }

        /// A recognition update only changes colors. Replacing and laying out
        /// the entire attributed script for every partial speech result made
        /// long scripts visibly trail the speaker. Updating the changed color
        /// range keeps layout cached and lets the UI consume results promptly.
        private func updateHighlight(in text: String, recognizedCharCount: Int) {
            guard playbackMode == .wordTracking,
                  let textStorage = textView?.textStorage,
                  !text.isEmpty else {
                renderedRecognizedCharCount = recognizedCharCount
                return
            }

            let oldOffset = SpeechTextAlignment.utf16Offset(
                in: text,
                characterOffset: renderedRecognizedCharCount
            )
            let newOffset = SpeechTextAlignment.utf16Offset(
                in: text,
                characterOffset: recognizedCharCount
            )
            guard oldOffset != newOffset else {
                renderedRecognizedCharCount = recognizedCharCount
                return
            }

            let changedRange = NSRange(
                location: min(oldOffset, newOffset),
                length: abs(newOffset - oldOffset)
            )
            let color = newOffset > oldOffset
                ? resolvedTextColor
                : NSColor.white.withAlphaComponent(0.34)
            textStorage.addAttribute(.foregroundColor, value: color, range: changedRange)
            renderedRecognizedCharCount = recognizedCharCount
        }

        private func resolvedFont(size: Double) -> NSFont {
            switch fontFamily {
            case .sans:
                NSFont.systemFont(ofSize: size, weight: .semibold)
            case .serif:
                if let descriptor = NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.serif),
                   let font = NSFont(descriptor: descriptor, size: size) {
                    font
                } else {
                    NSFont.systemFont(ofSize: size, weight: .semibold)
                }
            case .mono:
                NSFont.monospacedSystemFont(ofSize: size, weight: .semibold)
            case .dyslexia:
                if let descriptor = NSFont.systemFont(ofSize: size).fontDescriptor.withDesign(.rounded),
                   let font = NSFont(descriptor: descriptor, size: size) {
                    font
                } else {
                    NSFont.systemFont(ofSize: size, weight: .semibold)
                }
            }
        }

        private var resolvedTextColor: NSColor {
            switch textColor {
            case .white: .white
            case .yellow: .systemYellow
            case .green: .systemGreen
            case .blue: .systemBlue
            case .pink: .systemPink
            case .orange: .systemOrange
            }
        }

        private func updateWordTrackingTarget() {
            guard playbackMode == .wordTracking,
                  recognizedCharCount > 0,
                  let scrollView,
                  let textView,
                  let layoutManager = textView.layoutManager,
                  let textContainer = textView.textContainer,
                  let documentView = scrollView.documentView else { return }
            let utf16Progress = SpeechTextAlignment.utf16Offset(
                in: textView.string,
                characterOffset: recognizedCharCount
            )
            let characterIndex = min(utf16Progress - 1, max(0, textView.string.utf16.count - 1))
            let glyphIndex = layoutManager.glyphIndexForCharacter(at: characterIndex)
            var rect = layoutManager.boundingRect(
                forGlyphRange: NSRange(location: glyphIndex, length: 1),
                in: textContainer
            )
            rect.origin.y += textView.textContainerInset.height

            // Keep the active line around the middle of the viewport instead
            // of waiting until it touches the bottom edge. This exposes the
            // upcoming text early and makes scrolling follow reading progress.
            let viewportHeight = scrollView.contentSize.height
            let activeLineAnchor = viewportHeight * 0.52
            let maximumY = max(0, documentView.frame.height - viewportHeight)
            let targetY = min(maximumY, max(0, rect.midY - activeLineAnchor))
            wordTrackingTargetOffset = Double(targetY)
        }

        private func updateRecognitionCadence() {
            let now = ProcessInfo.processInfo.systemUptime
            if let lastRecognitionProgressAt {
                let interval = min(0.6, max(0.05, now - lastRecognitionProgressAt))
                smoothedRecognitionInterval = smoothedRecognitionInterval * 0.7 + interval * 0.3
            }
            lastRecognitionProgressAt = now
        }

        private func startTimer() {
            guard !displayDriver.isRunning else { return }
            didSignalEnd = false
            lastTickTime = ProcessInfo.processInfo.systemUptime
            displayDriver.start(attachedTo: scrollView) { [weak self] in
                self?.tick()
            }
        }

        private func stopTimer() {
            displayDriver.stop()
            lastTickTime = nil
        }

        func shutdown() {
            stopTimer()
            textView?.onCharacterClicked = nil
            scrollView?.onContentSizeChanged = nil
            scrollView?.onManualScroll = nil
        }

        private func scrollToTop() {
            guard let scrollView else { return }
            didSignalEnd = false
            scrollState.restart()
            lastRecognitionProgressAt = nil
            smoothedRecognitionInterval = 0.16
            wordTrackingTargetOffset = 0
            scrollView.contentView.scroll(to: .zero)
            scrollView.reflectScrolledClipView(scrollView.contentView)
            lastTickTime = ProcessInfo.processInfo.systemUptime
        }

        private func tick() {
            guard isLayoutReady,
                  let scrollView,
                  let documentView = scrollView.documentView else { return }
            let now = ProcessInfo.processInfo.systemUptime
            let elapsed = min(max(0, now - (lastTickTime ?? now)), 0.25)
            lastTickTime = now
            let maximumY = max(0, Double(documentView.frame.height - scrollView.contentSize.height))
            if playbackMode == .wordTracking {
                tickWordTracking(
                    elapsedSeconds: elapsed,
                    maximumOffset: maximumY,
                    scrollView: scrollView
                )
                onProgress(maximumY > 0 ? targetProgress(maximumOffset: maximumY, scrollView: scrollView) : 1)
                return
            }
            let reachedEnd = scrollState.advance(
                elapsedSeconds: elapsed,
                pointsPerSecond: speed,
                maximumOffset: maximumY
            )
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: scrollState.offset))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            onProgress(maximumY > 0 ? scrollState.offset / maximumY : 1)
            if reachedEnd {
                finishScrolling()
            }
        }

        private func targetProgress(maximumOffset: Double, scrollView: NSScrollView) -> Double {
            guard maximumOffset > 0 else { return 1 }
            return min(1, max(0, Double(scrollView.contentView.bounds.origin.y) / maximumOffset))
        }

        private func tickWordTracking(
            elapsedSeconds: TimeInterval,
            maximumOffset: Double,
            scrollView: NSScrollView
        ) {
            let currentOffset = Double(scrollView.contentView.bounds.origin.y)
            let targetOffset = min(maximumOffset, max(0, wordTrackingTargetOffset))
            let distance = targetOffset - currentOffset
            guard abs(distance) > 0.1 else {
                if currentOffset != targetOffset {
                    scrollView.contentView.scroll(to: NSPoint(x: 0, y: targetOffset))
                    scrollView.reflectScrolledClipView(scrollView.contentView)
                }
                return
            }

            // Move at 60 FPS like Classic mode. The response time follows the
            // cadence of recognized words: faster reading catches the target
            // more quickly, while slower reading stays calm and fluid.
            let responseTime = min(0.22, max(0.10, smoothedRecognitionInterval * 0.7))
            let progress = 1 - exp(-elapsedSeconds / responseTime)
            let nextOffset = currentOffset + distance * progress
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: nextOffset))
            scrollView.reflectScrolledClipView(scrollView.contentView)
        }

        private func finishScrolling() {
            stopTimer()
            guard !didSignalEnd else { return }
            didSignalEnd = true
            onReachedEnd()
        }

        private func synchronizeToVisibleScrollPosition() {
            guard let scrollView, let documentView = scrollView.documentView else { return }
            let maximumY = max(0, Double(documentView.frame.height - scrollView.contentSize.height))
            scrollState.synchronize(
                to: Double(scrollView.contentView.bounds.origin.y),
                maximumOffset: maximumY
            )
            didSignalEnd = scrollState.offset >= maximumY && maximumY > 0
            if playbackMode == .wordTracking {
                wordTrackingTargetOffset = Double(scrollView.contentView.bounds.origin.y)
            }
            lastTickTime = ProcessInfo.processInfo.systemUptime
        }

        private func layoutText(preservingVisibleOffset: Bool) {
            guard !isLayingOutText,
                  let scrollView,
                  let textView,
                  let textContainer = textView.textContainer,
                  let layoutManager = textView.layoutManager else { return }

            let width = scrollView.contentSize.width
            guard width > 1 else { return }

            isLayingOutText = true
            defer { isLayingOutText = false }

            let previousOffset = preservingVisibleOffset
                ? scrollView.contentView.bounds.origin.y
                : 0
            textContainer.containerSize = NSSize(
                width: max(1, width - textView.textContainerInset.width * 2),
                height: CGFloat.greatestFiniteMagnitude
            )
            layoutManager.ensureLayout(for: textContainer)
            let usedHeight = ceil(layoutManager.usedRect(for: textContainer).height)
            let verticalInsets = textView.textContainerInset.height * 2
            let documentHeight = max(scrollView.contentSize.height, usedHeight + verticalInsets)
            textView.frame = NSRect(x: 0, y: 0, width: width, height: documentHeight)
            textView.autoresizingMask = [.width]

            let maximumY = max(0, Double(documentHeight - scrollView.contentSize.height))
            scrollState.synchronize(to: Double(previousOffset), maximumOffset: maximumY)
            scrollView.contentView.scroll(to: NSPoint(x: 0, y: scrollState.offset))
            scrollView.reflectScrolledClipView(scrollView.contentView)
            isLayoutReady = true
            if playbackMode == .wordTracking, recognizedCharCount > 0 {
                updateWordTrackingTarget()
            }
        }
    }
}

final class TeleprompterClickableTextView: NSTextView {
    var onCharacterClicked: ((Int) -> Void)?

    override func mouseDown(with event: NSEvent) {
        guard let layoutManager, let textContainer, !string.isEmpty else {
            super.mouseDown(with: event)
            return
        }
        var point = convert(event.locationInWindow, from: nil)
        point.x -= textContainerOrigin.x
        point.y -= textContainerOrigin.y
        let glyphIndex = layoutManager.glyphIndex(
            for: point,
            in: textContainer,
            fractionOfDistanceThroughGlyph: nil
        )
        guard glyphIndex < layoutManager.numberOfGlyphs else { return }
        let utf16Offset = layoutManager.characterIndexForGlyph(at: glyphIndex)
        let index = String.Index(utf16Offset: min(utf16Offset, string.utf16.count), in: string)
        onCharacterClicked?(string.distance(from: string.startIndex, to: index))
    }

    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: .pointingHand)
    }
}

@MainActor
final class TeleprompterLayoutScrollView: NSScrollView {
    var onContentSizeChanged: (() -> Void)?
    var onManualScroll: (() -> Void)?

    private var previousContentSize = NSSize.zero

    override func layout() {
        super.layout()
        let newSize = contentSize
        guard abs(newSize.width - previousContentSize.width) > 0.5
                || abs(newSize.height - previousContentSize.height) > 0.5 else {
            return
        }
        previousContentSize = newSize
        onContentSizeChanged?()
    }

    override func scrollWheel(with event: NSEvent) {
        super.scrollWheel(with: event)
        onManualScroll?()
    }
}
