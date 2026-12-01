import Foundation

public enum PowerInsightLevel: String, Equatable, Sendable {
    case good
    case warning
    case critical
    case neutral
}

public struct PowerInsight: Equatable, Sendable {
    public let title: String
    public let detail: String
    public let level: PowerInsightLevel
    public let trend: String?

    public init(title: String, detail: String, level: PowerInsightLevel, trend: String? = nil) {
        self.title = title
        self.detail = detail
        self.level = level
        self.trend = trend
    }

    public static func make(from metrics: PowerMetrics, history: PowerHistory?) -> PowerInsight {
        let base = baseInsight(from: metrics)
        return PowerInsight(
            title: base.title,
            detail: base.detail,
            level: base.level,
            trend: trend(from: history)
        )
    }

    private static func baseInsight(from metrics: PowerMetrics) -> PowerInsight {
        guard metrics.isConnected else {
            return PowerInsight(
                title: L10n.tr("Adaptör bağlı değil"),
                detail: L10n.tr("Mac şu anda batarya üzerinden çalışıyor."),
                level: .neutral
            )
        }

        let batteryWatts = metrics.batteryWatts ?? 0
        let systemLoad = metrics.systemLoadWatts ?? 0
        let incoming = metrics.incomingWatts ?? 0

        if metrics.isCharging && batteryWatts >= 5 {
            return PowerInsight(
                title: L10n.tr("Şarj sağlıklı"),
                detail: L10n.tr("Adaptör Mac'i besliyor ve bataryaya net güç gidiyor."),
                level: .good
            )
        }

        if metrics.isCharging && batteryWatts >= 0 && incoming > 0 && systemLoad / incoming > 0.82 {
            return PowerInsight(
                title: L10n.tr("Şarj yavaş"),
                detail: L10n.tr("Mac gelen gücün çoğunu kullanıyor, bataryaya az pay kalıyor."),
                level: .warning
            )
        }

        if batteryWatts < 0 {
            return PowerInsight(
                title: L10n.tr("Adaptör yetmiyor"),
                detail: L10n.tr("Mac yük altında bataryadan da destek alıyor olabilir."),
                level: .critical
            )
        }

        return PowerInsight(
            title: L10n.tr("Güç dengede"),
            detail: L10n.tr("Mac'in güç kullanımı normal aralıkta görünüyor."),
            level: .neutral
        )
    }

    private static func trend(from history: PowerHistory?) -> String? {
        guard let samples = history?.samples, samples.count >= 3 else {
            return nil
        }

        let values = samples.compactMap(\.systemLoadWatts)
        guard values.count >= 3, let first = values.first, let last = values.last else {
            return nil
        }

        let delta = last - first
        if delta >= 8 {
            return L10n.tr("Tüketim yükseliyor")
        }
        if delta <= -8 {
            return L10n.tr("Tüketim düşüyor")
        }
        return L10n.tr("Tüketim stabil")
    }
}
