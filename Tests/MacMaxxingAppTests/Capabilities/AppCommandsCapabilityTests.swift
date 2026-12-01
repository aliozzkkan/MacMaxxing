import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import MacMaxxingWidgetRuntime
import XCTest

private final class RecordingCommands: AppCommandHandling, @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [String] = []
    var recorded: [String] { lock.withLock { calls } }
    private func record(_ name: String) { lock.withLock { calls.append(name) } }

    @MainActor func refresh() { record("refresh") }
    @MainActor func openPermissions() { record("openPermissions") }
    @MainActor func openWidgetLibrary() { record("openWidgetLibrary") }
    @MainActor func openSettings() { record("openSettings") }
    @MainActor func quit() { record("quit") }
}

final class AppCommandsCapabilityTests: LocalizedTestCase {
    private static let packageID = WidgetPackageID(rawValue: "app.macmaxxing.quit")

    private func instance(_ number: UInt8) -> WidgetInstanceID {
        WidgetInstanceID(pageID: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(number)")!, widget: .package(Self.packageID))
    }

    private func grant() -> WidgetPackageGrant {
        WidgetPackageGrant(
            packageID: Self.packageID, version: "2.0.0", capabilities: [AppCommandsCapability.name],
            networkHosts: [], grantedAt: Date(timeIntervalSince1970: 0)
        )
    }

    func testQuitFromTimerIsRejected() async throws {
        let commands = RecordingCommands()
        let registry = WidgetCapabilityRegistry()
        await registry.register(AppCommandsCapability(handler: commands, notifyInstances: {}))
        let id = instance(1)
        await registry.bind(id, declared: [WidgetCapabilityRequirement(name: AppCommandsCapability.name, version: 1)], grant: grant())
        try await registry.acquire(AppCommandsCapability.name, for: id)

        do {
            _ = try await registry.invoke(AppCommandsCapability.name, method: "quit", arguments: .null, from: id, userInitiated: false)
            XCTFail("a background call must not quit the app")
        } catch let error as WidgetCapabilityError {
            XCTAssertEqual(error, .requiresUserAction)
        }
        XCTAssertEqual(commands.recorded, [])

        _ = try await registry.invoke(AppCommandsCapability.name, method: "quit", arguments: .null, from: id, userInitiated: true)
        XCTAssertEqual(commands.recorded, ["quit"])
        // The window-opening commands need a user action too; `refresh` stays available to timers.
        for method in ["openSettings", "openWidgetLibrary", "openPermissions"] {
            do {
                _ = try await registry.invoke(AppCommandsCapability.name, method: method, arguments: .null, from: id)
                XCTFail("a background \(method) must be rejected")
            } catch let error as WidgetCapabilityError {
                XCTAssertEqual(error, .requiresUserAction)
            }
        }
        _ = try await registry.invoke(AppCommandsCapability.name, method: "openSettings", arguments: .null, from: id, userInitiated: true)
        _ = try await registry.invoke(AppCommandsCapability.name, method: "refresh", arguments: .null, from: id)
        XCTAssertEqual(commands.recorded, ["quit", "openSettings", "refresh"])
    }

    func testRefreshNotifiesEveryInstance() async throws {
        let commands = RecordingCommands()
        let notified = NotifyCounter()
        let capability = AppCommandsCapability(handler: commands, notifyInstances: { notified.increment() })

        _ = try await capability.invoke(method: "refresh", arguments: .null)

        XCTAssertEqual(commands.recorded, ["refresh"], "the host refreshes its own sources first")
        XCTAssertEqual(notified.count, 1, "then every running instance is told once")
    }

    func testEveryCommandReachesTheHostAndUnknownMethodsAreRejected() async throws {
        let commands = RecordingCommands()
        let capability = AppCommandsCapability(handler: commands, notifyInstances: {})
        for method in ["openPermissions", "openWidgetLibrary", "openSettings"] {
            _ = try await capability.invoke(method: method, arguments: .null)
        }
        XCTAssertEqual(commands.recorded, ["openPermissions", "openWidgetLibrary", "openSettings"])
        do {
            _ = try await capability.invoke(method: "format", arguments: .null)
            XCTFail("unknown method")
        } catch let error as WidgetCapabilityError {
            XCTAssertEqual(error, .unknownMethod("format"))
        }
        XCTAssertEqual(AppCommandsCapability.permission, .appControl)
        XCTAssertEqual(AppCommandsCapability.userActionMethods, ["quit", "openSettings", "openWidgetLibrary", "openPermissions"])
    }

    func testCommandTilesMigrateToPackagesInPlace() throws {
        try Family1MigrationSupport.assertMigratesInPlace([
            .init(legacy: "refreshCommand", package: "app.macmaxxing.refresh", bundled: false, size: .oneByOne),
            .init(legacy: "permissionsCommand", package: "app.macmaxxing.permissions", bundled: false, size: .twoByOne),
            .init(legacy: "widgetLibraryCommand", package: "app.macmaxxing.widget-library", bundled: false, size: .oneByOne),
            .init(legacy: "settingsCommand", package: "app.macmaxxing.settings", bundled: false, size: .threeByTwo),
            .init(legacy: "quitCommand", package: "app.macmaxxing.quit", bundled: false, size: .oneByOne)
        ])
        for raw in ["refreshCommand", "permissionsCommand", "widgetLibraryCommand", "settingsCommand", "quitCommand"] {
            let entry = try XCTUnwrap(PackageMigrationTable.entry(forLegacy: raw))
            XCTAssertTrue(entry.settings.isEmpty, "\(raw) has no setting mappings")
            XCTAssertNil(entry.capabilityConfig, raw)
        }
    }

    func testCommandPackagesDeclareTheCapabilityAndAllSizes() throws {
        for id in ["refresh", "permissions", "widget-library", "settings", "quit"] {
            let envelope = try PackageTestSupport.envelope("app.macmaxxing.\(id)")
            XCTAssertEqual(envelope.manifest.capabilities.map(\.name), [AppCommandsCapability.name], id)
            XCTAssertEqual(envelope.manifest.presentation.defaultSize, .oneByOne, id)
            XCTAssertEqual(Set(envelope.manifest.presentation.allowedSizes), Set(WidgetCatalog.allWidgetSizes), id)
            XCTAssertNil(envelope.views["detail"], "\(id): commands have no detail recipe")
        }
        let quit = try PackageTestSupport.envelope("app.macmaxxing.quit")
        XCTAssertEqual(quit.manifest.presentation.accentHex, "FF453A")
    }
}

private final class NotifyCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    var count: Int { lock.withLock { value } }
    func increment() { lock.withLock { value += 1 } }
}
