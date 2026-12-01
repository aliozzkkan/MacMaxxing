import Foundation
import MacMaxxingCore

struct WidgetLogLine: Equatable {
    enum Level: String, Equatable {
        case log, warn, error, check
    }

    let date: Date
    let packageID: WidgetPackageID
    let level: Level
    let text: String
}

/// The developer log panel's backing store: the last `capacity` lines of script console output,
/// script errors and validation findings.
@MainActor
final class WidgetLogStore: ObservableObject {
    static let capacity = 500
    static let shared = WidgetLogStore()

    @Published private(set) var all: [WidgetLogLine] = []

    func append(_ line: WidgetLogLine) {
        all.append(line)
        if all.count > Self.capacity { all.removeFirst(all.count - Self.capacity) }
    }

    func append(_ level: WidgetLogLine.Level, packageID: WidgetPackageID, _ text: String, date: Date = Date()) {
        append(WidgetLogLine(date: date, packageID: packageID, level: level, text: text))
    }

    /// A line the script runtime logged: `console.log` output, or a runtime error message
    /// (`script failed: ...`, `... rejected: ...`) which becomes an error line.
    func recordScript(packageID: WidgetPackageID, line: String) {
        append(Self.isRuntimeError(line) ? .error : .log, packageID: packageID, line)
    }

    func lines(for id: WidgetPackageID?) -> [WidgetLogLine] {
        guard let id else { return all }
        return all.filter { $0.packageID == id }
    }

    func clear() { all = [] }

    nonisolated static func isRuntimeError(_ line: String) -> Bool {
        line.contains("script failed:") || line.contains(" rejected:")
    }
}
