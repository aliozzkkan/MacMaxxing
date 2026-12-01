import AppKit
import Foundation
import MacMaxxingCore
import SwiftUI

/// Mikrofon ve kamera kullanım göstergesi (`.privacy`): kullanım sürerken kalıcı, bitince kalkar.
///
/// - Mikrofon: CoreAudio özellik dinleyicileri (olay güdümlü). macOS 14.2+ süreç nesneleriyle
///   girişi hangi uygulamanın kullandığı bulunur; yoksa varsayılan giriş aygıtının
///   `IsRunningSomewhere` değerine düşülür (uygulama adı olmadan).
/// - Kamera: CoreMediaIO `DeviceIsRunningSomewhere` dinleyicileri. Genel bir API uygulamayı
///   adlandırmaz; kamera uygulama adı olmadan gösterilir.
@MainActor
final class LiveActivityPrivacySource: LiveActivitySource {
    static let microphoneID = "privacy.microphone"
    static let cameraID = "privacy.camera"

    struct AudioProcess: Equatable {
        var pid: pid_t
        var bundleID: String?
        var isRunningInput: Bool
    }

    struct App {
        var name: String
        var icon: NSImage?
    }

    enum MicrophoneUsage: Equatable {
        case unnamed
        case clients([AudioProcess])
    }

    /// `processes == nil` süreç nesneleri okunamadı demektir (eski macOS); o zaman aygıt durumuna düşülür.
    static func microphoneUsage(
        processes: [AudioProcess]?, deviceRunning: Bool, ownPID: pid_t, ownBundleID: String?
    ) -> MicrophoneUsage? {
        guard let processes else { return deviceRunning ? .unnamed : nil }
        let clients = processes.filter { process in
            guard process.isRunningInput, process.pid != ownPID else { return false }
            if let own = ownBundleID, let id = process.bundleID, id == own || id.hasPrefix(own + ".") { return false }
            if let id = process.bundleID, isAlwaysListeningSystemService(id) { return false }
            return true
        }
        return clients.isEmpty ? nil : .clients(clients)
    }

    /// System services that keep the input open in the background ("Hey Siri", speech detection,
    /// audio plumbing). Counting them would show a permanent indicator the user cannot act on.
    static let alwaysListeningSystemPrefixes = [
        "com.apple.corespeech", "com.apple.CoreSpeech", "com.apple.siri", "com.apple.Siri",
        "com.apple.assistant", "com.apple.audio.", "com.apple.accessibility.heard",
        "com.apple.SpeechRecognitionCore", "com.apple.coreaudiod"
    ]

    static func isAlwaysListeningSystemService(_ bundleID: String) -> Bool {
        alwaysListeningSystemPrefixes.contains { bundleID.hasPrefix($0) }
    }

    /// "com.google.Chrome.helper.renderer" -> kendisi, sonra daha kısa önekler (en az iki bileşen).
    static func candidateBundleIDs(_ bundleID: String) -> [String] {
        let parts = bundleID.split(separator: ".").map(String.init)
        guard parts.count >= 2 else { return [bundleID] }
        return stride(from: parts.count, through: 2, by: -1).map { parts.prefix($0).joined(separator: ".") }
    }

    static func microphoneActivity(apps: [App], unnamed: Bool) -> LiveActivity {
        let names = apps.map(\.name)
        let primary = apps.first
        let leading: LiveActivityGlyph
        if let icon = primary?.icon { leading = .image(icon) } else { leading = .symbol("mic.fill") }
        let label: String
        if let first = names.first {
            label = L10n.tr("Mikrofon kullanılıyor: \(first)")
        } else {
            label = L10n.tr("Mikrofon kullanılıyor")
        }
        let detail: [String] = names.count > 1 ? names : []
        return LiveActivity(
            id: microphoneID, kind: .privacy, priority: 85,
            leading: leading, trailing: .symbol("mic.fill"), tint: .orange,
            accessibilityLabel: label, expiresAt: nil, detailLines: detail
        )
    }

    static func cameraActivity() -> LiveActivity {
        LiveActivity(
            id: cameraID, kind: .privacy, priority: 86,
            leading: .symbol("video.fill"), trailing: .symbol("circle.fill"), tint: .green,
            accessibilityLabel: L10n.tr("Kamera kullanılıyor"), expiresAt: nil
        )
    }

    private let center: LiveActivityCenter
    private let audio = PrivacyAudioMonitor()
    private let camera = PrivacyCameraMonitor()
    private var iconCache: [String: App] = [:]
    private var running = false

    init(center: LiveActivityCenter) {
        self.center = center
    }

    func start() {
        guard !running else { return }
        running = true
        audio.start { [weak self] in self?.reconcileMicrophone() }
        camera.start { [weak self] in self?.reconcileCamera() }
        reconcileMicrophone()
        reconcileCamera()
    }

    func stop() {
        running = false
        audio.stop()
        camera.stop()
        iconCache = [:]
        center.end(id: Self.microphoneID)
        center.end(id: Self.cameraID)
    }

    private func reconcileCamera() {
        guard running else { return }
        if camera.isAnyRunning() { center.post(Self.cameraActivity()) } else { center.end(id: Self.cameraID) }
    }

    private func reconcileMicrophone() {
        guard running else { return }
        let reading = audio.read()
        let usage = Self.microphoneUsage(
            processes: reading.processes, deviceRunning: reading.deviceRunning,
            ownPID: getpid(), ownBundleID: Bundle.main.bundleIdentifier
        )
        switch usage {
        case nil:
            center.end(id: Self.microphoneID)
        case .unnamed:
            center.post(Self.microphoneActivity(apps: [], unnamed: true))
        case let .clients(clients):
            var apps = clients.map(resolve)
            apps.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
            center.post(Self.microphoneActivity(apps: apps, unnamed: false))
        }
    }

    private func resolve(_ process: AudioProcess) -> App {
        let key = process.bundleID ?? "pid:\(process.pid)"
        if let cached = iconCache[key] { return cached }
        var running = NSRunningApplication(processIdentifier: process.pid)
        if running?.localizedName == nil, let id = process.bundleID {
            for candidate in Self.candidateBundleIDs(id) {
                if let app = NSRunningApplication.runningApplications(withBundleIdentifier: candidate).first {
                    running = app
                    break
                }
            }
        }
        let name = running?.localizedName ?? process.bundleID ?? L10n.tr("Bir uygulama")
        let app = App(name: name, icon: running?.icon)
        iconCache[key] = app
        return app
    }
}
