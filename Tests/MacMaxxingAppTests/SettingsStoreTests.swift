import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

final class SettingsStoreTests: LocalizedTestCase {
    func testRemovedBundledPackagesRoundTrip() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                XCTAssertTrue(store.load().removedBundledPackages.isEmpty)
                let removed: Set<WidgetPackageID> = [WidgetPackageID(rawValue: "app.macmaxxing.system-health")]
                store.save(AppSettings.sanitized(
                    refreshIntervalSeconds: 10,
                    showsTopBarHandle: true,
                    theme: .dark,
                    removedBundledPackages: removed
                ))
                XCTAssertEqual(defaults.stringArray(forKey: "removedBundledPackages"), ["app.macmaxxing.system-health"])
                XCTAssertEqual(SettingsStore(defaults: defaults).load().removedBundledPackages, removed)
            }
        }
    }

    func testOneUnreadablePackageSettingsEntryKeepsTheOthersAndBacksUpTheBlob() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let raw = Data(#"{"good":{"rows":3},"bad":"oops"}"#.utf8)
                defaults.set(raw, forKey: "packageWidgetSettings")
                let loaded = SettingsStore(defaults: defaults).load()
                XCTAssertEqual(loaded.packageWidgetSettings["good"]?["rows"], .number(3))
                XCTAssertNil(loaded.packageWidgetSettings["bad"])
                XCTAssertEqual(defaults.data(forKey: "packageWidgetSettingsCorrupt"), raw)
            }
        }
    }

    func testUnreadablePackagePreferencesBlobIsKeptUnderBackupKey() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let raw = Data("not json".utf8)
                defaults.set(raw, forKey: "packageWidgetPreferences")
                XCTAssertTrue(SettingsStore(defaults: defaults).load().widgetPreferences.isEmpty)
                XCTAssertEqual(defaults.data(forKey: "packageWidgetPreferencesCorrupt"), raw)
            }
        }
    }

    func testLiquidGlassAppearanceRoundTrip() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let glass = LiquidGlassAppearance(
                    isEnabled: true,
                    material: .clear,
                    usesMorphTransition: false,
                    usesMinimalCards: false,
                    usesMediaArtworkTint: false,
                    usesSolidInLowPowerMode: false,
                    usesIslandLayout: false
                )
                XCTAssertEqual(SettingsStore(defaults: defaults).load().dashboardAppearance.liquidGlass, .default)
                let base = DashboardAppearance.default
                SettingsStore(defaults: defaults).save(AppSettings.sanitized(
                    refreshIntervalSeconds: 10,
                    showsTopBarHandle: true,
                    theme: .dark,
                    dashboardAppearance: DashboardAppearance(
                        backgroundColor: base.backgroundColor,
                        widgetColor: base.widgetColor,
                        buttonColor: base.buttonColor,
                        borderColor: base.borderColor,
                        usesDarkOverlay: base.usesDarkOverlay,
                        notchConnectorStyle: base.notchConnectorStyle,
                        notchConnectorWidthPercentage: base.notchConnectorWidthPercentage,
                        liquidGlass: glass
                    )
                ))
                XCTAssertEqual(SettingsStore(defaults: defaults).load().dashboardAppearance.liquidGlass, glass)
            }
        }
    }

    func testNotchExtrasPreferencesRoundTrip() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                XCTAssertEqual(SettingsStore(defaults: defaults).load().dashboardAppearance.notchExtras, .default)
                let extras = NotchExtrasPreferences(
                    liveActivitiesEnabled: true,
                    enabledLiveActivities: [.media, .timers],
                    systemHUDEnabled: true,
                    floatingPlayerEnabled: true,
                    lockScreenPlayerEnabled: true,
                    audioReactiveWaveform: true
                )
                let base = DashboardAppearance.default
                SettingsStore(defaults: defaults).save(AppSettings.sanitized(
                    refreshIntervalSeconds: 10,
                    showsTopBarHandle: true,
                    theme: .dark,
                    dashboardAppearance: DashboardAppearance(
                        backgroundColor: base.backgroundColor,
                        widgetColor: base.widgetColor,
                        buttonColor: base.buttonColor,
                        borderColor: base.borderColor,
                        usesDarkOverlay: base.usesDarkOverlay,
                        notchExtras: extras
                    )
                ))
                XCTAssertEqual(SettingsStore(defaults: defaults).load().dashboardAppearance.notchExtras, extras)
            }
        }
    }

    func testLegacyDefaultDashboardBackgroundMigratesToPureBlack() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                defaults.set("090A0A", forKey: "dashboardBackgroundColor")

                let loaded = SettingsStore(defaults: defaults).load()

                XCTAssertEqual(loaded.dashboardAppearance.backgroundColor.rawValue, "000000")
                XCTAssertEqual(defaults.string(forKey: "dashboardBackgroundColor"), "000000")
            }
        }
    }

    func testCustomDashboardBackgroundIsNotChangedByBlackMigration() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                defaults.set("112233", forKey: "dashboardBackgroundColor")

                let loaded = SettingsStore(defaults: defaults).load()

                XCTAssertEqual(loaded.dashboardAppearance.backgroundColor.rawValue, "112233")
            }
        }
    }

    func testLegacyDefaultWidgetColorMigratesToUnifiedPowerSurface() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                defaults.set("1E2021", forKey: "dashboardWidgetColor")

                let loaded = SettingsStore(defaults: defaults).load()

                XCTAssertEqual(loaded.dashboardAppearance.widgetColor.rawValue, "1F2623")
                XCTAssertEqual(defaults.string(forKey: "dashboardWidgetColor"), "1F2623")
            }
        }
    }

    func testCustomWidgetColorIsNotChangedByUnifiedSurfaceMigration() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                defaults.set("223344", forKey: "dashboardWidgetColor")

                let loaded = SettingsStore(defaults: defaults).load()

                XCTAssertEqual(loaded.dashboardAppearance.widgetColor.rawValue, "223344")
            }
        }
    }

    func testSaveAndLoadRoundTripsApplicationSettings() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                let expected = AppSettings.sanitized(
                    refreshIntervalSeconds: 30,
                    showsTopBarHandle: false,
                    keepsMediaPlayerVisible: true,
                    topCapsuleOffsetX: -84,
                    topCapsuleOffsetY: 26,
                    topCapsuleSizePercentage: 135,
                    topCapsuleWidthAdjustment: 247,
                    mediaPlayerOpacity: 0.65,
                    theme: .light,
                    dashboardOpacity: 0.42,
                    detailPanelOpacity: 0.64,
                    dashboardOffsetX: -135,
                    dashboardOffsetY: 85,
                    dashboardOpeningAnimation: .cinematicZoom,
                    dashboardAppearance: DashboardAppearance(
                        backgroundColor: AppColorValue(rawValue: "112233")!,
                        widgetColor: AppColorValue(rawValue: "223344")!,
                        buttonColor: AppColorValue(rawValue: "334455")!,
                        borderColor: AppColorValue(rawValue: "445566")!,
                        usesDarkOverlay: false,
                        notchConnectorStyle: .island,
                        notchConnectorWidthPercentage: 135
                    ),
                    notchHiderEnabled: false,
                    launchAtLogin: true,
                    visibleWidgets: [.legacy("calendar"), .legacy("clipboardHistory")],
                    widgetSizes: [
                        .legacy("calendar"): .twoByOne,
                        .legacy("clipboardHistory"): .threeByOne
                    ],
                    widgetPlacements: [
                        .legacy("calendar"): AppWidgetPlacement(column: 0, row: 0),
                        .legacy("clipboardHistory"): AppWidgetPlacement(column: 2, row: 0)
                    ],
                    widgetPreferences: [
                        .legacy("systemHealth"): WidgetPreferences(
                            refreshIntervalSeconds: 5,
                            maximumRows: 7,
                            density: .detailed,
                            booleanOptions: ["showGPU": false]
                        ),
                        .legacy("clipboardHistory"): WidgetPreferences(
                            maximumRows: 40,
                            booleanOptions: ["ignoreConcealed": true]
                        )
                    ],
                    canvasSize: WidgetCanvasSize(columns: 8, rows: 4),
                    capsuleMetric: .incomingPower,
                    widgetHoverEffect: .accent,
                    hoverOpenDelayMilliseconds: 300,
                    hoverCloseDelayMilliseconds: 500,
                    browserMediaControlsEnabled: false,
                    screenshotShelfEnabled: true,
                    screenshotShelfReplacesSystemThumbnail: true
                )

                store.save(expected)

                XCTAssertEqual(store.load(), expected)
            }
        }
    }

    func testScreenshotShelfDefaultsOffAndPersistsWhenEnabled() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                XCTAssertFalse(store.load().screenshotShelfEnabled)
                XCTAssertFalse(store.load().screenshotShelfReplacesSystemThumbnail)

                let enabled = AppSettings.sanitized(
                    refreshIntervalSeconds: 10,
                    showsTopBarHandle: true,
                    theme: .dark,
                    screenshotShelfEnabled: true,
                    screenshotShelfReplacesSystemThumbnail: true
                )
                store.save(enabled)

                XCTAssertTrue(store.load().screenshotShelfEnabled)
                XCTAssertTrue(store.load().screenshotShelfReplacesSystemThumbnail)
            }
        }
    }

    func testPersistentMediaPlayerDefaultsOn() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let loaded = SettingsStore(defaults: defaults).load()
                XCTAssertTrue(loaded.keepsMediaPlayerVisible)
                XCTAssertEqual(loaded.mediaPlayerOpacity, 1)
            }
        }
    }

    func testLegacyPanelDefaultsMigrateToNewStandards() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                defaults.set(0, forKey: "dashboardOffsetY")
                defaults.set(0.82, forKey: "detailPanelOpacity")

                let loaded = SettingsStore(defaults: defaults).load()

                XCTAssertEqual(loaded.dashboardOffsetY, 2)
                XCTAssertEqual(loaded.detailPanelOpacity, 1)
            }
        }
    }

    func testExplicitlyEmptyDashboardRemainsEmptyAfterReload() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                let expected = AppSettings.sanitized(
                    refreshIntervalSeconds: 10,
                    showsTopBarHandle: true,
                    theme: .dark,
                    visibleWidgets: []
                )

                store.save(expected)

                XCTAssertTrue(store.load().visibleWidgets.isEmpty)
            }
        }
    }

    func testDashboardPagesAndTransitionDirectionPersistAfterReload() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                let mainID = UUID()
                let secondID = UUID()
                let pages = [
                    DashboardPage(
                        id: mainID,
                        name: "Ana Sayfa",
                        visibleWidgets: [.legacy("calendar")],
                        widgetSizes: [.legacy("calendar"): .twoByOne],
                        widgetPlacements: [.legacy("calendar"): AppWidgetPlacement(column: 0, row: 0)],
                        canvasSize: .default
                    ),
                    DashboardPage(
                        id: secondID,
                        name: "Boş Sayfa",
                        visibleWidgets: [],
                        widgetSizes: [:],
                        widgetPlacements: [:],
                        canvasSize: .default
                    )
                ]
                let expected = AppSettings.sanitized(
                    refreshIntervalSeconds: 10,
                    showsTopBarHandle: true,
                    theme: .dark,
                    visibleWidgets: [],
                    widgetSizes: [:],
                    widgetPlacements: [:],
                    dashboardPages: pages,
                    activeDashboardPageID: secondID,
                    dashboardPageTransitionAxis: .vertical
                )

                store.save(expected)
                let loaded = store.load()

                XCTAssertEqual(loaded, expected)
                XCTAssertEqual(loaded.dashboardPages.count, 2)
                XCTAssertEqual(loaded.activeDashboardPageID, secondID)
                XCTAssertEqual(loaded.dashboardPageTransitionAxis, .vertical)
            }
        }
    }

    func testSelectedDashboardTemplatePersistsAfterReload() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                let expected = AppSettings.sanitized(
                    refreshIntervalSeconds: 10,
                    showsTopBarHandle: true,
                    theme: .dark,
                    visibleWidgets: [.legacy("calendar")],
                    canvasSize: WidgetCanvasSize(columns: 16, rows: 4),
                    dashboardTemplateID: "16x4-large"
                )

                store.save(expected)

                XCTAssertEqual(store.load().dashboardTemplateID, "16x4-large")
                XCTAssertEqual(store.load(), expected)
            }
        }
    }

    func testCorruptScopedWidgetPreferenceDoesNotDamageAnotherWidget() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                let settings = AppSettings.sanitized(
                    refreshIntervalSeconds: AppSettings.default.refreshIntervalSeconds,
                    showsTopBarHandle: AppSettings.default.showsTopBarHandle,
                    theme: AppSettings.default.theme,
                    visibleWidgets: [.legacy("calendar"), .legacy("nowPlaying")],
                    widgetSizes: [.legacy("calendar"): .twoByOne, .legacy("nowPlaying"): .threeByOne]
                )
                store.save(settings)

                defaults.set("bozuk-boyut", forKey: "widget.preference.calendar.size")
                let loaded = store.load()

                XCTAssertEqual(loaded.widgetSizes[.legacy("nowPlaying")], .threeByOne)
                XCTAssertNotNil(loaded.widgetSizes[.legacy("calendar")])
            }
        }
    }

    func testCorruptContentPreferenceDoesNotDamageAnotherWidget() async {
        await MainActor.run {
            Self.withIsolatedDefaults { defaults in
                let store = SettingsStore(defaults: defaults)
                let health = WidgetPreferences(maximumRows: 7, booleanOptions: ["showGPU": false])
                let clipboard = WidgetPreferences(maximumRows: 35, booleanOptions: ["ignoreConcealed": true])
                let settings = AppSettings.sanitized(
                    refreshIntervalSeconds: 10,
                    showsTopBarHandle: true,
                    theme: .dark,
                    visibleWidgets: [.legacy("systemHealth"), .legacy("clipboardHistory")],
                    widgetPreferences: [.legacy("systemHealth"): health, .legacy("clipboardHistory"): clipboard]
                )
                store.save(settings)

                defaults.set(Data("bozuk".utf8), forKey: "widget.preference.systemHealth.content")
                let loaded = store.load()

                XCTAssertNil(loaded.widgetPreferences[.legacy("systemHealth")])
                XCTAssertEqual(loaded.widgetPreferences[.legacy("clipboardHistory")], clipboard)
            }
        }
    }

    @MainActor
    private static func withIsolatedDefaults(_ body: (UserDefaults) -> Void) {
        let suiteName = "MacMaxxingAppTests.SettingsStore.\(UUID().uuidString)"
        guard let defaults = InMemoryTestDefaults(suiteName: suiteName) else {
            XCTFail("İzole UserDefaults oluşturulamadı")
            return
        }
        defaults.removePersistentDomain(forName: suiteName)
        defer { defaults.removePersistentDomain(forName: suiteName) }
        body(defaults)
    }
}
