import Foundation
import MacMaxxingCore
import SwiftUI

struct XcodeBuildSettings: Equatable {
    static let allowedMinimums = [0, 5, 15]

    var showRunning = true
    var showResults = true
    var minimumSeconds = 5
    var customDerivedDataPath: String?

    static let showRunningKey = "showRunning"
    static let showResultsKey = "showResults"
    static let minimumKey = "minimumSeconds"
    static let customPathKey = "derivedDataPath"

    init(showRunning: Bool = true, showResults: Bool = true, minimumSeconds: Int = 5, customDerivedDataPath: String? = nil) {
        self.showRunning = showRunning
        self.showResults = showResults
        self.minimumSeconds = Self.clampedMinimum(minimumSeconds)
        self.customDerivedDataPath = customDerivedDataPath
    }

    init(store: FeatureDefaults) {
        self.init(showRunning: store.bool(Self.showRunningKey, default: true),
                  showResults: store.bool(Self.showResultsKey, default: true),
                  minimumSeconds: store.integer(Self.minimumKey, default: 5),
                  customDerivedDataPath: store.string(Self.customPathKey))
    }

    func save(to store: FeatureDefaults) {
        store.set(showRunning, for: Self.showRunningKey)
        store.set(showResults, for: Self.showResultsKey)
        store.set(minimumSeconds, for: Self.minimumKey)
        let path = customDerivedDataPath?.trimmingCharacters(in: .whitespacesAndNewlines)
        store.set((path?.isEmpty ?? true) ? nil : path, for: Self.customPathKey)
    }

    /// Snaps stored values to the offered choices.
    static func clampedMinimum(_ value: Int) -> Int {
        allowedMinimums.min { abs($0 - value) < abs($1 - value) } ?? 5
    }
}

/// What the tracker knows. Pure value; `XcodeBuildReducer` is the only way it changes.
struct XcodeBuildState: Equatable {
    struct Running: Equatable {
        var folder: String
        var since: Date
        var lastActivity: Date
    }
    struct Result: Equatable {
        var record: XcodeBuildRecord
        var folder: String
        var until: Date
    }

    var xcodeRunning = false
    var running: Running?
    var result: Result?
    var seenLogIDs: Set<String> = []
    /// Build-system writes right after a finish belong to the finished build, not a new one.
    var quietUntil: Date?
}

enum XcodeBuildEvent: Equatable {
    case xcodeLaunched
    case xcodeQuit
    /// Logs that existed before tracking started; they are never announced.
    case baseline(Set<String>)
    case activity(folder: String, at: Date)
    case manifest(folder: String, records: [XcodeBuildRecord], at: Date)
    case tick(at: Date)
}

enum XcodeBuildReducer {
    static let resultLifetime: TimeInterval = 6
    /// No build-system writes for this long: the build is over (or was cancelled).
    static let idleTimeout: TimeInterval = 20
    /// A finished log older than this when we first see it is history, not news.
    static let freshWindow: TimeInterval = 30
    static let settleWindow: TimeInterval = 3

    static func reduce(_ state: XcodeBuildState, _ event: XcodeBuildEvent) -> XcodeBuildState {
        var next = state
        switch event {
        case .xcodeLaunched:
            next.xcodeRunning = true
        case .xcodeQuit:
            next.xcodeRunning = false
            next.running = nil
            next.result = nil
            next.quietUntil = nil
        case .baseline(let ids):
            next.seenLogIDs.formUnion(ids)
        case let .activity(folder, at):
            guard state.xcodeRunning else { break }
            if let quiet = state.quietUntil, at < quiet { break }
            if var running = state.running {
                if running.folder == folder { running.lastActivity = at; next.running = running }
            } else {
                next.running = .init(folder: folder, since: at, lastActivity: at)
                next.result = nil
            }
        case let .manifest(folder, records, at):
            let unseen = records.filter { !state.seenLogIDs.contains($0.id) }
            next.seenLogIDs.formUnion(records.map(\.id))
            guard state.xcodeRunning,
                  let record = XcodeBuildManifest.newest(unseen.filter { !$0.isClean }),
                  at.timeIntervalSince(record.stopped) <= freshWindow else { break }
            if state.running?.folder == folder { next.running = nil }
            next.result = .init(record: record, folder: folder, until: at.addingTimeInterval(resultLifetime))
            next.quietUntil = at.addingTimeInterval(settleWindow)
        case .tick(let now):
            if let running = state.running, now.timeIntervalSince(running.lastActivity) > idleTimeout { next.running = nil }
            if let result = state.result, result.until <= now { next.result = nil }
        }
        return next
    }
}

enum XcodeBuildFormat {
    /// `0:42`, `12:05`, `1:02:03`.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.down)))
        let (h, m, s) = (total / 3600, (total % 3600) / 60, total % 60)
        return h > 0 ? String(format: "%d:%02d:%02d", h, m, s) : String(format: "%d:%02d", m, s)
    }
}

/// Maps tracker state to the single live activity (or none).
enum XcodeBuildActivityBuilder {
    static let activityID = "builds.xcode"
    static let priority = 22

    static func activity(for state: XcodeBuildState, settings: XcodeBuildSettings, now: Date,
                         projectName: (String) -> String = XcodeBuildPaths.projectName(fromFolder:)) -> LiveActivity? {
        let minimum = TimeInterval(settings.minimumSeconds)
        if settings.showResults, let result = state.result, result.until > now, result.record.duration >= minimum {
            return resultActivity(result)
        }
        if settings.showRunning, state.xcodeRunning, let running = state.running {
            let elapsed = now.timeIntervalSince(running.since)
            if elapsed >= minimum { return runningActivity(running, elapsed: elapsed, project: projectName(running.folder)) }
        }
        return nil
    }

    private static func runningActivity(_ running: XcodeBuildState.Running, elapsed: TimeInterval, project: String) -> LiveActivity {
        let clock = XcodeBuildFormat.clock(elapsed)
        return LiveActivity(
            id: activityID, kind: .builds, priority: priority,
            leading: .symbol("hammer.fill"), trailing: .text(clock), tint: nil,
            accessibilityLabel: L10n.tr("Xcode derliyor") + " " + project + " " + clock,
            expiresAt: nil, detailLines: [project, L10n.tr("Derleniyor")])
    }

    private static func resultActivity(_ result: XcodeBuildState.Result) -> LiveActivity {
        let record = result.record
        let clock = XcodeBuildFormat.clock(record.duration)
        let failed = record.isFailure
        var counts: [String] = []
        if record.errors > 0 { counts.append(String(format: L10n.tr("%d hata"), record.errors)) }
        if record.warnings > 0 { counts.append(String(format: L10n.tr("%d uyarı"), record.warnings)) }
        let headline = failed ? L10n.tr("Başarısız") : L10n.tr("Derlendi")
        let bottom = ([clock] + (counts.first.map { [$0] } ?? [])).joined(separator: " · ")
        var lines = [record.scheme, headline + " · " + clock]
        if !counts.isEmpty { lines.append(counts.joined(separator: ", ")) }
        return LiveActivity(
            id: activityID, kind: .builds, priority: priority,
            leading: .symbol(failed ? "xmark.octagon.fill" : "checkmark.circle.fill"),
            trailing: .twoLine(headline, bottom),
            tint: failed ? .red : .green,
            accessibilityLabel: ([headline, record.scheme, clock] + counts).joined(separator: ", "),
            expiresAt: result.until, detailLines: lines)
    }
}
