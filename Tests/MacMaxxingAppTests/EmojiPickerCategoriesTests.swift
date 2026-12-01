import XCTest
@testable import MacMaxxingApp

@MainActor
final class EmojiPickerCategoriesTests: LocalizedTestCase {
    func testEveryCatalogueGlyphLandsInExactlyOneNonRecentCategory() {
        let groups = EmojiPickerCategory.catalogueGroups
        XCTAssertNil(groups[.recent])
        let all = groups.values.flatMap { $0 }
        XCTAssertEqual(all.count, EmojiSearch.catalogue.count)
        XCTAssertEqual(Set(all).count, all.count)
        XCTAssertEqual(Set(all), Set(EmojiSearch.catalogue.map(\.glyph)))
    }

    func testCategoriesKeepCatalogueOrder() {
        let order = Dictionary(uniqueKeysWithValues: EmojiSearch.catalogue.map { ($0.glyph, $0.order) })
        for (_, glyphs) in EmojiPickerCategory.catalogueGroups {
            let positions = glyphs.compactMap { order[$0] }
            XCTAssertEqual(positions, positions.sorted())
        }
    }

    func testKnownGlyphsMapToExpectedCategories() {
        XCTAssertEqual(EmojiPickerCategory.category(of: "😀"), .smileys)
        XCTAssertEqual(EmojiPickerCategory.category(of: "❤️"), .smileys)
        XCTAssertEqual(EmojiPickerCategory.category(of: "🐶"), .animals)
        XCTAssertEqual(EmojiPickerCategory.category(of: "🍕"), .food)
        XCTAssertEqual(EmojiPickerCategory.category(of: "⚽"), .activity)
        XCTAssertEqual(EmojiPickerCategory.category(of: "🚀"), .travel)
        XCTAssertEqual(EmojiPickerCategory.category(of: "💡"), .objects)
        XCTAssertEqual(EmojiPickerCategory.category(of: "🇹🇷"), .flags)
    }

    func testFlagsCategoryHoldsRegionalIndicatorPairsWhenCatalogued() {
        let hasPairs = EmojiSearch.catalogue.contains { $0.glyph.unicodeScalars.first.map { (0x1F1E6...0x1F1FF).contains($0.value) } == true }
        let flags = EmojiPickerCategory.catalogueGroups[.flags] ?? []
        if hasPairs {
            XCTAssertTrue(flags.contains { $0.unicodeScalars.count == 2 && $0.unicodeScalars.allSatisfy { (0x1F1E6...0x1F1FF).contains($0.value) } })
        }
        XCTAssertFalse(flags.isEmpty && hasPairs)
    }

    func testCategoryMetadata() {
        XCTAssertEqual(EmojiPickerCategory.allCases.count, 9)
        XCTAssertEqual(Set(EmojiPickerCategory.allCases.map(\.symbol)).count, 9)
        for category in EmojiPickerCategory.allCases { XCTAssertFalse(category.title.isEmpty) }
    }

    func testSectionsStartWithRecentsAndSkipEmptyOnes() {
        let withRecents = EmojiPickerSection.sections(recents: ["😀"], query: "")
        XCTAssertEqual(withRecents.first?.id, "recent")
        XCTAssertEqual(withRecents.first?.glyphs, ["😀"])
        XCTAssertNotEqual(EmojiPickerSection.sections(recents: [], query: "").first?.id, "recent")
        XCTAssertTrue(EmojiPickerSection.sections(recents: [], query: "").allSatisfy { !$0.glyphs.isEmpty })
    }

    func testQueryProducesSingleResultsSection() {
        let sections = EmojiPickerSection.sections(recents: [], query: "kalp")
        XCTAssertEqual(sections.map(\.id), [EmojiPickerSection.resultsID])
        XCTAssertTrue(EmojiPickerSection.sections(recents: [], query: "zzzzqqq").isEmpty)
    }

    func testNavigationMovesAcrossRowsAndSections() {
        let a = EmojiPickerSection(id: "a", title: "a", symbol: "x", glyphs: (0..<15).map(String.init))
        let b = EmojiPickerSection(id: "b", title: "b", symbol: "x", glyphs: (0..<5).map(String.init))
        let sections = [a, b]
        typealias P = EmojiPickerNavigation.Position
        XCTAssertEqual(EmojiPickerNavigation.move(from: nil, .down, in: sections, columns: 6), P(section: 0, index: 0))
        XCTAssertEqual(EmojiPickerNavigation.move(from: P(section: 0, index: 1), .down, in: sections, columns: 6), P(section: 0, index: 7))
        XCTAssertEqual(EmojiPickerNavigation.move(from: P(section: 0, index: 13), .down, in: sections, columns: 6), P(section: 1, index: 1))
        XCTAssertEqual(EmojiPickerNavigation.move(from: P(section: 1, index: 3), .up, in: sections, columns: 6), P(section: 0, index: 14))
        XCTAssertEqual(EmojiPickerNavigation.move(from: P(section: 0, index: 14), .right, in: sections, columns: 6), P(section: 1, index: 0))
        XCTAssertEqual(EmojiPickerNavigation.move(from: P(section: 0, index: 0), .left, in: sections, columns: 6), P(section: 0, index: 0))
    }
}
