import MacMaxxingCore
import Foundation

enum QuickEntryAccess: Equatable, Sendable {
    case granted
    case needsRequest
    case denied
}

enum QuickEntryError: Error, Equatable {
    case accessDenied(QuickEntryKind)
    case containerNotFound(name: String, kind: QuickEntryKind)
    case noDefaultContainer(QuickEntryKind)
    case saveFailed(String)

    /// User-facing text (Turkish source string, localised through `L10n`).
    var message: String {
        switch self {
        case .accessDenied(.event): return L10n.tr("Takvim izni yok")
        case .accessDenied(.reminder): return L10n.tr("Anımsatıcı izni yok")
        case .containerNotFound(let name, .event): return L10n.tr("Takvim bulunamadı: \(name)")
        case .containerNotFound(let name, .reminder): return L10n.tr("Liste bulunamadı: \(name)")
        case .noDefaultContainer(.event): return L10n.tr("Varsayılan takvim yok")
        case .noDefaultContainer(.reminder): return L10n.tr("Varsayılan liste yok")
        case .saveFailed: return L10n.tr("Kaydedilemedi")
        }
    }
}

struct QuickEntrySaved: Equatable {
    var kind: QuickEntryKind
    var title: String

    var confirmation: String {
        kind == .event ? L10n.tr("Takvime eklendi") : L10n.tr("Anımsatıcı eklendi")
    }
}

/// The slice of EventKit the writer needs, so tests run against a fake.
@MainActor
protocol QuickEntryStoring: AnyObject {
    func access(for kind: QuickEntryKind) -> QuickEntryAccess
    func requestAccess(for kind: QuickEntryKind) async -> Bool
    /// Names of the writable calendars (events) or lists (reminders).
    func containerNames(for kind: QuickEntryKind) -> [String]
    /// Saves into the container with exactly this name, or into the default one when nil.
    func save(_ entry: QuickEntry, containerName: String?) throws
}

@MainActor
final class QuickEntryWriter {
    private let store: any QuickEntryStoring
    private let center: NotificationCenter

    init(store: any QuickEntryStoring, center: NotificationCenter = .default) {
        self.store = store
        self.center = center
    }

    func save(_ entry: QuickEntry) async -> Result<QuickEntrySaved, QuickEntryError> {
        switch store.access(for: entry.kind) {
        case .granted:
            break
        case .denied:
            return .failure(.accessDenied(entry.kind))
        case .needsRequest:
            guard await store.requestAccess(for: entry.kind) else { return .failure(.accessDenied(entry.kind)) }
        }

        var container: String?
        if let wanted = entry.listName {
            guard let match = Self.resolve(wanted, in: store.containerNames(for: entry.kind)) else {
                return .failure(.containerNotFound(name: wanted, kind: entry.kind))
            }
            container = match
        }
        do {
            try store.save(entry, containerName: container)
        } catch let error as QuickEntryError {
            return .failure(error)
        } catch {
            return .failure(.saveFailed(error.localizedDescription))
        }
        center.post(name: .quickEntryDidSave, object: nil)
        return .success(QuickEntrySaved(kind: entry.kind, title: entry.title))
    }

    /// Case- and diacritic-insensitive match: an exact name wins, otherwise a unique prefix.
    static func resolve(_ wanted: String, in names: [String]) -> String? {
        let target = QuickEntryText.fold(wanted)
        guard !target.isEmpty else { return nil }
        if let exact = names.first(where: { QuickEntryText.fold($0) == target }) { return exact }
        let prefixed = names.filter { QuickEntryText.fold($0).hasPrefix(target) }
        return prefixed.count == 1 ? prefixed[0] : nil
    }
}
