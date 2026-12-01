import Foundation

public enum PowerMetricsFormatter {
    public static func batteryTimeRemaining(for metrics: PowerMetrics) -> String {
        if metrics.batteryPercent == 100 && metrics.isConnected {
            return L10n.tr("Pil dolu")
        }

        guard let minutes = metrics.batteryTimeRemainingMinutes else {
            return L10n.tr("Süre belirlenemedi")
        }

        let duration = durationText(minutes: minutes)
        return metrics.isCharging ? L10n.tr("\(duration) sonra dolu") : L10n.tr("\(duration) kaldı")
    }

    public static func rows(for metrics: PowerMetrics) -> [String] {
        [
            L10n.tr("Şarj aleti: \(adapterText(metrics.adapterWatts))"),
            L10n.tr("Gelen güç: \(optionalApproxWatts(metrics.incomingWatts, emptyText: L10n.tr("Yok")))"),
            L10n.tr("Mac kullanıyor: \(optionalApproxWatts(metrics.systemLoadWatts, emptyText: L10n.tr("Bilinmiyor")))"),
            L10n.tr("Batarya alıyor: \(optionalApproxWatts(metrics.batteryWatts, emptyText: L10n.tr("Yok")))"),
            L10n.tr("Pil: \(batteryText(metrics.batteryPercent))"),
            L10n.tr("Durum: \(metrics.isCharging ? L10n.tr("Şarj oluyor") : L10n.tr("Şarj olmuyor"))")
        ]
    }

    public static func statusTitle(for metrics: PowerMetrics?) -> String {
        guard let metrics else {
            return L10n.tr("W")
        }

        if let batteryWatts = metrics.batteryWatts {
            return signedWatts(batteryWatts)
        }

        if let incomingWatts = metrics.incomingWatts {
            return L10n.tr("\(oneDecimal(incomingWatts)) W")
        }

        if let adapterWatts = metrics.adapterWatts {
            return L10n.tr("\(adapterWatts) W")
        }

        return metrics.isConnected ? "W" : "--"
    }

    public static func processRows(for estimates: [ProcessPowerEstimate]) -> [String] {
        guard !estimates.isEmpty else {
            return [
                L10n.tr("En çok kullananlar:"),
                L10n.tr("Uygulama tahmini yok")
            ]
        }

        let rows = estimates.prefix(5).enumerated().map { index, estimate in
            "\(index + 1). \(estimate.name): ~\(oneDecimal(estimate.estimatedWatts)) W"
        }

        return [L10n.tr("En çok kullananlar:")] + rows + [L10n.tr("Uygulama watt değerleri tahminidir")]
    }

    private static func adapterText(_ value: Int?) -> String {
        guard let value else {
            return L10n.tr("Yok")
        }

        return L10n.tr("\(value) W")
    }

    private static func optionalApproxWatts(_ value: Double?, emptyText: String) -> String {
        guard let value else {
            return emptyText
        }

        return L10n.tr("~\(oneDecimal(value)) W")
    }

    private static func batteryText(_ value: Int?) -> String {
        guard let value else {
            return L10n.tr("Bilinmiyor")
        }

        return L10n.tr("%\(value)")
    }

    private static func oneDecimal(_ value: Double) -> String {
        String(format: "%.1f", value)
    }

    private static func signedWatts(_ value: Double) -> String {
        if value > 0 {
            return L10n.tr("+\(oneDecimal(value)) W")
        }

        if value < 0 {
            return L10n.tr("-\(oneDecimal(abs(value))) W")
        }

        return L10n.tr("~\(oneDecimal(abs(value))) W")
    }

    private static func durationText(minutes: Int) -> String {
        let hours = minutes / 60
        let remainingMinutes = minutes % 60

        if hours == 0 {
            return L10n.tr("\(remainingMinutes) dk")
        }
        if remainingMinutes == 0 {
            return L10n.tr("\(hours) sa")
        }
        return L10n.tr("\(hours) sa \(remainingMinutes) dk")
    }
}
