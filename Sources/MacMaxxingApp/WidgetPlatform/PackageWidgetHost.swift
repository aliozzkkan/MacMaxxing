import Combine
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import MacMaxxingWidgetRuntime

/// Why a placed package instance is not running. The placement and settings stay as they are; the
/// tile names the reason and, for a missing permission, offers to review it.
enum PackageUnavailableReason: Equatable {
    /// The package is not installed (anymore).
    case missing
    /// The signed revocation list blocks the installed version.
    case revoked(WidgetRevocation)
    /// Declared permission-bearing capabilities or network hosts the user has not granted.
    case needsPermission(capabilities: [String], hosts: [String])
    /// The package needs capabilities this MacMaxxing version does not provide.
    case hostUpdateRequired(Set<String>)
}

/// Everything a package tile needs to draw one placed instance.
struct PackageTileModel: Equatable {
    let title: String
    let symbol: String
    let accent: WidgetAccentRole
    let envelope: WidgetPackageEnvelope
    /// The package state with the instance settings mirrored under `"settings"`.
    let state: JSONValue
    /// `.failed` always carries user-visible (localized) text; raw runtime errors go to the log.
    let status: WidgetRuntimeStatus
    let locale: [String: String]
    /// False for a placed package that is not installed: only host choices (size, appearance) apply.
    var isInstalled = true
    /// Set when the instance does not run; `status` is then a localized `.failed` text.
    var unavailable: PackageUnavailableReason?

    /// The tile for an installed package that must not run (revoked, missing permission, host too old).
    static func unavailable(_ reason: PackageUnavailableReason, record: InstalledPackageRecord, languages: [String]) -> PackageTileModel {
        let presentation = PackageWidgetLocale.presentation(of: record.envelope, languages: languages)
        return PackageTileModel(
            title: presentation.title,
            symbol: presentation.systemImageName,
            accent: PackageWidgetAccent.role(for: presentation),
            envelope: record.envelope,
            state: .object([:]),
            status: .failed(L10n.tr("Widget kullanılamıyor")),
            locale: [:],
            unavailable: reason
        )
    }

    /// The tile for a placed package that is not installed (anymore).
    static func unavailable(_ id: WidgetPackageID) -> PackageTileModel {
        let title = L10n.tr("Paket widget'ı")
        let symbol = "puzzlepiece.extension"
        let manifest = WidgetPackageV2Manifest(
            id: id,
            version: "0.0.0",
            author: WidgetPackageAuthor(name: ""),
            presentation: WidgetPackagePresentation(
                title: title,
                summary: "",
                category: "",
                systemImageName: symbol,
                defaultSize: .twoByTwo,
                allowedSizes: WidgetCatalog.allWidgetSizes
            )
        )
        return PackageTileModel(
            title: title,
            symbol: symbol,
            accent: .white,
            envelope: WidgetPackageEnvelope(manifest: manifest, views: [:]),
            state: .object([:]),
            status: .failed(L10n.tr("Widget kullanılamıyor")),
            locale: [:],
            isInstalled: false,
            unavailable: .missing
        )
    }

    /// The settings the view and the script see: manifest defaults overlaid with stored values.
    var settings: [String: JSONValue] {
        guard case .object(let settings)? = state["settings"] else { return [:] }
        return settings
    }
}

enum PackageWidgetHostError: Error, Equatable, LocalizedError {
    case accountFetchUnsupported
    case requestNotAllowed(String)
    case invalidResponse

    var errorDescription: String? {
        switch self {
        case .accountFetchUnsupported: return "account-bound requests are not supported yet"
        case .requestNotAllowed(let reason): return reason
        case .invalidResponse: return "response is not a JSON object"
        }
    }
}

/// Runs one runtime per placed package instance and publishes what each tile draws.
///
/// Lifecycle per instance: bind in the capability registry (declared capabilities + the user's
/// grant) → start the runtime → on removal stop it and unbind (which releases every acquired
/// capability). Lifecycle steps for one instance id run strictly in order.
@MainActor
final class PackageWidgetHost: ObservableObject {
    @Published private(set) var tiles: [WidgetInstanceID: PackageTileModel] = [:]
    /// Installed package presentations, used by layout sanitizing and size selection.
    @Published private(set) var presentations: [WidgetPackageID: WidgetPackagePresentation] = [:]
    /// Called with the full `packageWidgetSettings` value after a setting changed here.
    var onSettingsChange: (([String: [String: JSONValue]]) -> Void)?
    /// The tile's "İzinleri gözden geçir" button: the app opens its consent flow for the package
    /// (`PackageConsentGate.requestForAdding`).
    var onReviewPermissions: ((WidgetPackageID) -> Void)?

    final class Instance {
        let envelope: WidgetPackageEnvelope
        let stamp: String
        var settings: [String: JSONValue]
        var locale: [String: String]
        let trust: WidgetScriptTrust
        var runtime: WidgetScriptRuntime?
        var tasks: [Task<Void, Never>] = []
        var scriptState: JSONValue = .object([:])
        var status: WidgetRuntimeStatus = .starting
        /// Capability events waiting for the script (latest payload per event, one in flight).
        var events = PackageEventQueue()

        init(envelope: WidgetPackageEnvelope, stamp: String, trust: WidgetScriptTrust, settings: [String: JSONValue], locale: [String: String]) {
            self.envelope = envelope
            self.trust = trust
            self.stamp = stamp
            self.settings = settings
            self.locale = locale
        }
    }

    let registry: WidgetCapabilityRegistry
    /// Typed handles the native official details read (host-side only, never exposed to scripts).
    let officialSources = OfficialDetailSources()
    /// Images, files and secure text package views show by handle (see `WidgetContentStore`).
    let content: WidgetContentStore
    private let permissions: WidgetPermissionStore
    private let network: any PackageWidgetNetwork
    /// Per-instance script storage; also used to move an instance's storage to another page.
    let storage: PackageWidgetStorage
    private let limits: WidgetRuntimeLimits
    private let limiter: WidgetExecutionLimiter
    /// One watchdog for every script runtime: they share the process, so growth is measured process-wide.
    private let memoryWatchdog: WidgetMemoryWatchdog
    private let log: @Sendable (String) -> Void
    /// Raw script console/error lines per package, for the developer log panel.
    private let scriptLog: @Sendable (WidgetPackageID, String) -> Void
    private let languages: () -> [String]
    let revocations: WidgetRevocationGate
    /// Consent category per registered capability that needs a grant; nil until registration finished
    /// (then no capability counts as permission-bearing, hosts still do).
    private let permissionCategories: () -> [String: WidgetPackageCapability]?
    private var cancellables: Set<AnyCancellable> = []
    private var lastPages: [DashboardPage] = []
    private var lastRecords: [InstalledPackageRecord] = []
    /// Capabilities the host cannot provide, per package stamp; filled asynchronously from the registry.
    private var unsupportedCapabilities: [String: Set<String>] = [:]
    private var supportChecks: Set<String> = []

    private var records: [WidgetPackageID: InstalledPackageRecord] = [:]
    private var storedSettings: [String: [String: JSONValue]] = [:]
    private(set) var instances: [WidgetInstanceID: Instance] = [:]
    private var lifecycle: [WidgetInstanceID: Task<Void, Never>] = [:]
    private var isPanelVisible = true
    private var visibilityStep: Task<Void, Never>?

    init(
        registry: WidgetCapabilityRegistry,
        permissions: WidgetPermissionStore,
        network: any PackageWidgetNetwork = URLSessionPackageWidgetNetwork(),
        storage: PackageWidgetStorage = PackageWidgetStorage(directory: PackageWidgetStorage.defaultDirectory),
        limits: WidgetRuntimeLimits = .default,
        limiter: WidgetExecutionLimiter = .system,
        memoryWatchdog: WidgetMemoryWatchdog = WidgetMemoryWatchdog(sampler: TaskInfoFootprintSampler()),
        languages: @escaping () -> [String] = { PackageWidgetLocale.currentLanguages },
        content: WidgetContentStore = WidgetContentStore(),
        revocations: WidgetRevocationGate = WidgetRevocationGate(),
        permissionCategories: @escaping () -> [String: WidgetPackageCapability]? = { [:] },
        log: @escaping @Sendable (String) -> Void = { _ in },
        scriptLog: @escaping @Sendable (WidgetPackageID, String) -> Void = { id, line in
            Task { @MainActor in WidgetLogStore.shared.recordScript(packageID: id, line: line) }
        }
    ) {
        self.scriptLog = scriptLog
        self.registry = registry
        self.content = content
        self.permissions = permissions
        self.network = network
        self.storage = storage
        self.limits = limits
        self.limiter = limiter
        self.memoryWatchdog = memoryWatchdog
        self.languages = languages
        self.log = log
        self.revocations = revocations
        self.permissionCategories = permissionCategories
        connectCapabilityEvents()
        revocations.changes
            .sink { [weak self] in self?.resync() }
            .store(in: &cancellables)
    }

    /// Re-evaluates every placed instance with the last synced inputs (revocation or support changed).
    func resync() {
        sync(pages: lastPages, records: lastRecords, settings: storedSettings)
    }

    func requestPermissionReview(for id: WidgetPackageID) {
        onReviewPermissions?(id)
    }

    /// Instances that currently have a runtime or a legacy data source (for tests and diagnostics).
    var activeInstances: Set<WidgetInstanceID> { Set(instances.keys) }

    /// Developer mode: swaps in a freshly installed record and re-syncs. A new `installedAt` changes
    /// the instance stamp, so placed instances restart with their stored settings.
    func reloadInstalled(_ record: InstalledPackageRecord) {
        var next = lastRecords.filter { $0.envelope.manifest.id != record.envelope.manifest.id }
        next.append(record)
        sync(pages: lastPages, records: next, settings: storedSettings)
    }

    func record(for id: WidgetPackageID) -> InstalledPackageRecord? {
        records[id]
    }

    /// Bundled packages that were placed in `previous` but are on no page in `next`, added to
    /// `removed`. They are not reinstalled at launch after the user removed them. Anything placed
    /// in `next` leaves the set again, so a re-added package keeps receiving bundled updates.
    nonisolated static func removedBundledPackages(
        previous: [DashboardPage],
        next: [DashboardPage],
        removed: Set<WidgetPackageID>,
        origin: (WidgetPackageID) -> WidgetInstallationOrigin?
    ) -> Set<WidgetPackageID> {
        let before = Set(previous.flatMap(\.visibleWidgets).compactMap(\.packageID))
        let after = Set(next.flatMap(\.visibleWidgets).compactMap(\.packageID))
        return removed.union(before.subtracting(after).filter { origin($0) == .bundled }).subtracting(after)
    }

    // MARK: Sync

    /// Starts a runtime for every placed `.package` instance and stops the ones no longer placed.
    func sync(pages: [DashboardPage], records: [InstalledPackageRecord], settings: [String: [String: JSONValue]]) {
        lastPages = pages
        lastRecords = records
        self.records = Dictionary(records.map { ($0.envelope.manifest.id, $0) }, uniquingKeysWith: { first, _ in first })
        let presentations = self.records.mapValues(\.envelope.manifest.presentation)
        if presentations != self.presentations { self.presentations = presentations }
        storedSettings = settings

        var placed: Set<WidgetInstanceID> = []
        for page in pages {
            for widget in page.visibleWidgets where widget.packageID != nil {
                placed.insert(WidgetInstanceID(pageID: page.id, widget: widget))
            }
        }

        var nextTiles = tiles.filter { placed.contains($0.key) }
        for id in instances.keys where !placed.contains(id) { stop(id) }

        let languages = languages()
        for id in placed {
            guard let packageID = id.widget.packageID, let record = self.records[packageID] else {
                if instances[id] != nil { stop(id) }
                nextTiles[id] = .unavailable(id.widget.packageID ?? WidgetPackageID(rawValue: ""))
                continue
            }
            if let reason = unavailableReason(for: record) {
                if instances[id] != nil { stop(id) }
                nextTiles[id] = .unavailable(reason, record: record, languages: languages)
                continue
            }
            let envelope = record.envelope
            let stamp = Self.stamp(for: record)
            let resolved = resolvedSettings(for: id, manifest: envelope.manifest)
            let locale = PackageWidgetLocale.select(from: envelope.locales, languages: languages)
            if let instance = instances[id], instance.stamp == stamp {
                instance.locale = locale
                if instance.settings != resolved {
                    instance.settings = resolved
                    deliverSettings(to: id, instance: instance)
                }
            } else {
                if instances[id] != nil { stop(id) }
                start(id, envelope: envelope, stamp: stamp, trust: record.isTrustedOfficial ? .official : .community, settings: resolved, locale: locale)
            }
            if let instance = instances[id] { nextTiles[id] = tile(for: instance) }
        }
        if nextTiles != tiles { tiles = nextTiles }
    }

    // MARK: Actions and settings

    /// Routes a view action. `setting:<key>` changes a setting; everything else goes to the script,
    /// which decides what it means. Nothing else is interpreted by the host.
    func send(_ action: String, payload: JSONValue, to instance: WidgetInstanceID) {
        if let key = PackageWidgetSettings.key(fromAction: action) {
            updateSetting(key, value: payload, for: instance)
            return
        }
        guard let runtime = instances[instance]?.runtime else { return }
        enqueue(instance) { await runtime.send(action: action, payload: payload) }
    }

    /// Stores one setting for the instance. Only keys the manifest declares in `defaultSettings`
    /// are accepted, so a package cannot grow the user's settings without bound.
    func updateSetting(_ key: String, value: JSONValue, for instance: WidgetInstanceID) {
        guard let packageID = instance.widget.packageID,
              let manifest = records[packageID]?.envelope.manifest else { return }
        guard let values = PackageWidgetSettings.applying(
            action: PackageWidgetSettings.actionPrefix + key,
            payload: value,
            to: storedSettings[instance.storageKey],
            manifest: manifest
        ) else {
            log("Widget \(packageID.rawValue): ignored undeclared setting \(key.prefix(64))")
            return
        }
        storedSettings[instance.storageKey] = values
        settingsChanged(for: instance)
    }

    /// "Varsayılana dön": drops the stored values so the manifest defaults apply again.
    func resetSettings(for instance: WidgetInstanceID) {
        guard storedSettings[instance.storageKey] != nil else { return }
        storedSettings[instance.storageKey] = nil
        settingsChanged(for: instance)
    }

    /// Rebinds every running instance with the current grant and starts instances that were waiting
    /// for permission. Call after grants change.
    func refreshGrants() {
        defer { resync() }
        for (id, instance) in instances {
            let manifest = instance.envelope.manifest
            let grant = permissions.grant(for: manifest.id)
            let registry = registry
            enqueue(id) { await registry.bind(id, declared: manifest.capabilities, grant: grant) }
        }
    }

    /// Moves each relocated instance's storage to its new key after the old instance has stopped
    /// (its runtime stopped and unbound), and before the new instance's script can start: the
    /// step runs first in the new instance's lifecycle.
    func relocate(_ moves: [PackageInstanceRelocation.Move]) {
        for move in moves {
            let runtime = instances[move.from]?.runtime
            stop(move.from)
            let oldSteps = lifecycle[move.from]
            let storage = storage
            let log = log
            enqueue(move.to) {
                await oldSteps?.value
                await runtime?.stop()
                do {
                    try PackageInstanceRelocation.moveStorage(from: move.from, to: move.to, storage: storage)
                } catch {
                    log("Widget \(move.to.widget.storedValue): storage could not move to the new page: \(error.localizedDescription)")
                }
            }
        }
    }

    /// Spec §5.4: capabilities run only while their widgets are visible. The app calls this when
    /// the dashboard panel shows or hides; while hidden the registry stops every capability (for
    /// example System Health sampling) and scripts keep their last state. Steps run in order.
    func setPanelVisible(_ visible: Bool) {
        guard visible != isPanelVisible else { return }
        isPanelVisible = visible
        let registry = registry
        let previous = visibilityStep
        visibilityStep = Task { @MainActor [weak self] in
            await previous?.value
            if !visible, let self {
                // Hidden: stop the scripts' own `widget.every` timers first, so a tick does not run
                // into a capability that is about to stop (and log a rejection every few seconds).
                for (id, instance) in self.instances {
                    guard let runtime = instance.runtime else { continue }
                    self.enqueue(id) { await runtime.setHidden(true) }
                }
            }
            await registry.setActive(visible)
            guard visible, let self else { return }
            // Capabilities run again: restart the timers, let every running script refresh at once and
            // re-send what failed while hidden (for example an alerts opt-in made at launch).
            for (id, instance) in self.instances {
                guard let runtime = instance.runtime else { continue }
                self.enqueue(id) {
                    await runtime.setHidden(false)
                    await runtime.notifyVisible()
                }
            }
        }
    }

    /// Waits for the last visibility change to reach the registry and the scripts (tests).
    func waitForVisibility() async {
        await visibilityStep?.value
        await waitForLifecycle()
    }

    /// Stops every instance (application shutdown).
    func stopAll() {
        for id in Array(instances.keys) { stop(id) }
        tiles = [:]
        // Storage writes are coalesced; make sure nothing waits in memory when the app quits.
        storage.flushAll()
    }

    /// Removes everything the host keeps for an uninstalled package: its instances stop, their storage
    /// files are deleted and the permission grant is revoked, so a reinstall starts clean and asks again.
    /// Call this when the package itself is removed (not when a widget leaves a page).
    func purgeData(of packageID: WidgetPackageID) {
        var purged = Set(instances.keys.filter { $0.widget.packageID == packageID })
        for page in lastPages {
            for widget in page.visibleWidgets where widget.packageID == packageID {
                purged.insert(WidgetInstanceID(pageID: page.id, widget: widget))
            }
        }
        for key in storedSettings.keys {
            guard let separator = key.firstIndex(of: "|"),
                  let pageID = UUID(uuidString: String(key[..<separator])),
                  let widget = DashboardWidgetID(storedValue: String(key[key.index(after: separator)...])),
                  widget.packageID == packageID else { continue }
            purged.insert(WidgetInstanceID(pageID: pageID, widget: widget))
        }
        for id in purged {
            let runtime = instances[id]?.runtime
            stop(id)
            let storage = storage
            // After the instance's earlier steps and its runtime stopped, so a late write cannot bring the file back.
            enqueue(id) {
                await runtime?.stop()
                try? storage.save(.null, for: id)
            }
        }
        permissions.revoke(packageID)
        refreshGrants()
    }

    /// Waits for pending bind/start/stop steps (tests and shutdown).
    func waitForLifecycle() async {
        while !lifecycle.isEmpty {
            for task in Array(lifecycle.values) { await task.value }
            await Task.yield()
        }
    }

    // MARK: Private

    private func settingsChanged(for id: WidgetInstanceID) {
        if let instance = instances[id] {
            let resolved = resolvedSettings(for: id, manifest: instance.envelope.manifest)
            if resolved != instance.settings {
                instance.settings = resolved
                deliverSettings(to: id, instance: instance)
            }
            publishTile(id)
        }
        onSettingsChange?(storedSettings)
    }

    private func deliverSettings(to id: WidgetInstanceID, instance: Instance) {
        guard let runtime = instance.runtime else { return }
        let settings = instance.settings
        // Ordered with every other step of this instance, so the last change always wins.
        enqueue(id) { await runtime.updateSettings(settings) }
    }

    private func resolvedSettings(for id: WidgetInstanceID, manifest: WidgetPackageV2Manifest) -> [String: JSONValue] {
        PackageWidgetSettings.resolved(manifest: manifest, stored: storedSettings[id.storageKey])
    }

    /// Why this installed package must not run right now (nil: it may run). Order: revocation, host
    /// support, missing permission. Nothing here touches placements or stored settings.
    private func unavailableReason(for record: InstalledPackageRecord) -> PackageUnavailableReason? {
        let manifest = record.envelope.manifest
        if let revocation = revocations.revocation(for: manifest.id, version: manifest.version) {
            return .revoked(revocation)
        }
        checkSupport(of: record)
        if let unsupported = unsupportedCapabilities[Self.stamp(for: record)], !unsupported.isEmpty {
            return .hostUpdateRequired(unsupported)
        }
        let categories = permissionCategories() ?? [:]
        let requests = permissions.newRequests(in: manifest)
        let capabilities = manifest.capabilities.map(\.name).filter { requests.capabilities.contains($0) && categories[$0] != nil }
        let hosts = manifest.allowedNetworkHosts.filter(requests.hosts.contains)
        if !capabilities.isEmpty || !hosts.isEmpty {
            return .needsPermission(capabilities: capabilities.sorted(), hosts: hosts.sorted())
        }
        return nil
    }

    /// Asks the registry (an actor) which declared capabilities it cannot provide, once per package
    /// stamp; a finding re-evaluates the placed instances.
    private func checkSupport(of record: InstalledPackageRecord) {
        let key = Self.stamp(for: record)
        let requirements = record.envelope.manifest.capabilities
        guard !requirements.isEmpty, unsupportedCapabilities[key] == nil, !supportChecks.contains(key) else { return }
        supportChecks.insert(key)
        let registry = registry
        Task { @MainActor [weak self] in
            var unsupported: Set<String> = []
            for requirement in requirements where await !registry.supports(requirement) {
                unsupported.insert(requirement.name)
            }
            guard let self else { return }
            self.supportChecks.remove(key)
            self.unsupportedCapabilities[key] = unsupported
            if !unsupported.isEmpty { self.resync() }
        }
    }

    private static func stamp(for record: InstalledPackageRecord) -> String {
        "\(record.envelope.manifest.version)|\(record.installedAt.timeIntervalSince1970)"
    }

    private func start(
        _ id: WidgetInstanceID,
        envelope: WidgetPackageEnvelope,
        stamp: String,
        trust: WidgetScriptTrust,
        settings: [String: JSONValue],
        locale: [String: String]
    ) {
        let instance = Instance(envelope: envelope, stamp: stamp, trust: trust, settings: settings, locale: locale)
        instances[id] = instance

        if envelope.script != nil {
            startScript(id, instance: instance)
        } else {
            startLegacy(id, instance: instance)
        }
    }

    private func startScript(_ id: WidgetInstanceID, instance: Instance) {
        let envelope = instance.envelope
        let packageID = envelope.manifest.id.rawValue
        let log = log
        let scriptLog = scriptLog
        let runtime = WidgetScriptRuntime(
            envelope: envelope,
            instance: id,
            settings: instance.settings,
            bridge: PackageWidgetBridge(
                instance: id,
                registry: registry,
                network: network,
                storage: storage,
                approvedHosts: Self.approvedHostsReader(for: envelope.manifest, permissions: permissions)
            ),
            trust: instance.trust,
            limits: limits,
            limiter: limiter,
            watchdog: memoryWatchdog,
            log: { line in
                log("Widget \(packageID): \(line)")
                scriptLog(envelope.manifest.id, line)
            }
        )
        instance.runtime = runtime
        instance.tasks.append(Task { @MainActor [weak self] in
            for await update in runtime.updates {
                guard let self, self.instances[id] === instance else { return }
                self.receive(update, for: id, instance: instance)
            }
        })
        let registry = registry
        let manifest = envelope.manifest
        let grant = permissions.grant(for: manifest.id)
        // An instance started while the dashboard is hidden starts with its timers paused; later
        // visibility changes are queued behind this step.
        let startHidden = !isPanelVisible
        enqueue(id) {
            await registry.bind(id, declared: manifest.capabilities, grant: grant)
            if startHidden { await runtime.setHidden(true) }
            await runtime.start()
        }
    }

    /// Scriptless (upgraded v1) envelopes: the host produces their state from `legacySource`.
    private func startLegacy(_ id: WidgetInstanceID, instance: Instance) {
        switch instance.envelope.legacySource {
        case .staticSnapshot(let snapshot)?:
            instance.scriptState = Self.jsonValue(snapshot) ?? .object([:])
            instance.status = .running
        case .httpJSON(let url)?:
            instance.status = .starting
            let manifest = instance.envelope.manifest
            let interval = UInt64(max(manifest.refreshIntervalSeconds, 15))
            let network = network
            let maximumStateBytes = limits.maximumStateBytes
            let approvedHosts = Self.approvedHostsReader(for: manifest, permissions: permissions)
            instance.tasks.append(Task { @MainActor [weak self] in
                while !Task.isCancelled {
                    let result: Result<JSONValue, any Error>
                    do {
                        result = .success(try await Self.fetchLegacyState(
                            url: url,
                            allowedHosts: approvedHosts(),
                            network: network,
                            maximumStateBytes: maximumStateBytes
                        ))
                    } catch {
                        result = .failure(error)
                    }
                    guard let self, self.instances[id] === instance, !Task.isCancelled else { return }
                    switch result {
                    case .success(let state):
                        instance.scriptState = state
                        instance.status = .running
                    case .failure(let error):
                        self.log("Widget \(manifest.id.rawValue): \(error.localizedDescription)")
                        instance.status = .failed(L10n.tr("Widget verisi alınamadı"))
                    }
                    self.publishTile(id)
                    try? await Task.sleep(nanoseconds: interval * 1_000_000_000)
                }
            })
        case .hostCapability?, .commandJSON?:
            instance.status = .failed(L10n.tr("Bu widget türü henüz desteklenmiyor"))
        case nil:
            // A v2 package without a script only shows its static recipe.
            instance.status = .running
        }
    }

    nonisolated private static func fetchLegacyState(
        url: URL,
        allowedHosts: [String],
        network: any PackageWidgetNetwork,
        maximumStateBytes: Int
    ) async throws -> JSONValue {
        try checkRequest(url, allowedHosts: allowedHosts)
        let response = try await network.fetch(WidgetFetchRequest(url: url), allowedHosts: allowedHosts)
        guard (200..<300).contains(response.status) else {
            throw PackageWidgetHostError.requestNotAllowed("HTTP \(response.status)")
        }
        let data = Data(response.body.utf8)
        guard data.count <= maximumStateBytes,
              let value = try? JSONDecoder().decode(JSONValue.self, from: data),
              case .object = value else {
            throw PackageWidgetHostError.invalidResponse
        }
        return value
    }

    /// Declared hosts the user granted (no grant → none), read live so approvals apply at once.
    nonisolated static func approvedHosts(_ manifest: WidgetPackageV2Manifest, grant: WidgetPackageGrant?) -> [String] {
        let granted = Set((grant?.networkHosts ?? []).map { $0.lowercased() })
        return manifest.allowedNetworkHosts.filter { granted.contains($0.lowercased()) }
    }

    nonisolated private static func approvedHostsReader(
        for manifest: WidgetPackageV2Manifest,
        permissions: WidgetPermissionStore
    ) -> @Sendable () -> [String] {
        { approvedHosts(manifest, grant: permissions.grant(for: manifest.id)) }
    }

    /// The same rule the runtime applies to script fetches: https, a declared host, default port.
    nonisolated static func checkRequest(_ url: URL, allowedHosts: [String]) throws {
        guard url.scheme?.lowercased() == "https" else {
            throw PackageWidgetHostError.requestNotAllowed("only https requests are allowed")
        }
        let allowed = Set(allowedHosts.map { $0.lowercased() })
        guard let host = url.host?.lowercased(), allowed.contains(host) else {
            throw PackageWidgetHostError.requestNotAllowed("host not allowed")
        }
        if let port = url.port, port != 443 {
            throw PackageWidgetHostError.requestNotAllowed("only the default https port is allowed")
        }
    }

    private func receive(_ update: WidgetRuntimeUpdate, for id: WidgetInstanceID, instance: Instance) {
        instance.scriptState = update.state
        let status: WidgetRuntimeStatus
        if case .failed(let message) = update.status {
            if instance.status != .failed(PackageWidgetStatusText.cardText(forRuntimeFailure: message)) {
                log("Widget \(instance.envelope.manifest.id.rawValue): \(message)")
            }
            status = .failed(PackageWidgetStatusText.cardText(forRuntimeFailure: message))
        } else {
            status = update.status
        }
        instance.status = status
        publishTile(id)
    }

    private func publishTile(_ id: WidgetInstanceID) {
        guard let instance = instances[id] else { return }
        let model = tile(for: instance)
        if tiles[id] != model { tiles[id] = model }
    }

    private func tile(for instance: Instance) -> PackageTileModel {
        let state = PackageWidgetSettings.mirroring(instance.settings, into: instance.scriptState)
        let presentation = PackageWidgetLocale.presentation(of: instance.envelope, languages: languages())
        return PackageTileModel(
            title: presentation.title,
            symbol: presentation.systemImageName,
            accent: PackageWidgetAccent.role(for: presentation),
            envelope: instance.envelope,
            state: state,
            status: instance.status,
            locale: instance.locale
        )
    }

    private func stop(_ id: WidgetInstanceID) {
        guard let instance = instances.removeValue(forKey: id) else { return }
        instance.tasks.forEach { $0.cancel() }
        instanceStopped(id)
        storage.flush(for: id)
        let runtime = instance.runtime
        if let runtime {
            // Stop right away (cancels timers, drops the context); unbinding waits for the start step.
            Task { await runtime.stop() }
            let registry = registry
            enqueue(id) { await registry.unbind(id) }
        }
    }

    /// Runs `operation` after every earlier step (bind, start, actions, settings, unbind) of the same instance.
    @discardableResult
    func enqueue(_ id: WidgetInstanceID, _ operation: @escaping @Sendable () async -> Void) -> Task<Void, Never> {
        let previous = lifecycle[id]
        let task = Task {
            await previous?.value
            await operation()
        }
        lifecycle[id] = task
        Task { @MainActor [weak self] in
            await task.value
            if self?.lifecycle[id] == task { self?.lifecycle[id] = nil }
        }
        return task
    }

    private static func jsonValue<T: Encodable>(_ value: T) -> JSONValue? {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        guard let data = try? encoder.encode(value) else { return nil }
        return try? JSONDecoder().decode(JSONValue.self, from: data)
    }
}
