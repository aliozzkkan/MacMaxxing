import Foundation

public enum RefreshHealthLevel: Equatable, Sendable {
    case healthy
    case slow
    case degraded
}

public struct RefreshHealth: Equatable, Sendable {
    public let level: RefreshHealthLevel
    public let lastDurationSeconds: Double
    public let lastUpdatedAt: Date
    public let consecutiveFailures: Int

    public init(
        level: RefreshHealthLevel,
        lastDurationSeconds: Double,
        lastUpdatedAt: Date,
        consecutiveFailures: Int
    ) {
        self.level = level
        self.lastDurationSeconds = lastDurationSeconds
        self.lastUpdatedAt = lastUpdatedAt
        self.consecutiveFailures = consecutiveFailures
    }
}

public struct RefreshHealthMonitor: Equatable, Sendable {
    public private(set) var lastHealth: RefreshHealth?
    public private(set) var consecutiveFailures: Int
    public let slowRefreshThresholdSeconds: Double
    public let degradedFailureThreshold: Int

    public init(
        lastHealth: RefreshHealth? = nil,
        consecutiveFailures: Int = 0,
        slowRefreshThresholdSeconds: Double = 1.5,
        degradedFailureThreshold: Int = 3
    ) {
        self.lastHealth = lastHealth
        self.consecutiveFailures = consecutiveFailures
        self.slowRefreshThresholdSeconds = slowRefreshThresholdSeconds
        self.degradedFailureThreshold = degradedFailureThreshold
    }

    public mutating func record(
        durationSeconds: Double,
        didReadPower: Bool,
        timestamp: Date = Date()
    ) -> RefreshHealth {
        consecutiveFailures = didReadPower ? 0 : consecutiveFailures + 1

        let level: RefreshHealthLevel
        if consecutiveFailures >= degradedFailureThreshold {
            level = .degraded
        } else if durationSeconds > slowRefreshThresholdSeconds {
            level = .slow
        } else {
            level = .healthy
        }

        let health = RefreshHealth(
            level: level,
            lastDurationSeconds: durationSeconds,
            lastUpdatedAt: timestamp,
            consecutiveFailures: consecutiveFailures
        )
        lastHealth = health
        return health
    }
}
