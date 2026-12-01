import Foundation

public struct ProcessSample: Equatable, Sendable {
    public let name: String
    public let cpuPercent: Double

    public init(name: String, cpuPercent: Double) {
        self.name = name
        self.cpuPercent = cpuPercent
    }
}

public struct ProcessPowerEstimate: Equatable, Sendable {
    public let name: String
    public let estimatedWatts: Double
    public let cpuPercent: Double

    public init(name: String, estimatedWatts: Double, cpuPercent: Double) {
        self.name = name
        self.estimatedWatts = estimatedWatts
        self.cpuPercent = cpuPercent
    }
}

public enum ProcessPowerEstimator {
    public static func parseProcessSamples(_ output: String) -> [ProcessSample] {
        var cpuByName: [String: Double] = [:]

        for line in output.split(separator: "\n") {
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            guard !trimmed.hasPrefix("PID ") else {
                continue
            }

            let fields = trimmed.split(whereSeparator: { $0.isWhitespace })
            guard fields.count >= 3,
                  Int(fields[0]) != nil,
                  let cpuPercent = Double(fields.last ?? "") else {
                continue
            }

            let rawName = fields.dropFirst().dropLast().joined(separator: " ")
            let name = displayName(for: rawName)
            guard !name.isEmpty else {
                continue
            }

            cpuByName[name, default: 0] += cpuPercent
        }

        return cpuByName
            .map { ProcessSample(name: $0.key, cpuPercent: rounded($0.value)) }
            .sorted { lhs, rhs in
                if lhs.cpuPercent == rhs.cpuPercent {
                    return lhs.name < rhs.name
                }

                return lhs.cpuPercent > rhs.cpuPercent
            }
    }

    public static func estimate(samples: [ProcessSample], totalWatts: Double, limit: Int) -> [ProcessPowerEstimate] {
        let usableSamples = samples.filter { $0.cpuPercent > 0 }
        let totalCPU = usableSamples.reduce(0) { $0 + $1.cpuPercent }
        guard totalWatts > 0, totalCPU > 0, limit > 0 else {
            return []
        }

        return usableSamples
            .prefix(limit)
            .map { sample in
                let watts = totalWatts * (sample.cpuPercent / totalCPU)
                return ProcessPowerEstimate(
                    name: sample.name,
                    estimatedWatts: rounded(watts),
                    cpuPercent: rounded(sample.cpuPercent)
                )
            }
    }

    private static func rounded(_ value: Double) -> Double {
        (value * 10).rounded() / 10
    }

    private static func displayName(for rawName: String) -> String {
        let trimmed = rawName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("/") else {
            return trimmed
        }

        // Uygulama paketinin icindeki calistirilabilir dosya ve argumanlar
        // yerine Finder'da gorunen tam uygulama adini kullan.
        if let appBoundary = trimmed.range(of: ".app/", options: .backwards) {
            let appPath = String(trimmed[..<appBoundary.lowerBound])
            return URL(fileURLWithPath: appPath).lastPathComponent
        }

        // Uygulama paketi olmayan komutlarda argumanlari adin parcasi sanma.
        let executablePath = trimmed.split(whereSeparator: { $0.isWhitespace }).first.map(String.init) ?? trimmed
        return URL(fileURLWithPath: executablePath).lastPathComponent
    }
}
