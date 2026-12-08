import AppKit
import Foundation
import MacMaxxingCore
import MacMaxxingWidgetTooling

/// Developer mode: a local package folder is checked with the shared validation pipeline on every
/// change. A passing check installs it (`origin: .developer`) and restarts the placed instances
/// with their settings; a failing one leaves the previous version running and logs the findings.
@MainActor
final class WidgetDeveloperSession: ObservableObject {
    typealias Pipeline = @Sendable (URL) async -> WidgetCheckReport
    typealias WatcherFactory = (URL, @escaping @Sendable () -> Void) -> WidgetFolderWatcher

    @Published var lastReport: WidgetCheckReport?
    @Published var attachedFolder: URL?

    private let store: WidgetPackageStore
    private let host: PackageWidgetHost
    private let logs: WidgetLogStore
    private let pipeline: Pipeline
    private let isEnabled: @MainActor () -> Bool
    private let makeWatcher: WatcherFactory
    private var watcher: WidgetFolderWatcher?
    private var generation = 0
    /// The run in progress; a `reload()` that arrives meanwhile queues one more pass and awaits it.
    private var reloadTask: Task<Void, Never>?
    private var reloadQueued = false

    static let folderLabel = WidgetPackageID(rawValue: "developer")

    static let defaultPipeline: Pipeline = { directory in
        await WidgetValidationPipeline.run(
            directory: directory,
            options: ValidationOptions(),
            systemImageExists: { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }
        )
    }

    init(
        store: WidgetPackageStore,
        host: PackageWidgetHost,
        logs: WidgetLogStore,
        isEnabled: @escaping @MainActor () -> Bool = { WidgetMarketplacePreferences().developerModeEnabled },
        makeWatcher: @escaping WatcherFactory = { WidgetFolderWatcher(url: $0, onChange: $1) },
        pipeline: @escaping Pipeline = WidgetDeveloperSession.defaultPipeline
    ) {
        self.store = store
        self.host = host
        self.logs = logs
        self.isEnabled = isEnabled
        self.makeWatcher = makeWatcher
        self.pipeline = pipeline
    }

    var isWatching: Bool { watcher != nil }

    /// Starts watching `folder` and runs the first check/install right away.
    func attach(folder: URL) async {
        guard isEnabled() else {
            logs.append(.error, packageID: Self.folderLabel, L10n.tr("Geliştirici modu kapalı; klasör yüklenmedi."))
            return
        }
        detach()
        attachedFolder = folder
        let watcher = makeWatcher(folder) { [weak self] in
            Task { @MainActor in await self?.reload() }
        }
        self.watcher = watcher
        watcher.start()
        await reload()
    }

    func detach() {
        watcher?.stop()
        watcher = nil
        attachedFolder = nil
        generation += 1
    }

    /// Check, then install and restart. Overlapping change bursts are coalesced into one more run,
    /// and every caller returns only after the run that covers its request has finished.
    func reload() async {
        guard let folder = attachedFolder, isEnabled() else { return }
        if let running = reloadTask {
            reloadQueued = true
            await running.value
            return
        }
        let task = Task { @MainActor [weak self] in
            guard let self else { return }
            repeat {
                self.reloadQueued = false
                await self.runOnce(folder: folder, generation: self.generation)
            } while self.reloadQueued && self.attachedFolder == folder
            // Cleared here, with no suspension after the last check, so no request slips in unseen.
            self.reloadTask = nil
        }
        reloadTask = task
        await task.value
    }

    private func runOnce(folder: URL, generation startedIn: Int) async {
        let source = try? WidgetPackageDirectoryReader.read(directory: folder)
        let packageID = source?.envelope.manifest.id ?? Self.folderLabel
        let report = await pipeline(folder)
        guard startedIn == generation else { return }
        lastReport = report
        guard report.passed else {
            for finding in report.findings {
                let place = finding.path.map { " (\($0))" } ?? ""
                logs.append(.check, packageID: packageID, "\(finding.code): \(finding.message)\(place)")
            }
            return
        }
        do {
            guard let source else { throw WidgetPackageDirectoryError.missingFile("manifest.json") }
            let data = try WidgetPackageDirectoryReader.pack(source)
            let record = try await store.installEnvelope(data: data, origin: .developer, expectedSHA256: nil)
            guard startedIn == generation else { return }
            host.reloadInstalled(record)
            NotificationCenter.default.post(name: .macMaxxingWidgetPackagesDidChange, object: nil)
            logs.append(.log, packageID: packageID, L10n.tr("Yeniden yüklendi: sürüm \(record.envelope.manifest.version)"))
        } catch {
            logs.append(.error, packageID: packageID, error.localizedDescription)
        }
    }
}
