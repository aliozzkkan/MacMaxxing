import XCTest
@testable import MacMaxxingApp

final class AppSearchRankerTests: XCTestCase {
    private func score(_ name: String, _ query: String) -> Int {
        AppSearchRanker.score(name: name, query: query)
    }

    func testExactBeatsPrefixBeatsWordStart() {
        XCTAssertEqual(score("Safari", "safari"), AppSearchRanker.exact)
        XCTAssertEqual(score("Safari Technology Preview", "safari"), AppSearchRanker.prefix)
        XCTAssertEqual(score("Visual Studio Code", "code"), AppSearchRanker.wordPrefix)
        XCTAssertGreaterThan(AppSearchRanker.exact, AppSearchRanker.prefix)
        XCTAssertGreaterThan(AppSearchRanker.prefix, AppSearchRanker.wordPrefix)
        XCTAssertGreaterThan(AppSearchRanker.wordPrefix, AppSearchRanker.initials)
        XCTAssertGreaterThan(AppSearchRanker.initials, AppSearchRanker.substring)
    }

    func testInitials() {
        XCTAssertEqual(score("Visual Studio Code", "vsc"), AppSearchRanker.initials)
        XCTAssertEqual(score("Safari", "vsc"), 0)
    }

    func testSubstringNeedsTwoCharacters() {
        XCTAssertEqual(score("Terminal", "rmi"), AppSearchRanker.substring)
        XCTAssertEqual(score("Terminal", "m"), 0)
    }

    func testNoMatchAndEmptyQuery() {
        XCTAssertEqual(score("Safari", "xyz"), 0)
        XCTAssertEqual(score("Safari", ""), 0)
    }

    func testTurkishFolding() {
        XCTAssertEqual(score("İstatistik", "istatistik"), AppSearchRanker.exact)
        XCTAssertEqual(score("Işık Takip", "isik"), AppSearchRanker.prefix)
        XCTAssertEqual(score("Şifre Yöneticisi", "sifre"), AppSearchRanker.prefix)
    }

    func testRankingOrdersByScoreThenShorterName() {
        let names = ["Safari Technology Preview", "Safari", "Notes Safari"]
        let ranked = AppSearchRanker.rank(names, query: "safari", name: { $0 })
        XCTAssertEqual(ranked, ["Safari", "Safari Technology Preview", "Notes Safari"])
        let tied = AppSearchRanker.rank(["Mailbox Pro", "Mail"], query: "mai", name: { $0 })
        XCTAssertEqual(tied, ["Mail", "Mailbox Pro"])
    }

    func testBonusCanLiftRunningApp() {
        let ranked = AppSearchRanker.rank(["Code", "Code Helper Tool"], query: "code", name: { $0 },
                                          bonus: { $0 == "Code Helper Tool" ? 50 : 0 })
        XCTAssertEqual(ranked.first, "Code")
    }
}
