import MacMaxxingCore
@preconcurrency import AVFoundation
import AppKit
import SwiftUI

struct CameraCapturePreview: NSViewRepresentable {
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

final class CameraCapturePreviewView: NSView {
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
