import MacMaxxingCore

extension AIUsageProviderGroup {
    /// The old popup grouped the widget's rows by provider in order of first appearance and read
    /// each provider's plan from the snapshot's secondary text ("Codex Pro 5x · Claude Pro · ...").
    static func groups(from snapshot: OfficialWidgetSnapshot) -> [AIUsageProviderGroup] {
        var providerOrder = [String]()
        var groupedRows = [String: [OfficialWidgetRow]]()

        for row in snapshot.rows where !row.title.isEmpty && !row.value.isEmpty {
            let provider = row.aiUsageProviderID.flatMap(AIUsageProviderID.init(rawValue:))?.title ?? L10n.tr("AI")
            let metric = row.metricTitle ?? row.title
            if groupedRows[provider] == nil {
                providerOrder.append(provider)
            }
            groupedRows[provider, default: []].append(
                OfficialWidgetRow(
                    id: row.id,
                    title: metric.isEmpty ? L10n.tr("Kullanım") : metric,
                    value: row.value,
                    detail: row.detail,
                    remainingPercent: row.remainingPercent,
                    utilizationPercent: row.utilizationPercent,
                    resetAfterSeconds: row.resetAfterSeconds,
                    aiUsageProviderID: row.aiUsageProviderID,
                    metricTitle: row.metricTitle
                )
            )
        }

        return providerOrder.map {
            AIUsageProviderGroup(
                name: $0,
                subtitle: providerSubtitle(for: $0, secondaryText: snapshot.secondaryText),
                rows: groupedRows[$0] ?? []
            )
        }
    }

    private static func providerSubtitle(for provider: String, secondaryText: String?) -> String? {
        let prefix = provider + " "
        guard let plan = secondaryText?
            .components(separatedBy: " · ")
            .first(where: { $0.hasPrefix(prefix) }) else { return nil }
        return String(plan.dropFirst(prefix.count))
    }
}
