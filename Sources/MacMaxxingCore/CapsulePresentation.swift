public enum CapsuleAccent: Equatable, Sendable {
    case charging
    case draining
    case warning
    case neutral
}

public enum TopBarHandleMenuAction: Equatable, Sendable {
    case openPanel
    case refresh
    case widgetLibrary
    case scratchpad
    case settings
    case quit
}

public struct TopBarHandleMenuItem: Equatable, Sendable {
    public let title: String
    public let systemImageName: String
    public let action: TopBarHandleMenuAction

    public init(title: String, systemImageName: String, action: TopBarHandleMenuAction) {
        self.title = title
        self.systemImageName = systemImageName
        self.action = action
    }

    public static var defaultItems: [TopBarHandleMenuItem] { [
        TopBarHandleMenuItem(title: L10n.tr("Paneli Aç"), systemImageName: "rectangle.expand.vertical", action: .openPanel),
        TopBarHandleMenuItem(title: L10n.tr("Yenile"), systemImageName: "arrow.clockwise", action: .refresh),
        TopBarHandleMenuItem(title: L10n.tr("Widget Kütüphanesi"), systemImageName: "square.grid.2x2", action: .widgetLibrary),
        TopBarHandleMenuItem(title: L10n.tr("Hızlı Notlar"), systemImageName: "note.text", action: .scratchpad),
        TopBarHandleMenuItem(title: L10n.tr("Ayarlar"), systemImageName: "gearshape", action: .settings),
        TopBarHandleMenuItem(title: L10n.tr("Çıkış"), systemImageName: "power", action: .quit)
    ] }
}

public struct CapsulePresentation: Equatable, Sendable {
    public let title: String
    public let accent: CapsuleAccent

    public var accessibilityLabel: String {
        let spokenTitle = title
            .replacingOccurrences(of: "+", with: L10n.tr("artı "))
            .replacingOccurrences(of: "-", with: L10n.tr("eksi "))
            .replacingOccurrences(of: "~", with: L10n.tr("yaklaşık "))
            .replacingOccurrences(of: "  ", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return L10n.tr("MacMaxxing anlık watt \(spokenTitle)")
    }

    public init(title: String, accent: CapsuleAccent) {
        self.title = title
        self.accent = accent
    }

    public static func make(from metrics: PowerMetrics?, metric: CapsuleMetric) -> CapsulePresentation {
        guard let metrics else {
            return CapsulePresentation(title: L10n.tr("W"), accent: .neutral)
        }

        switch metric {
        case .incomingPower:
            return CapsulePresentation(
                title: PowerMetricsFormatter.statusTitle(for: metrics),
                accent: metrics.isCharging ? .charging : .draining
            )
        case .systemLoad:
            return CapsulePresentation(
                title: wattsTitle(metrics.systemLoadWatts, fallback: L10n.tr("Kullanım")),
                accent: .warning
            )
        case .battery:
            return CapsulePresentation(
                title: metrics.batteryPercent.map { "%\($0)" } ?? L10n.tr("Pil"),
                accent: metrics.isCharging ? .charging : .neutral
            )
        case .chargeStatus:
            return CapsulePresentation(
                title: metrics.isCharging ? L10n.tr("Şarj") : L10n.tr("Pil"),
                accent: metrics.isCharging ? .charging : .draining
            )
        }
    }

    public func compactTitle(maxLength: Int) -> String {
        guard maxLength > 1, title.count > maxLength else {
            return title
        }

        return String(title.prefix(maxLength - 1)) + "…"
    }

    private static func wattsTitle(_ watts: Double?, fallback: String) -> String {
        guard let watts else {
            return fallback
        }

        return L10n.tr("~\(String(format: "%.1f", watts)) W")
    }
}
