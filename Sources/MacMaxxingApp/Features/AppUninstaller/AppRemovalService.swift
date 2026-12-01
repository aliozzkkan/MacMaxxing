import AppKit
import Foundation
import MacMaxxingCore

/// The only way anything leaves the disk: a move to the Trash. Injected so tests use a recording fake.
protocol TrashRecycler: Sendable {
    func recycle(_ path: String) async throws
}

/// Moves one item at a time through `NSWorkspace.recycle`. An item needing admin rights simply fails
/// and is reported; the app never escalates privileges.
struct WorkspaceTrashRecycler: TrashRecycler {
    func recycle(_ path: String) async throws {
        let url = URL(fileURLWithPath: path)
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            NSWorkspace.shared.recycle([url]) { trashed, error in
                if let error {
                    continuation.resume(throwing: error)
                } else if trashed[url] == nil {
                    continuation.resume(throwing: CocoaError(.fileWriteUnknown))
                } else {
                    continuation.resume()
                }
            }
        }
    }
}

struct RemovalEntry: Equatable, Sendable {
    var path: String
    var size: Int64?
    var reason: String?
    var name: String { (path as NSString).lastPathComponent }
}

struct RemovalOutcome: Equatable, Sendable {
    var moved: [RemovalEntry] = []
    var failed: [RemovalEntry] = []
    var skipped: [RemovalEntry] = []
}

enum RemovalFailureReason {
    static func text(for error: Error) -> String {
        let ns = error as NSError
        let permission = (ns.domain == NSCocoaErrorDomain && [NSFileWriteNoPermissionError, NSFileReadNoPermissionError].contains(ns.code))
            || (ns.domain == NSPOSIXErrorDomain && [Int(EACCES), Int(EPERM)].contains(ns.code))
        if permission {
            return L10n.tr("Yönetici izni gerekiyor; MacMaxxing yetki yükseltmez. Öğeyi Finder'dan taşıyabilirsiniz.")
        }
        return ns.localizedDescription
    }
}

struct AppRemovalService: Sendable {
    let policy: AppUninstallPolicy
    let recycler: TrashRecycler
    /// Re-reads the bundle from disk; nil when it is gone or unreadable.
    var readApp: @Sendable (String) -> UninstallableApp? = { _ in nil }

    /// Moves the (optional) app and the selected leftovers. Every path is validated again right here.
    func removeApp(_ app: UninstallableApp, includeApp: Bool, items: [LeftoverItem], appSize: Int64? = nil) async -> RemovalOutcome {
        var outcome = RemovalOutcome()
        // The app must still be what the scan saw, and still removable (a freshly launched app blocks everything).
        let current = readApp(app.path)
        var appReason: UninstallProtectionReason?
        if let current, current.bundleID == app.bundleID {
            appReason = policy.protectionReason(for: current)
        } else if includeApp || current != nil {
            appReason = .changed
        }
        if let appReason {
            if includeApp { outcome.skipped.append(RemovalEntry(path: app.path, size: appSize, reason: appReason.message)) }
            for item in items { outcome.skipped.append(RemovalEntry(path: item.path, size: item.size, reason: appReason.message)) }
            return outcome
        }

        var appMoveFailed = false
        if includeApp {
            do {
                try await recycler.recycle(app.path)
                outcome.moved.append(RemovalEntry(path: app.path, size: appSize))
            } catch {
                appMoveFailed = true
                outcome.failed.append(RemovalEntry(path: app.path, size: appSize, reason: RemovalFailureReason.text(for: error)))
            }
        }
        for item in items {
            if appMoveFailed {
                outcome.skipped.append(RemovalEntry(path: item.path, size: item.size,
                                                    reason: L10n.tr("Uygulama taşınamadığı için atlandı.")))
                continue
            }
            guard policy.validatedCategory(for: item.path, app: app) == item.category else {
                outcome.skipped.append(RemovalEntry(path: item.path, size: item.size, reason: UninstallProtectionReason.changed.message))
                continue
            }
            do {
                try await recycler.recycle(item.path)
                outcome.moved.append(RemovalEntry(path: item.path, size: item.size))
            } catch {
                outcome.failed.append(RemovalEntry(path: item.path, size: item.size, reason: RemovalFailureReason.text(for: error)))
            }
        }
        return outcome
    }

    func removeCaches(_ entries: [CacheFolderEntry], scanner: CacheFolderScanner) async -> RemovalOutcome {
        var outcome = RemovalOutcome()
        let running = Set(policy.runningApps().compactMap(\.bundleID))
        for entry in entries {
            guard scanner.validate(path: entry.path) == entry.root else {
                outcome.skipped.append(RemovalEntry(path: entry.path, size: entry.size, reason: UninstallProtectionReason.changed.message))
                continue
            }
            if running.contains(entry.name) || (entry.ownerBundleID.map(running.contains) ?? false) {
                outcome.skipped.append(RemovalEntry(path: entry.path, size: entry.size, reason: UninstallProtectionReason.running.message))
                continue
            }
            do {
                try await recycler.recycle(entry.path)
                outcome.moved.append(RemovalEntry(path: entry.path, size: entry.size))
            } catch {
                outcome.failed.append(RemovalEntry(path: entry.path, size: entry.size, reason: RemovalFailureReason.text(for: error)))
            }
        }
        return outcome
    }
}

/// Plain-text result of a removal run.
struct RemovalSummary: Equatable {
    var headline: String
    var movedLines: [String]
    var problemLines: [String]
    var hint: String

    var hasProblems: Bool { !problemLines.isEmpty }

    static func make(from outcome: RemovalOutcome) -> RemovalSummary {
        let bytes = outcome.moved.reduce(Int64(0)) { $0 + ($1.size ?? 0) }
        let headline: String
        if outcome.moved.isEmpty {
            headline = L10n.tr("Hiçbir öğe taşınamadı.")
        } else if outcome.failed.isEmpty && outcome.skipped.isEmpty {
            headline = L10n.tr("\(outcome.moved.count) öğe Çöp Sepeti'ne taşındı (\(AppUninstallerFormat.size(bytes))).")
        } else {
            headline = L10n.tr("\(outcome.moved.count) öğe taşındı (\(AppUninstallerFormat.size(bytes))), \(outcome.failed.count + outcome.skipped.count) öğe taşınamadı.")
        }
        let moved = outcome.moved.map { "\($0.name) · \(AppUninstallerFormat.size($0.size))" }
        let problems = (outcome.failed + outcome.skipped).map { "\($0.name) — \($0.reason ?? "")" }
        return RemovalSummary(headline: headline, movedLines: moved, problemLines: problems,
                              hint: L10n.tr("Her şeyi Çöp Sepeti'nden geri alabilirsiniz."))
    }
}

/// Builds the text of the confirmation alert; long lists are cut so the alert stays readable.
enum RemovalConfirmationText {
    static func message(paths: [String], totalBytes: Int64, maxLines: Int = 20) -> String {
        var lines = paths.prefix(maxLines).map { "• " + ($0 as NSString).abbreviatingWithTildeInPath }
        if paths.count > maxLines { lines.append(L10n.tr("… ve \(paths.count - maxLines) öğe daha")) }
        let head = L10n.tr("\(paths.count) öğe Çöp Sepeti'ne taşınacak (toplam \(AppUninstallerFormat.size(totalBytes))). Oradan geri alabilirsiniz.")
        return head + "\n\n" + lines.joined(separator: "\n")
    }
}
