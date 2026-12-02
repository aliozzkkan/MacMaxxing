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
