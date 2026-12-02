import Foundation
import MacMaxxingCore
import SwiftUI

/// Herhangi bir sağlayıcının limiti %90 kullanıma ulaşınca 6 sn uyarı gösterir.
/// Okuma ağ/Anahtar Zinciri kullandığından en az 5 dk aralıkla yapılır.
@MainActor
final class LiveActivityAIUsageSource: LiveActivitySource {
    static let threshold = 90.0
    static let transientDuration: TimeInterval = 6

    struct Reading: Equatable {
        var key: String
        var provider: String
        var title: String
        var utilization: Double
    }

    private let center: LiveActivityCenter
    private let read: @Sendable () -> [Reading]
    private let pollInterval: Duration
    private var task: Task<Void, Never>?
    private var warned = Set<String>()

    init(
        center: LiveActivityCenter,
        pollInterval: Duration = .seconds(300),
        read: @escaping @Sendable () -> [Reading] = LiveActivityAIUsageSource.readSystemUsage
    ) {
        self.center = center
        self.pollInterval = pollInterval
        self.read = read
    }

    /// Bu okumada eşiği yeni aşanlar ve güncel "uyarılmış" küme; saf.
    static func crossings(readings: [Reading], warned: Set<String>) -> (new: [Reading], warned: Set<String>) {
        let over = readings.filter { $0.utilization >= threshold }
        let overKeys = Set(over.map(\.key))
        return (over.filter { !warned.contains($0.key) }, overKeys)
    }

    static func activity(for reading: Reading, now: Date) -> LiveActivity {
        let percent = Int(reading.utilization.rounded())
        return LiveActivity(
            id: "aiUsage.\(reading.key)",
            kind: .aiUsage,
            priority: 35,
            leading: .symbol("sparkles"),
            trailing: .ring(progress: reading.utilization / 100, label: "%\(percent)"),
            tint: reading.utilization >= 100 ? .red : .orange,
            accessibilityLabel: L10n.tr("\(reading.provider) kullanım limiti yüzde \(percent)"),
            expiresAt: now.addingTimeInterval(transientDuration)
        )
    }

    func start() {
        guard task == nil else { return }
        warned = []
        task = Task { @MainActor [weak self] in
            // Açılışı yavaşlatmamak için ilk okuma biraz gecikir.
            try? await Task.sleep(for: .seconds(20))
            while !Task.isCancelled {
                guard let self else { return }
                let reader = self.read
                let readings = await Task.detached(priority: .utility) { reader() }.value
                guard !Task.isCancelled else { return }
                self.ingest(readings, now: Date())
                try? await Task.sleepWhileActive(for: self.pollInterval)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        warned = []
        center.endAll(kind: .aiUsage)
    }

    func ingest(_ readings: [Reading], now: Date) {
        let result = Self.crossings(readings: readings, warned: warned)
        warned = result.warned
        for reading in result.new {
            center.post(Self.activity(for: reading, now: now))
        }
    }

    nonisolated static func readSystemUsage() -> [Reading] {
        let now = Date()
        let snapshot = NativeAIUsageDataReader.read(now: now)
        let metrics = AIUsageCapability.metrics(from: snapshot, now: now)
        return metrics.flatMap { providerID, list in
            let name = AIUsageProviderID(rawValue: providerID)?.title ?? providerID
            return list.map { metric in
                Reading(key: "\(providerID).\(metric.title)", provider: name, title: metric.title, utilization: metric.utilization)
            }
        }
    }
}
