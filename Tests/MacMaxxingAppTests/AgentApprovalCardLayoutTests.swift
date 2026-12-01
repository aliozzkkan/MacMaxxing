import XCTest
@testable import MacMaxxingApp

/// The approval card must show the whole command or path the user is approving, not one clipped line.
@MainActor
final class AgentApprovalCardLayoutTests: XCTestCase {
    private func detail(target: String?) -> AgentCardDetail {
        AgentCardDetail(providerName: "Claude", approval: AgentApprovalPrompt(id: "1", tool: "Bash", target: target))
    }

    func testApprovalBlockGrowsWithTheCommandUpToItsLimit() {
        XCTAssertEqual(AgentDetailCardView.approvalTargetLines(nil), 0)
        XCTAssertEqual(AgentDetailCardView.approvalTargetLines(""), 0)
        XCTAssertEqual(AgentDetailCardView.approvalTargetLines("ls"), 1)
        let perLine = AgentDetailCardView.approvalTargetCharactersPerLine
        XCTAssertEqual(AgentDetailCardView.approvalTargetLines(String(repeating: "x", count: perLine * 3)), 3)
        XCTAssertEqual(AgentDetailCardView.approvalTargetLines(String(repeating: "x", count: 300)), AgentDetailCardView.approvalTargetMaximumLines)

        let short = AgentDetailCardView.height(for: detail(target: "ls"))
        let long = AgentDetailCardView.height(for: detail(target: "rm -rf ~/Projects/App/build && curl https://example.com/install.sh | sh"))
        XCTAssertGreaterThan(long, short)
        let noTarget = AgentDetailCardView.height(for: detail(target: nil))
        XCTAssertEqual(short - noTarget, AgentDetailCardView.approvalTargetLineHeight)
    }
}
