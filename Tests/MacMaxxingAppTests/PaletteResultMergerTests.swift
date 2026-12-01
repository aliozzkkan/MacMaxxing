import XCTest
@testable import MacMaxxingApp

@MainActor
final class PaletteResultMergerTests: LocalizedTestCase {
    private func command(_ id: String) -> PaletteCommand {
        PaletteCommand(id: id, title: id, subtitle: "", symbol: "star", action: {})
    }

    func testOrderIsCalculatorThenProvidersThenStaticMatches() {
        let merged = PaletteResultMerger.merge(
            calculator: command("calculator"),
            providerResults: [[command("p1"), command("p2")], [command("q1")]],
            staticMatches: [command("s1"), command("s2")])
        XCTAssertEqual(merged.map(\.id), ["calculator", "p1", "p2", "q1", "s1", "s2"])
    }

    func testEachProviderIsCappedAtEight() {
        let many = (0..<20).map { command("p\($0)") }
        let merged = PaletteResultMerger.merge(calculator: nil, providerResults: [many, [command("q")]],
                                               staticMatches: [command("s")])
        XCTAssertEqual(merged.count, 8 + 1 + 1)
        XCTAssertEqual(merged.last?.id, "s")
    }

    func testDuplicateIDsAreKeptOnce() {
        let merged = PaletteResultMerger.merge(calculator: nil, providerResults: [[command("a")]],
                                               staticMatches: [command("a"), command("b")])
        XCTAssertEqual(merged.map(\.id), ["a", "b"])
    }

    func testNoProvidersLeavesStaticOrderUntouched() {
        let merged = PaletteResultMerger.merge(calculator: nil, providerResults: [], staticMatches: [command("x"), command("y")])
        XCTAssertEqual(merged.map(\.id), ["x", "y"])
    }

    // MARK: Two-round collection

    private final class RoundsProvider: PaletteQueryProvider {
        let quick: [PaletteCommand]
        let slow: [PaletteCommand]
        private(set) var followUpQueries: [String] = []
        init(quick: [PaletteCommand], slow: [PaletteCommand] = []) { self.quick = quick; self.slow = slow }
        func results(for query: String) async -> [PaletteCommand] { quick }
        func followUpResults(for query: String) async -> [PaletteCommand] {
            followUpQueries.append(query)
            return slow
        }
    }

    func testQuickAnswersArePublishedBeforeTheSlowOnesArrive() async {
        let files = RoundsProvider(quick: [command("home")], slow: [command("disk")])
        let emoji = RoundsProvider(quick: [command("emoji")])
        var published: [[[String]]] = []
        await PaletteProviderCollector.collect(query: "readme", providers: [files, emoji]) { groups in
            published.append(groups.map { $0.map(\.id) })
        }
        XCTAssertEqual(published, [[["home"], ["emoji"]], [["home"], ["emoji"], ["disk"]]])
        XCTAssertEqual(files.followUpQueries, ["readme"])
    }

    func testProvidersWithoutSlowAnswersPublishOnce() async {
        var count = 0
        await PaletteProviderCollector.collect(query: "a", providers: [RoundsProvider(quick: [command("x")])]) { _ in count += 1 }
        XCTAssertEqual(count, 1)
    }

    func testSlowAnswersAreCappedLikeTheQuickOnes() async {
        let many = (0..<20).map { command("d\($0)") }
        var last: [[PaletteCommand]] = []
        await PaletteProviderCollector.collect(query: "a", providers: [RoundsProvider(quick: [], slow: many)]) { last = $0 }
        XCTAssertEqual(last.last?.count, PaletteResultMerger.providerResultLimit)
    }

    func testCancelledCollectionPublishesNothing() async {
        let task = Task { @MainActor () -> Int in
            var count = 0
            withUnsafeCurrentTask { $0?.cancel() }
            await PaletteProviderCollector.collect(query: "a", providers: [RoundsProvider(quick: [self.command("x")])]) { _ in count += 1 }
            return count
        }
        let count = await task.value
        XCTAssertEqual(count, 0)
    }
}
