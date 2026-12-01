import Foundation
import MacMaxxingCore

/// Cursor, Windsurf, Copilot ve Gemini'nin kullanım cevaplarını ortak widget satırlarına çevirir.
/// Bu katman yalnızca kota JSON'u görür; erişim anahtarları burada tutulmaz.
enum NativeAIUsageProviderParser {
    static func cursor(
        usageData: Data?,
        planData: Data?,
        now: Date,
        isStale: Bool
    ) -> NativeAIUsageProviderSnapshot? {
        guard let usageData, let root = object(usageData), root["enabled"] as? Bool != false else { return nil }
        let planUsage = root["planUsage"] as? [String: Any]
        let reset = date(root["billingCycleEnd"])
        var rows = [OfficialWidgetRow]()

        let totalUsed = number(planUsage?["totalPercentUsed"])
            ?? percentUsed(remaining: planUsage?["remaining"], limit: planUsage?["limit"])
        appendPercent(&rows, id: "cursor-monthly", title: L10n.tr("Cursor · Aylık"), used: totalUsed, reset: reset, now: now, stale: isStale)
        appendPercent(&rows, id: "cursor-auto", title: L10n.tr("Cursor · Auto"), used: number(planUsage?["autoPercentUsed"]), reset: reset, now: now, stale: isStale)
        appendPercent(&rows, id: "cursor-api", title: L10n.tr("Cursor · API"), used: number(planUsage?["apiPercentUsed"]), reset: reset, now: now, stale: isStale)

        if let spend = root["spendLimitUsage"] as? [String: Any],
           let usedCents = number(spend["individualUsed"] ?? spend["pooledUsed"] ?? spend["totalSpend"]),
           usedCents > 0 {
            rows.append(OfficialWidgetRow(
                id: "cursor-on-demand",
                title: L10n.tr("Cursor · Ek kullanım"),
                value: String(format: "$%.2f", usedCents / 100),
                detail: isStale ? L10n.tr("Eski veri") : nil
            ))
        }

        let plan = planData.flatMap(object)?["planInfo"] as? [String: Any]
        return rows.isEmpty ? nil : NativeAIUsageProviderSnapshot(
            id: "cursor",
            displayName: L10n.tr("Cursor"),
            plan: clean(plan?["planName"] as? String),
            rows: rowsWithMetadata(rows, provider: .cursor)
        )
    }

    static func windsurf(planData: Data, now: Date) -> NativeAIUsageProviderSnapshot? {
        guard let plan = object(planData) else { return nil }
        let quota = plan["quotaUsage"] as? [String: Any]
        let usage = plan["usage"] as? [String: Any]
        var rows = [OfficialWidgetRow]()

        if plan["hideDailyQuota"] as? Bool != true {
            appendRemaining(&rows, id: "windsurf-daily", title: L10n.tr("Windsurf · Günlük"), remaining: number(quota?["dailyRemainingPercent"]), reset: date(quota?["dailyResetAtUnix"]), now: now, stale: false)
        }
        if plan["hideWeeklyQuota"] as? Bool != true {
            appendRemaining(&rows, id: "windsurf-weekly", title: L10n.tr("Windsurf · Haftalık"), remaining: number(quota?["weeklyRemainingPercent"]), reset: date(quota?["weeklyResetAtUnix"]), now: now, stale: false)
        }

        appendCountMeter(&rows, id: "windsurf-messages", title: L10n.tr("Windsurf · Cascade mesajları"), remaining: usage?["remainingMessages"], total: usage?["messages"])
        appendCountMeter(&rows, id: "windsurf-flow", title: L10n.tr("Windsurf · Flow işlemleri"), remaining: usage?["remainingFlowActions"], total: usage?["flowActions"])
        appendCountMeter(&rows, id: "windsurf-flex", title: L10n.tr("Windsurf · Flex kredileri"), remaining: usage?["remainingFlexCredits"], total: usage?["flexCredits"])

        if let micros = number(quota?["overageBalanceMicros"]), micros > 0 {
            rows.append(OfficialWidgetRow(
                id: "windsurf-overage",
                title: L10n.tr("Windsurf · Ek kullanım bakiyesi"),
                value: String(format: "$%.2f", micros / 1_000_000)
            ))
        }
        return rows.isEmpty ? nil : NativeAIUsageProviderSnapshot(
            id: "windsurf",
            displayName: L10n.tr("Windsurf"),
            plan: clean(plan["planName"] as? String),
            rows: rowsWithMetadata(rows, provider: .windsurf)
        )
    }

    static func copilot(data: Data?, now: Date, isStale: Bool) -> NativeAIUsageProviderSnapshot? {
        guard let data, let root = object(data) else { return nil }
        let reset = date(root["quota_reset_date"] ?? root["limited_user_reset_date"])
        let snapshots = root["quota_snapshots"] as? [String: Any]
        var rows = [OfficialWidgetRow]()

        appendCopilotBucket(&rows, id: "copilot-credits", title: L10n.tr("GitHub Copilot · AI kredileri"), raw: snapshots?["premium_interactions"], reset: reset, now: now, stale: isStale)
        appendCopilotBucket(&rows, id: "copilot-chat", title: L10n.tr("GitHub Copilot · Sohbet"), raw: snapshots?["chat"], reset: reset, now: now, stale: isStale)
        appendCopilotBucket(&rows, id: "copilot-completions", title: L10n.tr("GitHub Copilot · Tamamlama"), raw: snapshots?["completions"], reset: reset, now: now, stale: isStale)

        if rows.isEmpty,
           let limited = root["limited_user_quotas"] as? [String: Any],
           let monthly = root["monthly_quotas"] as? [String: Any] {
            for (key, title) in [("chat", L10n.tr("Sohbet")), ("completions", L10n.tr("Tamamlama"))] {
                guard let remaining = number(limited[key]), let total = number(monthly[key]), total > 0 else { continue }
                appendPercent(&rows, id: "copilot-\(key)", title: L10n.tr("GitHub Copilot · \(title)"), used: (total - remaining) / total * 100, reset: reset, now: now, stale: isStale)
            }
        }

        return rows.isEmpty ? nil : NativeAIUsageProviderSnapshot(
            id: "github-copilot",
            displayName: L10n.tr("GitHub Copilot"),
            plan: clean(root["copilot_plan"] as? String)?.replacingOccurrences(of: "_", with: " ").capitalized,
            rows: rowsWithMetadata(rows, provider: .githubCopilot)
        )
    }

    static func gemini(data: Data?, now: Date, isStale: Bool) -> NativeAIUsageProviderSnapshot? {
        guard let data, let root = object(data), let buckets = root["buckets"] as? [[String: Any]] else { return nil }
        var seen = Set<String>()
        var rows = [OfficialWidgetRow]()
        for bucket in buckets {
            guard let model = clean(bucket["modelId"] as? String),
                  let remaining = number(bucket["remainingFraction"]),
                  seen.insert(model).inserted else { continue }
            appendRemaining(
                &rows,
                id: "gemini-\(model)",
                title: L10n.tr("Gemini Code Assist · \(friendlyGeminiModel(model))"),
                remaining: remaining * 100,
                reset: date(bucket["resetTime"]),
                now: now,
                stale: isStale
            )
        }
        return rows.isEmpty ? nil : NativeAIUsageProviderSnapshot(
            id: "gemini-code-assist",
            displayName: L10n.tr("Gemini Code Assist"),
            rows: rowsWithMetadata(rows, provider: .geminiCodeAssist)
        )
    }

    private static func rowsWithMetadata(_ rows: [OfficialWidgetRow], provider: AIUsageProviderID) -> [OfficialWidgetRow] {
        rows.map { row in
            let metric: String
            switch row.id {
            case "cursor-monthly": metric = L10n.tr("Aylık")
            case "cursor-auto": metric = L10n.tr("Auto")
            case "cursor-api": metric = L10n.tr("API")
            case "cursor-on-demand": metric = L10n.tr("Ek kullanım")
            case "windsurf-daily": metric = L10n.tr("Günlük")
            case "windsurf-weekly": metric = L10n.tr("Haftalık")
            case "windsurf-messages": metric = L10n.tr("Cascade mesajları")
            case "windsurf-flow": metric = L10n.tr("Flow işlemleri")
            case "windsurf-flex": metric = L10n.tr("Flex kredileri")
            case "windsurf-overage": metric = L10n.tr("Ek kullanım bakiyesi")
            case "copilot-credits": metric = L10n.tr("AI kredileri")
            case "copilot-chat": metric = L10n.tr("Sohbet")
            case "copilot-completions": metric = L10n.tr("Tamamlama")
            default:
                metric = provider == .geminiCodeAssist
                    ? friendlyGeminiModel(String(row.id.dropFirst("gemini-".count)))
                    : row.title
            }
            return OfficialWidgetRow(
                id: row.id, title: row.title, value: row.value, detail: row.detail,
                localServer: row.localServer, remainingPercent: row.remainingPercent, utilizationPercent: row.utilizationPercent,
                resetAfterSeconds: row.resetAfterSeconds,
                aiUsageProviderID: provider.rawValue, metricTitle: metric
            )
        }
    }

    private static func appendCopilotBucket(_ rows: inout [OfficialWidgetRow], id: String, title: String, raw: Any?, reset: Date?, now: Date, stale: Bool) {
        guard let bucket = raw as? [String: Any],
              bucket["unlimited"] as? Bool != true,
              number(bucket["entitlement"]) != -1,
              number(bucket["remaining"]) != -1 else { return }
        let remaining = number(bucket["percent_remaining"])
            ?? percentRemaining(remaining: bucket["remaining"], limit: bucket["entitlement"])
        appendRemaining(&rows, id: id, title: title, remaining: remaining, reset: reset, now: now, stale: stale)
    }

    private static func appendCountMeter(_ rows: inout [OfficialWidgetRow], id: String, title: String, remaining: Any?, total: Any?) {
        guard let remaining = number(remaining), let total = number(total), total > 0 else { return }
        rows.append(OfficialWidgetRow(id: id, title: title, value: L10n.tr("%\(Int((remaining / total * 100).rounded())) kaldı"), detail: "\(Int(remaining)) / \(Int(total))", remainingPercent: Int(min(max(remaining / total * 100, 0), 100).rounded())))
    }

    private static func appendPercent(_ rows: inout [OfficialWidgetRow], id: String, title: String, used: Double?, reset: Date?, now: Date, stale: Bool) {
        guard let used else { return }
        appendRemaining(&rows, id: id, title: title, remaining: 100 - used, reset: reset, now: now, stale: stale)
    }

    private static func appendRemaining(_ rows: inout [OfficialWidgetRow], id: String, title: String, remaining: Double?, reset: Date?, now: Date, stale: Bool) {
        guard let remaining, remaining.isFinite else { return }
        let percent = Int(min(max(remaining, 0), 100).rounded())
        let detail = [stale ? L10n.tr("Eski veri") : nil, reset.map { L10n.tr("Sıfırlanma: \(relativeReset($0, now: now))") }]
            .compactMap { $0 }.joined(separator: " · ")
        rows.append(OfficialWidgetRow(id: id, title: title, value: L10n.tr("%\(percent) kaldı"), detail: detail.isEmpty ? nil : detail, remainingPercent: percent, resetAfterSeconds: reset.map { $0.timeIntervalSince(now) }))
    }

    private static func percentUsed(remaining: Any?, limit: Any?) -> Double? {
        guard let remaining = number(remaining), let limit = number(limit), limit > 0 else { return nil }
        return (limit - remaining) / limit * 100
    }

    private static func percentRemaining(remaining: Any?, limit: Any?) -> Double? {
        guard let remaining = number(remaining), let limit = number(limit), limit > 0 else { return nil }
        return remaining / limit * 100
    }

    private static func friendlyGeminiModel(_ value: String) -> String {
        value.replacingOccurrences(of: "models/", with: "")
            .replacingOccurrences(of: "-", with: " ")
            .split(separator: " ").map { $0.capitalized }.joined(separator: " ")
    }

    private static func object(_ data: Data) -> [String: Any]? {
        (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
    }

    private static func number(_ value: Any?) -> Double? {
        if let value = value as? NSNumber { return value.doubleValue }
        if let value = value as? String { return Double(value) }
        return nil
    }

    private static func clean(_ value: String?) -> String? {
        value?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
            ? value?.trimmingCharacters(in: .whitespacesAndNewlines)
            : nil
    }

    private static func date(_ value: Any?) -> Date? {
        if let raw = value as? String {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
            return formatter.date(from: raw) ?? ISO8601DateFormatter().date(from: raw)
        }
        guard let timestamp = number(value) else { return nil }
        return Date(timeIntervalSince1970: abs(timestamp) > 10_000_000_000 ? timestamp / 1_000 : timestamp)
    }

    private static func relativeReset(_ date: Date, now: Date) -> String {
        let seconds = max(0, Int(date.timeIntervalSince(now)))
        if seconds < 60 { return L10n.tr("<1 dk sonra") }
        if seconds < 3_600 { return L10n.tr("\(count: seconds / 60) dk sonra") }
        if seconds < 86_400 { return L10n.tr("\(count: seconds / 3_600) sa \((seconds % 3_600) / 60) dk sonra") }
        return L10n.tr("\(count: seconds / 86_400) gün sonra")
    }
}
