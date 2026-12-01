import MacMaxxingCore
import AppKit
import ApplicationServices
import AVFoundation
import EventKit
import Foundation
import CoreGraphics
import Speech

enum PermissionKind: CaseIterable, Equatable {
    case calendar, reminders, camera, screenCapture, applicationAudio
    case accessibility, microphone, speechRecognition, screenshotFolder

    var title: String {
        switch self {
        case .calendar: return L10n.tr("Takvim")
        case .reminders: return L10n.tr("Hatırlatıcılar")
        case .screenCapture: return L10n.tr("Ekran kaydı")
        case .applicationAudio: return L10n.tr("Uygulama sesleri")
        case .camera: return L10n.tr("Kamera")
        case .accessibility: return L10n.tr("Erişilebilirlik")
        case .microphone: return L10n.tr("Mikrofon")
        case .speechRecognition: return L10n.tr("Konuşma tanıma")
        case .screenshotFolder: return L10n.tr("Ekran görüntüsü klasörü")
        }
    }

    var systemImage: String {
        switch self {
        case .calendar: return "calendar"
        case .reminders: return "checklist"
        case .screenCapture: return "text.viewfinder"
        case .applicationAudio: return "speaker.wave.2"
        case .camera: return "camera"
        case .accessibility: return "accessibility"
        case .microphone: return "mic"
        case .speechRecognition: return "waveform"
        case .screenshotFolder: return "folder"
        }
    }
}

enum PermissionLevel: Equatable {
    case allowed, needsAction, unavailable, onUse, notRequested

    var label: String {
        switch self {
        case .onUse: return L10n.tr("Kullanırken kontrol edilir")
        case .allowed: return L10n.tr("Hazır")
        case .needsAction: return L10n.tr("İzin gerekli")
        case .unavailable: return L10n.tr("Kullanılamıyor")
        case .notRequested: return L10n.tr("Henüz sorulmadı")
        }
    }
}

struct PermissionItem: Equatable, Identifiable {
    var id: PermissionKind { kind }
    let kind: PermissionKind
    let level: PermissionLevel
    let detail: String
}

/// Reading authorization never asks for it. Folder state comes from the existing
/// background scanner, not synchronous disk access or a supposed global TCC bit.
struct PermissionAuthorizationState {
    var screenCapture: Bool
    var accessibility: Bool
    var calendar: EKAuthorizationStatus
    var reminders: EKAuthorizationStatus
    var camera: AVAuthorizationStatus
    var microphone: AVAuthorizationStatus
    var speech: SFSpeechRecognizerAuthorizationStatus

    static func current() -> Self {
        Self(screenCapture: CGPreflightScreenCaptureAccess(), accessibility: AXIsProcessTrusted(),
             calendar: EKEventStore.authorizationStatus(for: .event),
             reminders: EKEventStore.authorizationStatus(for: .reminder),
             camera: AVCaptureDevice.authorizationStatus(for: .video),
             microphone: AVCaptureDevice.authorizationStatus(for: .audio),
             speech: SFSpeechRecognizer.authorizationStatus())
    }
}

enum PermissionCenter {
    static func snapshot(using state: PermissionAuthorizationState = .current(),
                         screenshotStatus: ScreenshotScanStatus? = nil) -> [PermissionItem] {
        [
            PermissionItem(kind: .screenCapture, level: state.screenCapture ? .allowed : .needsAction, detail: L10n.tr("Ekrandan alan seçip metin ve QR okumak için kullanılır. Kayıtlı görselleri okumak bu izni gerektirmez.")),
            PermissionItem(kind: .applicationAudio, level: .onUse, detail: L10n.tr("Uygulama sesini değiştirdiğinizde macOS sistem sesi iznini kontrol eder. Ses dosyası oluşturulmaz.")),
            PermissionItem(kind: .calendar, level: level(for: state.calendar), detail: L10n.tr("Bugünkü etkinlikleri göstermek için kullanılır.")),
            PermissionItem(kind: .reminders, level: level(for: state.reminders), detail: L10n.tr("Bugünkü görevleri göstermek için kullanılır.")),
            PermissionItem(kind: .camera, level: level(for: state.camera), detail: L10n.tr("Kamera widget ve ayna önizlemesi için kullanılır.")),
            PermissionItem(kind: .accessibility, level: state.accessibility ? .allowed : .needsAction, detail: L10n.tr("Açık pencereleri aramak ve biçimlendirmesiz yapıştırmak için kullanılır. Sistem Ayarları > Gizlilik ve Güvenlik > Erişilebilirlik bölümünde MacMaxxing'e izin verin.")),
            PermissionItem(kind: .microphone, level: level(for: state.microphone), detail: L10n.tr("Teleprompter ses ve kelime takibi için kullanılır. İzin ilk kullanımda istenir; reddedildiyse Sistem Ayarları > Gizlilik ve Güvenlik > Mikrofon bölümünde MacMaxxing'e izin verin.")),
            PermissionItem(kind: .speechRecognition, level: level(for: state.speech), detail: L10n.tr("Teleprompter kelime takibi için kullanılır. İzin ilk kullanımda istenir; reddedildiyse Sistem Ayarları > Gizlilik ve Güvenlik > Konuşma Tanıma bölümünde MacMaxxing'e izin verin.")),
            folderItem(for: screenshotStatus)
        ]
    }

    /// The permissions that can still be asked in-app (each shows a macOS prompt), in list order.
    static func requestable(in items: [PermissionItem]) -> [PermissionKind] {
        items.filter { action(for: $0) == .request }.map(\.kind)
    }

    static func level(for status: EKAuthorizationStatus) -> PermissionLevel {
        switch status {
        case .fullAccess: return .allowed
        case .notDetermined: return .notRequested
        case .denied, .writeOnly: return .needsAction
        case .restricted: return .unavailable
        @unknown default: return .unavailable
        }
    }

    static func level(for status: AVAuthorizationStatus) -> PermissionLevel {
        switch status {
        case .authorized: return .allowed
        case .notDetermined: return .notRequested
        case .denied: return .needsAction
        case .restricted: return .unavailable
        @unknown default: return .unavailable
        }
    }

    static func level(for status: SFSpeechRecognizerAuthorizationStatus) -> PermissionLevel {
        switch status {
        case .authorized: return .allowed
        case .notDetermined: return .notRequested
        case .denied: return .needsAction
        case .restricted: return .unavailable
        @unknown default: return .unavailable
        }
    }

    private static func folderItem(for status: ScreenshotScanStatus?) -> PermissionItem {
        let level: PermissionLevel
        let detail: String
        switch status {
        case .ready:
            level = .allowed
            detail = L10n.tr("Klasör okunabiliyor. Silme ve kayıt erişimi işlem sırasında kontrol edilir; ekran kaydı izni bu erişimi sağlamaz.")
        case .unavailable(let path, let reason):
            level = reason == .permissionDenied ? .needsAction : .unavailable
            detail = (reason == .permissionDenied
                ? L10n.tr("Erişim Ver düğmesiyle ekran görüntüsü klasörünü seçip macOS onayını verin. Ekran kaydı izni klasör erişimi sağlamaz.")
                : status?.explanation ?? "") + "\n" + path
        case .loading, nil:
            level = .onUse
            detail = L10n.tr("Erişim Ver düğmesiyle ekran görüntüsü klasörünü seçip macOS onayını verin. Ekran kaydı izni klasör erişimi sağlamaz.")
        }
        return PermissionItem(kind: .screenshotFolder, level: level, detail: detail)
    }

    enum Action: Equatable {
        case request, openSettings, chooseFolder
    }

    static func action(for item: PermissionItem) -> Action? {
        if item.kind == .screenshotFolder { return .chooseFolder }
        if item.kind == .applicationAudio || item.level == .unavailable { return nil }
        if item.level == .notRequested { return .request }
        return .openSettings
    }

    static func settingsURL(for kind: PermissionKind) -> URL? {
        let pane: String
        switch kind {
        case .screenCapture: pane = "ScreenCapture"
        case .calendar: pane = "Calendars"
        case .reminders: pane = "Reminders"
        case .camera: pane = "Camera"
        case .accessibility: pane = "Accessibility"
        case .microphone: pane = "Microphone"
        case .speechRecognition: pane = "SpeechRecognition"
        case .applicationAudio, .screenshotFolder: return nil
        }
        return URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_" + pane)
    }

    @MainActor static func perform(_ action: Action, for kind: PermissionKind) async throws -> Bool {
        switch action {
        case .chooseFolder:
            return try ScreenshotFolderAccess.requestAccess(to: ScreenshotHistoryReader.screenshotDirectory())
        case .openSettings:
            guard let url = settingsURL(for: kind) else { return false }
            return NSWorkspace.shared.open(url)
        case .request:
            switch kind {
            case .calendar: return try await EKEventStore().requestFullAccessToEvents()
            case .reminders: return try await EKEventStore().requestFullAccessToReminders()
            case .camera: return await AVCaptureDevice.requestAccess(for: .video)
            case .microphone: return await AVCaptureDevice.requestAccess(for: .audio)
            case .speechRecognition:
                return await withCheckedContinuation { continuation in
                    SFSpeechRecognizer.requestAuthorization { status in
                        continuation.resume(returning: status == .authorized)
                    }
                }
            default: return false
            }
        }
    }

    static var microphoneDeniedMessage: String {
        L10n.tr("Mikrofon erişimi reddedildi. Sistem Ayarları > Gizlilik ve Güvenlik > Mikrofon bölümünde MacMaxxing'e izin verin.")
    }

    static var speechDeniedMessage: String {
        L10n.tr("Konuşma tanıma izni verilmedi. Sistem Ayarları > Gizlilik ve Güvenlik > Konuşma Tanıma bölümünde MacMaxxing'e izin verin.")
    }

    struct Failure {
        let message: String
        let opensSettings: Bool
    }

    static var restrictedMessage: String {
        L10n.tr("Bu izin sistem tarafından kısıtlandı; özellik şu anda kullanılamıyor.")
    }

    static func microphoneFailure(for status: AVAuthorizationStatus) -> Failure? {
        switch status {
        case .authorized, .notDetermined: return nil
        case .denied: return Failure(message: microphoneDeniedMessage, opensSettings: true)
        case .restricted: return Failure(message: restrictedMessage, opensSettings: false)
        @unknown default: return unverifiedFailure
        }
    }

    static func speechFailure(for status: SFSpeechRecognizerAuthorizationStatus) -> Failure? {
        switch status {
        case .authorized: return nil
        case .denied: return Failure(message: speechDeniedMessage, opensSettings: true)
        case .restricted: return Failure(message: restrictedMessage, opensSettings: false)
        case .notDetermined: return unverifiedFailure
        @unknown default: return unverifiedFailure
        }
    }

    private static var unverifiedFailure: Failure {
        Failure(message: L10n.tr("İzin durumu doğrulanamadı. Yeniden deneyin."), opensSettings: false)
    }

    @MainActor static func openAccessibilitySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") else { return }
        NSWorkspace.shared.open(url)
    }
}
