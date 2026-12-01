import MacMaxxingCore
import CoreGraphics
import Foundation

/// What the user wants to record. Windows and areas are chosen interactively after `start`.
enum ScreenRecordingTarget: Equatable {
    /// `nil` means the display under the pointer.
    case display(UInt32?)
    case window
    case area
}

enum ScreenRecordingQuality: String, CaseIterable, Codable, Sendable {
    case high, medium

    var title: String {
        switch self {
        case .high: return L10n.tr("Yüksek")
        case .medium: return L10n.tr("Orta")
        }
    }
}

struct ScreenRecordingOptions: Equatable, Codable, Sendable {
    var systemAudio = false
    var microphone = false
    var showsCursor = true
    var framesPerSecond = 30
    var quality: ScreenRecordingQuality = .high
    var countdown = true

    static let supportedFrameRates = [30, 60]
}

/// A target after the interactive selection step; this is what an engine records.
enum ResolvedRecordingTarget: @unchecked Sendable {
    case display(id: UInt32)
    /// `rect` is in display points with a top-left origin (ScreenCaptureKit `sourceRect`).
    case area(displayID: UInt32, rect: CGRect)
    /// `filter` is an `SCContentFilter` supplied by the system content-sharing picker.
    case window(filter: AnyObject, title: String)

    var summary: String {
        switch self {
        case .display: return L10n.tr("Tüm ekran")
        case .area(_, let rect): return L10n.tr("Alan \(Int(rect.width))×\(Int(rect.height))")
        case .window(_, let title): return title.isEmpty ? L10n.tr("Pencere") : title
        }
    }
}

struct ScreenRecordingRequest {
    var target: ResolvedRecordingTarget
    var options: ScreenRecordingOptions
    var outputURL: URL
    /// Backing scale of the recorded display; used to pick the pixel size.
    var scale: CGFloat
}

enum ScreenRecorderState: Equatable {
    case idle
    case preparing
    case recording(startedAt: Date)
    case finishing
    case finished(URL)
    case failed(String)

    var isBusy: Bool {
        switch self {
        case .preparing, .recording, .finishing: return true
        case .idle, .finished, .failed: return false
        }
    }

    var isRecording: Bool {
        if case .recording = self { return true }
        return false
    }
}

struct ScreenRecordingError: LocalizedError, Equatable {
    let message: String
    var errorDescription: String? { message }
    static var permissionDenied: ScreenRecordingError {
        ScreenRecordingError(message: L10n.tr("Ekran kaydı izni verilmemiş."))
    }
}

// MARK: - Formatting

enum ScreenRecordingFormat {
    /// 0:59, 1:00, 1:00:00. Counts up, so partial seconds round down.
    static func elapsed(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded(.down)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%d:%02d", minutes, seconds)
    }

    static func fileSize(_ bytes: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}

extension LiveActivityFormat {
    static func elapsed(_ interval: TimeInterval) -> String { ScreenRecordingFormat.elapsed(interval) }
}

// MARK: - File naming

enum ScreenRecordingFileNamer {
    static func baseName(for date: Date, calendar: Calendar = .current) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return "\(L10n.tr("Ekran Kaydı")) \(formatter.string(from: date))"
    }

    /// Returns a URL that does not exist yet: `name.mov`, then `name 2.mov`, `name 3.mov`, ...
    static func uniqueURL(in directory: URL, date: Date, fileExtension: String = "mov",
                          calendar: Calendar = .current, fileManager: FileManager = .default) -> URL {
        let base = baseName(for: date, calendar: calendar)
        var candidate = directory.appendingPathComponent("\(base).\(fileExtension)")
        var counter = 2
        while fileManager.fileExists(atPath: candidate.path) {
            candidate = directory.appendingPathComponent("\(base) \(counter).\(fileExtension)")
            counter += 1
        }
        return candidate
    }

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .moviesDirectory, in: .userDomainMask).first!
            .appendingPathComponent("MacMaxxing", isDirectory: true)
    }
}

// MARK: - Area geometry

enum ScreenRecordingGeometry {
    static let minimumAreaSide: CGFloat = 16

    /// Rectangle spanned by two drag points, regardless of drag direction.
    static func normalizedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    /// Clamps to `bounds` and drops selections that are too small to record.
    static func validatedArea(_ rect: CGRect, in bounds: CGRect) -> CGRect? {
        let clamped = rect.intersection(bounds)
        guard !clamped.isNull, clamped.width >= minimumAreaSide, clamped.height >= minimumAreaSide else { return nil }
        return clamped
    }

    /// Cocoa screen coordinates (bottom-left origin) to display points with a top-left origin.
    static func displayRect(fromCocoa rect: CGRect, screenFrame: CGRect) -> CGRect {
        CGRect(x: rect.minX - screenFrame.minX, y: screenFrame.maxY - rect.maxY,
               width: rect.width, height: rect.height)
    }

    /// Video encoders want even dimensions.
    static func evenPixelSize(width: CGFloat, height: CGFloat, scale: CGFloat) -> (width: Int, height: Int) {
        func even(_ value: CGFloat) -> Int { max(2, Int((value * scale).rounded()) & ~1) }
        return (even(width), even(height))
    }
}

// MARK: - Trim

struct RecordingTrimRange: Equatable {
    var start: TimeInterval
    var end: TimeInterval
    var duration: TimeInterval { end - start }

    static let minimumDuration: TimeInterval = 0.5

    /// Clamps both handles into the clip and keeps at least `minimumDuration` between them.
    /// Returns `nil` when the clip itself is too short.
    static func validated(start: TimeInterval, end: TimeInterval, clipDuration: TimeInterval) -> RecordingTrimRange? {
        guard clipDuration.isFinite, clipDuration >= minimumDuration else { return nil }
        var lower = min(max(0, start), clipDuration)
        var upper = min(max(0, end), clipDuration)
        if upper - lower < minimumDuration {
            if lower + minimumDuration <= clipDuration { upper = lower + minimumDuration } else { lower = upper - minimumDuration }
        }
        return RecordingTrimRange(start: lower, end: upper)
    }

    func isFullClip(of clipDuration: TimeInterval) -> Bool {
        start <= 0.001 && end >= clipDuration - 0.001
    }
}
