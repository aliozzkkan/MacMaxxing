import Foundation
import MacMaxxingCore

/// Wraps the catalog client for the scheduler: after every revocation refresh the client's last good list is
/// handed to `apply` (the revocation gate). A failed refresh keeps the previous list, so `apply` only ever
/// receives a real list, never nil. `syncRevocations()` also seeds the gate from the cache at launch.
struct WidgetCatalogRevocationFeed: WidgetCatalogRefreshing {
    let client: WidgetCatalogClient
    let apply: @Sendable (WidgetRevocationList) async -> Void

    func refreshIndex() async -> CatalogRefreshResult {
        await client.refreshIndex()
    }

    func refreshRevocations() async -> CatalogRefreshResult {
        let result = await client.refreshRevocations()
        await syncRevocations()
        return result
    }

    func syncRevocations() async {
        guard let list = await client.currentRevocations() else { return }
        await apply(list)
    }
}
