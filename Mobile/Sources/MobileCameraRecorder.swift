@preconcurrency import AVFoundation
import Combine
import Foundation
@preconcurrency import Photos
import UIKit

struct MobileCameraDevice: Identifiable, Equatable, Sendable {
    let id: String
    let name: String
}

@MainActor
final class MobileCameraRecorder: ObservableObject {
    @Published private(set) var session: AVCaptureSession?
    @Published private(set) var cameras: [MobileCameraDevice] = []
    @Published private(set) var selectedCameraID = ""
    @Published private(set) var isRecording = false
    @Published private(set) var isReady = false
    @Published private(set) var isSaving = false
    @Published private(set) var status = "Kamera hazırlanıyor"
    @Published private(set) var pendingRecordings: [MobileSavedRecording] = []

    var canToggleRecording: Bool { isActive && !isStopping && (isRecording || (isReady && !isSaving)) }
    var canSelectCamera: Bool { isActive && !isRecording && !isSaving }
    private var isActive = false
    private var isStopping = false
    private var generation: UInt64 = 0
    private var activeURL: URL?
    private var prepareTask: Task<Void, Never>?
    private var startTask: Task<Void, Never>?
    private var photoTask: Task<Void, Never>?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private let storage = MobileRecordingStorage()
    private lazy var worker = MobileCaptureWorker { [weak self] event in
        Task { @MainActor in self?.receive(event) }
    }

    func prepare() {
        isActive = true
        guard prepareTask == nil, !isRecording, !isReady else { return }
        generation &+= 1
        let requestedGeneration = generation
        if !isSaving { status = "Kamera hazırlanıyor" }
        prepareTask = Task { [weak self] in
            guard let self else { return }
            defer { if generation == requestedGeneration { prepareTask = nil } }
            await refreshPendingRecordings()
            let videoAllowed = await requestAccess(for: .video)
            guard isActive, generation == requestedGeneration, !Task.isCancelled else { return }
            guard videoAllowed else { status = "Kamera izni gerekiyor"; return }
            let audioAllowed = await requestAccess(for: .audio)
            guard isActive, generation == requestedGeneration, !Task.isCancelled else { return }
            worker.configure(cameraID: selectedCameraID, includeAudio: audioAllowed, generation: requestedGeneration)
        }
    }

    func suspend() {
        isActive = false
        isReady = false
        generation &+= 1
        prepareTask?.cancel()
        prepareTask = nil
        if isRecording { stopRecording() }
        worker.suspend(generation: generation)
    }

    func selectCamera(_ id: String) {
        guard canSelectCamera, cameras.contains(where: { $0.id == id }) else { return }
        prepareTask?.cancel()
        prepareTask = nil
        generation &+= 1
        isReady = false
        status = "Kamera hazırlanıyor"
        worker.configure(cameraID: id, includeAudio: AVCaptureDevice.authorizationStatus(for: .audio) == .authorized, generation: generation)
    }

    func toggleRecording() {
        guard canToggleRecording else { return }
        if isRecording { stopRecording(); return }
        let requestedGeneration = generation
        isRecording = true
        isStopping = false
        status = "Kayıt hazırlanıyor"
        beginBackgroundTask()
        startTask = Task { [weak self] in
            guard let self else { return }
            do {
                let url = try await storage.newRecordingURL()
                guard !Task.isCancelled, isActive, generation == requestedGeneration, !isStopping else { return }
                activeURL = url
                startTask = nil
                worker.startRecording(to: url, generation: requestedGeneration)
            } catch {
                guard !Task.isCancelled, generation == requestedGeneration else { return }
                startTask = nil
                isRecording = false
                status = error.localizedDescription
                endBackgroundTask()
            }
        }
    }

    private func stopRecording() {
        guard isRecording, !isStopping else { return }
        isStopping = true
        status = "Kayıt tamamlanıyor"
        if let startTask {
            startTask.cancel()
            self.startTask = nil
            isRecording = false
            isStopping = false
            status = isActive ? "Hazır" : "Kamera duraklatıldı"
            endBackgroundTask()
        } else {
            worker.stopRecording()
        }
    }

    func retrySaving(_ recording: MobileSavedRecording) {
        guard !isRecording, !isSaving, pendingRecordings.contains(where: { $0.id == recording.id }) else { return }
        saveToPhotos(recording.url)
    }

    private func receive(_ event: MobileCaptureWorker.Event) {
        switch event {
        case let .ready(revision, handle, devices, selected):
            guard isActive, generation == revision else { return }
            session = handle.value
            cameras = devices
            selectedCameraID = selected
            isReady = true
            if !isRecording, !isSaving { status = "Hazır" }
        case let .unavailable(revision, message):
            guard generation == revision else { return }
            isReady = false
            if !isSaving { status = message }
        case let .started(url):
            guard activeURL == url, !isStopping else { return }
            status = "Kayıt sürüyor"
        case let .finished(url, successful, message):
            guard activeURL == url else { return }
            activeURL = nil
            isRecording = false
            isStopping = false
            if successful {
                saveToPhotos(url)
            } else {
                status = message ?? "Kayıt tamamlanamadı; yerel dosya korunuyor"
                endBackgroundTask()
                Task { await refreshPendingRecordings() }
            }
            if isActive, !isReady { prepare() }
        }
    }

    private func saveToPhotos(_ url: URL) {
        guard !isSaving else { return }
        isSaving = true
        status = "Video kaydediliyor"
        beginBackgroundTask()
        photoTask = Task { [self] in
            defer { isSaving = false; photoTask = nil; endBackgroundTask() }
            let identity: MobileRecordingFileIdentity
            do { identity = try await storage.recordingIdentity(of: url) }
            catch {
                status = "Yerel kayıt açılamadı: " + error.localizedDescription
                await refreshPendingRecordings()
                return
            }
            let authorization = await PHPhotoLibrary.requestAuthorization(for: .addOnly)
            guard authorization == .authorized || authorization == .limited else {
                status = "Video cihazda korunuyor; Fotoğraflar izni kapalı"
                await refreshPendingRecordings()
                return
            }
            let outcome = await Self.exportVideo(url)
            do {
                let removed = try await storage.completePhotoExport(of: url, saved: outcome.saved, assetRequested: outcome.assetRequested, expectedIdentity: identity)
                if removed {
                    status = "Video Fotoğraflar'a kaydedildi"
                } else if outcome.saved, outcome.assetRequested {
                    status = "Video Fotoğraflar'a kaydedildi; yerel kopya korunuyor"
                } else {
                    status = "Video cihazda korunuyor; " + (outcome.message ?? "Fotoğraflar'a kaydedilemedi")
                }
            } catch {
                status = outcome.saved && outcome.assetRequested
                    ? "Video Fotoğraflar'a kaydedildi; yerel kopya korunuyor"
                    : "Video cihazda korunuyor; " + error.localizedDescription
            }
            await refreshPendingRecordings()
        }
    }

    private static func exportVideo(_ url: URL) async -> MobilePhotoExportOutcome {
        await withCheckedContinuation { continuation in
            let flag = MobilePhotoAssetRequestFlag()
            PHPhotoLibrary.shared().performChanges {
                flag.set(PHAssetChangeRequest.creationRequestForAssetFromVideo(atFileURL: url) != nil)
            } completionHandler: { saved, error in
                continuation.resume(returning: MobilePhotoExportOutcome(saved: saved, assetRequested: flag.get(), message: error?.localizedDescription))
            }
        }
    }

    private func requestAccess(for mediaType: AVMediaType) async -> Bool {
        switch AVCaptureDevice.authorizationStatus(for: mediaType) {
        case .authorized: return true
        case .notDetermined: return await AVCaptureDevice.requestAccess(for: mediaType)
        default: return false
        }
    }

    private func refreshPendingRecordings() async {
        do { pendingRecordings = try await storage.pending() }
        catch { if !isRecording, !isSaving { status = "Kayıt klasörü açılamadı: " + error.localizedDescription } }
    }

    private func beginBackgroundTask() {
        guard backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "MacMaxxing video finalization") { [weak self] in
            Task { @MainActor in
                self?.stopRecording()
                self?.endBackgroundTask()
            }
        }
    }

    private func endBackgroundTask() {
        guard backgroundTask != .invalid else { return }
        UIApplication.shared.endBackgroundTask(backgroundTask)
        backgroundTask = .invalid
    }
}

private actor MobileRecordingStorage {
    private var files: MobileRecordingFiles?
    private var legacyMigrated = false

    private func getFiles() throws -> MobileRecordingFiles {
        if let files { return files }
        let documents = try FileManager.default.url(for: .documentDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
        let files = MobileRecordingFiles(directory: documents.appendingPathComponent("MacMaxxing Recordings", isDirectory: true))
        try files.prepare()
        self.files = files
        return files
    }

    func newRecordingURL() throws -> URL { try getFiles().newRecordingURL() }

    func pending() throws -> [MobileSavedRecording] {
        let files = try getFiles()
        if !legacyMigrated {
            do {
                try files.migrateLegacyRecordings(from: FileManager.default.temporaryDirectory)
                legacyMigrated = true
            } catch {
                // A legacy move failure must not hide recordings already in the durable directory.
                // Keep the original and retry migration on the next refresh.
            }
        }
        return try files.pending()
    }

    func recordingIdentity(of url: URL) throws -> MobileRecordingFileIdentity {
        try getFiles().recordingIdentity(of: url)
    }

    func completePhotoExport(of url: URL, saved: Bool, assetRequested: Bool, expectedIdentity: MobileRecordingFileIdentity) throws -> Bool {
        try getFiles().completePhotoExport(of: url, saved: saved, assetRequested: assetRequested, expectedIdentity: expectedIdentity)
    }
}

private struct MobilePhotoExportOutcome: Sendable {
    let saved: Bool
    let assetRequested: Bool
    let message: String?
}

private final class MobilePhotoAssetRequestFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var requested = false
    func set(_ requested: Bool) { lock.lock(); self.requested = requested; lock.unlock() }
    func get() -> Bool { lock.lock(); defer { lock.unlock() }; return requested }
}
