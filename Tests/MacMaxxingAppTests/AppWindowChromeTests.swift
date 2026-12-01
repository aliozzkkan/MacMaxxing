import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

final class AppWindowChromeTests: LocalizedTestCase {
    @MainActor
    func testAlertOrderingRunsWhenModalWasStartedFromMainQueueTask() async {
        _ = NSApplication.shared
        let finished = expectation(description: "modal task finished")
        DispatchQueue.main.async {
            let preview = NSPanel(contentRect: .init(x: 0, y: 0, width: 760, height: 520),
                                  styleMask: [.titled], backing: .buffered, defer: false)
            AppWindowChrome.configure(preview)
            preview.orderFront(nil)
            defer { preview.orderOut(nil) }
            let alert = AppThemedAlert()
            alert.messageText = "Önizleme hata uyarısı"
            let timer = Timer(timeInterval: 0.05, repeats: false) { _ in
                MainActor.assumeIsolated {
                    XCTAssertGreaterThan(alert.window.level.rawValue, preview.level.rawValue)
                    XCTAssertTrue(alert.window.parent === preview)
                    alert.window.cancelOperation(nil)
                }
            }
            RunLoop.main.add(timer, forMode: .modalPanel)
            XCTAssertEqual(alert.runModal(parentWindow: preview), .abort)
            finished.fulfill()
        }
        await fulfillment(of: [finished], timeout: 3)
    }

    @MainActor
    func testAlertStaysAbovePreviewAndHigherOverlayInsideModalLoop() {
        _ = NSApplication.shared
        let preview = NSPanel(contentRect: .init(x: 0, y: 0, width: 760, height: 520),
                              styleMask: [.titled], backing: .buffered, defer: false)
        AppWindowChrome.configure(preview)
        preview.level = NSWindow.Level(rawValue: AppWindowChrome.modalWindowLevel.rawValue + 4)
        let originalPreviewLevel = preview.level
        preview.makeKeyAndOrderFront(nil)
        defer { preview.orderOut(nil) }
        let alert = AppThemedAlert()
        alert.messageText = "Silme uyarısı"
        alert.addButton(withTitle: "Vazgeç")
        // Queue the check from inside the loop, after its ordering callback.
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                XCTAssertTrue(alert.window.parent === preview)
                XCTAssertGreaterThan(alert.window.level.rawValue, preview.level.rawValue)
                // XCTest's application has no foreground/key-window routing.
                // Check the native parent relationship and focus eligibility;
                // foreground ordering is also checked in the running app.
                XCTAssertTrue(alert.window.canBecomeKey)
                XCTAssertTrue(preview.childWindows?.contains(alert.window) == true)
                XCTAssertTrue(alert.window.isVisible)
                XCTAssertTrue(alert.window.isMovableByWindowBackground)
                alert.finish(.alertFirstButtonReturn)
            }
        }
        XCTAssertEqual(alert.runModal(parentWindow: preview), .alertFirstButtonReturn)
        XCTAssertNil(alert.window.parent)
        XCTAssertFalse(alert.window.isVisible)
        XCTAssertTrue(preview.isVisible)
        XCTAssertEqual(preview.level, originalPreviewLevel)
    }

    @MainActor
    func testSystemDialogUsesSameOrderingAndRestoresItsOwnConfiguration() {
        _ = NSApplication.shared
        let preview = NSPanel(contentRect: .init(x: 0, y: 0, width: 440, height: 320),
                              styleMask: [.titled], backing: .buffered, defer: false)
        AppWindowChrome.configure(preview)
        preview.makeKeyAndOrderFront(nil)
        defer { preview.orderOut(nil) }
        let dialog = NSPanel(contentRect: .init(x: 0, y: 0, width: 560, height: 320),
                             styleMask: [.titled], backing: .buffered, defer: false)
        let level = dialog.level
        let behavior = dialog.collectionBehavior
        let hides = dialog.hidesOnDeactivate
        DispatchQueue.main.async {
            DispatchQueue.main.async {
                XCTAssertTrue(dialog.parent === preview)
                XCTAssertGreaterThan(dialog.level.rawValue, preview.level.rawValue)
                XCTAssertTrue(dialog.canBecomeKey)
                NSApp.stopModal(withCode: .cancel)
            }
        }
        // Hosted CI has no foreground application, so orderFront cannot reliably
        // establish a key window. Supply the owner whose relationship is tested.
        XCTAssertEqual(AppWindowChrome.runModal(for: dialog, parentWindow: preview) { NSApp.runModal(for: dialog) }, .cancel)
        dialog.orderOut(nil)
        XCTAssertNil(dialog.parent)
        XCTAssertEqual(dialog.level, level)
        XCTAssertEqual(dialog.collectionBehavior, behavior)
        XCTAssertEqual(dialog.hidesOnDeactivate, hides)
        // Drain any delayed ordering callback and ensure it cannot reopen it.
        RunLoop.main.run(until: Date().addingTimeInterval(0.02))
        XCTAssertFalse(dialog.isVisible)
    }

    @MainActor
    func testHistoryRecoveryAlertsRenderWithLongDetailsAndKeepCancelAndRevealResponses() throws {
        _ = NSApplication.shared
        let fixtures = [
            ("damage", "Bazı geçmiş kayıtları okunamadı", "Okunabilen kayıtlar korunuyor. Özgün geçmiş dosyası silinmedi; yeni kayıt yazılırken kurtarma kopyası oluşturulacak."),
            ("backup", "Geçmiş için kurtarma kopyası oluşturuldu", "Okunabilen kayıtlar korundu. Bozuk özgün dosya, geri alınabilmesi için ayrı bir kopyada saklandı."),
            ("failure", "Geçmiş kaydı tamamlanamadı", "Geçmiş dosyası okunamadı veya kaydedilemedi. Mevcut dosya korunuyor; bu oturumdaki yeni öğeler uygulama kapatılırsa kaybolabilir."),
            ("quit", "Geçmiş kaydı tamamlanamadı", "Geçmiş dosyası okunamadı veya kaydedilemedi. Mevcut dosya korunuyor; bu oturumdaki yeni öğeler uygulama kapatılırsa kaybolabilir."),
            ("notes-recovery", "Hızlı Notlar: bazı kayıtlar okunamadı", "Okunabilen öğeler yüklendi. Özgün kayıt korunuyor; kurtarma kopyası oluşturulmadan üzerine yazılmaz."),
            ("snippets-failure", "Kısa Metinler: kayıt tamamlanamadı", "Kurtarma kopyası oluşturulamadı. Özgün kayıt korunuyor; bu oturumdaki değişiklikler henüz kaydedilmedi."),
            ("video-stop", "İndirme durdurulamadı", "İndirme işlemi durdurulamadı; geçici dosyalar korunuyor."),
            ("vault-recovery", "Bazı şifreli öğeler okunamadı", "Okunamayan şifreli dosyalar silinmedi. Klasör erişimini kontrol edin veya dosyaları sağlam yedekten geri yükleyip yeniden deneyin.")
        ]
        for (name, title, detail) in fixtures {
            let alert = AppThemedAlert()
            alert.alertStyle = .warning
            alert.messageText = title
            alert.informativeText = detail + "\n\n" + String(repeating: "/Volumes/Uzun klasör adı ve özel karakterler/", count: 8)
            if name == "vault-recovery" {
                alert.addButton(withTitle: "Yeniden dene")
                alert.addButton(withTitle: "Finder'da Göster")
                alert.addButton(withTitle: "Tamam")
            } else if name == "quit" {
                alert.addButton(withTitle: "Yeniden dene")
                alert.addButton(withTitle: "Kapat")
                alert.addButton(withTitle: "Vazgeç")
            } else if name == "snippets-failure" {
                alert.addButton(withTitle: "Tamam")
            } else if name == "video-stop" {
                alert.addButton(withTitle: "Yeniden dene")
                alert.addButton(withTitle: "Vazgeç")
            } else {
                alert.addButton(withTitle: "Finder'da Göster")
                alert.addButton(withTitle: "Tamam")
            }
            var captured: NSBitmapImageRep?
            DispatchQueue.main.async {
                guard let view = alert.window.contentView else { return alert.finish(.abort) }
                view.layoutSubtreeIfNeeded()
                if let bitmap = view.bitmapImageRepForCachingDisplay(in: view.bounds) {
                    view.cacheDisplay(in: view.bounds, to: bitmap)
                    captured = bitmap
                }
                alert.finish(.abort)
            }
            XCTAssertEqual(alert.runModal(), .abort)
            let image = try XCTUnwrap(captured)
            XCTAssertEqual(alert.window.frame.width, 560)
            XCTAssertEqual(alert.window.frame.height, 320)
            if let output = ProcessInfo.processInfo.environment["MACMAXXING_WINDOW_PREVIEW_DIR"] {
                let directory = URL(fileURLWithPath: output)
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try XCTUnwrap(image.representation(using: .png, properties: [:]))
                    .write(to: directory.appendingPathComponent("history-alert-\(name).png"))
            }
        }
    }

    @MainActor
    func testChromePreservesResizeAndHidesSystemButtons() {
        _ = NSApplication.shared
        let window = NSPanel(contentRect: NSRect(x: 0, y: 0, width: 660, height: 470),
                             styleMask: [.titled, .closable, .resizable], backing: .buffered, defer: false)
        AppWindowChrome.configure(window)
        XCTAssertTrue(window.styleMask.contains(.resizable))
        XCTAssertTrue(window.styleMask.contains(.fullSizeContentView))
        XCTAssertTrue(window.isMovableByWindowBackground)
        XCTAssertFalse(window.isOpaque)
        XCTAssertEqual(window.backgroundColor, .clear)
        XCTAssertEqual(window.level, AppWindowChrome.dashboardChildWindowLevel)
        XCTAssertTrue(window.standardWindowButton(.closeButton)?.isHidden == true)
        XCTAssertEqual(window.titleVisibility, .hidden)
    }

    @MainActor
    func testModalCloseNeverAcceptsActionAndButtonResponsesRemainCompatible() {
        _ = NSApplication.shared
        for response in [NSApplication.ModalResponse.abort, .alertFirstButtonReturn, .alertSecondButtonReturn] {
            let alert = AppThemedAlert()
            alert.messageText = "Confirmation"
            alert.informativeText = "A close or escape must not run the requested action."
            alert.addButton(withTitle: "Continue")
            alert.addButton(withTitle: "Cancel")
            DispatchQueue.main.async { alert.finish(response) }
            XCTAssertEqual(alert.runModal(), response)
            XCTAssertFalse(alert.window.isVisible)
            XCTAssertNil(alert.window.contentView)
        }
    }

    @MainActor
    func testRealContentRendersAtMinimumAndDefaultWindowSizes() throws {
        _ = NSApplication.shared
        let key = "window-render-tests.\(UUID().uuidString)"
        defer { AppPreferences.shared.removeObject(forKey: key) }
        let data = try JSONSerialization.data(withJSONObject: [[
            "id": UUID().uuidString,
            "title": "Uzun bir toplantı notu başlığı ve yapılacaklar",
            "text": "# Toplantı notları\n\nKararlar ve sonraki adımlar.\n\n" + String(repeating: "Okunabilir içerik ve notlar.\n", count: 15)
        ]])
        AppPreferences.shared.set(data, forKey: key)
        let cases: [(String, AnyView, [NSSize])] = [
            ("notes", AnyView(ScratchpadView(storageKey: key)), [.init(width: 460, height: 320), .init(width: 660, height: 470)]),
            ("snippets-empty", AnyView(SnippetEditor(key: key + ".empty")), [.init(width: 400, height: 300), .init(width: 550, height: 410)]),
            // The command palette is its own glass launcher now; CommandPaletteRenderingTests covers it.
            ("audio-empty", AnyView(ApplicationMixerView(model: ApplicationAudioMixer.shared)), [.init(width: 480, height: 320), .init(width: 590, height: 470)])
        ]
        for (name, content, sizes) in cases {
            for size in sizes {
                let shell = AppWindowShell(title: "\(name) — Pencere başlığı", symbol: "note.text", onClose: {}) { content }
                let image = try renderTestBitmap(AnyView(shell), size: size)
                XCTAssertLessThan(image.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, 0.1, "Corners must be transparent: \(name) \(size)")
                XCTAssertGreaterThan(image.colorAt(x: image.pixelsWide / 2, y: image.pixelsHigh / 2)?.alphaComponent ?? 0, 0.8)
                if let output = ProcessInfo.processInfo.environment["MACMAXXING_WINDOW_PREVIEW_DIR"] {
                    let directory = URL(fileURLWithPath: output, isDirectory: true)
                    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                    try XCTUnwrap(image.representation(using: .png, properties: [:]))
                        .write(to: directory.appendingPathComponent("\(name)-\(Int(size.width)).png"))
                }
            }
        }
    }
    @MainActor
    func testLargerToolsUseTheSameSurfaceAtRealMinimumSizes() throws {
        let suite = "window-tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let cases: [(String, AnyView, [NSSize])] = [
            ("welcome", AnyView(AppWindowShell(title: "MacMaxxing", symbol: "sparkles", onClose: {}) {
                OnboardingView()
            }), [.init(width: 620, height: 560)]),
            ("camera", cameraPreviewForTesting(), [.init(width: 976, height: 529), .init(width: 1080, height: 760), .init(width: 1232, height: 687), .init(width: 1280, height: 900)]),
            ("teleprompter", AnyView(TeleprompterEditorView(model: TeleprompterModel(defaults: defaults), onStart: {}, onOpenCameraStudio: {}, onOpenDocument: {}, onSaveDocument: {}, onClose: {})), [.init(width: 960, height: 529), .init(width: 960, height: 680), .init(width: 1120, height: 760), .init(width: 1232, height: 687)]),
            ("settings", AnyView(SettingsPanelView(settings: .default, updateState: .idle, permissions: [], logPath: "", onPreview: { _ in }, onSave: { _ in }, onClose: {}, onCheckForUpdates: {}, onOpenUpdate: {}, onRequestPermissions: {}, onRevealLogs: {})), [.init(width: 760, height: 529)])
        ]
        for (name, view, sizes) in cases {
            for size in sizes {
                let image = try renderTestBitmap(view, size: size)
                XCTAssertLessThan(image.colorAt(x: 0, y: 0)?.alphaComponent ?? 1, 0.1)
                if let output = ProcessInfo.processInfo.environment["MACMAXXING_WINDOW_PREVIEW_DIR"] {
                    try FileManager.default.createDirectory(at: URL(fileURLWithPath: output), withIntermediateDirectories: true)
                    let url = URL(fileURLWithPath: output).appendingPathComponent("\(name)-\(Int(size.width))x\(Int(size.height)).png")
                    try XCTUnwrap(image.representation(using: .png, properties: [:])).write(to: url)
                }
            }
        }
    }

}
