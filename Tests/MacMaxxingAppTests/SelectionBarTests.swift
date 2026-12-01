import AppKit
import SwiftUI
import XCTest
@testable import MacMaxxingApp

// MARK: - Fakes

@MainActor
private final class FakePasteboard: SelectionPasteboard {
    var items: [[String: Data]]
    var changeCount = 1
    var log: [String] = []
    var oversized = false

    init(text: String? = "özgün") {
        items = text.map { [["public.utf8-plain-text": Data($0.utf8)]] } ?? []
    }

    var text: String? {
        items.first?["public.utf8-plain-text"].flatMap { String(data: $0, encoding: .utf8) }
    }

    func snapshot() -> SelectionPasteboardSnapshot? { oversized ? nil : SelectionPasteboardSnapshot(items: items) }
    func readString() -> String? { text }

    func write(_ text: String) -> Bool {
        log.append("write")
        items = [["public.utf8-plain-text": Data(text.utf8)]]
        changeCount += 1
        return true
    }

    func restore(_ snapshot: SelectionPasteboardSnapshot) {
        log.append("restore")
        items = snapshot.items
        changeCount += 1
    }

    /// Another app copies something.
    func externalCopy(_ value: String) {
        items = [["public.utf8-plain-text": Data(value.utf8)]]
        changeCount += 1
    }
}

@MainActor
private final class Harness {
    let board: FakePasteboard
    var canPaste = true
    var frontmost = true
    var keySucceeds = true
    var pauses: [TimeInterval] = []
    var keys: [SelectionSynthKey] = []
    var onSleep: (Int) -> Void = { _ in }
    private var sleeps = 0
    var pasteOnCopy: String?

    init(board: FakePasteboard = FakePasteboard()) { self.board = board }

    var environment: SelectionReplacer.Environment {
        SelectionReplacer.Environment(
            canPaste: { [unowned self] in canPaste },
            isTargetFrontmost: { [unowned self] _ in frontmost },
            sendKey: { [unowned self] key in
                keys.append(key)
                board.log.append("key-\(key)")
                if key == .copy, let pasteOnCopy { board.externalCopy(pasteOnCopy) }
                return keySucceeds
            },
            pauseHistory: { [unowned self] seconds in
                pauses.append(seconds)
                board.log.append("pause")
            },
            sleep: { [unowned self] _ in
                sleeps += 1
                onSleep(sleeps)
            })
    }
}

// MARK: - Tests

final class SelectionBarTests: LocalizedTestCase {
    private let tr = Locale(identifier: "tr_TR")

    // MARK: Trigger policy

    private func snapshot(_ text: String = "merhaba dünya", bundle: String? = "com.example.notes",
                          secure: Bool = false) -> SelectionSnapshot {
        SelectionSnapshot(text: text, rect: nil, isSecure: secure, bundleID: bundle, processID: 123)
    }

    func testGestureNeedsDragOfFourPointsOrMultiClick() {
        XCTAssertFalse(SelectionTriggerPolicy.gestureQualifies(dragDistance: 3.9, clickCount: 1))
        XCTAssertTrue(SelectionTriggerPolicy.gestureQualifies(dragDistance: 4, clickCount: 1))
        XCTAssertTrue(SelectionTriggerPolicy.gestureQualifies(dragDistance: 0, clickCount: 2))
        XCTAssertTrue(SelectionTriggerPolicy.gestureQualifies(dragDistance: 0, clickCount: 3))
    }

    func testModifierGesturesAreIgnoredButShiftIsAllowed() {
        XCTAssertEqual(SelectionTriggerPolicy.gestureDecision(dragDistance: 50, clickCount: 1, modifiers: .command), .modifierGesture)
        XCTAssertEqual(SelectionTriggerPolicy.gestureDecision(dragDistance: 50, clickCount: 1, modifiers: .option), .modifierGesture)
        XCTAssertEqual(SelectionTriggerPolicy.gestureDecision(dragDistance: 50, clickCount: 1, modifiers: [.control, .shift]), .modifierGesture)
        XCTAssertNil(SelectionTriggerPolicy.gestureDecision(dragDistance: 50, clickCount: 1, modifiers: .shift))
        XCTAssertEqual(SelectionTriggerPolicy.gestureDecision(dragDistance: 1, clickCount: 1, modifiers: []), .gestureTooSmall)
    }

    func testEvaluateAppliesLengthLimits() {
        let settings = SelectionBarSettings()
        XCTAssertEqual(SelectionTriggerPolicy.evaluate(snapshot: snapshot("a"), settings: settings, ownBundleID: "me"), .ignore(.tooShort))
        XCTAssertEqual(SelectionTriggerPolicy.evaluate(snapshot: snapshot("ab"), settings: settings, ownBundleID: "me"), .show("ab"))
        let limit = String(repeating: "x", count: 20_000)
        XCTAssertEqual(SelectionTriggerPolicy.evaluate(snapshot: snapshot(limit), settings: settings, ownBundleID: "me"), .show(limit))
        XCTAssertEqual(SelectionTriggerPolicy.evaluate(snapshot: snapshot(limit + "x"), settings: settings, ownBundleID: "me"), .ignore(.tooLong))
        var strict = settings
        strict.minimumLength = 5
        XCTAssertEqual(SelectionTriggerPolicy.evaluate(snapshot: snapshot("abcd"), settings: strict, ownBundleID: "me"), .ignore(.tooShort))
    }

    func testEvaluateIgnoresOwnAppExcludedAppAndSecureFields() {
        var settings = SelectionBarSettings()
        XCTAssertEqual(SelectionTriggerPolicy.evaluate(snapshot: snapshot(bundle: "me"), settings: settings, ownBundleID: "me"), .ignore(.ownApp))
        XCTAssertEqual(SelectionTriggerPolicy.evaluate(snapshot: snapshot(bundle: "com.apple.Terminal"), settings: settings, ownBundleID: "me"), .ignore(.excludedApp))
        XCTAssertEqual(SelectionTriggerPolicy.evaluate(snapshot: snapshot(secure: true), settings: settings, ownBundleID: "me"), .ignore(.secureField))
        settings.excludedBundleIDs.removeAll { $0 == "com.apple.Terminal" }
        XCTAssertEqual(SelectionTriggerPolicy.evaluate(snapshot: snapshot("ls -la", bundle: "com.apple.Terminal"), settings: settings, ownBundleID: "me"), .show("ls -la"))
    }

    func testDefaultExclusionsCoverPasswordManagersAndTerminals() {
        let defaults = SelectionBarSettings.defaultExcludedBundleIDs
        for id in ["com.1password.1password", "com.bitwarden.desktop", "com.apple.keychainaccess", "com.apple.Terminal", "com.googlecode.iterm2"] {
            XCTAssertTrue(defaults.contains(id), id)
        }
    }

    // MARK: Placement

    private let visible = CGRect(x: 0, y: 0, width: 1440, height: 900)
    private let barSize = CGSize(width: 200, height: 44)

    func testBarSitsAboveTheSelectionWhenThereIsRoom() {
        let selection = CGRect(x: 500, y: 400, width: 100, height: 20)
        let result = SelectionBarPlacement.place(selection: selection, anchor: .zero, size: barSize, visible: visible)
        XCTAssertTrue(result.isAbove)
        XCTAssertEqual(result.frame.minY, 428, accuracy: 0.01)
        XCTAssertEqual(result.frame.midX, selection.midX, accuracy: 0.01)
    }

    func testBarFlipsBelowNearTheTopEdge() {
        let selection = CGRect(x: 500, y: 860, width: 100, height: 20)
        let result = SelectionBarPlacement.place(selection: selection, anchor: .zero, size: barSize, visible: visible)
        XCTAssertFalse(result.isAbove)
        XCTAssertEqual(result.frame.maxY, 852, accuracy: 0.01)
        XCTAssertTrue(visible.contains(result.frame))
    }

    func testBarIsClampedToTheVisibleFrame() {
        let left = SelectionBarPlacement.place(selection: CGRect(x: 0, y: 400, width: 20, height: 20), anchor: .zero, size: barSize, visible: visible)
        XCTAssertGreaterThanOrEqual(left.frame.minX, 6)
        let right = SelectionBarPlacement.place(selection: CGRect(x: 1430, y: 400, width: 10, height: 20), anchor: .zero, size: barSize, visible: visible)
        XCTAssertLessThanOrEqual(right.frame.maxX, visible.maxX - 6)
        let bottom = SelectionBarPlacement.place(selection: CGRect(x: 500, y: -50, width: 10, height: 10), anchor: .zero, size: barSize, visible: visible)
        XCTAssertTrue(visible.contains(bottom.frame))
    }

    func testMissingRectAnchorsAtThePointerAndTallSelectionsFollowThePointer() {
        let anchor = CGPoint(x: 700, y: 300)
        let none = SelectionBarPlacement.place(selection: nil, anchor: anchor, size: barSize, visible: visible)
        XCTAssertEqual(none.frame.midX, 700, accuracy: 0.01)
        XCTAssertEqual(none.frame.minY, 308, accuracy: 0.01)
        let tall = SelectionBarPlacement.place(selection: CGRect(x: 100, y: 200, width: 900, height: 200), anchor: anchor, size: barSize, visible: visible)
        XCTAssertEqual(tall.frame.midX, 700, accuracy: 0.01)
    }

    func testAccessibilityRectConvertsToAppKitCoordinates() {
        let converted = SelectionBarPlacement.appKitRect(fromAX: CGRect(x: 10, y: 100, width: 50, height: 20), primaryScreenHeight: 900)
        XCTAssertEqual(converted, CGRect(x: 10, y: 780, width: 50, height: 20))
    }

    // MARK: Detection

    func testDetectsUrlsAndEmailAddresses() {
        XCTAssertEqual(SelectionTextKind.detect("https://example.com/a?b=1"), .url(URL(string: "https://example.com/a?b=1")!))
        XCTAssertEqual(SelectionTextKind.detect("  www.apple.com "), .url(URL(string: "https://www.apple.com")!))
        XCTAssertEqual(SelectionTextKind.detect("apple.com/tr"), .url(URL(string: "https://apple.com/tr")!))
        XCTAssertEqual(SelectionTextKind.detect("ali.veli@example.com.tr"), .email("ali.veli@example.com.tr"))
        XCTAssertEqual(SelectionTextKind.detect("notlar.txt"), .plain)
        XCTAssertEqual(SelectionTextKind.detect("iki sözcük"), .plain)
        XCTAssertEqual(SelectionTextKind.detect("a@b"), .plain)
        XCTAssertEqual(SelectionTextKind.detect("Merhaba."), .plain)
    }

    func testOpenButtonLeadsOnlyForUrlsAndEmails() {
        let settings = SelectionBarSettings()
        let url = SelectionBarItem.items(for: "https://example.com", settings: settings, translationAvailable: true)
        XCTAssertEqual(url.first?.id, "open")
        let plain = SelectionBarItem.items(for: "düz metin", settings: settings, translationAvailable: true)
        XCTAssertNotEqual(plain.first?.id, "open")
        XCTAssertEqual(plain.last?.id, "more")
        let noTranslate = SelectionBarItem.items(for: "düz metin", settings: settings, translationAvailable: false)
        XCTAssertFalse(noTranslate.contains { $0.id == "translate" })
        var hidden = settings
        hidden.hiddenButtons = ["copy", "shelf"]
        XCTAssertEqual(SelectionBarItem.items(for: "düz metin", settings: hidden, translationAvailable: true).map(\.id), ["search", "translate", "more"])
    }

    // MARK: Templates

    func testQueryIsPercentEncodedIncludingTurkishCharactersSpacesAndAmpersands() {
        XCTAssertEqual(SelectionTemplate.encode("çay & şeker"), "%C3%A7ay%20%26%20%C5%9Feker")
        XCTAssertEqual(SelectionTemplate.encode("a-b_c.d~e"), "a-b_c.d~e")
        let url = SelectionTemplate.url(from: SelectionBarSettings.defaultSearchTemplate, query: "İstanbul'da hava")
        XCTAssertEqual(url?.absoluteString, "https://www.google.com/search?q=%C4%B0stanbul%27da%20hava")
    }

    func testTemplateValidation() {
        XCTAssertNil(SelectionTemplate.validateURL("https://example.com/?q={query}"))
        XCTAssertNil(SelectionTemplate.validateURL("notion://search?q={query}"))
        XCTAssertEqual(SelectionTemplate.validateURL(""), .empty)
        XCTAssertEqual(SelectionTemplate.validateURL("https://example.com/"), .missingPlaceholder)
        XCTAssertEqual(SelectionTemplate.validateURL("javascript:alert({query})"), .unsupportedScheme)
        XCTAssertEqual(SelectionTemplate.validateURL("file:///tmp/{query}"), .unsupportedScheme)
        XCTAssertEqual(SelectionTemplate.validateURL("https:///{query}"), .invalidURL)
        XCTAssertEqual(SelectionTemplate.validateURL("not a url {query}"), .invalidURL)
        XCTAssertNil(SelectionTemplate.url(from: "https://example.com/", query: "x"))
    }

    // MARK: Transforms

    func testTurkishCaseRules() {
        XCTAssertEqual(SelectionTextTransform.uppercase.apply(to: "istanbul ılık", locale: tr), "İSTANBUL ILIK")
        XCTAssertEqual(SelectionTextTransform.lowercase.apply(to: "IŞIK İNCE", locale: tr), "ışık ince")
        XCTAssertEqual(SelectionTextTransform.titleCase.apply(to: "iNCİR ılık sabah", locale: tr), "İncir Ilık Sabah")
        XCTAssertEqual(SelectionTextTransform.titleCase.apply(to: "ali'nin kitabı", locale: tr), "Ali'nin Kitabı")
    }

    func testAutomaticLocalePicksTurkishOnlyForTurkishText() {
        XCTAssertEqual(SelectionTextTransform.uppercase.apply(to: "çalışma"), "ÇALIŞMA")
        XCTAssertEqual(SelectionTextTransform.uppercase.apply(to: "title case"), "TITLE CASE")
        XCTAssertEqual(SelectionTextTransform.lowercase.apply(to: "TITLE"), "title")
    }

    func testWhitespaceCleanup() {
        XCTAssertEqual(SelectionTextTransform.cleanWhitespace.apply(to: "  a   b \t c \n\n\n  d  \n"), "a b c\n\nd")
        XCTAssertEqual(SelectionTextTransform.cleanWhitespace.apply(to: "x\r\n\r\n\r\ny"), "x\n\ny")
        XCTAssertEqual(SelectionTextTransform.cleanWhitespace.apply(to: "   "), "")
    }

    func testCounting() {
        let stats = SelectionTextTools.stats(for: "Merhaba dünya\nikinci satır")
        XCTAssertEqual(stats, SelectionTextStats(characters: 26, words: 4, lines: 2))
        XCTAssertEqual(SelectionTextTools.stats(for: ""), SelectionTextStats(characters: 0, words: 0, lines: 0))
        XCTAssertEqual(SelectionTextTools.stats(for: "👨‍👩‍👧 x").characters, 3)
    }

    // MARK: Custom actions and settings

    private func action(_ name: String = "Ara", template: String = "https://example.com/?q={query}",
                        kind: SelectionCustomAction.Kind = .openURL) -> SelectionCustomAction {
        SelectionCustomAction(name: name, symbol: "star", kind: kind, template: template)
    }

    func testCustomActionLimitAndValidation() {
        var list: [SelectionCustomAction] = []
        for index in 0..<SelectionCustomActionLimits.maximum { XCTAssertNil(list.addAction(action("A\(index)"))) }
        XCTAssertEqual(list.addAction(action("fazla")), .full)
        XCTAssertEqual(list.count, 8)
        var other: [SelectionCustomAction] = []
        XCTAssertEqual(other.addAction(action("x", template: "https://example.com/")), .invalid(.missingPlaceholder))
        XCTAssertEqual(other.addAction(action("", template: "https://example.com/{query}")), .invalid(.empty))
        XCTAssertEqual(other.addAction(action("kısayol", template: "  ", kind: .shortcut)), .invalid(.empty))
        XCTAssertNil(other.addAction(action("kısayol", template: "Özetle", kind: .shortcut)))
        XCTAssertNil(other.addAction(action("kopya", template: "> {query}", kind: .copyTemplate)))
        XCTAssertEqual(other.addAction(action("kopya2", template: "sabit", kind: .copyTemplate)), .invalid(.missingPlaceholder))
        XCTAssertEqual(SelectionTemplate.expandCopy("> {query}", query: "metin"), "> metin")
    }

    func testCustomActionsReorderAndRemove() {
        var list: [SelectionCustomAction] = []
        let a = action("A"), b = action("B"), c = action("C")
        [a, b, c].forEach { list.addAction($0) }
        list.moveAction(id: c.id, by: -2)
        XCTAssertEqual(list.map(\.name), ["C", "A", "B"])
        list.moveAction(id: c.id, by: -5)
        XCTAssertEqual(list.map(\.name), ["C", "A", "B"])
        list.moveAction(id: a.id, by: 9)
        XCTAssertEqual(list.map(\.name), ["C", "B", "A"])
        list.removeAction(id: b.id)
        XCTAssertEqual(list.map(\.name), ["C", "A"])
    }

    func testSettingsPersistThroughFeatureDefaults() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "selection-bar-\(UUID().uuidString)"))
        let store = FeatureDefaults(featureID: "selection-bar", defaults: defaults)
        XCTAssertEqual(SelectionBarSettings.load(from: store), SelectionBarSettings())
        var settings = SelectionBarSettings()
        settings.searchTemplate = "https://duckduckgo.com/?q={query}"
        settings.hiddenButtons = ["shelf"]
        settings.excludedBundleIDs = ["com.example.app"]
        settings.compatibilityMode = true
        settings.minimumLength = 4
        settings.translateTarget = "de"
        settings.customActions.addAction(action("Wiki", template: "https://tr.wikipedia.org/wiki/{query}"))
        settings.save(to: store)
        XCTAssertEqual(SelectionBarSettings.load(from: store), settings)
    }

    func testLoadingDropsInvalidStoredValues() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "selection-bar-\(UUID().uuidString)"))
        let store = FeatureDefaults(featureID: "selection-bar", defaults: defaults)
        store.set("javascript:{query}", for: "searchTemplate")
        store.set(99, for: "minimumLength")
        let invalid = (0..<12).map { action("A\($0)", template: $0 == 0 ? "https://x.com/" : "https://x.com/{query}") }
        store.setValue(invalid, for: "customActions")
        let loaded = SelectionBarSettings.load(from: store)
        XCTAssertEqual(loaded.searchTemplate, SelectionBarSettings.defaultSearchTemplate)
        XCTAssertEqual(loaded.minimumLength, 20)
        XCTAssertEqual(loaded.customActions.count, 8)
        XCTAssertFalse(loaded.customActions.contains { $0.name == "A0" })
    }

    @MainActor
    func testFeatureDefaultsAreInertUntilEnabled() {
        let feature = SelectionBarFeature()
        XCTAssertEqual(feature.id, "selection-bar")
        XCTAssertFalse(feature.defaultEnabled)
        XCTAssertEqual(feature.requirements, [.accessibility])
        XCTAssertEqual(feature.category, .productivity)
    }

    // MARK: Replace selection

    @MainActor
    func testReplaceSequencePausesHistoryPastesAndRestoresTheClipboard() async {
        let harness = Harness()
        let replacer = SelectionReplacer(pasteboard: harness.board, environment: harness.environment)
        let outcome = await replacer.replace(with: "YENİ", targetPID: 7)
        XCTAssertEqual(outcome, .pasted)
        XCTAssertEqual(harness.board.log, ["pause", "write", "key-paste", "restore"])
        XCTAssertEqual(harness.board.text, "özgün")
        XCTAssertEqual(harness.pauses, [SelectionReplacer.pauseDuration])
    }

    @MainActor
    func testReplaceDoesNotOverwriteWhatTheUserCopiedMeanwhile() async {
        let harness = Harness()
        harness.onSleep = { count in if count == 2 { harness.board.externalCopy("kullanıcı kopyaladı") } }
        let replacer = SelectionReplacer(pasteboard: harness.board, environment: harness.environment)
        let outcome = await replacer.replace(with: "YENİ", targetPID: 7)
        XCTAssertEqual(outcome, .pasted)
        XCTAssertEqual(harness.board.text, "kullanıcı kopyaladı")
        XCTAssertFalse(harness.board.log.contains("restore"))
    }

    @MainActor
    func testReplaceFallsBackToCopyWhenPastingIsImpossible() async {
        let blocked = Harness()
        blocked.canPaste = false
        var outcome = await SelectionReplacer(pasteboard: blocked.board, environment: blocked.environment).replace(with: "SONUÇ", targetPID: 7)
        XCTAssertEqual(outcome, .copiedOnly)
        XCTAssertEqual(blocked.board.text, "SONUÇ")
        XCTAssertTrue(blocked.keys.isEmpty)

        let away = Harness()
        away.frontmost = false
        outcome = await SelectionReplacer(pasteboard: away.board, environment: away.environment).replace(with: "SONUÇ", targetPID: 7)
        XCTAssertEqual(outcome, .copiedOnly)
        XCTAssertEqual(away.board.text, "SONUÇ")

        let failing = Harness()
        failing.keySucceeds = false
        outcome = await SelectionReplacer(pasteboard: failing.board, environment: failing.environment).replace(with: "SONUÇ", targetPID: 7)
        XCTAssertEqual(outcome, .copiedOnly)
        XCTAssertEqual(failing.board.text, "SONUÇ")

        let huge = Harness()
        huge.board.oversized = true
        outcome = await SelectionReplacer(pasteboard: huge.board, environment: huge.environment).replace(with: "SONUÇ", targetPID: 7)
        XCTAssertEqual(outcome, .copiedOnly)
        XCTAssertTrue(huge.keys.isEmpty)
    }

    @MainActor
    func testCompatibilityCopyReadsSelectionAndRestoresClipboard() async {
        let harness = Harness()
        harness.pasteOnCopy = "seçilen metin"
        let fallback = SelectionCopyFallback(pasteboard: harness.board, environment: harness.environment)
        let text = await fallback.copySelection(targetPID: 7, bundleID: "com.example.app", excluded: [])
        XCTAssertEqual(text, "seçilen metin")
        XCTAssertEqual(harness.board.text, "özgün")
        XCTAssertEqual(harness.pauses.count, 1)
        XCTAssertEqual(harness.keys, [.copy])
    }

    @MainActor
    func testCompatibilityCopyNeverRunsForExcludedAppsOrWithoutSelection() async {
        let harness = Harness()
        harness.pasteOnCopy = "gizli"
        let fallback = SelectionCopyFallback(pasteboard: harness.board, environment: harness.environment)
        let excluded = await fallback.copySelection(targetPID: 7, bundleID: "com.apple.Terminal", excluded: ["com.apple.Terminal"])
        XCTAssertNil(excluded)
        XCTAssertTrue(harness.keys.isEmpty)
        harness.pasteOnCopy = nil
        let none = await fallback.copySelection(targetPID: 7, bundleID: "com.example.app", excluded: [])
        XCTAssertNil(none)
        XCTAssertEqual(harness.board.text, "özgün")
    }

    // MARK: Dismissal

    func testDismissalByEscapeClickScrollKeyAndAppSwitch() {
        for event in [SelectionBarDismissalState.Event.escape, .clickOutside, .scroll, .keyPress, .appSwitch] {
            var state = SelectionBarDismissalState()
            state.show(now: 0)
            XCTAssertTrue(state.handle(event, now: 1), "\(event)")
            XCTAssertFalse(state.isVisible)
        }
    }

    func testIdleTimeoutRunsOnlyWithoutHover() {
        var state = SelectionBarDismissalState()
        state.show(now: 100)
        XCTAssertFalse(state.handle(.tick, now: 105.9))
        state.handle(.hover(true), now: 106)
        XCTAssertFalse(state.handle(.tick, now: 200))
        state.handle(.hover(false), now: 200)
        XCTAssertFalse(state.handle(.tick, now: 205.9))
        XCTAssertTrue(state.handle(.tick, now: 206))
    }

    func testMenuAndTranslatePopoverKeepTheBarAlive() {
        var state = SelectionBarDismissalState()
        state.show(now: 0)
        state.handle(.menu(true), now: 1)
        XCTAssertFalse(state.handle(.tick, now: 60))
        XCTAssertFalse(state.handle(.scroll, now: 60))
        state.handle(.menu(false), now: 61)
        XCTAssertFalse(state.handle(.tick, now: 66.9))
        XCTAssertTrue(state.handle(.tick, now: 67))

        state.show(now: 100)
        state.handle(.translatePopover(true), now: 101)
        XCTAssertFalse(state.handle(.tick, now: 500))
        XCTAssertFalse(state.handle(.keyPress, now: 500))
        XCTAssertTrue(state.handle(.escape, now: 501))
    }

    func testEventsAfterDismissalAreIgnored() {
        var state = SelectionBarDismissalState()
        XCTAssertFalse(state.handle(.escape, now: 0))
        state.show(now: 0)
        state.handle(.escape, now: 1)
        XCTAssertFalse(state.handle(.tick, now: 100))
    }

    // MARK: Translate defaults

    func testTranslateTargetDefaults() {
        XCTAssertEqual(QuickTranslateLanguages.target(remembered: nil, detected: "en", systemLanguages: ["tr-TR"]), "tr")
        XCTAssertEqual(QuickTranslateLanguages.target(remembered: nil, detected: "tr", systemLanguages: ["tr-TR"]), "en")
        XCTAssertEqual(QuickTranslateLanguages.target(remembered: "de", detected: "en", systemLanguages: ["tr-TR"]), "de")
        XCTAssertEqual(QuickTranslateLanguages.target(remembered: "de", detected: "de", systemLanguages: ["tr-TR"]), "en")
        XCTAssertEqual(QuickTranslateLanguages.target(remembered: nil, detected: "en", systemLanguages: ["en-US", "fr-FR"]), "fr")
        XCTAssertEqual(QuickTranslateLanguages.detect("Bugün hava çok güzel ve güneşli."), "tr")
        XCTAssertEqual(QuickTranslateLanguages.detect("The weather is really nice today."), "en")
    }

    func testTranslatePopoverHeightGrowsThenCaps() {
        XCTAssertEqual(QuickTranslateLayout.height(forCharacters: 10), QuickTranslateLayout.minimumHeight)
        XCTAssertGreaterThan(QuickTranslateLayout.height(forCharacters: 300), QuickTranslateLayout.minimumHeight)
        XCTAssertEqual(QuickTranslateLayout.height(forCharacters: 50_000), QuickTranslateLayout.maximumHeight)
    }

    // MARK: Rendering

    private let margin: CGFloat = 20

    /// Renders inside a transparent margin and returns how many margin pixels were painted (overflow).
    @MainActor
    private func paintedMargin(_ view: some View, content: CGSize) throws -> Int {
        let size = NSSize(width: content.width + margin * 2, height: content.height + margin * 2)
        let host = view.padding(margin).environment(\.colorScheme, .dark)
        let bitmap = try renderTestBitmap(AnyView(host), size: size, scale: 2)
        let scale = CGFloat(bitmap.pixelsWide) / size.width
        let inner = CGRect(x: margin * scale, y: margin * scale, width: content.width * scale, height: content.height * scale)
        var painted = 0
        var inside = 0
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide {
                let alpha = bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0
                if alpha <= 0.01 { continue }
                if inner.contains(CGPoint(x: x, y: y)) { inside += 1 } else { painted += 1 }
            }
        }
        XCTAssertGreaterThan(inside, 0, "nothing was drawn")
        return painted
    }

    @MainActor
    private func barItems(_ count: Int, url: Bool = false) -> [SelectionBarItem] {
        var items: [SelectionBarItem] = url ? [.open(.url(URL(string: "https://example.com")!))] : []
        let builtIns: [SelectionBarButton] = [.copy, .search, .translate, .shelf]
        for button in builtIns where items.count < count - 1 { items.append(.builtIn(button)) }
        while items.count < count - 1 { items.append(.builtIn(.copy)) }
        items.append(.builtIn(.more))
        return items
    }

    @MainActor
    func testBarRendersInsideItsBoundsForThreeFiveAndSevenButtons() throws {
        for count in [3, 5, 7] {
            let items = barItems(count)
            let size = SelectionBarLayout.size(itemCount: items.count)
            let overflow = try paintedMargin(SelectionBarView(items: items, animated: false).frame(width: size.width, height: size.height), content: size)
            XCTAssertEqual(overflow, 0, "\(count) buttons overflowed")
        }
        let urlItems = barItems(6, url: true)
        XCTAssertEqual(urlItems.first?.id, "open")
        let size = SelectionBarLayout.size(itemCount: urlItems.count)
        XCTAssertEqual(try paintedMargin(SelectionBarView(items: urlItems, animated: false).frame(width: size.width, height: size.height), content: size), 0)
    }

    @MainActor
    private func popoverOverflow(_ model: QuickTranslateModel) throws -> Int {
        let size = CGSize(width: QuickTranslateLayout.width, height: model.preferredHeight)
        return try paintedMargin(QuickTranslateView(model: model, hostsTranslation: false), content: size)
    }

    @MainActor
    func testTranslatePopoverRendersInsideItsBoundsForEveryState() throws {
        let short = "Hello world"
        let long = String(repeating: "Bu çok uzun bir cümledir ve kutuya sığmayacak kadar uzun sürer. ", count: 40)
        XCTAssertEqual(try popoverOverflow(QuickTranslateModel(sourceText: short, phase: .translated("Merhaba dünya"))), 0)
        XCTAssertEqual(try popoverOverflow(QuickTranslateModel(sourceText: long, phase: .translated(long), target: "en", detected: "tr")), 0)
        XCTAssertEqual(try popoverOverflow(QuickTranslateModel(sourceText: short, phase: .loading)), 0)
        XCTAssertEqual(try popoverOverflow(QuickTranslateModel(sourceText: short, phase: .unavailable)), 0)
        XCTAssertEqual(try popoverOverflow(QuickTranslateModel(sourceText: short, phase: .needsDownload)), 0)
        XCTAssertEqual(try popoverOverflow(QuickTranslateModel(sourceText: short, phase: .failed("Ağ yok"))), 0)
    }
}
