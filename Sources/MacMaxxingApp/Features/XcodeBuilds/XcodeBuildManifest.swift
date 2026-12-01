import Foundation

/// One finished entry of Xcode's `Logs/Build/LogStoreManifest.plist`.
struct XcodeBuildRecord: Equatable, Sendable, Identifiable {
    enum Status: Equatable, Sendable { case success, warnings, failed, unknown }

    var id: String
    var title: String
    var scheme: String
    var started: Date
    var stopped: Date
    var status: Status
    var errors: Int
    var warnings: Int

    var duration: TimeInterval { max(0, stopped.timeIntervalSince(started)) }
    var isFailure: Bool { status == .failed || errors > 0 }

    /// Clean actions also leave a log entry; they are not builds the user waits for.
    var isClean: Bool {
        let lower = title.lowercased()
        return lower.hasPrefix("clean") || lower.hasPrefix("cleaning")
    }
}

/// Pure reader for the manifest. Timestamps are seconds since the Cocoa reference date (2001-01-01).
/// Entries missing their id, start or stop time are skipped; missing counts read as zero.
enum XcodeBuildManifest {
    static func parse(_ data: Data) -> [XcodeBuildRecord] {
        guard let root = (try? PropertyListSerialization.propertyList(from: data, options: [], format: nil)) as? [String: Any],
              let logs = root["logs"] as? [String: Any] else { return [] }
        var records: [XcodeBuildRecord] = []
        for (key, value) in logs {
            guard let entry = value as? [String: Any],
                  let start = number(entry["timeStartedRecording"]),
                  let stop = number(entry["timeStoppedRecording"]), stop >= start else { continue }
            let id = (entry["uniqueIdentifier"] as? String) ?? key
            let title = (entry["title"] as? String) ?? ""
            let observable = entry["primaryObservable"] as? [String: Any] ?? [:]
            let errors = Int(number(observable["totalNumberOfErrors"]) ?? 0)
            let warnings = Int(number(observable["totalNumberOfWarnings"]) ?? 0)
            let scheme = (entry["schemeIdentifier-schemeName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? (entry["schemeIdentifier-containerName"] as? String).flatMap { $0.isEmpty ? nil : $0 }
                ?? title
            records.append(XcodeBuildRecord(
                id: id, title: title, scheme: scheme,
                started: Date(timeIntervalSinceReferenceDate: start),
                stopped: Date(timeIntervalSinceReferenceDate: stop),
                status: status(observable["highLevelStatus"] as? String, errors: errors, warnings: warnings),
                errors: errors, warnings: warnings))
        }
        return records.sorted { $0.stopped == $1.stopped ? $0.id < $1.id : $0.stopped < $1.stopped }
    }

    /// The most recently finished entry.
    static func newest(_ records: [XcodeBuildRecord]) -> XcodeBuildRecord? {
        records.max { $0.stopped == $1.stopped ? $0.id < $1.id : $0.stopped < $1.stopped }
    }

    private static func status(_ code: String?, errors: Int, warnings: Int) -> XcodeBuildRecord.Status {
        switch code {
        case "S": return .success
        case "W": return .warnings
        case "E": return .failed
        default:
            if errors > 0 { return .failed }
            if warnings > 0 { return .warnings }
            return code == nil ? .unknown : .success
        }
    }

    private static func number(_ value: Any?) -> Double? {
        (value as? NSNumber)?.doubleValue
    }
}

/// Locations and names derived from the DerivedData layout.
enum XcodeBuildPaths {
    static func defaultRoot(home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        home.appendingPathComponent("Library/Developer/Xcode/DerivedData", isDirectory: true)
    }

    /// The user's custom path wins, then Xcode's own `IDECustomDerivedDataLocation`, then the default.
    static func root(custom: String?, xcodeDefault: String?,
                     home: URL = FileManager.default.homeDirectoryForCurrentUser) -> URL {
        for candidate in [custom, xcodeDefault] {
            guard let raw = candidate?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { continue }
            let expanded = (raw as NSString).expandingTildeInPath
            if expanded.hasPrefix("/") { return URL(fileURLWithPath: expanded, isDirectory: true) }
        }
        return defaultRoot(home: home)
    }

    /// `MacMaxxing-hkrdudmtbbmjpabzuzafldcpxyxn` becomes `MacMaxxing`.
    static func projectName(fromFolder folder: String) -> String {
        guard let range = folder.range(of: "-[a-z]{28}$", options: .regularExpression) else { return folder }
        return String(folder[..<range.lowerBound])
    }

    enum Change: Equatable, Sendable {
        /// The build system touched its working files: something is building.
        case activity(folder: String)
        /// The log manifest changed: something finished.
        case manifest(folder: String)
    }

    /// Classifies a changed path relative to the DerivedData root; everything else is noise.
    static func classify(path: String, root: String) -> Change? {
        let prefix = root.hasSuffix("/") ? root : root + "/"
        guard path.hasPrefix(prefix) else { return nil }
        let parts = path.dropFirst(prefix.count).split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        guard parts.count >= 4 else { return nil }
        let folder = parts[0]
        if parts[1] == "Logs", parts[2] == "Build", parts[3] == "LogStoreManifest.plist" {
            return .manifest(folder: folder)
        }
        if parts.count >= 4, parts[1] == "Build", parts[2] == "Intermediates.noindex", parts[3] == "XCBuildData" {
            return .activity(folder: folder)
        }
        return nil
    }
}
