import Foundation
import MacMaxxingCore

/// A package instance is keyed by page (`WidgetInstanceID`), but a tile moved to another page is
/// still the same widget for the user: its settings and `storage` move to the new key (they are
/// not copied, so no orphan stays behind). Built-in widgets keep global settings and are not
/// affected.
enum PackageInstanceRelocation {
    struct Move: Equatable {
        let from: WidgetInstanceID
        let to: WidgetInstanceID
    }

    /// Moves `from`'s settings and storage to `to`. Storage is written to the new key before the
    /// old file is removed, so a failure never loses it. The old instance must not run any more
    /// (`PackageWidgetHost.relocate` stops it first).
    static func relocate(
        from: WidgetInstanceID,
        to: WidgetInstanceID,
        settings: inout [String: [String: JSONValue]],
        storage: PackageWidgetStorage
    ) throws {
        guard from != to else { return }
        try moveStorage(from: from, to: to, storage: storage)
        moveSettings(from: from, to: to, settings: &settings)
    }

    static func moveSettings(from: WidgetInstanceID, to: WidgetInstanceID, settings: inout [String: [String: JSONValue]]) {
        guard from != to else { return }
        settings[to.storageKey] = settings.removeValue(forKey: from.storageKey)
    }

    /// `to` ends up with exactly `from`'s storage: a stale file at `to` is removed when `from`
    /// has none, so an old leftover never resurfaces.
    static func moveStorage(from: WidgetInstanceID, to: WidgetInstanceID, storage: PackageWidgetStorage) throws {
        guard from != to else { return }
        let stored = storage.load(for: from)
        try storage.save(stored, for: to)
        if stored != .null { try storage.save(.null, for: from) }
    }

    /// Package instances newly placed in `next` without settings of their own, paired with the
    /// instance of the same package they replace: one that left its page in this change, or one
    /// whose page no longer shows it but whose settings are still stored (removed earlier, or its
    /// page was deleted).
    static func moves(
        previous: [DashboardPage],
        next: [DashboardPage],
        settings: [String: [String: JSONValue]]
    ) -> [Move] {
        func instances(_ pages: [DashboardPage]) -> [WidgetInstanceID] {
            pages.flatMap { page in
                page.visibleWidgets.filter { $0.packageID != nil }.map { WidgetInstanceID(pageID: page.id, widget: $0) }
            }
        }
        let before = instances(previous)
        let after = instances(next)
        let placedBefore = Set(before), placedAfter = Set(after)

        var candidates: [DashboardWidgetID: [WidgetInstanceID]] = [:]
        for instance in before where !placedAfter.contains(instance) {
            candidates[instance.widget, default: []].append(instance)
        }
        for key in settings.keys.sorted() {
            guard let instance = instance(fromStorageKey: key), instance.widget.packageID != nil,
                  !placedAfter.contains(instance), candidates[instance.widget]?.contains(instance) != true else { continue }
            candidates[instance.widget, default: []].append(instance)
        }

        var result: [Move] = []
        for instance in after where !placedBefore.contains(instance) && settings[instance.storageKey] == nil {
            guard var available = candidates[instance.widget], !available.isEmpty else { continue }
            result.append(Move(from: available.removeFirst(), to: instance))
            candidates[instance.widget] = available
        }
        return result
    }

    /// Applies `moves(previous:next:settings:)` to `next`'s package settings. The returned moves'
    /// storage is moved by `PackageWidgetHost.relocate(_:)` once each old instance has stopped.
    static func relocatingMovedSettings(previous: AppSettings, next: AppSettings) -> (settings: AppSettings, moves: [Move]) {
        var settings = next.packageWidgetSettings
        let moves = moves(previous: previous.dashboardPages, next: next.dashboardPages, settings: settings)
        guard !moves.isEmpty else { return (next, []) }
        for move in moves { moveSettings(from: move.from, to: move.to, settings: &settings) }
        let relocated = settings == next.packageWidgetSettings ? next : next.replacingPackageState(packageWidgetSettings: settings)
        return (relocated, moves)
    }

    private static func instance(fromStorageKey key: String) -> WidgetInstanceID? {
        guard let separator = key.firstIndex(of: "|"),
              let pageID = UUID(uuidString: String(key[..<separator])),
              let widget = DashboardWidgetID(storedValue: String(key[key.index(after: separator)...])) else { return nil }
        return WidgetInstanceID(pageID: pageID, widget: widget)
    }
}
