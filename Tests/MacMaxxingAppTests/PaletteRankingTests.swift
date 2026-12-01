import XCTest
@testable import MacMaxxingApp
import MacMaxxingCore

@MainActor
final class PaletteRankingTests: LocalizedTestCase {
    private func command(_ id: String, _ title: String, subtitle: String = "") -> PaletteCommand {
        PaletteCommand(id: id, title: title, subtitle: subtitle, symbol: "star", action: {})
    }

    private func usage(now: Date = Date(timeIntervalSince1970: 1_000_000)) -> PaletteUsageStore {
        let suite = "PaletteRankingTests-\(UUID().uuidString)"
        let defaults = InMemoryTestDefaults(suiteName: suite)!
        return PaletteUsageStore(store: FeatureDefaults(featureID: "command-palette", defaults: defaults), now: { now })
    }

    // MARK: Fuzzy matching

    func testMatchKindsAreOrdered() {
        let title = "Application audio"
        let exact = PaletteFuzzyMatcher.score("application audio", title: title)
        let prefix = PaletteFuzzyMatcher.score("appl", title: title)
        let word = PaletteFuzzyMatcher.score("aud", title: title)
        let initials = PaletteFuzzyMatcher.score("aa", title: title)
        let subsequence = PaletteFuzzyMatcher.score("apaud", title: title)
        XCTAssertGreaterThan(exact, prefix)
        XCTAssertGreaterThan(prefix, word)
        XCTAssertGreaterThan(word, initials)
        XCTAssertGreaterThan(initials, subsequence)
        XCTAssertGreaterThan(subsequence, 0)
    }

    func testUnrelatedQueryDoesNotMatch() {
        XCTAssertEqual(PaletteFuzzyMatcher.score("xyz", title: "Application audio"), 0)
        XCTAssertEqual(PaletteFuzzyMatcher.score("", title: "Application audio"), 0)
    }

    func testTurkishFolding() {
        XCTAssertGreaterThan(PaletteFuzzyMatcher.score("ayarlari", title: "Ayarları dışa aktar"), 0)
        XCTAssertGreaterThan(PaletteFuzzyMatcher.score("ISIK", title: "Işık"), 0)
    }

    func testMultiWordQueryMatchesWordStartsInAnyOrder() {
        XCTAssertGreaterThan(PaletteFuzzyMatcher.score("aud app", title: "Application audio"), 0)
    }

    func testSubtitleOnlyMatchScoresBelowTitleMatch() {
        let viaSubtitle = PaletteFuzzyMatcher.score("volume", title: "Application audio", secondary: "Adjust each app's volume")
        let viaTitle = PaletteFuzzyMatcher.score("volume", title: "Volume", secondary: "")
        XCTAssertGreaterThan(viaSubtitle, 0)
        XCTAssertGreaterThan(viaTitle, viaSubtitle)
    }

    // MARK: Usage

    func testRecordedCommandsBecomeRecents() {
        let store = usage()
        let commands = [command("a", "Alpha"), command("b", "Beta"), command("c", "Gamma")]
        store.record("b")
        store.record("b")
        store.record("c")
        let rows = PaletteRecents.rows(from: commands, usage: store)
        XCTAssertEqual(rows.map(\.id), ["recent:b", "recent:c"])
        XCTAssertEqual(rows.first?.section, L10n.tr("Son kullanılanlar"))
    }

    func testRecentRowAndSecondaryCountForTheirCommand() {
        let store = usage()
        store.record("recent:b")
        store.record("b#secondary")
        XCTAssertEqual(store.entries["b"]?.count, 2)
    }

    func testCalculatorIsNotRemembered() {
        let store = usage()
        store.record("calculator")
        XCTAssertTrue(store.entries.isEmpty)
    }

    func testOldUseFades() {
        var now = Date(timeIntervalSince1970: 1_000_000)
        let suite = "PaletteRankingTests-\(UUID().uuidString)"
        let store = PaletteUsageStore(store: FeatureDefaults(featureID: "command-palette", defaults: InMemoryTestDefaults(suiteName: suite)!),
                                      now: { now })
        store.record("a")
        let fresh = store.frecency("a")
        now = now.addingTimeInterval(40 * 86_400)
        XCTAssertLessThan(store.frecency("a"), fresh)
    }

    func testHabitBreaksNearTie() {
        let store = usage()
        let commands = [command("one", "Audio output"), command("two", "Audio input")]
        for _ in 0..<5 { store.record("two") }
        let ranked = PaletteCommandRanking.rank(commands, query: "audio", usage: store)
        XCTAssertEqual(ranked.first?.command.id, "two")
    }

    func testHabitDoesNotBeatMuchBetterMatch() {
        let store = usage()
        let commands = [command("exact", "Notes"), command("loose", "Quick snippets for notebooks")]
        for _ in 0..<50 { store.record("loose") }
        let ranked = PaletteCommandRanking.rank(commands, query: "notes", usage: store)
        XCTAssertEqual(ranked.first?.command.id, "exact")
    }

    func testExactAliasBeatsTitlePrefixEvenWithHabit() {
        let store = usage()
        let read = PaletteCommand(id: "read", title: "Ekrandan metin ve QR oku", subtitle: "Bir alan seç",
                                  symbol: "text.viewfinder", aliases: ["ocr"], action: {})
        let commands = [command("ocr.history", "OCR geçmişi"), read]
        for _ in 0..<50 { store.record("ocr.history") }
        let ranked = PaletteCommandRanking.rank(commands, query: "OCR", usage: store)
        XCTAssertEqual(ranked.first?.command.id, "read")
        XCTAssertGreaterThanOrEqual(ranked.first?.score ?? 0, Double(PaletteCommandRanking.strongMatch))
        // Only the exact alias counts: a longer query falls back to normal matching.
        let history = PaletteCommandRanking.rank(commands, query: "ocr geç", usage: store)
        XCTAssertEqual(history.first?.command.id, "ocr.history")
    }

    func testStrongMatchesLeadBeforeProviders() {
        let merged = PaletteResultMerger.merge(calculator: nil, leadingMatches: [command("s", "S")],
                                               providerResults: [[command("p", "P")]],
                                               staticMatches: [command("w", "W")])
        XCTAssertEqual(merged.map(\.id), ["s", "p", "w"])
    }

    func testScrimIsStrongestOnClearGlass() {
        XCTAssertGreaterThan(PaletteGlassStyle.scrimOpacity(material: .clear, density: 0.6),
                             PaletteGlassStyle.scrimOpacity(material: .deep, density: 0.6))
        XCTAssertEqual(PaletteGlassStyle.scrimOpacity(material: .solid, density: 1), 0)
        XCTAssertEqual(PaletteGlassStyle.scrimOpacity(material: .clear, density: 0), 0)
    }
}
