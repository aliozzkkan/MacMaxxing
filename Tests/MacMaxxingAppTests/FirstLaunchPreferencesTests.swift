import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class FirstLaunchPreferencesTests: XCTestCase {
    private static func id(_ name: String) -> DashboardWidgetID {
        .package(WidgetPackageID(rawValue: "app.macmaxxing.\(name)"))
    }

    /// Page 1 in order: the owner's bundled widgets, packed left to right at 2x2.
    private static let pageOneWidgets: [DashboardWidgetID] = [
        id("current-power"), id("keep-awake"), id("clipboard-history"), id("screenshot-shelf")
    ]
    private static let bundledIDs: Set<DashboardWidgetID> = Set([
        "clipboard-history", "current-power", "file-shelf", "keep-awake", "media", "screenshot-shelf", "system-health"
    ].map(id))

    /// The settings a brand-new user gets, loaded through the real store.
    @MainActor
    private static func freshSettings() -> AppSettings {
        let domain = "FirstLaunchTests.\(UUID().uuidString)"
        let defaults = InMemoryTestDefaults(suiteName: domain)!
        defer { defaults.removePersistentDomain(forName: domain) }
        FirstLaunchPreferences.applyIfNeeded(to: defaults, domain: domain)
        return SettingsStore(defaults: defaults).load()
    }

    func testFirstLaunchLayoutUsesOnlyBundledPackages() async {
        await MainActor.run {
            let settings = Self.freshSettings()
            XCTAssertEqual(settings.dashboardPages.count, 2)
            let everyWidget = settings.dashboardPages.flatMap(\.visibleWidgets)
            XCTAssertTrue(Set(everyWidget).isSubset(of: Self.bundledIDs), "a fresh install never shows a catalog package")
            XCTAssertEqual(Set(everyWidget).count, everyWidget.count, "each widget once")
            XCTAssertTrue(everyWidget.allSatisfy { $0.packageID?.isOfficial == true }, "no built-in widget")
            XCTAssertEqual(settings.dashboardPages[0].visibleWidgets, Self.pageOneWidgets)
            XCTAssertEqual(settings.dashboardPages[1].visibleWidgets, [Self.id("system-health")])
        }
    }

    func testFirstLaunchPacksPageOneLeftToRight() async {
        await MainActor.run {
            let settings = Self.freshSettings()
            let first = settings.dashboardPages[0]
            let second = settings.dashboardPages[1]
            for (index, widget) in Self.pageOneWidgets.enumerated() {
                XCTAssertEqual(first.widgetPlacements[widget], AppWidgetPlacement(column: index * 2, row: 0), widget.storedValue)
                XCTAssertEqual(first.widgetSizes[widget], .twoByTwo, widget.storedValue)
            }
            XCTAssertEqual(second.widgetPlacements[Self.id("system-health")], AppWidgetPlacement(column: 0, row: 0))
            XCTAssertEqual(second.widgetSizes[Self.id("system-health")], .fourByThree)
            XCTAssertEqual(first.canvasSize.rawValue, "16x2")
            XCTAssertEqual(second.canvasSize.rawValue, "16x3")
        }
    }

    func testFirstLaunchLayoutFitsEveryPage() async {
        await MainActor.run {
            let settings = Self.freshSettings()
            for page in settings.dashboardPages {
                var occupied = Set<WidgetGridCell>()
                for widget in page.visibleWidgets {
                    guard let placement = page.widgetPlacements[widget], let size = page.widgetSizes[widget] else {
                        XCTFail("\(widget.storedValue) has no cell on \(page.name)")
                        continue
                    }
                    XCTAssertTrue(AppWidgetSize.allCases.contains(size), widget.storedValue)
                    let cells = WidgetGridLayout.cells(placement: placement, span: WidgetGridLayout.span(for: size))
                    XCTAssertTrue(
                        WidgetGridLayout.isValid(placement, span: WidgetGridLayout.span(for: size), occupied: occupied, canvasSize: page.canvasSize),
                        "\(widget.storedValue) overlaps another widget or leaves \(page.name)"
                    )
                    occupied.formUnion(cells)
                }
            }
        }
    }

    func testFreshInstallLoadsCapturedLayoutAndSurvivesRelaunch() async {
        await MainActor.run {
            let domain = "FirstLaunchTests.\(UUID().uuidString)"
            let defaults = InMemoryTestDefaults(suiteName: domain)!
            defer { defaults.removePersistentDomain(forName: domain) }
            FirstLaunchPreferences.applyIfNeeded(to: defaults, domain: domain)
            let store = SettingsStore(defaults: defaults)
            let settings = store.load()
            XCTAssertTrue(settings.keepsMediaPlayerVisible)
            XCTAssertEqual(settings.theme, .system)
            XCTAssertEqual(settings.dashboardOpacity, 0)
            XCTAssertEqual(settings.dashboardOffsetY, 2)
            XCTAssertEqual(settings.dashboardPages.count, 2)
            XCTAssertEqual(settings.visibleWidgets, Self.pageOneWidgets)
            XCTAssertEqual(settings.canvasSize.rawValue, "16x2")
            XCTAssertTrue(settings.dashboardAppearance.liquidGlass.isEnabled, "Liquid Glass is the default look")
            XCTAssertFalse(settings.dashboardAppearance.notchExtras.lockScreenPlayerEnabled, "private-API lock screen stays opt-in")
            XCTAssertTrue(settings.screenshotShelfEnabled)
            XCTAssertTrue(settings.screenshotShelfReplacesSystemThumbnail)
            XCTAssertNil(defaults.object(forKey: "hasCompletedOnboarding"))
            for key in ["camera.selectedVideoDeviceID", "camera.selectedAudioDeviceID", "teleprompter.script",
                        "teleprompter.pages", "fileShelfItems", "widgetPackageGrants", "removedBundledPackages",
                        "screenshotFolderAccessBookmarks", "capability.system.awake.config", "widgetDeveloperMode"] {
                XCTAssertNil(defaults.object(forKey: key), "\(key) is personal data or a grant, never part of the profile")
            }
            XCTAssertEqual(defaults.string(forKey: "appLanguage"), "system")
            store.save(settings)
            FirstLaunchPreferences.applyIfNeeded(to: defaults, domain: domain)
            XCTAssertEqual(store.load(), settings)
            defaults.set(false, forKey: "keepsMediaPlayerVisible")
            FirstLaunchPreferences.applyIfNeeded(to: defaults, domain: domain)
            XCTAssertFalse(store.load().keepsMediaPlayerVisible)
        }
    }

    func testFirstLaunchRegistersLoginEvenWhenPreferenceIsAlreadyTrue() async {
        let finished = expectation(description: "login registration confirmed")
        let service = await MainActor.run {
            let service = LaunchAtLoginService(initialValue: true, read: { true }, write: { enabled in
                XCTAssertTrue(enabled)
                XCTAssertFalse(Thread.isMainThread)
            })
            service.onStatusChanged = { enabled in
                XCTAssertTrue(enabled)
                finished.fulfill()
            }
            service.setEnabled(true, force: true)
            return service
        }
        await fulfillment(of: [finished], timeout: 2)
        _ = service
    }

    func testExistingInstallIsNeverOverwrittenOrFilledWithProfile() async {
        await MainActor.run {
            for key in ["keepsMediaPlayerVisible", "hasCompletedOnboarding", "widget.preference.calendar.size"] {
                let domain = "FirstLaunchTests.\(UUID().uuidString)"
                let defaults = InMemoryTestDefaults(suiteName: domain)!
                defer { defaults.removePersistentDomain(forName: domain) }
                defaults.set(false, forKey: key)
                FirstLaunchPreferences.applyIfNeeded(to: defaults, domain: domain)
                XCTAssertNil(defaults.object(forKey: "dashboardPages"))
                XCTAssertNil(defaults.object(forKey: "firstLaunchProfileVersion"))
                XCTAssertEqual(defaults.object(forKey: key) as? Bool, false)
            }
        }
    }
}
