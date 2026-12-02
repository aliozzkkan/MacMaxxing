import MacMaxxingCore
@preconcurrency import AVFoundation
import AppKit
import SwiftUI

struct CameraStudioDevice: Identifiable, Equatable {
    let id: String
    let name: String
}

@MainActor
final class CameraStudioModel: ObservableObject {
    let session: AVCaptureSession

    @Published var cameras: [CameraStudioDevice] = []
    @Published var microphones: [CameraStudioDevice] = []
    @Published var selectedCameraID = ""
    @Published var selectedMicrophoneID = ""
    @Published var cameraEnabled = true
    @Published var microphoneEnabled = true
    @Published var isMirrored = true
    @Published var aspectRatio = "16:9"
    @Published var zoom = 1.0
    @Published var rotationDegrees = 0.0
    @Published var brightness = 0.0
    @Published var contrast = 1.0
    @Published var saturation = 1.0
    @Published var warmth = 0.0
    @Published var backgroundBlur = 0.0
    @Published var isRecording = false
    @Published var recordingDuration: TimeInterval = 0
    @Published var audioLevel = 0.12
    @Published var statusMessage = L10n.tr("Hazır")
    @Published var latestRecordingURL: URL?
    @Published var latestRecordingThumbnail: NSImage?
    @Published var alwaysOnTop = false

    private let onCameraSelected: (String) -> Void
    private let onMicrophoneSelected: (String) -> Void
    private let onRecordToggle: () -> Void
    private let onCameraEnabledChanged: (Bool) -> Void
    private let onMicrophoneEnabledChanged: (Bool) -> Void
    private let onToggleFullScreen: () -> Void
    private let onAlwaysOnTopChanged: (Bool) -> Void
    private var recordingTimer: Timer?

    init(
        session: AVCaptureSession,
        onCameraSelected: @escaping (String) -> Void,
        onMicrophoneSelected: @escaping (String) -> Void,
        onRecordToggle: @escaping () -> Void,
        onCameraEnabledChanged: @escaping (Bool) -> Void,
        onMicrophoneEnabledChanged: @escaping (Bool) -> Void,
        onToggleFullScreen: @escaping () -> Void,
        onAlwaysOnTopChanged: @escaping (Bool) -> Void
    ) {
        self.session = session
        self.onCameraSelected = onCameraSelected
        self.onMicrophoneSelected = onMicrophoneSelected
        self.onRecordToggle = onRecordToggle
        self.onCameraEnabledChanged = onCameraEnabledChanged
        self.onMicrophoneEnabledChanged = onMicrophoneEnabledChanged
        self.onToggleFullScreen = onToggleFullScreen
        self.onAlwaysOnTopChanged = onAlwaysOnTopChanged
        restoreAdjustments()
        loadLatestRecordingIfAvailable()
    }

    func updateDevices(
        cameras: [AVCaptureDevice],
        microphones: [AVCaptureDevice],
        selectedCameraID: String,
        selectedMicrophoneID: String
    ) {
        self.cameras = cameras.map { CameraStudioDevice(id: $0.uniqueID, name: $0.localizedName) }
        self.microphones = microphones.map { CameraStudioDevice(id: $0.uniqueID, name: $0.localizedName) }
        self.selectedCameraID = self.cameras.contains(where: { $0.id == selectedCameraID })
            ? selectedCameraID
            : (self.cameras.first?.id ?? "")
        self.selectedMicrophoneID = self.microphones.contains(where: { $0.id == selectedMicrophoneID })
            ? selectedMicrophoneID
            : (self.microphones.first?.id ?? "")
        microphoneEnabled = !microphones.isEmpty
    }

    func selectCamera(_ id: String) {
        selectedCameraID = id
        onCameraSelected(id)
    }

    func selectMicrophone(_ id: String) {
        selectedMicrophoneID = id
        onMicrophoneSelected(id)
    }

    func toggleRecording() {
        onRecordToggle()
    }

    func setCameraEnabled(_ isEnabled: Bool) {
        cameraEnabled = isEnabled
        onCameraEnabledChanged(isEnabled)
    }

    func setMicrophoneEnabled(_ isEnabled: Bool) {
        microphoneEnabled = isEnabled
        onMicrophoneEnabledChanged(isEnabled)
    }

    func toggleFullScreen() {
        onToggleFullScreen()
    }

    func toggleAlwaysOnTop() {
        alwaysOnTop.toggle()
        onAlwaysOnTopChanged(alwaysOnTop)
    }

    func beginRecording(to url: URL) {
        isRecording = true
        recordingDuration = 0
        statusMessage = L10n.tr("Kaydediliyor")
        recordingTimer?.invalidate()
        // Süre sayaç artışıyla değil başlangıç tarihinden hesaplanır (gecikme/kayma birikmez).
        let startedAt = Date()
        recordingTimer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self else { return }
                self.recordingDuration = Date().timeIntervalSince(startedAt)
                self.refreshAudioLevel()
            }
        }
        recordingTimer?.tolerance = 0.05
    }

    func finishRecording(_ result: Result<URL, Error>) {
        isRecording = false
        recordingTimer?.invalidate()
        recordingTimer = nil
        switch result {
        case .success(let url):
            statusMessage = L10n.tr("Kayıt tamamlandı")
            latestRecordingURL = url
            latestRecordingThumbnail = Self.thumbnail(for: url)
        case .failure(let error):
            statusMessage = L10n.tr("Kayıt başarısız: \(error.localizedDescription)")
        }
    }

    func showRecordingError(_ message: String) {
        statusMessage = message
    }

    func openLatestRecording() {
        guard let latestRecordingURL else { return }
        NSWorkspace.shared.open(latestRecordingURL)
    }

    func resetAdjustments() {
        brightness = 0
        contrast = 1
        saturation = 1
        warmth = 0
        backgroundBlur = 0
        saveAdjustments()
    }

    func saveAdjustments() {
        let defaults = AppPreferences.shared
        defaults.set(isMirrored, forKey: "camera.isMirrored")
        defaults.set(aspectRatio, forKey: "camera.aspectRatio")
        defaults.set(zoom, forKey: "camera.zoom")
        defaults.set(rotationDegrees, forKey: "camera.rotationDegrees")
        defaults.set(brightness, forKey: "camera.brightness")
        defaults.set(contrast, forKey: "camera.contrast")
        defaults.set(saturation, forKey: "camera.saturation")
        defaults.set(warmth, forKey: "camera.warmth")
        defaults.set(backgroundBlur, forKey: "camera.backgroundBlur")
    }

    private func restoreAdjustments() {
        let defaults = AppPreferences.shared
        if defaults.object(forKey: "camera.isMirrored") != nil {
            isMirrored = defaults.bool(forKey: "camera.isMirrored")
        }
        aspectRatio = defaults.string(forKey: "camera.aspectRatio") ?? "16:9"
        zoom = defaults.object(forKey: "camera.zoom") == nil ? 1 : defaults.double(forKey: "camera.zoom")
        rotationDegrees = defaults.double(forKey: "camera.rotationDegrees")
        brightness = defaults.double(forKey: "camera.brightness")
        contrast = defaults.object(forKey: "camera.contrast") == nil ? 1 : defaults.double(forKey: "camera.contrast")
        saturation = defaults.object(forKey: "camera.saturation") == nil ? 1 : defaults.double(forKey: "camera.saturation")
        warmth = defaults.double(forKey: "camera.warmth")
        backgroundBlur = defaults.double(forKey: "camera.backgroundBlur")
    }

    private func refreshAudioLevel() {
        let channel = session.outputs
            .flatMap(\.connections)
            .first(where: { $0.audioChannels.isEmpty == false })?
            .audioChannels.first
        guard let channel else { return }
        let normalized = max(0, min(1, (Double(channel.averagePowerLevel) + 54) / 54))
        audioLevel = normalized
    }

    private func loadLatestRecordingIfAvailable() {
        guard let movies = FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first else { return }
        let directory = movies.appendingPathComponent(L10n.tr("MacMaxxing Kayıtları"), isDirectory: true)
        guard let urls = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) else { return }
        let latest = urls.filter { $0.pathExtension.lowercased() == "mov" }.max { lhs, rhs in
            let left = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            let right = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
            return left < right
        }
        latestRecordingURL = latest
        if let latest {
            latestRecordingThumbnail = Self.thumbnail(for: latest)
        }
    }

    private static func thumbnail(for url: URL) -> NSImage? {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        guard let image = try? generator.copyCGImage(at: CMTime(seconds: 0.1, preferredTimescale: 600), actualTime: nil) else {
            return nil
        }
        return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
    }
}


final class CameraRecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate {
    var onFinished: ((Result<URL, Error>) -> Void)?

    func fileOutput(
        _ output: AVCaptureFileOutput,
        didFinishRecordingTo outputFileURL: URL,
        from connections: [AVCaptureConnection],
        error: Error?
    ) {
        if let error {
            onFinished?(.failure(error))
        } else {
            onFinished?(.success(outputFileURL))
        }
    }
}

#if DEBUG
@MainActor
func cameraPreviewForTesting() -> AnyView {
    let model = CameraStudioModel(session: AVCaptureSession(), onCameraSelected: { _ in },
        onMicrophoneSelected: { _ in }, onRecordToggle: {}, onCameraEnabledChanged: { _ in },
        onMicrophoneEnabledChanged: { _ in }, onToggleFullScreen: {}, onAlwaysOnTopChanged: { _ in })
    return AnyView(AppWindowShell(title: L10n.tr("Kamera Stüdyosu"), symbol: "camera", onClose: {}) {
        CameraStudioConsoleView(model: model)
    })
}
#endif
