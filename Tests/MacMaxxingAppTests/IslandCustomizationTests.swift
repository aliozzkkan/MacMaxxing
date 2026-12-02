import Carbon
import MacMaxxingCore
import SwiftUI
import XCTest
@testable import MacMaxxingApp

@MainActor
private final class StubRegistrar: HotkeyRegistrar {
    var onEvent: (@MainActor (UInt32, Bool) -> Void)?
    var registered: [UInt32: Hotkey] = [:]
    var refuse = false

    func register(_ hotkey: Hotkey, numericID: UInt32) -> Bool {
        guard !refuse else { return false }
        registered[numericID] = hotkey
        return true
    }
    func unregister(numericID: UInt32) { registered[numericID] = nil }
}

/// Hareket, renk, şekil, yoğunluk, geri bildirim, kısayol, ekran başına ve cam ince ayarı eşlemeleri.
@MainActor
final class IslandCustomizationTests: LocalizedTestCase {
    override func setUp() {
        super.setUp()
        IslandCustomizationRuntime.install(.default)
    }

    override func tearDown() {
        IslandCustomizationRuntime.install(.default)
        super.tearDown()
    }

    private func defaults() -> UserDefaults { InMemoryTestDefaults(suiteName: "customization-\(UUID().uuidString)")! }

    // MARK: Varsayılanlar = bugünkü görünüm

    func testDefaultsKeepTodaysMetrics() {
        XCTAssertEqual(IslandMotion.speed, 1)
        XCTAssertEqual(IslandMotion.style, .spring)
        XCTAssertEqual(IslandShapeMetrics.flareRadius, 11)
        XCTAssertEqual(IslandShapeMetrics.expandedBottomRadius, 32)
        XCTAssertEqual(NotchMorphMotion.expandedCornerRadius, 34)
        XCTAssertEqual(IslandLayoutMetrics.outerPadding, 20)
        XCTAssertEqual(IslandLayoutMetrics.columnGap, 24)
        XCTAssertEqual(IslandLayoutMetrics.gridGap, 12)
        XCTAssertEqual(IslandTheme.Spacing.s, 8)
        XCTAssertEqual(IslandTheme.Spacing.m, 12)
        XCTAssertEqual(IslandTheme.Spacing.l, 16)
        XCTAssertEqual(NotchMorphMotion.collapseDuration, 0.34, accuracy: 0.0001)
        XCTAssertEqual(NotchMorphMotion.contentCloseDuration, 0.16, accuracy: 0.0001)
        XCTAssertTrue(IslandCustomization.default.hapticsActive)
        XCTAssertFalse(IslandCustomization.default.soundsActive)
    }

    // MARK: Animasyon

    func testMotionMappingSpringSmoothInstantAndReduceMotion() {
        func resolve(_ style: IslandAnimationStyle, speed: Double = 1, reduce: Bool = false, decorative: Bool = false) -> Animation? {
            IslandMotion.resolve(response: 0.4, damping: 0.8, style: style, speed: speed, reduceMotion: reduce, decorative: decorative)
        }
        XCTAssertEqual(resolve(.spring), .spring(response: 0.4, dampingFraction: 0.8))
        XCTAssertEqual(resolve(.smooth), .easeInOut(duration: 0.4 * 1.2))
        XCTAssertNil(resolve(.instant))
        XCTAssertEqual(resolve(.spring, speed: 1.5), Animation.spring(response: 0.4, dampingFraction: 0.8).speed(1.5))
        XCTAssertEqual(resolve(.spring, speed: 0.5), Animation.spring(response: 0.4, dampingFraction: 0.8).speed(0.5))
        // Hareketi azalt her stilde kazanır.
        for style in IslandAnimationStyle.allCases {
            XCTAssertEqual(resolve(style, reduce: true), .easeOut(duration: 0.08), "\(style)")
            XCTAssertNil(resolve(style, reduce: true, decorative: true), "\(style)")
        }
        XCTAssertNil(IslandMotion.resolveEase(duration: 0.2, inOut: false, style: .instant, speed: 1, reduceMotion: false))
        XCTAssertNil(IslandMotion.resolveEase(duration: 0.2, inOut: false, style: .spring, speed: 1, reduceMotion: true))
        XCTAssertEqual(
            IslandMotion.resolveEase(duration: 0.2, inOut: true, style: .smooth, speed: 1, reduceMotion: false),
            .easeInOut(duration: 0.2)
        )
    }

    func testMorphAnimationFollowsStyleAndSpeed() {
        XCTAssertEqual(
            IslandMotion.morph(response: 0.38, damping: 0.76, style: .spring, speed: 1, reduceMotion: false),
            .spring(response: 0.38, dampingFraction: 0.76)
        )
        XCTAssertEqual(
            IslandMotion.morph(response: 0.38, damping: 0.76, style: .instant, speed: 1, reduceMotion: false),
            .linear(duration: 0.01)
        )
        XCTAssertEqual(
            IslandMotion.morph(response: 0.38, damping: 0.76, style: .spring, speed: 1, reduceMotion: true),
            .easeOut(duration: 0.1)
        )
        var fast = IslandCustomization.default
        fast.animationSpeed = 1.5
        IslandCustomizationRuntime.install(fast)
        XCTAssertEqual(NotchMorphMotion.collapseDuration, 0.34 / 1.5, accuracy: 0.0001)
        var instant = IslandCustomization.default
        instant.animationStyle = .instant
        IslandCustomizationRuntime.install(instant)
        XCTAssertEqual(NotchMorphMotion.collapseDuration, 0.01, accuracy: 0.0001)
    }

    // MARK: Vurgu rengi

    func testAccentSourceMapping() {
        let artwork = Color.green
        let custom = AppColorValue(rawValue: "FF8800")!
        XCTAssertEqual(IslandAccent.resolve(source: .system, custom: custom, artwork: artwork, system: .blue), .blue)
        XCTAssertEqual(IslandAccent.resolve(source: .artwork, custom: custom, artwork: artwork, system: .blue), artwork)
        XCTAssertEqual(IslandAccent.resolve(source: .artwork, custom: custom, artwork: nil, system: .blue), .blue, "kapak yoksa sistem")
        XCTAssertEqual(IslandAccent.resolve(source: .custom, custom: custom, artwork: artwork, system: .blue), custom.swiftUIColor)
        var customization = IslandCustomization.default
        XCTAssertNil(IslandAccent.override(artwork: .red))
        customization.accentSource = .custom
        IslandCustomizationRuntime.install(customization)
        XCTAssertNotNil(IslandAccent.override(artwork: nil))
        customization.accentSource = .artwork
        IslandCustomizationRuntime.install(customization)
        XCTAssertNil(IslandAccent.override(artwork: nil))
        XCTAssertEqual(IslandAccent.override(artwork: .red), .red)
    }

    // MARK: Şekil ve yoğunluk

    func testShapeAndDensityDeriveFromSettingsWithClamps() {
        var customization = IslandCustomization.default
        customization.cornerScale = 1.5
        customization.flareRadius = 20
        customization.density = .compact
        IslandCustomizationRuntime.install(customization)
        XCTAssertEqual(IslandShapeMetrics.expandedBottomRadius, 48)
        XCTAssertEqual(NotchMorphMotion.expandedCornerRadius, 51)
        XCTAssertEqual(IslandShapeMetrics.flareRadius, 20)
        XCTAssertEqual(IslandLayoutMetrics.outerPadding, 16)
        XCTAssertEqual(IslandLayoutMetrics.columnGap, 19)

        customization.density = .wide
        IslandCustomizationRuntime.install(customization)
        XCTAssertEqual(IslandLayoutMetrics.outerPadding, 23)

        // Aralık dışı değerler sınırlanır; geçersiz sayılar varsayılana düşer.
        var wild = IslandCustomization.default
        wild.cornerScale = 9
        wild.flareRadius = -4
        wild.animationSpeed = .nan
        wild.glassBlurIntensity = 50
        let clamped = wild.clamped()
        XCTAssertEqual(clamped.cornerScale, 1.5)
        XCTAssertEqual(clamped.flareRadius, 0)
        XCTAssertEqual(clamped.animationSpeed, 1)
        XCTAssertEqual(clamped.glassBlurIntensity, 1.5)
    }

    func testDensityChangesHomeHeightAndKeepsContentWidth() {
        let grid = CGSize(width: 1_090, height: 330)
        let content = IslandContentHint(hasMedia: true, calendar: .list(rows: 3), shelfCount: 0)
        var heights: [IslandDensity: CGFloat] = [:]
        for density in IslandDensity.allCases {
            var customization = IslandCustomization.default
            customization.density = density
            IslandCustomizationRuntime.install(customization)
            let size = IslandLayoutMetrics.bodySize(for: .home, gridSize: grid, content: content)
            XCTAssertEqual(size.width, IslandLayoutMetrics.contentWidth + 2 * IslandLayoutMetrics.outerPadding)
            heights[density] = size.height
        }
        XCTAssertLessThan(try XCTUnwrap(heights[.compact]), try XCTUnwrap(heights[.normal]))
        XCTAssertLessThan(try XCTUnwrap(heights[.normal]), try XCTUnwrap(heights[.wide]))
    }

    func testMorphShapeUsesConfiguredFlareAndCorner() {
        var customization = IslandCustomization.default
        customization.flareRadius = 0
        customization.cornerScale = 0.5
        IslandCustomizationRuntime.install(customization)
        let shape = NotchMorphShape(
            progress: 1, collapsedSize: CGSize(width: 190, height: 34), connectorMetrics: nil,
            expandedSize: CGSize(width: 660, height: 210), hangsFromEdge: true, hasScreenEdge: true
        )
        XCTAssertEqual(shape.flareRadius(), 0)
        XCTAssertEqual(shape.cornerRadius(), 16, accuracy: 0.001)
        XCTAssertEqual(shape.path(in: CGRect(x: 0, y: 0, width: 700, height: 300)).boundingRect.width, 660, accuracy: 0.5)
    }

    // MARK: Geri bildirim

    func testHapticsAndSoundsRespectSettingsAndSilentMode() {
        var customization = IslandCustomization.default
        XCTAssertTrue(IslandFeedback.allowsHaptic(customization))
        XCTAssertFalse(IslandFeedback.allowsSound(customization))
        customization.interfaceSoundsEnabled = true
        XCTAssertTrue(IslandFeedback.allowsSound(customization))
        customization.hapticsEnabled = false
        XCTAssertFalse(IslandFeedback.allowsHaptic(customization))
        customization.hapticsEnabled = true
        customization.silentMode = true
        XCTAssertFalse(IslandFeedback.allowsHaptic(customization), "sessiz kip dokunuşu kapatır")
        XCTAssertFalse(IslandFeedback.allowsSound(customization), "sessiz kip sesi kapatır")
        XCTAssertEqual(IslandFeedback.Cue.islandOpen.soundName, "Pop")
    }

    // MARK: Kayıt ve ayar yedeği

    func testStoreRoundTripOmitsDefaultsAndClampsStoredValues() {
        let store = defaults()
        var customization = IslandCustomization.default
        customization.animationSpeed = 1.25
        customization.animationStyle = .smooth
        customization.accentSource = .custom
        customization.customAccentHex = "FF8800"
        customization.cornerScale = 0.8
        customization.flareRadius = 6
        customization.density = .wide
        customization.hapticsEnabled = false
        customization.interfaceSoundsEnabled = true
        customization.silentMode = true
        customization.glassBlurIntensity = 0.7
        customization.glassTintIntensity = 1.2
        customization.glassRefractionEnabled = false
        customization.save(to: store)
        XCTAssertEqual(IslandCustomization.load(from: store), customization)

        IslandCustomization.default.save(to: store)
        for key in IslandCustomization.transferRules.keys {
            XCTAssertNil(store.object(forKey: key), "\(key) varsayılanda saklanmamalı")
        }
        store.set(99.0, forKey: IslandCustomization.Key.animationSpeed)
        store.set("zzz", forKey: IslandCustomization.Key.customAccent)
        store.set("bozuk", forKey: IslandCustomization.Key.density)
        let loaded = IslandCustomization.load(from: store)
        XCTAssertEqual(loaded.animationSpeed, 1.5)
        XCTAssertEqual(loaded.customAccentHex, IslandCustomization.default.customAccentHex)
        XCTAssertEqual(loaded.density, .normal)
    }

    func testSettingsTransferRoundTripAndValidation() {
        let source = defaults()
        var customization = IslandCustomization.default
        customization.animationSpeed = 0.75
        customization.animationStyle = .instant
        customization.accentSource = .artwork
        customization.cornerScale = 1.2
        customization.flareRadius = 15
        customization.density = .compact
        customization.silentMode = true
        customization.glassBlurIntensity = 1.3
        customization.glassTintIntensity = 0.4
        customization.glassRefractionEnabled = false
        customization.save(to: source)

        let exported = SettingsTransferService.safeExportValues(from: source)
        for key in IslandCustomization.transferRules.keys where source.object(forKey: key) != nil {
            XCTAssertNotNil(exported[key], "\(key) yedeğe girmeli")
        }
        let target = defaults()
        let result = SettingsTransferService.applyImportedValues(exported, to: target)
        XCTAssertEqual(result.skippedCount, 0)
        XCTAssertEqual(IslandCustomization.load(from: target), customization)

        let bad = SettingsTransferService.validatedImport([
            IslandCustomization.Key.animationSpeed: 40.0,
            IslandCustomization.Key.haptics: "evet",
            IslandCustomization.Key.cornerScale: 1.1
        ], existing: defaults())
        XCTAssertEqual(bad.skippedCount, 2)
        XCTAssertEqual(bad.accepted[IslandCustomization.Key.cornerScale] as? Double, 1.1)
    }

    // MARK: Kısayollar

    func testShortcutConflictsDetectDuplicatesAndSystemShortcuts() {
        let palette = Hotkey(keyCode: UInt32(kVK_Space), modifiers: UInt32(controlKey | optionKey))
        let ring = Hotkey(keyCode: UInt32(kVK_ANSI_A), modifiers: UInt32(controlKey | optionKey))
        let assignments = ["command-palette": palette, "action-ring": ring]
        XCTAssertEqual(ShortcutConflicts.duplicates(of: ring, excluding: "command-palette", in: assignments), ["action-ring"])
        XCTAssertTrue(ShortcutConflicts.duplicates(of: ring, excluding: "action-ring", in: assignments).isEmpty)
        XCTAssertNotNil(ShortcutConflicts.systemShortcut(matching: Hotkey(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey))))
        XCTAssertNil(ShortcutConflicts.systemShortcut(matching: ring))
    }

    func testShortcutRegistryListsEveryHotkeyOnceWithDefaults() {
        let actions = ShortcutRegistry.actions()
        XCTAssertEqual(Set(actions.map(\.id)).count, actions.count, "kimlikler benzersiz")
        XCTAssertEqual(actions.filter { $0.id.hasPrefix("window-snap.") }.count, WindowSnapAction.allCases.count)
        for id in [CommandPaletteController.hotkeyID, ActionRingFeature.hotkeyID, PaletteEmojiFeature.hotkeyID,
                   CallControlsFeature.hotkeyID, QuickTerminalFeature.featureID, DictationFeature.featureID] {
            XCTAssertTrue(actions.contains { $0.id == id }, id)
        }
        // Hiçbir varsayılan kısayol başka bir eylemle aynı olmamalı.
        var seen: [String: String] = [:]
        for action in actions {
            guard let hotkey = action.defaultHotkey else { continue }
            let signature = "\(hotkey.keyCode)-\(hotkey.modifiers)"
            XCTAssertNil(seen[signature], "\(action.id) varsayılanı \(seen[signature] ?? "") ile çakışıyor (\(hotkey.displayString))")
            seen[signature] = action.id
            XCTAssertNil(ShortcutConflicts.systemShortcut(matching: hotkey), "\(action.id) varsayılanı sistem kısayolu")
        }
        let emoji = PaletteEmojiFeature.defaultHotkey
        let defaultsOnly = Dictionary(uniqueKeysWithValues: actions.compactMap { action in action.defaultHotkey.map { (action.id, $0) } })
        XCTAssertEqual(ShortcutConflicts.duplicates(of: emoji, excluding: "", in: defaultsOnly), [PaletteEmojiFeature.hotkeyID])
    }

    func testShortcutSetResetAndRebindKeepTheAction() throws {
        let store = defaults()
        let registrar = StubRegistrar()
        let center = GlobalHotkeyCenter(registrar: registrar)
        var presses = 0
        let action = try XCTUnwrap(ShortcutRegistry.actions().first { $0.id == ActionRingFeature.hotkeyID })
        let original = try XCTUnwrap(ShortcutRegistry.current(action, defaults: store))
        XCTAssertEqual(original, ActionRingStore.defaultHotkey)
        XCTAssertTrue(center.register(id: action.id, hotkey: original, onPress: { presses += 1 }))

        let replacement = Hotkey(keyCode: UInt32(kVK_ANSI_G), modifiers: UInt32(controlKey | optionKey))
        XCTAssertEqual(ShortcutRegistry.set(replacement, for: action, defaults: store, center: center), .applied)
        XCTAssertEqual(ShortcutRegistry.current(action, defaults: store), replacement)
        XCTAssertEqual(center.hotkey(for: action.id), replacement)
        XCTAssertEqual(Array(registrar.registered.values), [replacement])

        XCTAssertEqual(ShortcutRegistry.set(nil, for: action, defaults: store, center: center), .cleared)
        XCTAssertNil(ShortcutRegistry.current(action, defaults: store), "temizleme varsayılana dönmez")
        XCTAssertTrue(registrar.registered.isEmpty)

        ShortcutRegistry.reset(action, defaults: store, center: center)
        XCTAssertEqual(ShortcutRegistry.current(action, defaults: store), ActionRingStore.defaultHotkey)
        XCTAssertEqual(center.hotkey(for: action.id), ActionRingStore.defaultHotkey, "temizlenen eylem geri bağlandı")

        // Sistem reddederse eski kısayol geri gelir.
        registrar.refuse = true
        XCTAssertEqual(center.rebind(id: action.id, to: replacement), .refused)
        registrar.refuse = false
        XCTAssertNil(center.hotkey(for: action.id), "ret sonrası kayıt yok; model eski değeri yeniden yazar")
        XCTAssertEqual(center.rebind(id: "bilinmeyen", to: replacement), .savedOnly)
    }

    func testShortcutsPageModelRejectsDuplicatesAndWarnsAboutSystemKeys() throws {
        let store = defaults()
        let center = GlobalHotkeyCenter(registrar: StubRegistrar())
        let actions = ShortcutRegistry.actions().filter { [ActionRingFeature.hotkeyID, PaletteEmojiFeature.hotkeyID].contains($0.id) }
        let model = ShortcutsPageModel(actions: actions, defaults: store, center: center)
        let ring = try XCTUnwrap(actions.first { $0.id == ActionRingFeature.hotkeyID })
        let emoji = try XCTUnwrap(actions.first { $0.id == PaletteEmojiFeature.hotkeyID })

        model.assign(try XCTUnwrap(model.hotkey(for: emoji)), to: ring)
        XCTAssertEqual(model.notices[ring.id], .duplicate(emoji.title))
        XCTAssertEqual(model.hotkey(for: ring), ActionRingStore.defaultHotkey, "çakışan atama uygulanmaz")

        let spotlight = Hotkey(keyCode: UInt32(kVK_Space), modifiers: UInt32(cmdKey))
        model.assign(spotlight, to: ring)
        XCTAssertEqual(model.hotkey(for: ring), spotlight)
        XCTAssertNotNil(model.systemWarning(for: ring))
        model.reset(ring)
        XCTAssertTrue(model.isDefault(ring))
        XCTAssertNil(model.systemWarning(for: ring))
    }

    // MARK: Ekran başına

    func testPerDisplayOverridesDefaultToGlobalAndRoundTrip() {
        let preferences = IslandScreenPreferences(defaults: defaults(), notifies: false)
        let id = "DISPLAY-1"
        XCTAssertNil(preferences.settings(for: id).capsuleSizePercentage)
        XCTAssertEqual(preferences.settings(for: id).effectiveCapsuleSize(global: 120), 120)
        preferences.setCapsuleSize(150, for: id)
        preferences.setGlassMaterial(.clear, for: id)
        let reloaded = IslandScreenPreferences(defaults: preferences.defaults, notifies: false).settings(for: id)
        XCTAssertEqual(reloaded.effectiveCapsuleSize(global: 100), 150)
        XCTAssertEqual(reloaded.glassMaterial, .clear)
        XCTAssertEqual(IslandDisplaySettings(capsuleSizePercentage: 10).effectiveCapsuleSize(global: 100), 60, "aralığa çekilir")
        preferences.setCapsuleSize(nil, for: id)
        preferences.setGlassMaterial(nil, for: id)
        XCTAssertNil(preferences.defaults.data(forKey: IslandScreenPreferences.displaysKey), "varsayılan saklanmaz")

        // Eski kayıt (yalnızca hidden/style) yeni alanlar olmadan okunur.
        let legacy = Data(#"{"A":{"hidden":true,"style":"island"}}"#.utf8)
        preferences.defaults.set(legacy, forKey: IslandScreenPreferences.displaysKey)
        let old = preferences.settings(for: "A")
        XCTAssertTrue(old.hidden)
        XCTAssertNil(old.glassMaterial)
    }

    // MARK: Cam ince ayarı

    func testGlassRefractionValuesScaleBlurOnly() {
        let size = CGSize(width: 660, height: 220)
        let base = LiquidGlassRefraction.values(for: size)
        let blurred = LiquidGlassRefraction.values(for: size, blurIntensity: 1.5)
        XCTAssertEqual(try XCTUnwrap(base["inputBlurRadius"]), 1.5, accuracy: 0.0001, "varsayılan bugünkü değer")
        XCTAssertEqual(try XCTUnwrap(blurred["inputBlurRadius"]), 2.25, accuracy: 0.0001)
        for key in base.keys where key != "inputBlurRadius" {
            XCTAssertEqual(base[key], blurred[key], key)
        }
        // Renk tonu: varsayılan 1 bugünkü opaklıktır; 0 perdeyi kaldırır; 1,5 sınırlanır.
        XCTAssertEqual(LiquidGlassPanelBackground.tint(.deep, isLight: false), Color.black.opacity(0.7))
        XCTAssertEqual(LiquidGlassPanelBackground.tint(.deep, isLight: false, intensity: 0), Color.black.opacity(0))
        XCTAssertEqual(LiquidGlassPanelBackground.tint(.deep, isLight: false, intensity: 1.5), Color.black.opacity(1))
    }

    func testWindowSnapLegacyThirdsDefaultsMigrateOnlyWhenUncustomized() {
        let defaults = InMemoryTestDefaults(suiteName: UUID().uuidString)!
        let store = FeatureDefaults(featureID: "window-snap", defaults: defaults)
        let legacy = WindowSnapHotkeys.legacyDefaults
        store.setValue(StoredHotkey(hotkey: legacy[.leftThird]), for: "hotkey.leftThird")
        let custom = Hotkey(keyCode: UInt32(kVK_ANSI_Q), modifiers: UInt32(controlKey))
        store.setValue(StoredHotkey(hotkey: custom), for: "hotkey.rightThird")
        store.setValue(StoredHotkey(hotkey: nil), for: "hotkey.leftTwoThirds")

        WindowSnapHotkeys.migrateLegacyDefaults(store: store)
        XCTAssertFalse(store.contains("hotkey.leftThird"))
        XCTAssertEqual((store.value("hotkey.rightThird") as StoredHotkey?)?.hotkey, custom)
        XCTAssertTrue(store.contains("hotkey.leftTwoThirds"), "bilerek temizlenen kayıt korunur")

        let action = ShortcutRegistry.actions().first { $0.id == WindowSnapFeature.hotkeyID(.leftThird) }!
        XCTAssertEqual(ShortcutRegistry.current(action, defaults: defaults), WindowSnapHotkeys.defaults[.leftThird])
        XCTAssertNotEqual(WindowSnapHotkeys.defaults[.leftThird], legacy[.leftThird])

        // Bir kez çalışır: sonradan eski değeri bilerek seçen kullanıcıya dokunulmaz.
        store.setValue(StoredHotkey(hotkey: legacy[.leftThird]), for: "hotkey.leftThird")
        WindowSnapHotkeys.migrateLegacyDefaults(store: store)
        XCTAssertTrue(store.contains("hotkey.leftThird"))
    }

    func testShortcutsPageChangesReachFeatureModelsImmediately() throws {
        let defaults = InMemoryTestDefaults(suiteName: UUID().uuidString)!
        let center = GlobalHotkeyCenter(registrar: NoopHotkeyRegistrar())
        let model = DictationSettingsModel(store: FeatureDefaults(featureID: DictationFeature.featureID, defaults: defaults))
        var rebinds = 0
        model.onHotkeyChanged = { rebinds += 1 }
        XCTAssertEqual(model.hotkey, DictationSettingsModel.defaultHotkey)

        let action = try XCTUnwrap(ShortcutRegistry.actions().first { $0.id == DictationFeature.featureID })
        let replacement = Hotkey(keyCode: UInt32(kVK_ANSI_Y), modifiers: UInt32(controlKey | optionKey))
        ShortcutRegistry.set(replacement, for: action, defaults: defaults, center: center)
        XCTAssertEqual(model.hotkey, replacement)
        XCTAssertEqual(rebinds, 1)

        ShortcutRegistry.set(nil, for: action, defaults: defaults, center: center)
        XCTAssertNil(model.hotkey)
        ShortcutRegistry.reset(action, defaults: defaults, center: center)
        XCTAssertEqual(model.hotkey, DictationSettingsModel.defaultHotkey)

        // Başka bir eylemin değişikliği bu modeli etkilemez.
        let before = rebinds
        let ring = try XCTUnwrap(ShortcutRegistry.actions().first { $0.id == ActionRingFeature.hotkeyID })
        ShortcutRegistry.set(replacement, for: ring, defaults: defaults, center: center)
        XCTAssertEqual(rebinds, before)
    }

    func testWindowSnapModelFollowsShortcutRegistryChanges() throws {
        let defaults = InMemoryTestDefaults(suiteName: UUID().uuidString)!
        let model = WindowSnapSettingsModel(store: FeatureDefaults(featureID: "window-snap", defaults: defaults))
        let action = try XCTUnwrap(ShortcutRegistry.actions().first { $0.id == WindowSnapFeature.hotkeyID(.center) })
        let replacement = Hotkey(keyCode: UInt32(kVK_ANSI_Y), modifiers: UInt32(controlKey | optionKey))
        ShortcutRegistry.set(replacement, for: action, defaults: defaults, center: GlobalHotkeyCenter(registrar: NoopHotkeyRegistrar()))
        XCTAssertEqual(model.hotkeys[.center], replacement)
    }
}
