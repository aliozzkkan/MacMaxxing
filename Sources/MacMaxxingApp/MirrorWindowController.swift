import MacMaxxingCore
@preconcurrency import AVFoundation
import AppKit
import SwiftUI

@MainActor
final class MirrorWindowController: NSWindowController {
    private let session = AVCaptureSession()
    private let sessionQueue = DispatchQueue(label: L10n.tr("com.macmaxxing.camera-session"), qos: .userInitiated)
    private let movieOutput = AVCaptureMovieFileOutput()
    private let recordingDelegate = CameraRecordingDelegate()
    private var hasPositionedWindow = false
    private var selectedCameraID = AppPreferences.shared.string(forKey: "camera.selectedVideoDeviceID") ?? ""
    private var selectedMicrophoneID = AppPreferences.shared.string(forKey: "camera.selectedAudioDeviceID") ?? ""
    private var cameraEnabled = true
    private var microphoneEnabled = true
    private var shouldStartRecordingWhenReady = false
    /// Bumped whenever the window is shown or closed, so a permission prompt answered after that
    /// cannot start the camera for a window the user already dismissed.
    private var windowGeneration = 0
    private var isWindowClosed = false
    /// Camera/microphone was switched off or on during a recording; the real input removal
    /// (which turns the system camera/microphone indicator off) is applied once it ends.
    private var inputSyncPendingAfterRecording = false
    /// True while the studio records; the camera package card reads it.
    var isRecording: Bool { movieOutput.isRecording }
    /// Called when a recording starts or ends (the camera capability's `changed` event).
    var onRecordingChanged: (() -> Void)?

    private lazy var previewModel = CameraStudioModel(
        session: session,
        onCameraSelected: { [weak self] id in self?.selectCamera(id) },
        onMicrophoneSelected: { [weak self] id in self?.selectMicrophone(id) },
        onRecordToggle: { [weak self] in self?.toggleRecording() },
        onCameraEnabledChanged: { [weak self] isEnabled in self?.setCameraEnabled(isEnabled) },
        onMicrophoneEnabledChanged: { [weak self] isEnabled in self?.setMicrophoneEnabled(isEnabled) },
        onToggleFullScreen: { [weak self] in self?.window?.toggleFullScreen(nil) },
        onAlwaysOnTopChanged: { [weak self] isEnabled in
            self?.window?.level = isEnabled ? .floating : .normal
        }
    )

    private lazy var previewView = AppWindowHostingView(rootView: AppWindowShell(title: L10n.tr("Kamera Stüdyosu"), symbol: "camera", onClose: { [weak self] in self?.window?.close() }) { CameraStudioConsoleView(model: previewModel) })

    static let sizing = AppWindowSizing(
        defaultSize: NSSize(width: 1_280, height: 900),
        minimumSize: NSSize(width: 1_080, height: 760)
    )

    convenience init() {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: Self.sizing.defaultSize),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.tr("Kamera Stüdyosu")
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.titlebarSeparatorStyle = .none
        window.backgroundColor = .black
        window.isMovableByWindowBackground = true
        AppWindowChrome.configure(window)
        window.isReleasedWhenClosed = false
        window.collectionBehavior = [.fullScreenPrimary]

        self.init(window: window)
        window.delegate = self
    }

    override func showWindow(_ sender: Any?) {
        super.showWindow(sender)
        isWindowClosed = false
        windowGeneration += 1

        if !hasPositionedWindow {
            window?.place(Self.sizing, on: NSScreen.main)
            hasPositionedWindow = true
        }

        window?.makeKeyAndOrderFront(sender)
        NSApp.activate(ignoringOtherApps: true)
        configureCameraIfNeeded()
    }

    func startRecordingWhenReady() {
        shouldStartRecordingWhenReady = true
        startPendingRecordingIfReady()
    }

    private func configureCameraIfNeeded() {
        let generation = windowGeneration
        switch AVCaptureDevice.authorizationStatus(for: .video) {
        case .authorized:
            prepareAudioPermissionAndStart()
        case .notDetermined:
            showMessage(
                title: L10n.tr("Kamera hazırlanıyor"),
                detail: L10n.tr("İzin penceresinde kameraya erişime izin ver.")
            )
            AVCaptureDevice.requestAccess(for: .video) { [weak self] granted in
                Task { @MainActor in
                    guard let self, !self.isWindowClosed, self.windowGeneration == generation else { return }
                    if granted {
                        self.prepareAudioPermissionAndStart()
                    } else {
                        self.showPermissionMessage()
                    }
                }
            }
        case .denied, .restricted:
            showPermissionMessage()
        @unknown default:
            showMessage(
                title: L10n.tr("Kamera açılamadı"),
                detail: L10n.tr("Kamera erişim durumu okunamadı.")
            )
        }
    }

    private func showCameraPreview() {
        window?.contentView = previewView
        previewView.frame = window?.contentView?.bounds ?? .zero
        previewModel.updateDevices(
            cameras: Self.videoDevices(),
            microphones: Self.audioDevices(),
            selectedCameraID: selectedCameraID,
            selectedMicrophoneID: selectedMicrophoneID
        )
    }

    private func prepareAudioPermissionAndStart() {
        let generation = windowGeneration
        switch AVCaptureDevice.authorizationStatus(for: .audio) {
        case .authorized, .denied, .restricted:
            showCameraPreview()
            prepareAndStartSession()
        case .notDetermined:
            AVCaptureDevice.requestAccess(for: .audio) { [weak self] _ in
                Task { @MainActor in
                    guard let self, !self.isWindowClosed, self.windowGeneration == generation else { return }
                    self.showCameraPreview()
                    self.prepareAndStartSession()
                }
            }
        @unknown default:
            showCameraPreview()
            prepareAndStartSession()
        }
    }

    private func prepareAndStartSession() {
        let session = self.session
        let selectedCameraID = self.selectedCameraID
        let selectedMicrophoneID = self.selectedMicrophoneID
        let cameraEnabled = self.cameraEnabled
        let microphoneEnabled = self.microphoneEnabled
        let movieOutput = self.movieOutput
        sessionQueue.async { [weak self] in
            guard let self else { return }

            session.beginConfiguration()
            session.sessionPreset = .high
            session.inputs.forEach(session.removeInput)

            let cameras = Self.videoDevices()
            let camera = cameras.first(where: { $0.uniqueID == selectedCameraID }) ?? cameras.first
            // A disabled camera/microphone gets no input at all, so the session (and the system
            // camera/microphone indicator) is not held by a device the user turned off.
            if cameraEnabled {
                guard let camera,
                      let cameraInput = try? AVCaptureDeviceInput(device: camera),
                      session.canAddInput(cameraInput) else {
                    session.commitConfiguration()
                    Task { @MainActor in
                        self.showMessage(title: L10n.tr("Kamera bulunamadı"), detail: L10n.tr("Bağlı bir kamera algılanamadı."))
                    }
                    return
                }
                session.addInput(cameraInput)
            }

            if microphoneEnabled, AVCaptureDevice.authorizationStatus(for: .audio) == .authorized {
                let microphones = Self.audioDevices()
                let microphone = microphones.first(where: { $0.uniqueID == selectedMicrophoneID })
                    ?? AVCaptureDevice.default(for: .audio)
                    ?? microphones.first
                if let microphone,
                   let microphoneInput = try? AVCaptureDeviceInput(device: microphone),
                   session.canAddInput(microphoneInput) {
                    session.addInput(microphoneInput)
                }
            }

            if !session.outputs.contains(movieOutput), session.canAddOutput(movieOutput) {
                session.addOutput(movieOutput)
            }
            for connection in movieOutput.connections {
                if connection.inputPorts.contains(where: { $0.mediaType == .video }) {
                    connection.isEnabled = cameraEnabled
                }
                if connection.inputPorts.contains(where: { $0.mediaType == .audio }) {
                    connection.isEnabled = microphoneEnabled
                }
            }
            session.commitConfiguration()

            if session.inputs.isEmpty {
                if session.isRunning { session.stopRunning() }
                return
            }
            if !session.isRunning {
                session.startRunning()
            }
            Task { @MainActor in
                self.startPendingRecordingIfReady()
            }
        }
    }

    private func selectCamera(_ id: String) {
        guard !movieOutput.isRecording else { return }
        selectedCameraID = id
        AppPreferences.shared.set(id, forKey: "camera.selectedVideoDeviceID")
        prepareAndStartSession()
    }

    private func selectMicrophone(_ id: String) {
        guard !movieOutput.isRecording else { return }
        selectedMicrophoneID = id
        AppPreferences.shared.set(id, forKey: "camera.selectedAudioDeviceID")
        prepareAndStartSession()
    }

    private func setCameraEnabled(_ isEnabled: Bool) {
        cameraEnabled = isEnabled
        syncInputsWithEnabledState(mediaType: .video, enabled: isEnabled)
    }

    private func setMicrophoneEnabled(_ isEnabled: Bool) {
        microphoneEnabled = isEnabled
        syncInputsWithEnabledState(mediaType: .audio, enabled: isEnabled)
    }

    /// Outside a recording the input is really added/removed (and the session stopped when both
    /// are off). During a recording removing an input would corrupt the movie, so the connection
    /// is only disabled and the real removal runs when the recording ends.
    private func syncInputsWithEnabledState(mediaType: AVMediaType, enabled: Bool) {
        if movieOutput.isRecording {
            inputSyncPendingAfterRecording = true
            updateMovieConnections(mediaType: mediaType, enabled: enabled)
        } else {
            prepareAndStartSession()
        }
    }

    private func updateMovieConnections(mediaType: AVMediaType, enabled: Bool) {
        let output = movieOutput
        sessionQueue.async {
            for connection in output.connections where connection.inputPorts.contains(where: { $0.mediaType == mediaType }) {
                connection.isEnabled = enabled
            }
        }
    }

    private func toggleRecording() {
        if movieOutput.isRecording {
            movieOutput.stopRecording()
            return
        }

        startRecording()
    }

    private func startPendingRecordingIfReady() {
        guard shouldStartRecordingWhenReady else { return }
        if movieOutput.isRecording {
            shouldStartRecordingWhenReady = false
            return
        }
        guard session.isRunning, session.outputs.contains(movieOutput) else { return }
        shouldStartRecordingWhenReady = false
        startRecording()
    }

    private func startRecording() {
        guard !movieOutput.isRecording else { return }
        // With camera and microphone both off the session is stopped and has nothing to record.
        guard session.isRunning, !movieOutput.connections.isEmpty else { return }

        guard let url = Self.nextRecordingURL() else {
            previewModel.showRecordingError(L10n.tr("Kayıt klasörü oluşturulamadı."))
            return
        }
        recordingDelegate.onFinished = { [weak self] result in
            Task { @MainActor in
                self?.previewModel.finishRecording(result)
                self?.onRecordingChanged?()
                if let self, self.inputSyncPendingAfterRecording {
                    self.inputSyncPendingAfterRecording = false
                    if !self.isWindowClosed { self.prepareAndStartSession() }
                }
            }
        }
        previewModel.beginRecording(to: url)
        movieOutput.startRecording(to: url, recordingDelegate: recordingDelegate)
        onRecordingChanged?()
    }

    nonisolated private static func videoDevices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.builtInWideAngleCamera, .external],
            mediaType: .video,
            position: .unspecified
        ).devices.sorted { $0.localizedName < $1.localizedName }
    }

    nonisolated private static func audioDevices() -> [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external],
            mediaType: .audio,
            position: .unspecified
        ).devices.sorted { $0.localizedName < $1.localizedName }
    }

    private static func nextRecordingURL() -> URL? {
        let fileManager = FileManager.default
        guard let movies = fileManager.urls(for: .moviesDirectory, in: .userDomainMask).first else { return nil }
        let directory = movies.appendingPathComponent(L10n.tr("MacMaxxing Kayıtları"), isDirectory: true)
        do {
            try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return nil
        }
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return directory.appendingPathComponent("MacMaxxing \(formatter.string(from: Date())).mov")
    }

    private func showPermissionMessage() {
        showMessage(
            title: L10n.tr("Kamera izni gerekiyor"),
            detail: L10n.tr("Sistem Ayarları’ndan MacMaxxing için kamera erişimini aç."),
            actionTitle: L10n.tr("Kamera Ayarlarını Aç")
        )
    }

    private func showMessage(title: String, detail: String, actionTitle: String? = nil) {
        let container = NSView(frame: window?.contentView?.bounds ?? .zero)
        container.wantsLayer = true
        container.layer?.backgroundColor = NSColor.clear.cgColor

        let icon = NSImageView(image: NSImage(
            systemSymbolName: "camera.fill",
            accessibilityDescription: L10n.tr("Kamera")
        ) ?? NSImage())
        icon.symbolConfiguration = NSImage.SymbolConfiguration(pointSize: 34, weight: .semibold)
        icon.contentTintColor = .white.withAlphaComponent(0.82)

        let titleLabel = NSTextField(labelWithString: title)
        titleLabel.alignment = .center
        titleLabel.font = .systemFont(ofSize: 21, weight: .bold)
        titleLabel.textColor = .white

        let detailLabel = NSTextField(wrappingLabelWithString: detail)
        detailLabel.alignment = .center
        detailLabel.font = .systemFont(ofSize: 13, weight: .medium)
        detailLabel.textColor = .white.withAlphaComponent(0.58)
        detailLabel.maximumNumberOfLines = 2

        let stack = NSStackView(views: [icon, titleLabel, detailLabel])
        stack.orientation = .vertical
        stack.alignment = .centerX
        stack.spacing = 12

        if let actionTitle {
            let button = AppHoverButton(
                title: actionTitle,
                target: self,
                action: #selector(openCameraPrivacySettings)
            )
            button.bezelStyle = .rounded
            button.controlSize = .large
            stack.addArrangedSubview(button)
            stack.setCustomSpacing(20, after: detailLabel)
        }

        stack.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(stack)
        NSLayoutConstraint.activate([
            stack.centerXAnchor.constraint(equalTo: container.centerXAnchor),
            stack.centerYAnchor.constraint(equalTo: container.centerYAnchor),
            stack.leadingAnchor.constraint(greaterThanOrEqualTo: container.leadingAnchor, constant: 36),
            stack.trailingAnchor.constraint(lessThanOrEqualTo: container.trailingAnchor, constant: -36),
            detailLabel.widthAnchor.constraint(lessThanOrEqualToConstant: 430)
        ])
        window?.contentView = AppWindowHostingView(rootView: AppWindowShell(title: L10n.tr("Kamera Stüdyosu"), symbol: "camera", onClose: { [weak self] in self?.window?.close() }) { AppWindowAccessory(view: container) })
    }

    @objc private func openCameraPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Camera") else {
            return
        }
        NSWorkspace.shared.open(url)
    }

    private func stopSession() {
        if movieOutput.isRecording {
            movieOutput.stopRecording()
        }
        let session = self.session
        sessionQueue.async {
            if session.isRunning {
                session.stopRunning()
            }
        }
    }
}

extension MirrorWindowController: NSWindowDelegate {
    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        Self.sizing.clamped(frameSize, on: sender.screen?.visibleFrame)
    }

    func windowWillClose(_ notification: Notification) {
        isWindowClosed = true
        windowGeneration += 1
        stopSession()
    }
}

private struct CameraStudioDevice: Identifiable, Equatable {
    let id: String
    let name: String
}

@MainActor
private final class CameraStudioModel: ObservableObject {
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

private struct CameraCapturePreview: NSViewRepresentable {
    let session: AVCaptureSession
    let cameraEnabled: Bool
    let microphoneEnabled: Bool
    let isMirrored: Bool
    let aspectRatio: String
    let zoom: Double
    let rotationDegrees: Double
    let brightness: Double
    let contrast: Double
    let saturation: Double
    let warmth: Double
    let backgroundBlur: Double

    func makeNSView(context: Context) -> CameraCapturePreviewView {
        CameraCapturePreviewView(session: session)
    }

    func updateNSView(_ view: CameraCapturePreviewView, context: Context) {
        view.configure(
            cameraEnabled: cameraEnabled,
            microphoneEnabled: microphoneEnabled,
            isMirrored: isMirrored,
            aspectRatio: aspectRatio,
            zoom: zoom,
            rotationDegrees: rotationDegrees,
            brightness: brightness,
            contrast: contrast,
            saturation: saturation,
            warmth: warmth,
            backgroundBlur: backgroundBlur
        )
    }
}

private final class CameraCapturePreviewView: NSView {
    private let session: AVCaptureSession
    private let previewLayer: AVCaptureVideoPreviewLayer
    private let toneOverlay = CALayer()
    private let warmOverlay = CALayer()
    private var selectedAspectRatio = "16:9"
    private var zoom = 1.0
    private var rotationDegrees = 0.0
    private var requestedBlur = 0.0
    private var cameraEnabled = true
    private var isMirrored = true

    init(session: AVCaptureSession) {
        self.session = session
        previewLayer = AVCaptureVideoPreviewLayer(session: session)
        super.init(frame: .zero)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.masksToBounds = true
        layer?.cornerRadius = 16
        // Keep the complete camera frame visible at every selected aspect ratio.
        // Any ratio mismatch is letterboxed instead of cropping the live image.
        previewLayer.videoGravity = .resizeAspect
        layer?.addSublayer(previewLayer)
        toneOverlay.compositingFilter = "overlayBlendMode"
        warmOverlay.compositingFilter = "softLightBlendMode"
        layer?.addSublayer(toneOverlay)
        layer?.addSublayer(warmOverlay)
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(sessionDidStartRunning),
            name: .AVCaptureSessionDidStartRunning,
            object: session
        )
    }

    func configure(
        cameraEnabled: Bool,
        microphoneEnabled: Bool,
        isMirrored: Bool,
        aspectRatio: String,
        zoom: Double,
        rotationDegrees: Double,
        brightness: Double,
        contrast: Double,
        saturation: Double,
        warmth: Double,
        backgroundBlur: Double
    ) {
        selectedAspectRatio = aspectRatio
        self.zoom = zoom
        self.rotationDegrees = rotationDegrees
        requestedBlur = backgroundBlur
        self.cameraEnabled = cameraEnabled
        self.isMirrored = isMirrored

        for connection in session.outputs.flatMap(\.connections) {
            if connection.inputPorts.contains(where: { $0.mediaType == .video }) {
                connection.isEnabled = cameraEnabled
            }
            if connection.inputPorts.contains(where: { $0.mediaType == .audio }) {
                connection.isEnabled = microphoneEnabled
            }
        }

        applyPreviewConnectionSettings()

        // AVCaptureVideoPreviewLayer'a CIColorControls filtresi dogrudan
        // baglandiginda bazi Continuity Camera aygitlari siyah goruntu verir.
        // Canli katmani bozmadan parlaklik/kontrast ve sicakligi saydam renk
        // katmanlariyla uygulariz; doygunluk ve blur yalnizca sifirdan farkliysa
        // Core Image katmani olarak devreye girer.
        let toneStrength = min(0.42, abs(brightness) + abs(contrast - 1) * 0.30)
        toneOverlay.backgroundColor = (brightness >= 0 ? NSColor.white : NSColor.black)
            .withAlphaComponent(toneStrength).cgColor
        let warmColor = warmth >= 0
            ? NSColor(calibratedRed: 1, green: 0.42, blue: 0.10, alpha: min(0.28, abs(warmth) * 0.48))
            : NSColor(calibratedRed: 0.12, green: 0.42, blue: 1, alpha: min(0.24, abs(warmth) * 0.42))
        warmOverlay.backgroundColor = warmColor.cgColor

        // Preview katmaninda Core Image filtreleri Continuity Camera ile
        // uyumsuz olabildigi icin canli goruntuyu her zaman filtresiz tutariz.
        // Bulaniklik degeri arayuzde saklanir; guvenli kisi-maskesi isleme
        // zinciri eklendiginde yalnizca arka plana uygulanabilir.
        previewLayer.filters = nil
        needsLayout = true
    }

    @objc private func sessionDidStartRunning(_ notification: Notification) {
        DispatchQueue.main.async { [weak self] in
            self?.applyPreviewConnectionSettings()
        }
    }

    private func applyPreviewConnectionSettings() {
        guard let connection = previewLayer.connection else { return }
        if connection.isVideoMirroringSupported {
            connection.automaticallyAdjustsVideoMirroring = false
            connection.isVideoMirrored = isMirrored
        }
        connection.isEnabled = cameraEnabled
    }

    override func layout() {
        super.layout()
        let targetRatio: CGFloat
        switch selectedAspectRatio {
        case "1:1": targetRatio = 1
        case "9:16": targetRatio = 9 / 16
        default: targetRatio = 16 / 9
        }

        var target = bounds
        if selectedAspectRatio != "16:9" {
            let availableRatio = bounds.width / max(bounds.height, 1)
            if availableRatio > targetRatio {
                let width = bounds.height * targetRatio
                target = NSRect(x: bounds.midX - width / 2, y: 0, width: width, height: bounds.height)
            } else {
                let height = bounds.width / targetRatio
                target = NSRect(x: 0, y: bounds.midY - height / 2, width: bounds.width, height: height)
            }
        }
        previewLayer.frame = target
        toneOverlay.frame = target
        warmOverlay.frame = target
        let blurStrength = min(0.14, requestedBlur / 90)
        layer?.backgroundColor = NSColor.black.withAlphaComponent(blurStrength).cgColor
        previewLayer.setAffineTransform(
            CGAffineTransform(rotationAngle: rotationDegrees * .pi / 180)
                .scaledBy(x: zoom, y: zoom)
        )
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }
}

private struct CameraStudioConsoleView: View {
    @ObservedObject var model: CameraStudioModel

    private let blue = Color(red: 0.16, green: 0.49, blue: 1)
    private let panel = Color(red: 0.065, green: 0.075, blue: 0.085)

    var body: some View {
        GeometryReader { proxy in
            let consoleHeight = max(270, proxy.size.height * 0.32)
            VStack(spacing: 12) {

                ZStack(alignment: .topTrailing) {
                    CameraCapturePreview(
                        session: model.session,
                        cameraEnabled: model.cameraEnabled,
                        microphoneEnabled: model.microphoneEnabled,
                        isMirrored: model.isMirrored,
                        aspectRatio: model.aspectRatio,
                        zoom: model.zoom,
                        rotationDegrees: model.rotationDegrees,
                        brightness: model.brightness,
                        contrast: model.contrast,
                        saturation: model.saturation,
                        warmth: model.warmth,
                        backgroundBlur: model.backgroundBlur
                    )

                    HStack(spacing: 8) {
                        studioActionButton(L10n.tr("Tam Ekran"), systemImage: "arrow.up.left.and.arrow.down.right") {
                            model.toggleFullScreen()
                        }
                        studioActionButton(
                            L10n.tr("Her Zaman Üstte"),
                            systemImage: "pin.fill",
                            isActive: model.alwaysOnTop
                        ) {
                            model.toggleAlwaysOnTop()
                        }
                    }
                    .padding(14)
                }
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.12), lineWidth: 1)
                )

                console
                    .frame(height: consoleHeight)
            }
            .padding(14)
        }

        .preferredColorScheme(.dark)
    }

    private var studioHeader: some View {
        VStack(spacing: 3) {
            Text(verbatim: L10n.tr("Kontrol Konsolu"))
                .font(.system(size: 20, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.94))
            Text(verbatim: L10n.tr("Kamera Stüdyosu"))
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.48))
        }
        .frame(maxWidth: .infinity)
    }

    private var console: some View {
        GeometryReader { proxy in
            HStack(spacing: 0) {
                deviceControls
                    .frame(width: proxy.size.width * 0.36)
                consoleDivider
                recordingControl
                    .frame(width: proxy.size.width * 0.14)
                consoleDivider
                adjustmentControls
                    .frame(width: proxy.size.width * 0.33)
                consoleDivider
                latestRecording
                    .frame(maxWidth: .infinity)
            }
            .padding(.vertical, 16)
        }
        .background(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(panel.opacity(0.98))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.white.opacity(0.12), lineWidth: 1)
        )
    }

    private var deviceControls: some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    studioSectionTitle(L10n.tr("Kamera"), systemImage: "camera.fill")
                    devicePicker(
                        selection: Binding(get: { model.selectedCameraID }, set: { model.selectCamera($0) }),
                        devices: model.cameras,
                        fallback: L10n.tr("Kamera bulunamadı")
                    )
                    enabledButtons(
                        isEnabled: Binding(get: { model.cameraEnabled }, set: { model.setCameraEnabled($0) }),
                        enabledTitle: L10n.tr("Açık"),
                        disabledTitle: L10n.tr("Kapat")
                    )
                }

                VStack(alignment: .leading, spacing: 8) {
                    studioToggleRow(L10n.tr("Ayna"), isOn: Binding(
                        get: { model.isMirrored },
                        set: { model.isMirrored = $0; model.saveAdjustments() }
                    ))
                    compactMenu(L10n.tr("En Boy Oranı"), value: model.aspectRatio, choices: ["16:9", "1:1", "9:16"]) {
                        model.aspectRatio = $0
                        model.saveAdjustments()
                    }
                    compactMenu(L10n.tr("Yakınlaştırma"), value: "\(Int(model.zoom * 100))%", choices: ["100%", "125%", "150%", "200%"] ) {
                        model.zoom = (Double($0.replacingOccurrences(of: "%", with: "")) ?? 100) / 100
                        model.saveAdjustments()
                    }
                    compactMenu(L10n.tr("Döndür"), value: "\(Int(model.rotationDegrees))°", choices: ["0°", "90°", "180°", "270°"]) {
                        model.rotationDegrees = Double($0.replacingOccurrences(of: "°", with: "")) ?? 0
                        model.saveAdjustments()
                    }
                }
            }

            Divider().overlay(Color.white.opacity(0.08))

            HStack(alignment: .bottom, spacing: 18) {
                VStack(alignment: .leading, spacing: 8) {
                    studioSectionTitle(L10n.tr("Mikrofon"), systemImage: "mic.fill")
                    devicePicker(
                        selection: Binding(get: { model.selectedMicrophoneID }, set: { model.selectMicrophone($0) }),
                        devices: model.microphones,
                        fallback: L10n.tr("Mikrofon bulunamadı")
                    )
                    enabledButtons(
                        isEnabled: Binding(get: { model.microphoneEnabled }, set: { model.setMicrophoneEnabled($0) }),
                        enabledTitle: L10n.tr("Açık"),
                        disabledTitle: L10n.tr("Sessiz")
                    )
                }
                VStack(alignment: .leading, spacing: 7) {
                    Text(verbatim: L10n.tr("Ses Seviyesi"))
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.76))
                    StudioAudioMeter(level: model.microphoneEnabled ? model.audioLevel : 0)
                        .frame(height: 17)
                    Text(model.microphoneEnabled ? L10n.tr("\(Int(-54 + model.audioLevel * 54)) dB") : L10n.tr("Sessiz"))
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.42))
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(.horizontal, 18)
    }

    private var recordingControl: some View {
        VStack(spacing: 10) {
            Spacer(minLength: 0)
            Button(action: { model.toggleRecording() }) {
                Circle()
                    .fill(model.isRecording ? Color.red.opacity(0.75) : Color(red: 0.96, green: 0.18, blue: 0.18))
                    .frame(width: 74, height: 74)
                    .overlay(Circle().stroke(Color.white.opacity(0.92), lineWidth: 3).padding(-7))
                    .shadow(color: Color.red.opacity(model.isRecording ? 0.48 : 0.18), radius: 18)
            }
            .buttonStyle(.plain)
            .help(model.isRecording ? L10n.tr("Kaydı durdur") : L10n.tr("Kaydı başlat"))

            Text(Self.durationText(model.recordingDuration))
                .font(.system(size: 23, weight: .bold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.94))
            Text(model.isRecording ? L10n.tr("Kaydediliyor") : L10n.tr("Kayıt süresi"))
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.45))

            Text(verbatim: L10n.tr("●  1080p · 30 fps"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.58))
                .padding(.horizontal, 11)
                .padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.055)))
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    private var adjustmentControls: some View {
        VStack(spacing: 8) {
            adjustmentRow(L10n.tr("Parlaklık"), systemImage: "sun.max", value: Binding(
                get: { model.brightness },
                set: { model.brightness = $0; model.saveAdjustments() }
            ), range: -0.5...0.5, display: Int(model.brightness * 100))
            adjustmentRow(L10n.tr("Kontrast"), systemImage: "circle.lefthalf.filled", value: Binding(
                get: { model.contrast },
                set: { model.contrast = $0; model.saveAdjustments() }
            ), range: 0.5...1.5, display: Int((model.contrast - 1) * 100))
            adjustmentRow(L10n.tr("Doygunluk"), systemImage: "drop", value: Binding(
                get: { model.saturation },
                set: { model.saturation = $0; model.saveAdjustments() }
            ), range: 0.5...1.5, display: Int((model.saturation - 1) * 100))
            adjustmentRow(L10n.tr("Sıcaklık"), systemImage: "thermometer.medium", value: Binding(
                get: { model.warmth },
                set: { model.warmth = $0; model.saveAdjustments() }
            ), range: -0.5...0.5, display: Int(model.warmth * 100), warm: true)
            adjustmentRow(L10n.tr("Arka plan bulanıklığı"), systemImage: "camera.aperture", value: Binding(
                get: { model.backgroundBlur },
                set: { model.backgroundBlur = $0; model.saveAdjustments() }
            ), range: 0...12, display: Int(model.backgroundBlur * 5))

            Button(action: { model.resetAdjustments() }) {
                Label(L10n.tr("Varsayılana dön"), systemImage: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(StudioControlButtonStyle())
        }
        .padding(.horizontal, 18)
    }

    private var latestRecording: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(verbatim: L10n.tr("Son Kayıt"))
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .foregroundStyle(.white.opacity(0.82))

            Button(action: { model.openLatestRecording() }) {
                ZStack {
                    if let image = model.latestRecordingThumbnail {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Color.white.opacity(0.035)
                        Image(systemName: "video")
                            .font(.system(size: 24, weight: .medium))
                            .foregroundStyle(.white.opacity(0.32))
                    }
                    Circle()
                        .fill(Color.black.opacity(0.62))
                        .frame(width: 48, height: 48)
                    Image(systemName: "play.fill")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: 2)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.white.opacity(0.13), lineWidth: 1))
            }
            .buttonStyle(.plain)
            .disabled(model.latestRecordingURL == nil)

            HStack {
                Text(model.latestRecordingURL == nil ? L10n.tr("Henüz kayıt yok") : L10n.tr("Bugün"))
                Spacer()
                Text(model.latestRecordingURL == nil ? "--:--" : Self.durationText(model.recordingDuration))
            }
            .font(.system(size: 11, weight: .medium, design: .rounded))
            .foregroundStyle(.white.opacity(0.48))
        }
        .padding(.horizontal, 16)
    }

    private var consoleDivider: some View {
        Rectangle()
            .fill(Color.white.opacity(0.12))
            .frame(width: 1)
            .padding(.vertical, 4)
    }

    private func studioSectionTitle(_ title: String, systemImage: String) -> some View {
        Label(title, systemImage: systemImage)
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .foregroundStyle(blue)
    }

    private func devicePicker(
        selection: Binding<String>,
        devices: [CameraStudioDevice],
        fallback: String
    ) -> some View {
        Picker("", selection: selection) {
            if devices.isEmpty {
                Text(fallback).tag("")
            }
            ForEach(devices) { device in
                Text(device.name).tag(device.id)
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
        .frame(maxWidth: .infinity)
        .disabled(devices.isEmpty || model.isRecording)
    }

    private func enabledButtons(
        isEnabled: Binding<Bool>,
        enabledTitle: String,
        disabledTitle: String
    ) -> some View {
        HStack(spacing: 8) {
            Button(action: { isEnabled.wrappedValue = true }) {
                Label(enabledTitle, systemImage: "power")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(StudioControlButtonStyle(isActive: isEnabled.wrappedValue))
            Button(action: { isEnabled.wrappedValue = false }) {
                Label(disabledTitle, systemImage: "speaker.slash")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(StudioControlButtonStyle(isActive: !isEnabled.wrappedValue))
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .lineLimit(1)
        .minimumScaleFactor(0.75)
    }

    private func studioToggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        HStack {
            Text(title)
            Spacer()
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.small)
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .foregroundStyle(.white.opacity(0.78))
    }

    private func compactMenu(
        _ title: String,
        value: String,
        choices: [String],
        onSelect: @escaping (String) -> Void
    ) -> some View {
        HStack(spacing: 8) {
            Text(title)
                .lineLimit(1)
            Spacer(minLength: 4)
            Menu(value) {
                ForEach(choices, id: \.self) { choice in
                    Button(choice) { onSelect(choice) }
                }
            }
            .menuStyle(.borderlessButton)
            .frame(width: 78)
        }
        .font(.system(size: 11, weight: .semibold, design: .rounded))
        .foregroundStyle(.white.opacity(0.72))
        .padding(.horizontal, 10)
        .frame(height: 28)
        .background(RoundedRectangle(cornerRadius: 7).fill(Color.white.opacity(0.045)))
    }

    private func adjustmentRow(
        _ title: String,
        systemImage: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        display: Int,
        warm: Bool = false
    ) -> some View {
        HStack(spacing: 9) {
            Image(systemName: systemImage)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(.white.opacity(0.72))
                .frame(width: 19)
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.82))
                .frame(width: 116, alignment: .leading)
                .lineLimit(1)
            Slider(value: value, in: range)
                .tint(warm ? .orange : blue)
            Text("\(display)")
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(.white.opacity(0.74))
                .frame(width: 38)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 6).fill(Color.white.opacity(0.045)))
        }
    }

    private func studioActionButton(
        _ title: String,
        systemImage: String,
        isActive: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .padding(.horizontal, 10)
                .frame(height: 32)
        }
        .buttonStyle(StudioControlButtonStyle(isActive: isActive))
    }

    private static func durationText(_ duration: TimeInterval) -> String {
        let total = max(0, Int(duration))
        return String(format: "%02d:%02d:%02d", total / 3_600, (total / 60) % 60, total % 60)
    }
}

private struct StudioControlButtonStyle: ButtonStyle {
    var isActive = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .foregroundStyle(isActive ? Color(red: 0.34, green: 0.67, blue: 1) : .white.opacity(0.72))
            .padding(.horizontal, 9)
            .frame(minHeight: 30)
            .background(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(isActive ? Color.blue.opacity(0.20) : Color.white.opacity(configuration.isPressed ? 0.10 : 0.045))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .stroke(isActive ? Color.blue.opacity(0.35) : Color.white.opacity(0.06), lineWidth: 1)
            )
            .scaleEffect(configuration.isPressed ? 0.98 : 1)
    }
}

private struct StudioAudioMeter: View {
    let level: Double

    var body: some View {
        HStack(spacing: 2) {
            ForEach(0..<18, id: \.self) { index in
                Capsule()
                    .fill(color(for: index).opacity(Double(index) / 18 < level ? 1 : 0.13))
            }
        }
    }

    private func color(for index: Int) -> Color {
        if index >= 15 { return .red }
        if index >= 11 { return .yellow }
        return Color(red: 0.30, green: 0.92, blue: 0.38)
    }
}

private final class CameraRecordingDelegate: NSObject, AVCaptureFileOutputRecordingDelegate {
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
