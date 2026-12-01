public struct PowerHistory: Equatable, Sendable {
    public struct Sample: Equatable, Sendable {
        public let incomingWatts: Double?
        public let systemLoadWatts: Double?
        public let batteryWatts: Double?

        public init(incomingWatts: Double?, systemLoadWatts: Double?, batteryWatts: Double?) {
            self.incomingWatts = incomingWatts
            self.systemLoadWatts = systemLoadWatts
            self.batteryWatts = batteryWatts
        }

        public init(metrics: PowerMetrics) {
            self.init(
                incomingWatts: metrics.incomingWatts,
                systemLoadWatts: metrics.systemLoadWatts,
                batteryWatts: metrics.batteryWatts
            )
        }
    }

    public struct NormalizedPoint: Equatable, Sendable {
        public let x: Double
        public let y: Double

        public init(x: Double, y: Double) {
            self.x = x
            self.y = y
        }
    }

    public struct NormalizedPoints: Equatable, Sendable {
        public let incoming: [NormalizedPoint]
        public let systemLoad: [NormalizedPoint]
        public let battery: [NormalizedPoint]

        public init(
            incoming: [NormalizedPoint],
            systemLoad: [NormalizedPoint],
            battery: [NormalizedPoint]
        ) {
            self.incoming = incoming
            self.systemLoad = systemLoad
            self.battery = battery
        }
    }

    public let capacity: Int
    public private(set) var samples: [Sample]

    public init(capacity: Int, samples: [Sample] = []) {
        self.capacity = max(0, capacity)
        self.samples = Array(samples.suffix(self.capacity))
    }

    public mutating func add(_ sample: Sample) {
        guard capacity > 0 else {
            samples = []
            return
        }

        samples.append(sample)

        if samples.count > capacity {
            samples.removeFirst(samples.count - capacity)
        }
    }

    public mutating func add(_ metrics: PowerMetrics) {
        add(Sample(metrics: metrics))
    }

    public func normalizedPoints() -> NormalizedPoints {
        let maximumMagnitude = samples
            .flatMap { [$0.incomingWatts, $0.systemLoadWatts, $0.batteryWatts] }
            .compactMap { $0 }
            .map { abs($0) }
            .max() ?? 0
        let scale = maximumMagnitude > 0 ? maximumMagnitude : 1

        return NormalizedPoints(
            incoming: normalizedPoints(for: \.incomingWatts, scale: scale),
            systemLoad: normalizedPoints(for: \.systemLoadWatts, scale: scale),
            battery: normalizedPoints(for: \.batteryWatts, scale: scale)
        )
    }

    private func normalizedPoints(for keyPath: KeyPath<Sample, Double?>, scale: Double) -> [NormalizedPoint] {
        let denominator = max(samples.count - 1, 1)

        return samples.enumerated().compactMap { index, sample in
            guard let watts = sample[keyPath: keyPath] else {
                return nil
            }

            return NormalizedPoint(
                x: Double(index) / Double(denominator),
                y: watts / scale
            )
        }
    }
}
