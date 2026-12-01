import AppKit
import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class TeleprompterWindowControllerTests: LocalizedTestCase {
    @MainActor
    func testOversizedDocumentReadPreservesCurrentScript() async throws {
        let suite = "teleprompter-file-\(UUID())"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".txt")
        defer { defaults.removePersistentDomain(forName: suite); try? FileManager.default.removeItem(at: url) }
        FileManager.default.createFile(atPath: url.path, contents: Data())
        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: UInt64(TeleprompterDocumentIO.maximumDocumentBytes + 1))
        try handle.close()
        let controller = TeleprompterWindowController(defaults: defaults)
        controller.model.script = "original script"
        var error: Error?
        await controller.loadDocument(from: url, reportError: { error = $0 })
        XCTAssertEqual(controller.model.script, "original script")
        XCTAssertEqual((error as NSError?)?.code, NSFileReadTooLargeError)
        try Data("loaded UTF-8 text 🎙️".utf8).write(to: url)
        await controller.loadDocument(from: url, reportError: { _ in XCTFail("Valid text must load") })
        XCTAssertEqual(controller.model.script, "loaded UTF-8 text 🎙️")
    }

    @MainActor
    func testEditsDuringSlowDocumentReadAreNeverOverwritten() async throws {
        let suite = "teleprompter-file-\(UUID())"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = TeleprompterWindowController(defaults: defaults)
        controller.model.script = "original script"
        let gate = TeleprompterReadGate()
        var error: Error?
        let read = Task { await controller.loadDocument(from: URL(fileURLWithPath: "/slow.txt"),
            read: { _ in try await gate.read() }, reportError: { error = $0 }) }
        while !(await gate.isWaiting) { await Task.yield() }
        controller.model.script = "new user edit"
        await gate.complete("external file")
        await read.value
        XCTAssertEqual(controller.model.script, "new user edit")
        XCTAssertEqual((error as NSError?)?.code, NSUserCancelledError)
    }

    @MainActor
    func testOlderDocumentReadCannotReplaceNewerImport() async throws {
        let suite = "teleprompter-file-\(UUID())"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let controller = TeleprompterWindowController(defaults: defaults)
        let gate = TeleprompterReadGate()
        let old = Task { await controller.loadDocument(from: URL(fileURLWithPath: "/old.txt"),
            read: { _ in try await gate.read() }, reportError: { _ in XCTFail("Superseded read must be silent") }) }
        while !(await gate.isWaiting) { await Task.yield() }
        await controller.loadDocument(from: URL(fileURLWithPath: "/new.txt"), read: { _ in .text("new file") },
            reportError: { _ in XCTFail("Valid import must succeed") })
        await gate.complete("old file")
        await old.value
        XCTAssertEqual(controller.model.script, "new file")
    }

    func testModelSanitizesPersistedSettings() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                defaults.set(-1.0, forKey: "teleprompter.speed")
                defaults.set(Double.infinity, forKey: "teleprompter.fontSize")
                defaults.set(4.0, forKey: "teleprompter.opacity")

                let model = TeleprompterModel(defaults: defaults)

                XCTAssertEqual(model.speed, TeleprompterConfiguration.speedRange.lowerBound)
                XCTAssertEqual(model.fontSize, TeleprompterConfiguration.defaultFontSize)
                XCTAssertEqual(model.opacity, TeleprompterConfiguration.opacityRange.upperBound)

                model.speed = .nan
                model.fontSize = -100
                model.opacity = 100
                XCTAssertEqual(model.speed, TeleprompterConfiguration.defaultSpeed)
                XCTAssertEqual(model.fontSize, TeleprompterConfiguration.fontSizeRange.lowerBound)
                XCTAssertEqual(model.opacity, TeleprompterConfiguration.opacityRange.upperBound)
            }
        }
    }

    func testScriptSummaryUsesScriptAndPlaybackState() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let controller = TeleprompterWindowController(defaults: defaults)
                controller.model.script = "Bir iki üç dört"

                XCTAssertEqual(controller.scriptSummary.wordCount, 4)
                XCTAssertEqual(controller.scriptSummary.preview, "Bir iki üç dört")
                XCTAssertFalse(controller.scriptSummary.isRunning)

                controller.model.restart()
                XCTAssertTrue(controller.scriptSummary.isRunning)
                controller.stop()
            }
        }
    }

    func testHostingViewsKeepExpectedPanelSizes() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let controller = TeleprompterWindowController(defaults: defaults)
                let sizes = controller.panelSizesForTesting()

                XCTAssertEqual(sizes.editor.width, 1180, accuracy: 0.5)
                XCTAssertEqual(sizes.editor.height, 885, accuracy: 0.5)
                XCTAssertEqual(sizes.prompter.width, 560, accuracy: 0.5)
                XCTAssertEqual(sizes.prompter.height, 230, accuracy: 0.5)
            }
        }
    }

    func testEditorCanRenderVisualQAScreenshot() async throws {
        guard let outputPath = ProcessInfo.processInfo.environment["MACMAXXING_TELEPROMPTER_QA_PATH"] else {
            throw XCTSkip("Görsel QA yolu verilmedi")
        }
        try await MainActor.run {
            try Self.withIsolatedDefaultsThrowing { defaults in
                let controller = TeleprompterWindowController(defaults: defaults)
                controller.model.playbackMode = .wordTracking
                controller.model.fontSize = 30
                controller.model.windowWidth = 773
                controller.model.windowHeight = 481
                controller.model.script = """
                Sen dosyayı düzenlerken ben derlemeyi başlatırsam, yarım kalmış kod nedeniyle derleme başarısız olabilir.

                Bu durumda çalışan eski uygulama kapanmaz.

                Aynı dosyanın aynı satırlarını ikimiz değiştirirsek değişiklikler çakışabilir. Bu nedenle senin değişikliklerini
                """
                controller.model.addPage()
                controller.model.script = "İkinci sayfanın teleprompter metni."
                controller.model.selectPage(0)
                guard let image = controller.editorScreenshotForTesting(),
                      let tiff = image.tiffRepresentation,
                      let bitmap = NSBitmapImageRep(data: tiff),
                      let png = bitmap.representation(using: .png, properties: [:]) else {
                    XCTFail("Teleprompter ekran görüntüsü üretilemedi")
                    return
                }
                try png.write(to: URL(fileURLWithPath: outputPath), options: .atomic)
            }
        }
    }

    func testStartRequestsCameraRecordingOnlyWhenEnabled() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let controller = TeleprompterWindowController(defaults: defaults)
                controller.model.script = "Kamera kaydıyla birlikte okunacak metin"
                var requestCount = 0
                controller.onStartCameraRecording = { requestCount += 1 }

                controller.start()
                XCTAssertEqual(requestCount, 0)
                controller.stop()

                controller.model.autoStartCameraRecording = true
                controller.start()
                XCTAssertEqual(requestCount, 1)
                controller.stop()
            }
        }
    }

    func testCameraRecordingPreferencePersists() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let model = TeleprompterModel(defaults: defaults)
                model.autoStartCameraRecording = true

                XCTAssertTrue(TeleprompterModel(defaults: defaults).autoStartCameraRecording)
            }
        }
    }

    func testPagesCanBeAddedSelectedAndDeleted() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let model = TeleprompterModel(defaults: defaults)
                model.script = "İlk sayfa"
                model.addPage()
                model.script = "İkinci sayfa"

                XCTAssertEqual(model.pages, ["İlk sayfa", "İkinci sayfa"])
                XCTAssertEqual(model.currentPageIndex, 1)
                model.selectPage(0)
                XCTAssertEqual(model.script, "İlk sayfa")
                XCTAssertTrue(model.advanceToNextPage())
                XCTAssertEqual(model.script, "İkinci sayfa")
                model.deleteCurrentPage()
                XCTAssertEqual(model.pages, ["İlk sayfa"])
            }
        }
    }

    func testClassicModelDoesNotPrepareAudioEngineUntilTeleprompterNeedsIt() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let model = TeleprompterModel(defaults: defaults)

                XCTAssertFalse(model.hasPreparedSpeechRecognizerForTesting)
                model.startSpeechIfNeeded()
                model.stopSpeech()
                XCTAssertFalse(model.hasPreparedSpeechRecognizerForTesting)
            }
        }
    }

    func testSpeechAlignmentSkipsAnnotationsAndCommitsMatchingProgress() {
        let text = "Merhaba [kameraya bak] bugün başlıyoruz"
        let ranges = SpeechTextAlignment.annotationRanges(in: text)
        let annotationStart = text.distance(from: text.startIndex, to: text.range(of: "[")!.lowerBound)
        let advanced = SpeechTextAlignment.advancePastAnnotations(
            in: text,
            ranges: ranges,
            from: annotationStart
        )

        XCTAssertGreaterThan(advanced, annotationStart)
        XCTAssertTrue(SpeechTextAlignment.shouldCommit(
            characterResult: 8,
            wordResult: 9,
            current: 0,
            rawCandidate: 8,
            candidate: 8,
            confirmed: false
        ))
    }

    func testSpeechAlignmentCommitsNormalPartialResultWithoutWaiting() {
        XCTAssertTrue(SpeechTextAlignment.shouldCommit(
            characterResult: 0,
            wordResult: 42,
            current: 0,
            rawCandidate: 42,
            candidate: 42,
            confirmed: false
        ))
        XCTAssertFalse(SpeechTextAlignment.shouldCommit(
            characterResult: 0,
            wordResult: 90,
            current: 0,
            rawCandidate: 90,
            candidate: 90,
            confirmed: false
        ))
    }

    func testSpeechTrackingTextUsesTheSameWhitespaceAsRecognition() {
        XCTAssertEqual(
            SpeechTextAlignment.trackingText(from: "Merhaba\n\n   dünya\tbugün"),
            "Merhaba dünya bugün"
        )
    }

    func testSpeechCharacterOffsetsConvertToTextKitUTF16Offsets() {
        let text = "Başla 🎙️ şimdi"
        let characterOffset = text.distance(
            from: text.startIndex,
            to: text.range(of: " şimdi")!.upperBound
        )

        XCTAssertEqual(
            SpeechTextAlignment.utf16Offset(in: text, characterOffset: characterOffset),
            text.utf16.count
        )
    }

    func testVoiceActivityUsesHangoverBeforePausing() {
        var detector = VoiceActivityDetector(hangoverDuration: 0.5)
        detector.process(level: 0.05, at: 10)
        XCTAssertTrue(detector.isActive(at: 10.4))
        XCTAssertFalse(detector.isActive(at: 10.6))
    }

    func testAutomaticLanguageDetectionUsesSpeechLocale() {
        let result = TeleprompterLanguageDetection.detect(
            in: "Bugün sizlerle yeni teleprompter özelliğimizi ve kamera kaydını ayrıntılı biçimde inceleyeceğiz."
        )
        XCTAssertEqual(result?.localeIdentifier, "tr-TR")
    }

    func testReadingProgressIsClamped() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let model = TeleprompterModel(defaults: defaults)
                model.updateReadingProgress(4)
                XCTAssertEqual(model.readingProgress, 1)
                model.updateReadingProgress(-2)
                XCTAssertEqual(model.readingProgress, 0)
            }
        }
    }

    func testLongTextGetsARealViewportAndScrollableDocumentOnFirstPresentation() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let controller = TeleprompterWindowController(defaults: defaults)
                controller.model.script = Array(repeating: "Teleprompter metni düzgün görünmeli.", count: 160)
                    .joined(separator: " ")

                controller.start()
                RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))
                let layout = controller.scrollingLayoutForTesting()
                controller.stop()

                XCTAssertNotNil(layout)
                XCTAssertGreaterThan(layout?.viewport.width ?? 0, 400)
                XCTAssertGreaterThan(layout?.viewport.height ?? 0, 100)
                XCTAssertEqual(layout?.document.width ?? 0, layout?.viewport.width ?? -1, accuracy: 1)
                XCTAssertGreaterThan(layout?.document.height ?? 0, layout?.viewport.height ?? .greatestFiniteMagnitude)
            }
        }
    }

    @MainActor
    private static func withIsolatedDefaults(_ body: (UserDefaults) -> Void) {
        let suiteName = "MacMaxxingAppTests.Teleprompter.\(UUID().uuidString)"
        guard let defaults = InMemoryTestDefaults(suiteName: suiteName) else {
            XCTFail("İzole UserDefaults oluşturulamadı")
            return
        }
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        body(defaults)
    }

    @MainActor
    private static func withIsolatedDefaultsThrowing(_ body: (UserDefaults) throws -> Void) throws {
        let suiteName = "MacMaxxingAppTests.Teleprompter.\(UUID().uuidString)"
        guard let defaults = InMemoryTestDefaults(suiteName: suiteName) else {
            XCTFail("İzole UserDefaults oluşturulamadı")
            return
        }
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        try body(defaults)
    }
}

private actor TeleprompterReadGate {
    private var continuation: CheckedContinuation<TeleprompterDocumentIO.Loaded, Error>?
    var isWaiting: Bool { continuation != nil }
    func read() async throws -> TeleprompterDocumentIO.Loaded {
        try await withCheckedThrowingContinuation { continuation = $0 }
    }
    func complete(_ text: String) { continuation?.resume(returning: .text(text)); continuation = nil }
}
