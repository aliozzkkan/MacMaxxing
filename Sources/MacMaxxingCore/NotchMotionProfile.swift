public struct NotchMotionProfile: Equatable, Sendable {
    public let openDuration: Double
    public let closeDuration: Double
    public let contentUpdateDuration: Double
    public let openYOffset: Double
    public let closeYOffset: Double
    public let openScale: Double

    public static let `default` = NotchMotionProfile(reduceMotion: false)

    public init(reduceMotion: Bool) {
        if reduceMotion {
            openDuration = 0.08
            closeDuration = 0.08
            contentUpdateDuration = 0.08
            openYOffset = 0
            closeYOffset = 0
            openScale = 1
        } else {
            openDuration = 0.32
            closeDuration = 0.24
            contentUpdateDuration = 0.16
            openYOffset = 6
            closeYOffset = 4
            openScale = 0.22
        }
    }
}
