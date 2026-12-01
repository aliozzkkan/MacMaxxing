import AppKit
import ApplicationServices
import AVFoundation
import MacMaxxingCore
import Speech
import SwiftUI

enum FeatureCategory: CaseIterable {
    case island, files, productivity, screen, developer

    var title: String {
        switch self {
        case .island: return L10n.tr("Ada")
        case .files: return L10n.tr("Dosya ve pano")
        case .productivity: return L10n.tr("Üretkenlik")
        case .screen: return L10n.tr("Ekran")
        case .developer: return L10n.tr("Geliştirici")
        }
    }
}

enum FeatureRequirement: CaseIterable {
    case accessibility, screenRecording, microphone, speechRecognition

    var title: String {
        switch self {
        case .accessibility: return L10n.tr("Erişilebilirlik")
        case .screenRecording: return L10n.tr("Ekran kaydı")
        case .microphone: return L10n.tr("Mikrofon")
        case .speechRecognition: return L10n.tr("Konuşma tanıma")
        }
    }

    /// Reading the state never prompts.
    var isGranted: Bool {
        switch self {
        case .accessibility: return AXIsProcessTrusted()
        case .screenRecording: return CGPreflightScreenCaptureAccess()
        case .microphone: return AVCaptureDevice.authorizationStatus(for: .audio) == .authorized
        case .speechRecognition: return SFSpeechRecognizer.authorizationStatus() == .authorized
        }
    }

    /// Asks the system when the state is undetermined, otherwise opens the matching Settings pane.
    @MainActor
    func request() {
        switch self {
        case .accessibility:
            let key = "AXTrustedCheckOptionPrompt" as CFString
            _ = AXIsProcessTrustedWithOptions([key: true] as CFDictionary)
            PermissionCenter.openAccessibilitySettings()
        case .screenRecording:
            if !CGRequestScreenCaptureAccess() { open(.screenCapture) }
        case .microphone:
            if AVCaptureDevice.authorizationStatus(for: .audio) == .notDetermined {
                Task { _ = try? await PermissionCenter.perform(.request, for: .microphone) }
            } else {
                open(.microphone)
            }
        case .speechRecognition:
            if SFSpeechRecognizer.authorizationStatus() == .notDetermined {
                Task { _ = try? await PermissionCenter.perform(.request, for: .speechRecognition) }
            } else {
                open(.speechRecognition)
            }
        }
    }

    @MainActor
    private func open(_ kind: PermissionKind) {
        if let url = PermissionCenter.settingsURL(for: kind) { NSWorkspace.shared.open(url) }
    }
}

/// A self-contained tool. Add one instance to `FeatureRegistry.makeAll()`; nothing else is wired by hand.
@MainActor
protocol AppFeature: AnyObject {
    /// Stable kebab-case identifier; also the namespace of the feature's stored settings.
    var id: String { get }
    var title: String { get }
    var summary: String { get }
    /// SF Symbol name.
    var symbol: String { get }
    var category: FeatureCategory { get }
    var defaultEnabled: Bool { get }
    var requirements: [FeatureRequirement] { get }
    func start(context: FeatureContext)
    func stop()
    func paletteCommands() -> [PaletteCommand]
    var paletteProvider: (any PaletteQueryProvider)? { get }
    /// Extra controls shown under the feature's switch while it is enabled.
    func settingsContent() -> AnyView?
}

extension AppFeature {
    var requirements: [FeatureRequirement] { [] }
    func paletteCommands() -> [PaletteCommand] { [] }
    var paletteProvider: (any PaletteQueryProvider)? { nil }
    func settingsContent() -> AnyView? { nil }
}
