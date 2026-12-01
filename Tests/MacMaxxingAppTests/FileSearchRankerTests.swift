import XCTest
@testable import MacMaxxingApp

@MainActor
final class FileSearchRankerTests: LocalizedTestCase {
    private let home = "/Users/test"

    private func item(_ path: String, used: TimeInterval? = nil, modified: TimeInterval? = nil) -> FileMetadataItem {
        FileMetadataItem(path: path, displayName: (path as NSString).lastPathComponent,
                         lastUsed: used.map { Date(timeIntervalSince1970: $0) },
                         modified: modified.map { Date(timeIntervalSince1970: $0) })
    }

    private func paths(_ items: [FileMetadataItem]) -> [String] { items.map(\.path) }

    // MARK: Triggers

    func testTriggers() {
        XCTAssertNil(FileSearchRanker.term(from: "ab"))
        XCTAssertNil(FileSearchRanker.term(from: ""))
        XCTAssertEqual(FileSearchRanker.term(from: "abc"), "abc")
        XCTAssertEqual(FileSearchRanker.term(from: "  rapor "), "rapor")
        XCTAssertEqual(FileSearchRanker.term(from: "'a"), "a")
        XCTAssertEqual(FileSearchRanker.term(from: "' fatura"), "fatura")
        XCTAssertNil(FileSearchRanker.term(from: "'"))
        XCTAssertEqual(FileSearchRanker.term(from: "f rapor"), "rapor")
        XCTAssertEqual(FileSearchRanker.term(from: "F Rapor"), "Rapor")
        XCTAssertNil(FileSearchRanker.term(from: "f "))
        XCTAssertEqual(FileSearchRanker.term(from: "fatura"), "fatura")
        XCTAssertNil(FileSearchRanker.term(from: ":kalp"))
    }

    // MARK: Filtering

    func testLibraryHiddenAndBuildFoldersAreSkipped() {
        let items = [
            item("/Users/test/Documents/rapor.pdf"),
            item("/Users/test/Library/Caches/rapor.cache"),
            item("/Users/test/.config/rapor.md"),
            item("/Users/test/proj/node_modules/pkg/rapor.js"),
            item("/Users/test/proj/.build/debug/rapor.o"),
            item("/Users/test/proj/DerivedData/rapor.swiftmodule"),
            item("/Users/test/proj/build/rapor.bin"),
            item("/Applications/Foo.app/Contents/Resources/rapor.txt"),
            item("/Users/test/Desktop/rapor.txt")
        ]
        XCTAssertEqual(Set(paths(FileSearchRanker.rank(items, term: "rapor", home: home))),
                       ["/Users/test/Documents/rapor.pdf", "/Users/test/Desktop/rapor.txt"])
    }

    func testHiddenFilesCanBeIncluded() {
        let items = [item("/Users/test/.config/rapor.md"), item("/Users/test/Documents/rapor.pdf")]
        XCTAssertEqual(FileSearchRanker.rank(items, term: "rapor", includeHidden: true, home: home).count, 2)
        XCTAssertEqual(FileSearchRanker.rank(items, term: "rapor", includeHidden: false, home: home).count, 1)
    }

    func testAnApplicationItselfIsStillFound() {
        let items = [item("/Applications/Notes.app")]
        XCTAssertEqual(paths(FileSearchRanker.rank(items, term: "notes", home: home)), ["/Applications/Notes.app"])
    }

    func testLibraryOutsideHomeIsNotTreatedAsUserLibrary() {
        XCTAssertFalse(FileSearchRanker.isExcluded(path: "/Users/test/Documents/Library/x.txt", home: home, includeHidden: false))
        XCTAssertTrue(FileSearchRanker.isExcluded(path: "/Users/test/Library/x.txt", home: home, includeHidden: false))
    }

    // MARK: Matching

    func testMatchIsCaseAndDiacriticInsensitive() {
        let items = [item("/Users/test/Documents/Fatura Şubat.pdf"), item("/Users/test/Documents/IŞIK.txt"),
                     item("/Users/test/Documents/başka.txt")]
        XCTAssertEqual(paths(FileSearchRanker.rank(items, term: "subat", home: home)), ["/Users/test/Documents/Fatura Şubat.pdf"])
        XCTAssertEqual(paths(FileSearchRanker.rank(items, term: "ışık", home: home)), ["/Users/test/Documents/IŞIK.txt"])
        XCTAssertEqual(paths(FileSearchRanker.rank(items, term: "ISIK", home: home)), ["/Users/test/Documents/IŞIK.txt"])
        XCTAssertEqual(paths(FileSearchRanker.rank(items, term: "FATURA", home: home)), ["/Users/test/Documents/Fatura Şubat.pdf"])
    }

    func testNonMatchesAreDropped() {
        let items = [item("/Users/test/Documents/budget.xlsx")]
        XCTAssertTrue(FileSearchRanker.rank(items, term: "rapor", home: home).isEmpty)
    }

    func testMatchScores() {
        XCTAssertEqual(FileSearchRanker.matchScore(name: "Rapor 2026.pdf", term: "rapor"), 3)
        XCTAssertEqual(FileSearchRanker.matchScore(name: "Yıllık Rapor.pdf", term: "rapor"), 2)
        XCTAssertEqual(FileSearchRanker.matchScore(name: "yillikrapor.pdf", term: "rapor"), 1)
        XCTAssertEqual(FileSearchRanker.matchScore(name: "budget", term: "rapor"), 0)
    }

    // MARK: Ranking

    func testPrefixMatchesOutrankRecency() {
        let items = [
            item("/Users/test/a/yillik rapor.pdf", used: 9_000),
            item("/Users/test/b/Rapor taslak.pdf", used: 1_000),
            item("/Users/test/c/yillikrapor.pdf", used: 10_000)
        ]
        XCTAssertEqual(paths(FileSearchRanker.rank(items, term: "rapor", home: home)),
                       ["/Users/test/b/Rapor taslak.pdf", "/Users/test/a/yillik rapor.pdf", "/Users/test/c/yillikrapor.pdf"])
    }

    func testMostRecentlyUsedFirstWithinSameScore() {
        let items = [
            item("/Users/test/a/rapor eski.pdf", used: 100),
            item("/Users/test/b/rapor yeni.pdf", used: 900),
            item("/Users/test/c/rapor orta.pdf", used: 500)
        ]
        XCTAssertEqual(paths(FileSearchRanker.rank(items, term: "rapor", home: home)),
                       ["/Users/test/b/rapor yeni.pdf", "/Users/test/c/rapor orta.pdf", "/Users/test/a/rapor eski.pdf"])
    }

    func testModifiedDateIsTheFallbackForNeverOpenedFiles() {
        let items = [
            item("/Users/test/a/rapor a.pdf", modified: 100),
            item("/Users/test/b/rapor b.pdf", modified: 800),
            item("/Users/test/c/rapor c.pdf")
        ]
        XCTAssertEqual(paths(FileSearchRanker.rank(items, term: "rapor", home: home)),
                       ["/Users/test/b/rapor b.pdf", "/Users/test/a/rapor a.pdf", "/Users/test/c/rapor c.pdf"])
    }

    func testResultsAreCappedAtEightAndDeduplicated() {
        var items = (0..<30).map { item("/Users/test/d/rapor \($0).pdf", used: TimeInterval($0)) }
        items.append(items[0])
        let ranked = FileSearchRanker.rank(items, term: "rapor", home: home)
        XCTAssertEqual(ranked.count, 8)
        XCTAssertEqual(Set(paths(ranked)).count, 8)
        XCTAssertEqual(ranked.first?.path, "/Users/test/d/rapor 29.pdf")
        XCTAssertEqual(FileSearchRanker.rank(items, term: "rapor", home: home, limit: 3).count, 3)
    }

    // MARK: Feature

    func testFeatureBuildsRowsWithIconParentAndActions() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "FileSearchRankerTests.\(UUID().uuidString)"))
        let feature = PaletteFilesFeature(defaults: defaults)
        var added: [URL] = []
        var context = FeatureContext.testing(defaults: defaults)
        context.addFilesToShelf = { added += $0 }
        feature.start(context: context)
        let row = feature.command(for: item("/Users/test/Documents/rapor.pdf"))
        XCTAssertEqual(row.id, "file-/Users/test/Documents/rapor.pdf")
        XCTAssertEqual(row.title, "rapor.pdf")
        XCTAssertEqual(row.section, "Dosyalar")
        XCTAssertNotNil(row.icon)
        XCTAssertNotNil(row.secondaryAction)
        XCTAssertEqual(row.contextActions.map(\.id), ["shelf", "reveal"])
        XCTAssertTrue(row.subtitle.hasSuffix("Documents"), row.subtitle)
        row.contextActions.first { $0.id == "shelf" }?.action()
        XCTAssertEqual(added, [URL(fileURLWithPath: "/Users/test/Documents/rapor.pdf")])
    }

    func testHiddenFileSettingDefaultsOffAndPersists() throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "FileSearchRankerTests.\(UUID().uuidString)"))
        let feature = PaletteFilesFeature(defaults: defaults)
        XCTAssertFalse(feature.includesHiddenFiles)
        feature.setIncludesHiddenFiles(true)
        XCTAssertTrue(feature.includesHiddenFiles)
        XCTAssertTrue(PaletteFilesFeature(defaults: defaults).includesHiddenFiles)
        XCTAssertEqual(feature.id, "palette-files")
        XCTAssertEqual(feature.category, .productivity)
        XCTAssertTrue(feature.defaultEnabled)
        XCTAssertNotNil(feature.settingsContent())
    }

    func testShortQueriesNeverTouchSpotlight() async throws {
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: "FileSearchRankerTests.\(UUID().uuidString)"))
        let feature = PaletteFilesFeature(defaults: defaults)
        let results = await feature.results(for: "ab")
        XCTAssertTrue(results.isEmpty)
    }

    @MainActor
    func testOtherVolumeScopesLeaveOutTheStartupDisk() {
        let scopes = SpotlightFileSearch.otherVolumeScopes(home: "/Users/ali", volumes: [
            URL(fileURLWithPath: "/"), URL(fileURLWithPath: "/Volumes/T7Mac"), URL(fileURLWithPath: "/Volumes/Arsiv")
        ])
        XCTAssertEqual(scopes, ["/Volumes/Arsiv", "/Volumes/T7Mac"])
    }

    @MainActor
    func testOtherVolumeScopesSkipTheVolumeThatHoldsHome() {
        let scopes = SpotlightFileSearch.otherVolumeScopes(home: "/Volumes/Ev/ali", volumes: [
            URL(fileURLWithPath: "/"), URL(fileURLWithPath: "/Volumes/Ev")
        ])
        XCTAssertEqual(scopes, [])
    }

    @MainActor
    func testSearchWithoutScopesAsksNothing() async {
        let hits = await SpotlightFileSearch().search(term: "readme", scopes: [])
        XCTAssertTrue(hits.isEmpty)
    }

    func testFilesOnAnotherVolumeAreRankedAndBuildFoldersStayHidden() {
        let items = [
            FileMetadataItem(path: "/Volumes/T7Mac/Projects/App/README.md", displayName: "README.md"),
            FileMetadataItem(path: "/Volumes/T7Mac/Projects/App/build/dd/README.md", displayName: "README.md"),
            FileMetadataItem(path: "/Volumes/T7Mac/Projects/App/.build/README.md", displayName: "README.md")
        ]
        let ranked = FileSearchRanker.rank(items, term: "readme", home: "/Users/ali")
        XCTAssertEqual(ranked.map(\.path), ["/Volumes/T7Mac/Projects/App/README.md"])
    }
}
