import Foundation

public enum TeleprompterPlaybackMode: String, CaseIterable, Codable, Sendable {
    case wordTracking
    case classic
    case voiceActivated

    public var title: String {
        switch self {
        case .wordTracking: L10n.tr("Kelime Takibi")
        case .classic: L10n.tr("Classic")
        case .voiceActivated: L10n.tr("Konuşurken Kaydır")
        }
    }

    public var requiresMicrophone: Bool { self != .classic }
    public var requiresSpeechRecognition: Bool { self == .wordTracking }
}

public enum TeleprompterFontFamily: String, CaseIterable, Codable, Sendable {
    case sans
    case serif
    case mono
    case dyslexia

    public var title: String {
        switch self {
        case .sans: L10n.tr("Sans")
        case .serif: L10n.tr("Serif")
        case .mono: L10n.tr("Mono")
        case .dyslexia: L10n.tr("Yuvarlak")
        }
    }
}

public enum TeleprompterTextColor: String, CaseIterable, Codable, Sendable {
    case white
    case yellow
    case green
    case blue
    case pink
    case orange

    public var title: String {
        switch self {
        case .white: L10n.tr("Beyaz")
        case .yellow: L10n.tr("Sarı")
        case .green: L10n.tr("Yeşil")
        case .blue: L10n.tr("Mavi")
        case .pink: L10n.tr("Pembe")
        case .orange: L10n.tr("Turuncu")
        }
    }
}

public enum TeleprompterWindowMode: String, CaseIterable, Codable, Sendable {
    case notch
    case floating
    case fullscreen

    public var title: String {
        switch self {
        case .notch: L10n.tr("Notch")
        case .floating: L10n.tr("Serbest Pencere")
        case .fullscreen: L10n.tr("Tam Ekran")
        }
    }
}

public enum TeleprompterPageTransition: String, CaseIterable, Codable, Sendable {
    case smooth
    case instant

    public var title: String {
        switch self {
        case .smooth: L10n.tr("Yumuşak geçiş")
        case .instant: L10n.tr("Anında geçiş")
        }
    }
}

public enum TeleprompterExternalDisplayMode: String, CaseIterable, Codable, Sendable {
    case off
    case normal
    case mirrorHorizontal
    case mirrorVertical
    case mirrorBoth

    public var title: String {
        switch self {
        case .off: L10n.tr("Kapalı")
        case .normal: L10n.tr("Normal")
        case .mirrorHorizontal: L10n.tr("Yatay ayna")
        case .mirrorVertical: L10n.tr("Dikey ayna")
        case .mirrorBoth: L10n.tr("Çift ayna")
        }
    }

    public var horizontalScale: Double {
        self == .mirrorHorizontal || self == .mirrorBoth ? -1 : 1
    }

    public var verticalScale: Double {
        self == .mirrorVertical || self == .mirrorBoth ? -1 : 1
    }
}

public enum TeleprompterConfiguration {
    public static let defaultSpeed = 34.0
    public static let defaultFontSize = 24.0
    public static let defaultOpacity = 0.72
    public static let defaultWindowWidth = 560.0
    public static let defaultWindowHeight = 230.0

    public static let speedRange = 12.0...90.0
    public static let fontSizeRange = 16.0...42.0
    public static let opacityRange = 0.25...0.92
    public static let windowWidthRange = 320.0...900.0
    public static let windowHeightRange = 170.0...600.0

    public static func sanitizedSpeed(_ value: Double) -> Double {
        sanitized(value, range: speedRange, fallback: defaultSpeed)
    }

    public static func sanitizedFontSize(_ value: Double) -> Double {
        sanitized(value, range: fontSizeRange, fallback: defaultFontSize)
    }

    public static func sanitizedOpacity(_ value: Double) -> Double {
        sanitized(value, range: opacityRange, fallback: defaultOpacity)
    }

    public static func sanitizedWindowWidth(_ value: Double) -> Double {
        sanitized(value, range: windowWidthRange, fallback: defaultWindowWidth)
    }

    public static func sanitizedWindowHeight(_ value: Double) -> Double {
        sanitized(value, range: windowHeightRange, fallback: defaultWindowHeight)
    }

    private static func sanitized(
        _ value: Double,
        range: ClosedRange<Double>,
        fallback: Double
    ) -> Double {
        guard value.isFinite else { return fallback }
        return min(max(value, range.lowerBound), range.upperBound)
    }
}

public struct TeleprompterScrollState: Equatable, Sendable {
    public private(set) var offset: Double

    public init(offset: Double = 0) {
        self.offset = max(0, offset.isFinite ? offset : 0)
    }

    public mutating func restart() {
        offset = 0
    }

    /// Advances by elapsed wall-clock time and returns true when the end is reached.
    @discardableResult
    public mutating func advance(
        elapsedSeconds: Double,
        pointsPerSecond: Double,
        maximumOffset: Double
    ) -> Bool {
        let maximum = max(0, maximumOffset.isFinite ? maximumOffset : 0)
        guard elapsedSeconds.isFinite,
              elapsedSeconds > 0,
              pointsPerSecond.isFinite,
              pointsPerSecond > 0 else {
            offset = min(offset, maximum)
            return offset >= maximum
        }

        offset = min(maximum, offset + elapsedSeconds * pointsPerSecond)
        return offset >= maximum
    }

    public mutating func synchronize(to visibleOffset: Double, maximumOffset: Double) {
        let maximum = max(0, maximumOffset.isFinite ? maximumOffset : 0)
        guard visibleOffset.isFinite else {
            offset = min(offset, maximum)
            return
        }
        offset = min(max(0, visibleOffset), maximum)
    }
}
