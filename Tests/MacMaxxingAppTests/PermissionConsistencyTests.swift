import AppKit
import AVFoundation
import EventKit
import MacMaxxingCore
@testable import MacMaxxingApp
import Speech
import SwiftUI
import XCTest

final class PermissionConsistencyTests: LocalizedTestCase {
    private var authorized: PermissionAuthorizationState {
        .init(screenCapture: true, accessibility: true, calendar: .fullAccess, reminders: .fullAccess,
              camera: .authorized, microphone: .authorized, speech: .authorized)
    }

    func testPermissionActionsFollowStatusAndNeverAskForRestrictedAccess() throws {
        for kind in [PermissionKind.calendar, .reminders, .camera, .microphone, .speechRecognition] {
            XCTAssertEqual(PermissionCenter.action(for: .init(kind: kind, level: .notRequested, detail: "")), .request)
            XCTAssertEqual(PermissionCenter.action(for: .init(kind: kind, level: .needsAction, detail: "")), .openSettings)
            XCTAssertEqual(PermissionCenter.action(for: .init(kind: kind, level: .allowed, detail: "")), .openSettings)
            XCTAssertNil(PermissionCenter.action(for: .init(kind: kind, level: .unavailable, detail: "")))
            XCTAssertNotNil(PermissionCenter.settingsURL(for: kind))
        }
        XCTAssertEqual(PermissionCenter.action(for: .init(kind: .screenshotFolder, level: .allowed, detail: "")), .chooseFolder)
        XCTAssertEqual(PermissionCenter.action(for: .init(kind: .screenshotFolder, level: .needsAction, detail: "")), .chooseFolder)
        XCTAssertNil(PermissionCenter.action(for: .init(kind: .applicationAudio, level: .onUse, detail: "")))
        XCTAssertNil(PermissionCenter.settingsURL(for: .screenshotFolder))
        XCTAssertNil(PermissionCenter.settingsURL(for: .applicationAudio))
    }

    func testAllPermissionsAppearOnceWithoutRequestingOrReadingFiles() {
        let items = PermissionCenter.snapshot(using: authorized)
        XCTAssertEqual(Set(items.map(\.kind)), Set(PermissionKind.allCases))
        XCTAssertEqual(items.count, PermissionKind.allCases.count)
        XCTAssertEqual(items.first { $0.kind == .screenshotFolder }?.level, .onUse)
        XCTAssertEqual(items.first { $0.kind == .applicationAudio }?.level, .onUse)
        XCTAssertTrue(items.filter { ![.screenshotFolder, .applicationAudio].contains($0.kind) }.allSatisfy { $0.level == .allowed })
    }

    func testNotRequestedDeniedAndRestrictedRemainDistinctForCameraMicrophoneSpeechAndCalendar() {
        for (status, expected) in [(AVAuthorizationStatus.notDetermined, PermissionLevel.notRequested), (.denied, .needsAction), (.restricted, .unavailable), (.authorized, .allowed)] {
            var state = authorized; state.camera = status; state.microphone = status
            let items = PermissionCenter.snapshot(using: state)
            XCTAssertEqual(items.first { $0.kind == .camera }?.level, expected)
            XCTAssertEqual(items.first { $0.kind == .microphone }?.level, expected)
        }
        for (status, expected) in [(SFSpeechRecognizerAuthorizationStatus.notDetermined, PermissionLevel.notRequested), (.denied, .needsAction), (.restricted, .unavailable), (.authorized, .allowed)] {
            var state = authorized; state.speech = status
            XCTAssertEqual(PermissionCenter.snapshot(using: state).first { $0.kind == .speechRecognition }?.level, expected)
        }
        for (status, expected) in [(EKAuthorizationStatus.notDetermined, PermissionLevel.notRequested), (.denied, .needsAction), (.restricted, .unavailable), (.writeOnly, .needsAction), (.fullAccess, .allowed)] {
            var state = authorized; state.calendar = status; state.reminders = status
            let items = PermissionCenter.snapshot(using: state)
            XCTAssertEqual(items.first { $0.kind == .calendar }?.level, expected)
            XCTAssertEqual(items.first { $0.kind == .reminders }?.level, expected)
        }
    }

    func testScreenCaptureDoesNotGrantFolderOrAccessibilityAndRecoveryUsesRealScanState() throws {
        var state = authorized; state.accessibility = false
        let statuses: [(ScreenshotScanStatus?, PermissionLevel)] = [
            (nil, .onUse), (.loading, .onUse), (.ready, .allowed),
            (.unavailable(directoryPath: "/Volumes/demo/Desktop", reason: .permissionDenied), .needsAction),
            (.unavailable(directoryPath: "/Volumes/demo/Desktop", reason: .missing), .unavailable),
            (.unavailable(directoryPath: "/Volumes/demo/Desktop", reason: .readFailed), .unavailable)
        ]
        for (status, expected) in statuses {
            let items = PermissionCenter.snapshot(using: state, screenshotStatus: status)
            XCTAssertEqual(items.first { $0.kind == .screenCapture }?.level, .allowed)
            XCTAssertEqual(items.first { $0.kind == .accessibility }?.level, .needsAction)
            let folder = try XCTUnwrap(items.first { $0.kind == .screenshotFolder })
            XCTAssertEqual(folder.level, expected)
            if case .unavailable(let path, _) = status { XCTAssertTrue(folder.detail.contains(path)) }
        }
        let missing = PermissionCenter.snapshot(using: state, screenshotStatus: .unavailable(directoryPath: "/Volumes/demo/Desktop", reason: .missing)).last!
        XCTAssertTrue(missing.detail.contains("Disk bağlantısını"))
        XCTAssertFalse(missing.detail.contains("gerçek klasörü seçip"))
        state.screenCapture = false
        XCTAssertEqual(PermissionCenter.snapshot(using: state, screenshotStatus: .ready).last?.level, .allowed)
    }

    @MainActor func testWindowPermissionFailureIsAnActionAndRecoveryRestoresWindows() async {
        var reads = 0
        let denied = await WindowSearchService.openWindows(isTrusted: { false }, read: { reads += 1; return .windows([]) })
        let model = PaletteWindowCommands(); var opened = 0
        model.apply(denied, openSettings: { opened += 1 })
        XCTAssertEqual(reads, 0)
        XCTAssertEqual(model.commands.map(\.id), ["window-accessibility-permission"])
        model.commands.first?.action(); XCTAssertEqual(opened, 1)
        var activated = 0
        let recovered = await WindowSearchService.openWindows(isTrusted: { true }, read: {
            reads += 1
            return .windows([.init(id: "1", title: "Document", applicationName: "Editor", activate: { activated += 1 })])
        })
        model.apply(recovered)
        XCTAssertEqual(model.commands.map(\.id), ["window-1"])
        model.commands.first?.action(); XCTAssertEqual(activated, 1)
        let empty = await WindowSearchService.openWindows(isTrusted: { true }, read: { .windows([]) })
        model.apply(empty); XCTAssertTrue(model.commands.isEmpty)
    }

    @MainActor func testPermissionRevokedDuringWindowScanOrAPIRejectedIsNotEmptySuccess() async {
        let model = PaletteWindowCommands()
        var trusted = true
        let revoked = await WindowSearchService.openWindows(isTrusted: { trusted }, read: {
            trusted = false
            return .windows([.init(id: "stale", title: "Old", applicationName: "Old", activate: {})])
        })
        model.apply(revoked)
        XCTAssertEqual(model.commands.map(\.id), ["window-accessibility-permission"])
        let disabled = await WindowSearchService.openWindows(isTrusted: { true }, read: { .permissionRequired })
        model.apply(disabled)
        XCTAssertEqual(model.commands.map(\.id), ["window-accessibility-permission"])
    }

    @MainActor func testCancelledWindowScanCannotPublishPermissionActionOrOldResults() async {
        let task = Task { @MainActor in
            await WindowSearchService.openWindows(isTrusted: { true }, read: {
                withUnsafeCurrentTask { $0?.cancel() }
                return .permissionRequired
            })
        }
        let model = PaletteWindowCommands(); model.apply(await task.value)
        XCTAssertTrue(model.commands.isEmpty)
    }

    func testPermissionMessagesNameMacMaxxingAndAvoidTurkishFallbackInEverySupportedLanguage() {
        defer { L10n.setLanguageOverride(nil) }
        for code in ["tr", "en", "de", "fr", "es", "it", "nl", "pl", "pt-BR", "ru", "uk", "ja", "ko", "zh-Hans", "zh-Hant", "ar"] {
            L10n.setLanguageOverride(code)
            if code != "tr" {
                XCTAssertNotEqual(PermissionKind.screenCapture.title, "Ekran kaydı", code)
                XCTAssertNotEqual(PermissionKind.applicationAudio.title, "Uygulama sesleri", code)
                XCTAssertNotEqual(PermissionLevel.onUse.label, "Kullanırken kontrol edilir", code)
                for key in ["İzin iste", "Okunabiliyor", "Klasör erişimi kaydedildi.", "Yalnızca kullanacağınız özelliklere izin verin. Düğmeler ilgili macOS penceresini açar; son onayı siz verirsiniz.", "Sistem Ayarları’nda MacMaxxing anahtarını açın; geri döndüğünüzde durum güncellenir.", "İzin verilmedi. Yeniden izin vermek için Ayarları aç düğmesini kullanın.", "Erişim Ver düğmesiyle ekran görüntüsü klasörünü seçip macOS onayını verin. Ekran kaydı izni klasör erişimi sağlamaz."] {
                    XCTAssertNotEqual(L10n.tr(LocalizedMessage(stringLiteral: key)), key, code)
                }
                let items = PermissionCenter.snapshot(using: authorized)
                XCTAssertFalse(items.first { $0.kind == .screenCapture }!.detail.hasPrefix("Ekrandan alan"), code)
                XCTAssertFalse(items.first { $0.kind == .applicationAudio }!.detail.hasPrefix("Uygulama sesini"), code)
            }
            for message in [PermissionCenter.microphoneDeniedMessage, PermissionCenter.speechDeniedMessage] {
                XCTAssertTrue(message.contains("MacMaxxing"), code)
                XCTAssertFalse(message.contains("Textream"), code)
            }
        }
    }

    func testTeleprompterRestrictedOrUnverifiedPermissionDoesNotRedirectToWrongSettings() {
        XCTAssertNil(PermissionCenter.microphoneFailure(for: .authorized))
        XCTAssertNil(PermissionCenter.microphoneFailure(for: .notDetermined))
        XCTAssertNil(PermissionCenter.speechFailure(for: .authorized))
        XCTAssertEqual(PermissionCenter.microphoneFailure(for: .denied)?.opensSettings, true)
        XCTAssertEqual(PermissionCenter.speechFailure(for: .denied)?.opensSettings, true)
        XCTAssertEqual(PermissionCenter.microphoneFailure(for: .restricted)?.opensSettings, false)
        XCTAssertEqual(PermissionCenter.speechFailure(for: .restricted)?.opensSettings, false)
        XCTAssertEqual(PermissionCenter.speechFailure(for: .notDetermined)?.opensSettings, false)
        XCTAssertEqual(PermissionCenter.microphoneFailure(for: .restricted)?.message, PermissionCenter.restrictedMessage)
        XCTAssertFalse(PermissionCenter.speechFailure(for: .notDetermined)?.message.contains("reddedildi") ?? true)
    }

    @MainActor func testPermissionSettingsAndPaletteRenderAtRealWindowSizes() async throws {
        defer { L10n.setLanguageOverride(nil) }
        let longPath = "/Volumes/" + String(repeating: "Çok uzun klasör 日本語/", count: 10)
        var blocked = authorized; blocked.microphone = .notDetermined; blocked.speech = .restricted; blocked.accessibility = false
        for code in ["tr", "en", "de", "ar"] {
            L10n.setLanguageOverride(code)
            for (index, size) in [SettingsWindowLayout.minimumSize, SettingsWindowLayout.defaultSize].enumerated() {
                for (name, items) in [("empty", [PermissionItem]()), ("ready", PermissionCenter.snapshot(using: authorized, screenshotStatus: .ready)),
                                      ("blocked-long", PermissionCenter.snapshot(using: blocked, screenshotStatus: .unavailable(directoryPath: longPath, reason: .permissionDenied)))] {
                    let view = SettingsPanelView(settings: .default, updateState: .idle, permissions: items, logPath: "",
                        onPreview: { _ in }, onSave: { _ in }, onClose: {}, onCheckForUpdates: {}, onOpenUpdate: {},
                        onRequestPermissions: {}, onRevealLogs: {}, initialSection: .permissions)
                    try await saveRender(AnyView(view), size: size, name: "settings-\(code)-\(index)-\(name)")
                    if !items.isEmpty {
                        try await saveRender(AnyView(view), size: size, name: "settings-\(code)-\(index)-\(name)-bottom", scrollToBottom: true)
                    }
                }
            }
            for denied in [false, true] {
                let model = PaletteWindowCommands()
                model.apply(denied ? .permissionRequired : .windows([.init(id: "1", title: String(repeating: "Uzun pencere başlığı ", count: 8), applicationName: "Editor", activate: {})]))
                let view = CommandPaletteView(commands: [], windowCommands: model, animatesOpening: false, perform: { _ in })
                try await saveRender(AnyView(view), size: NSSize(width: 600, height: 460), name: "palette-\(code)-\(denied)")
            }
        }
    }

    @MainActor private func saveRender(_ view: AnyView, size: NSSize, name: String, scrollToBottom: Bool = false) async throws {
        let bitmap: NSBitmapImageRep
        if scrollToBottom {
            let probe = PermissionScrollProbe()
            let content = ScrollViewReader { proxy in
                view.onAppear { probe.scroll = { proxy.scrollTo("permission-refresh", anchor: .bottom) } }
            }
            let host = NSHostingView(rootView: content.frame(width: size.width, height: size.height))
            let window = NSWindow(contentRect: NSRect(x: -20_000, y: -20_000, width: size.width, height: size.height),
                styleMask: [.borderless], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.contentView = host
            window.orderFront(nil)
            defer { window.orderOut(nil); window.contentView = nil }
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            try await Task.sleep(for: .milliseconds(30))
            let scroll = try XCTUnwrap(probe.scroll, "ScrollViewReader must be attached to the real settings viewport")
            scroll()
            try await Task.sleep(for: .milliseconds(30))
            host.layoutSubtreeIfNeeded(); host.displayIfNeeded()
            let rendered = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
            rendered.size = size
            host.cacheDisplay(in: host.bounds, to: rendered)
            bitmap = rendered
        } else {
            bitmap = try renderTestBitmap(view, size: size)
        }
        XCTAssertEqual(bitmap.pixelsWide, Int(size.width * 2)); XCTAssertEqual(bitmap.pixelsHigh, Int(size.height * 2))
        if let output = ProcessInfo.processInfo.environment["MACMAXXING_PERMISSION_QA_DIR"] {
            let directory = URL(fileURLWithPath: output); try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try XCTUnwrap(bitmap.representation(using: .png, properties: [:])).write(to: directory.appendingPathComponent(name + ".png"))
        }
    }
}

@MainActor private final class PermissionScrollProbe {
    var scroll: (() -> Void)?
}
