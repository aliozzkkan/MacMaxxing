import Foundation

public struct PowerMetrics: Equatable, Sendable {
    public let adapterWatts: Int?
    public let incomingWatts: Double?
    public let systemLoadWatts: Double?
    public let batteryWatts: Double?
    public let batteryPercent: Int?
    public let isCharging: Bool
    public let isConnected: Bool
    public let batteryTimeRemainingMinutes: Int?

    public init(
        adapterWatts: Int?,
        incomingWatts: Double?,
        systemLoadWatts: Double?,
        batteryWatts: Double?,
        batteryPercent: Int?,
        isCharging: Bool,
        isConnected: Bool,
        batteryTimeRemainingMinutes: Int? = nil
    ) {
        self.adapterWatts = adapterWatts
        self.incomingWatts = incomingWatts
        self.systemLoadWatts = systemLoadWatts
        self.batteryWatts = batteryWatts
        self.batteryPercent = batteryPercent
        self.isCharging = isCharging
        self.isConnected = isConnected
        self.batteryTimeRemainingMinutes = batteryTimeRemainingMinutes
    }
}

public enum PowerMetricsParser {
    public static func parse(_ output: String) -> PowerMetrics? {
        let adapterWatts = integerValue(named: "Watts", in: output)
        let incomingWatts = wattsFromMilliwatts(named: "SystemPowerIn", in: output)
        let batteryPercent = integerValue(named: "CurrentCapacity", in: output)
        let isCharging = boolValue(named: "IsCharging", in: output) ?? false
        let isConnected = boolValue(named: "ExternalConnected", in: output) ?? false
        let measuredBatteryWatts = batteryWattsFromCurrent(in: output, isCharging: isCharging)
        let batteryWatts = measuredBatteryWatts
            ?? fallbackBatteryWatts(in: output, isCharging: isCharging)
        let systemLoadWatts = derivedSystemLoadWatts(
            incomingWatts: incomingWatts,
            measuredBatteryWatts: measuredBatteryWatts,
            fallback: wattsFromMilliwatts(named: "SystemLoad", in: output)
        )
        let batteryTimeRemainingMinutes = validTimeRemainingMinutes(
            integerValue(
                named: isCharging ? "AvgTimeToFull" : "AvgTimeToEmpty",
                in: output
            ) ?? integerValue(named: "TimeRemaining", in: output)
        )

        guard adapterWatts != nil || batteryPercent != nil || incomingWatts != nil else {
            return nil
        }

        return PowerMetrics(
            adapterWatts: adapterWatts,
            incomingWatts: incomingWatts,
            systemLoadWatts: systemLoadWatts,
            batteryWatts: batteryWatts,
            batteryPercent: batteryPercent,
            isCharging: isCharging,
            isConnected: isConnected,
            batteryTimeRemainingMinutes: batteryTimeRemainingMinutes
        )
    }

    private static func validTimeRemainingMinutes(_ value: Int?) -> Int? {
        guard let value, value > 0, value < 24 * 60 else {
            return nil
        }
        return value
    }

    private static func wattsFromMilliwatts(named key: String, in output: String) -> Double? {
        guard let milliwatts = integerValue(named: key, in: output) else {
            return nil
        }

        return (Double(milliwatts) / 100.0).rounded() / 10.0
    }

    private static func batteryWattsFromCurrent(in output: String, isCharging: Bool) -> Double? {
        guard let voltageMillivolts = integerValue(named: "Voltage", in: output),
              let currentMilliamps = integerValue(named: "InstantAmperage", in: output)
                ?? integerValue(named: "Amperage", in: output) else {
            return nil
        }

        let magnitude = abs(Double(voltageMillivolts) * Double(currentMilliamps)) / 1_000_000
        let signedValue = isCharging ? magnitude : -magnitude
        return (signedValue * 10).rounded() / 10
    }

    private static func fallbackBatteryWatts(in output: String, isCharging: Bool) -> Double? {
        guard let reportedWatts = wattsFromMilliwatts(named: "BatteryPower", in: output) else {
            return nil
        }

        return isCharging ? abs(reportedWatts) : -abs(reportedWatts)
    }

    private static func derivedSystemLoadWatts(
        incomingWatts: Double?,
        measuredBatteryWatts: Double?,
        fallback: Double?
    ) -> Double? {
        guard let measuredBatteryWatts else {
            return fallback
        }

        guard let incomingWatts, incomingWatts > 0 else {
            return abs(measuredBatteryWatts)
        }

        return max(0, ((incomingWatts - measuredBatteryWatts) * 10).rounded() / 10)
    }

    private static func integerValue(named key: String, in output: String) -> Int? {
        let pattern = #""\#(key)"\s*=\s*(-?\d+)"#
        guard let match = firstMatch(pattern: pattern, in: output),
              let range = Range(match.range(at: 1), in: output) else {
            return nil
        }

        let rawValue = String(output[range])
        if let value = Int(rawValue) {
            return value
        }

        guard let unsignedValue = UInt64(rawValue) else {
            return nil
        }

        return Int(Int64(bitPattern: unsignedValue))
    }

    private static func boolValue(named key: String, in output: String) -> Bool? {
        let pattern = #""\#(key)"\s*=\s*(Yes|No)"#
        guard let match = firstMatch(pattern: pattern, in: output),
              let range = Range(match.range(at: 1), in: output) else {
            return nil
        }

        return output[range] == "Yes"
    }

    private static func firstMatch(pattern: String, in output: String) -> NSTextCheckingResult? {
        guard let regex = try? NSRegularExpression(pattern: pattern) else {
            return nil
        }

        let range = NSRange(output.startIndex..<output.endIndex, in: output)
        return regex.firstMatch(in: output, range: range)
    }
}
