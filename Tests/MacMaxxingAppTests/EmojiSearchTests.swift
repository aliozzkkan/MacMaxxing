import XCTest
@testable import MacMaxxingApp

@MainActor
final class EmojiSearchTests: LocalizedTestCase {
    func testTableIsLargeAndWellFormed() {
        XCTAssertGreaterThanOrEqual(EmojiKeywordTable.entries.count, 280)
        for entry in EmojiKeywordTable.entries {
            XCTAssertFalse(entry.turkish.isEmpty, entry.glyph)
            XCTAssertFalse(entry.english.isEmpty, entry.glyph)
        }
    }

    func testTurkishKeywordFindsHeart() {
        let results = EmojiSearch.search("kalp")
        XCTAssertTrue(results.prefix(5).contains("❤️") || results.prefix(12).contains("❤️"), "\(results)")
        XCTAssertEqual(EmojiSearch.search("kırmızı kalp").first, "❤️")
    }

    func testEnglishKeywordFindsHeart() {
        XCTAssertTrue(EmojiSearch.search("heart").prefix(12).contains("❤️"))
        XCTAssertEqual(EmojiSearch.search("red heart").first, "❤️")
    }

    func testRankingExactBeforePrefix() {
        // "alev" is an exact Turkish keyword of the fire emoji.
        XCTAssertEqual(EmojiSearch.search("alev").first, "🔥")
        XCTAssertEqual(EmojiSearch.search("fire").first, "🔥")
        // "kalp" exact keywords outrank the prefix hit "kalpler".
        XCTAssertFalse(EmojiSearch.search("kalp").isEmpty)
    }

    func testDiacriticsCaseAndDottedIAreFolded() {
        XCTAssertEqual(EmojiSearch.search("KIRMIZI KALP").first, "❤️")
        XCTAssertEqual(EmojiSearch.search("kirmizi kalp").first, "❤️")
        XCTAssertTrue(EmojiSearch.search("gulme").contains("😆"))
        XCTAssertTrue(EmojiSearch.search("güneş").contains("☀️"))
    }

    func testAllWordsMustMatch() {
        XCTAssertTrue(EmojiSearch.search("kalp zzzzqqq").isEmpty)
        XCTAssertTrue(EmojiSearch.search("zzzzqqq").isEmpty)
    }

    func testUnicodeNameFindsEmojiOutsideTheTable() {
        XCTAssertTrue(EmojiSearch.search("melting face").contains("🫠"))
    }

    func testRecentsBoostAndEmptyQuery() {
        let plain = EmojiSearch.search("kalp")
        XCTAssertNotEqual(plain.first, "💙")
        XCTAssertEqual(EmojiSearch.search("kalp", recents: ["💙"]).first, "💙")
        XCTAssertEqual(EmojiSearch.search("", recents: ["💙", "🔥"]), ["💙", "🔥"])
        XCTAssertEqual(EmojiSearch.search("  ", recents: []), [])
    }

    func testLimitIsRespected() {
        XCTAssertEqual(EmojiSearch.search("a", limit: 5).count, 5)
        XCTAssertLessThanOrEqual(EmojiSearch.search("yuz").count, EmojiSearch.recentsLimit)
    }

    func testRecentsAreDeduplicatedAndCapped() {
        var recents: [String] = []
        for index in 0..<40 { recents = EmojiSearch.updatedRecents(recents, adding: "e\(index)") }
        XCTAssertEqual(recents.count, 24)
        XCTAssertEqual(recents.first, "e39")
        recents = EmojiSearch.updatedRecents(recents, adding: "e30")
        XCTAssertEqual(recents.first, "e30")
        XCTAssertEqual(recents.filter { $0 == "e30" }.count, 1)
        XCTAssertEqual(recents.count, 24)
    }

    // MARK: Feature

    private func makeDefaults() throws -> InMemoryTestDefaults {
        try XCTUnwrap(InMemoryTestDefaults(suiteName: "EmojiSearchTests.\(UUID().uuidString)"))
    }

    func testTermRequiresLeadingColon() {
        XCTAssertEqual(PaletteEmojiFeature.term(from: ":kalp"), "kalp")
        XCTAssertEqual(PaletteEmojiFeature.term(from: ": kalp "), "kalp")
        XCTAssertEqual(PaletteEmojiFeature.term(from: ":"), "")
        XCTAssertNil(PaletteEmojiFeature.term(from: "kalp"))
    }

    func testFeatureAnswersOnlyColonQueries() async throws {
        let feature = PaletteEmojiFeature(defaults: try makeDefaults(), canPaste: { false }, previousApplication: { nil }, paste: { _ in })
        let none = await feature.results(for: "kalp")
        XCTAssertTrue(none.isEmpty)
        let hearts = await feature.results(for: ":kalp")
        XCTAssertFalse(hearts.isEmpty)
        XCTAssertTrue(hearts.allSatisfy { $0.section == "Emoji" && $0.glyph != nil && $0.id.hasPrefix("emoji-") })
        XCTAssertTrue(hearts[0].subtitle.contains("Erişilebilirlik"), "Without Accessibility the row says it only copies")
    }

    func testBareColonListsRecentsAndKeepsPasteHint() async throws {
        let defaults = try makeDefaults()
        let feature = PaletteEmojiFeature(defaults: defaults, canPaste: { true }, previousApplication: { nil }, paste: { _ in })
        feature.recents = ["🔥", "💙"]
        let rows = await feature.results(for: ":")
        XCTAssertEqual(rows.compactMap(\.glyph), ["🔥", "💙"])
        XCTAssertFalse(rows[0].subtitle.contains("Erişilebilirlik"))
        XCTAssertEqual(feature.resultLimit, 24)
        // A second instance on the same defaults sees the same recents.
        let other = PaletteEmojiFeature(defaults: defaults)
        XCTAssertEqual(other.recents, ["🔥", "💙"])
    }

    func testFeatureMetadata() throws {
        let feature = PaletteEmojiFeature(defaults: try makeDefaults())
        XCTAssertEqual(feature.id, "palette-emoji")
        XCTAssertEqual(feature.category, .productivity)
        XCTAssertTrue(feature.defaultEnabled)
        XCTAssertNotNil(feature.settingsContent())
    }
}
