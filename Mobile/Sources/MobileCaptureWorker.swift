@preconcurrency import AVFoundation
import Foundation

/// The preview layer may reference the session on the main actor; capture operations stay on queue.
final class MobileCameraSession: @unchecked Sendable {
    let value: AVCaptureSession
    init(_ value: AVCaptureSession) { self.value = value }
}

final class MobileCaptureWorker: NSObject, AVCaptureFileOutputRecordingDelegate, @unchecked Sendable {
    enum Event: Sendable {
        case ready(UInt64, MobileCameraSession, [MobileCameraDevice], String)
        case unavailable(UInt64, String)
        case started(URL)
        case finished(URL, Bool, String?)
    }

    private let queue = DispatchQueue(label: "com.macmaxxing.mobile.capture", qos: .userInitiated)
    private let onEvent: @Sendable (Event) -> Void
    // All fields below are owned by queue, including construction of AV capture objects.
    private var session: AVCaptureSession?
    private var movieOutput: AVCaptureMovieFileOutput?
    private var observers: [NSObjectProtocol] = []
    private var generation: UInt64 = 0
    private var active = false
    private var configured = false
    private var interrupted = false
    private var cameraID = ""
    private var includeAudio = false
    private var cameras: [MobileCameraDevice] = []
    private var lifecycle = MobileRecordingLifecycle()

    init(onEvent: @escaping @Sendable (Event) -> Void) { self.onEvent = onEvent }

    deinit {
        observers.forEach(NotificationCenter.default.removeObserver)
    }

    func configure(cameraID: String, includeAudio: Bool, generation: UInt64) {
        queue.async { [self] in
            self.generation = generation
            active = true
            self.includeAudio = includeAudio
            configureOnQueue(cameraID: cameraID)
        }
    }

    func suspend(generation: UInt64) {
        queue.async { [self] in
            self.generation = generation
            active = false
            if lifecycle.activeURL != nil {
                if lifecycle.requestStop() { movieOutput?.stopRecording() }
            } else {
                session?.stopRunning()
            }
        }
    }

    func startRecording(to url: URL, generation: UInt64) {
        queue.async { [self] in
            guard self.generation == generation, active, configured, !interrupted,
                  let session, session.isRunning, let movieOutput,
                  movieOutput.connection(with: .video) != nil, lifecycle.begin(url) else {
                onEvent(.finished(url, false, "Kamera kayıt için hazır değil"))
                return
            }
            movieOutput.startRecording(to: url, recordingDelegate: self)
        }
    }

    func stopRecording() {
        queue.async { [self] in
            // stopRecording before didStart may have no effect; retain the stop until didStart.
            if lifecycle.requestStop() { movieOutput?.stopRecording() }
        }
    }

    private func configureOnQueue(cameraID requestedID: String) {
        guard active, lifecycle.activeURL == nil else { return }
        let captureSession: AVCaptureSession
        let output: AVCaptureMovieFileOutput
        if let session, let movieOutput {
            captureSession = session
            output = movieOutput
        } else {
            captureSession = AVCaptureSession()
            output = AVCaptureMovieFileOutput()
            session = captureSession
            movieOutput = output
            observe(captureSession)
        }
        configured = false
        let devices = AVCaptureDevice.DiscoverySession(deviceTypes: [.builtInWideAngleCamera, .external], mediaType: .video, position: .unspecified).devices
        cameras = devices.map { MobileCameraDevice(id: $0.uniqueID, name: $0.localizedName) }
        guard let device = devices.first(where: { $0.uniqueID == requestedID })
                ?? AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: .back)
                ?? devices.first else {
            onEvent(.unavailable(generation, "Kamera bulunamadı"))
            return
        }
        let videoInput: AVCaptureDeviceInput
        do { videoInput = try AVCaptureDeviceInput(device: device) }
        catch { onEvent(.unavailable(generation, error.localizedDescription)); return }

        captureSession.beginConfiguration()
        if captureSession.canSetSessionPreset(.high) { captureSession.sessionPreset = .high }
        let oldInputs = captureSession.inputs
        oldInputs.forEach(captureSession.removeInput)
        guard captureSession.canAddInput(videoInput) else {
            oldInputs.filter(captureSession.canAddInput).forEach(captureSession.addInput)
            captureSession.commitConfiguration()
            onEvent(.unavailable(generation, "Kamera kullanılamıyor"))
            return
        }
        captureSession.addInput(videoInput)
        if includeAudio, let microphone = AVCaptureDevice.default(for: .audio),
           let audioInput = try? AVCaptureDeviceInput(device: microphone), captureSession.canAddInput(audioInput) {
            captureSession.addInput(audioInput)
        }
        if !captureSession.outputs.contains(output) {
            guard captureSession.canAddOutput(output) else {
                captureSession.commitConfiguration()
                onEvent(.unavailable(generation, "Video kaydı kullanılamıyor"))
                return
            }
            captureSession.addOutput(output)
        }
        captureSession.commitConfiguration()
        cameraID = device.uniqueID
        configured = output.connection(with: .video) != nil
        interrupted = captureSession.isInterrupted
        publishReadyIfRunning()
    }

    private func publishReadyIfRunning() {
        guard active, configured, !interrupted, let session else { return }
        if !session.isRunning { session.startRunning() }
        guard session.isRunning, !session.isInterrupted else {
            onEvent(.unavailable(generation, "Kamera başlatılamadı"))
            return
        }
        onEvent(.ready(generation, MobileCameraSession(session), cameras, cameraID))
    }

    private func observe(_ session: AVCaptureSession) {
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: AVCaptureSession.wasInterruptedNotification, object: session, queue: nil) { [weak self] _ in
            guard let self else { return }
            queue.async { [self] in
                interrupted = true
                if lifecycle.requestStop() { movieOutput?.stopRecording() }
                onEvent(.unavailable(generation, "Kamera geçici olarak kullanılamıyor"))
            }
        })
        observers.append(center.addObserver(forName: AVCaptureSession.interruptionEndedNotification, object: session, queue: nil) { [weak self] _ in
            guard let self else { return }
            queue.async { [self] in
                interrupted = false
                if lifecycle.activeURL == nil { publishReadyIfRunning() }
            }
        })
        observers.append(center.addObserver(forName: AVCaptureSession.runtimeErrorNotification, object: session, queue: nil) { [weak self] notification in
            let error = notification.userInfo?[AVCaptureSessionErrorKey] as? NSError
            let message = error?.localizedDescription ?? "Kamera kullanılamıyor"
            let reset = error?.code == AVError.mediaServicesWereReset.rawValue
            guard let self else { return }
            queue.async { [self] in
                configured = false
                if lifecycle.requestStop() { movieOutput?.stopRecording() }
                onEvent(.unavailable(generation, message))
                if reset, active, lifecycle.activeURL == nil { configureOnQueue(cameraID: cameraID) }
            }
        })
    }

    func fileOutput(_ output: AVCaptureFileOutput, didStartRecordingTo fileURL: URL, from connections: [AVCaptureConnection]) {
        let fileURL = MobileRecordingFiles.canonicalURL(fileURL)
        queue.async { [self] in
            guard lifecycle.activeURL == fileURL else { return }
            if lifecycle.started(fileURL) { movieOutput?.stopRecording() }
            else { onEvent(.started(fileURL)) }
        }
    }

    func fileOutput(_ output: AVCaptureFileOutput, didFinishRecordingTo outputFileURL: URL, from connections: [AVCaptureConnection], error: Error?) {
        let outputFileURL = MobileRecordingFiles.canonicalURL(outputFileURL)
        let successful = MobileRecordingLifecycle.completedSuccessfully(error: error as NSError?, successFlagKey: AVErrorRecordingSuccessfullyFinishedKey)
        let message = error?.localizedDescription
        queue.async { [self] in
            guard lifecycle.finish(outputFileURL) else { return }
            if !active { session?.stopRunning() }
            onEvent(.finished(outputFileURL, successful, message))
        }
    }
}
