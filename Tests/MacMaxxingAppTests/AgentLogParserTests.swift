import AppKit
import MacMaxxingCore
@testable import MacMaxxingApp
import SwiftUI
import XCTest

/// Değişen satır sayıları, oturum toplamı, gizlilik ve genişleyen ajan kartı.
@MainActor
final class AgentLogParserTests: LocalizedTestCase {
    private func jsonl(_ lines: [String]) -> Data { Data(lines.joined(separator: "\n").utf8) }

    private func claudeLine(_ id: String, _ name: String, input: String, at: String = "2026-11-05T10:00:00.000Z", cwd: String = "/Users/x/Projects/Demo") -> String {
        #"{"type":"assistant","timestamp":"\#(at)","cwd":"\#(cwd)","message":{"content":[{"type":"tool_use","id":"\#(id)","name":"\#(name)","input":\#(input)}]}}"#
    }

    // MARK: Satır sayıları

    func testClaudeEditCountsOldAndNewLines() {
        let data = jsonl([claudeLine("e1", "Edit", input: #"{"file_path":"/a/B.swift","old_string":"one\ntwo","new_string":"1\n2\n3\n"}"#)])
        let step = AgentLogParser.steps(fromTail: data, provider: .claude).first
        XCTAssertEqual(step?.added, 3)
        XCTAssertEqual(step?.removed, 2)
        XCTAssertEqual(step?.id, "e1")
    }

    func testClaudeMultiEditWriteAndNotebookCounts() {
        let data = jsonl([
            claudeLine("m", "MultiEdit", input: #"{"file_path":"/a/B.swift","edits":[{"old_string":"a","new_string":"a\nb"},{"old_string":"x\ny","new_string":"z"}]}"#),
            claudeLine("w", "Write", input: #"{"file_path":"/a/C.swift","content":"1\n2\n3\n4\n"}"#),
            claudeLine("n", "NotebookEdit", input: #"{"notebook_path":"/a/N.ipynb","new_source":"print(1)\nprint(2)","edit_mode":"replace"}"#),
            claudeLine("nd", "NotebookEdit", input: #"{"notebook_path":"/a/N.ipynb","new_source":"","edit_mode":"delete"}"#),
            claudeLine("r", "Read", input: #"{"file_path":"/a/D.swift"}"#)
        ])
        let steps = AgentLogParser.steps(fromTail: data, provider: .claude)
        XCTAssertEqual(steps.map { [$0.added, $0.removed] }, [[3, 3], [4, 0], [2, 0], [0, 0], [0, 0]])
        XCTAssertEqual(steps.map(\.target), ["B.swift", "C.swift", "N.ipynb", "N.ipynb", "D.swift"])
    }

    func testCodexApplyPatchCountsBodyLinesOnly() {
        let patch = "*** Begin Patch\\n*** Update File: Sources/Foo/Cart.swift\\n@@ -1,3 +1,4 @@\\n context\\n-old1\\n-old2\\n+new1\\n+new2\\n+new3\\n*** End Patch"
        let data = jsonl([#"{"timestamp":"2026-11-05T10:00:01Z","type":"response_item","payload":{"type":"custom_tool_call","name":"apply_patch","input":"\#(patch)","call_id":"c1"}}"#])
        let step = AgentLogParser.steps(fromTail: data, provider: .codex).first
        XCTAssertEqual(step?.tool, "Edit")
        XCTAssertEqual(step?.target, "Cart.swift")
        XCTAssertEqual(step?.added, 3)
        XCTAssertEqual(step?.removed, 2)
        XCTAssertEqual(step?.id, "c1")
        XCTAssertNotNil(step?.at, "Üst düzey zaman damgası okunur")
    }

    func testLineCountEdgeCases() {
        XCTAssertEqual(AgentLogParser.lineCount(nil), 0)
        XCTAssertEqual(AgentLogParser.lineCount(""), 0)
        XCTAssertEqual(AgentLogParser.lineCount("a"), 1)
        XCTAssertEqual(AgentLogParser.lineCount("a\n"), 1)
        XCTAssertEqual(AgentLogParser.lineCount("a\n\nb"), 3)
    }

    // MARK: Proje ve zaman

    func testProjectNameComesFromCwdBasenameForBothProviders() {
        let claude = AgentLogParser.parse(tail: jsonl([claudeLine("r", "Read", input: #"{"file_path":"/a/D.swift"}"#, cwd: "/Users/x/Projects/Demo App")]), provider: .claude)
        XCTAssertEqual(claude.project, "Demo App")
        let codex = AgentLogParser.parse(tail: jsonl([
            #"{"type":"turn_context","payload":{"cwd":"/Users/x/Work/Shop"}}"#,
            #"{"type":"response_item","payload":{"type":"local_shell_call","call_id":"s"}}"#
        ]), provider: .codex)
        XCTAssertEqual(codex.project, "Shop")
        XCTAssertNil(AgentLogParser.parse(tail: jsonl([#"{"type":"user"}"#]), provider: .claude).project)
    }

    // MARK: Oturum toplamı

    func testTallyDoesNotDoubleCountOverlappingTailsAndResetsPerSession() {
        func edit(_ id: String, added: Int, removed: Int) -> AgentStep {
            AgentStep(provider: .claude, tool: "Edit", target: "A.swift", added: added, removed: removed, id: id)
        }
        var tally = AgentSessionTally()
        var total = tally.ingest(key: "/s1", steps: [edit("1", added: 2, removed: 1)])
        XCTAssertEqual(total.added, 2)
        total = tally.ingest(key: "/s1", steps: [edit("1", added: 2, removed: 1), edit("2", added: 5, removed: 0)])
        XCTAssertEqual(total.added, 7)
        XCTAssertEqual(total.removed, 1)
        total = tally.ingest(key: "/s1", steps: [edit("2", added: 5, removed: 0)])
        XCTAssertEqual(total.added, 7, "Aynı çağrı yeniden sayılmaz")
        total = tally.ingest(key: "/s2", steps: [edit("9", added: 1, removed: 1)])
        XCTAssertEqual(total.added, 1)
        XCTAssertEqual(total.removed, 1)
        var stateless = AgentSessionTally()
        XCTAssertEqual(stateless.ingest(key: nil, steps: [edit("a", added: 3, removed: 0), edit("a", added: 3, removed: 0)]).added, 6)
    }

    // MARK: Etkinlik ve gizlilik

    func testActivityCarriesCountsRowsAndNeverContent() throws {
        let now = Date(timeIntervalSince1970: 2_000_000)
        let secret = #"{"file_path":"/Users/x/App/Sources/Cart.swift","old_string":"SECRET_OLD\nSECRET_OLD2","new_string":"SECRET_NEW"}"#
        var lines = (1...8).map { claudeLine("r\($0)", "Read", input: #"{"file_path":"/Users/x/App/R\#($0).swift"}"#) }
        lines.append(claudeLine("e", "Edit", input: secret, at: "2026-11-05T10:00:09.000Z"))
        lines.append(claudeLine("b", "Bash", input: #"{"command":"curl https://SECRET_URL --token SECRET_TOKEN"}"#))
        let parsed = AgentLogParser.parse(tail: jsonl(lines), provider: .claude)
        let sample = AgentSample(provider: .claude, modified: now.addingTimeInterval(-2), steps: parsed.steps, project: parsed.project, sessionKey: "/s")
        let activity = try XCTUnwrap(LiveActivityAgentsSource.activity(for: sample, now: now, total: (1, 2)))

        XCTAssertEqual(activity.trailing, .agentStep(tool: "İnternet", target: nil, added: 1, removed: 2))
        let detail = try XCTUnwrap(activity.agentDetail)
        XCTAssertEqual(detail.project, "Demo")
        XCTAssertEqual(detail.headline, "İnternetten veri alınıyor")
        XCTAssertEqual(detail.rows.count, AgentCardDetail.maximumRows)
        XCTAssertEqual(detail.rows.first?.tool, "Edit")
        XCTAssertEqual(detail.rows.first?.target, "Cart.swift")
        XCTAssertEqual(detail.rows.first?.title, "Cart.swift düzenleniyor")
        XCTAssertEqual(detail.rows.first?.added, 1)
        XCTAssertEqual(detail.rows.first?.removed, 2)
        XCTAssertNotNil(detail.startedAt)
        let everything = String(describing: activity.agentDetail) + activity.detailLines.joined() + String(describing: parsed.steps)
        XCTAssertFalse(everything.contains("SECRET"))
        XCTAssertFalse(everything.contains("/Users/x/App"), "Tam yol taşınmaz")
    }

    func testActivityWithoutChangesKeepsTwoLineTrailing() throws {
        let now = Date()
        let sample = AgentSample(provider: .codex, modified: now, steps: [AgentStep(provider: .codex, tool: "Bash", target: nil)])
        XCTAssertEqual(LiveActivityAgentsSource.activity(for: sample, now: now)?.trailing, .twoLine("Komut", nil))
    }

    // MARK: Kart biçimleri

    func testCardFormatting() {
        let now = Date(timeIntervalSince1970: 10_000)
        XCTAssertEqual(AgentCardFormat.elapsed(since: now.addingTimeInterval(-65), now: now), "1:05")
        XCTAssertEqual(AgentCardFormat.elapsed(since: now.addingTimeInterval(-3_725), now: now), "1:02:05")
        XCTAssertNil(AgentCardFormat.elapsed(since: nil, now: now))
        XCTAssertEqual(AgentCardFormat.relative(now.addingTimeInterval(-2), now: now), "şimdi")
        XCTAssertEqual(AgentCardFormat.relative(now.addingTimeInterval(-30), now: now), "30 sn")
        XCTAssertEqual(AgentCardFormat.relative(now.addingTimeInterval(-180), now: now), "3 dk")
        XCTAssertEqual(AgentCardFormat.relative(now.addingTimeInterval(-7_300), now: now), "2 sa")
        XCTAssertEqual(AgentCardFormat.counts(added: 12, removed: 3), "+12 \u{2212}3")
        XCTAssertEqual(AgentCardFormat.symbol(forTool: "Edit"), "pencil")
        XCTAssertEqual(AgentCardFormat.symbol(forTool: "Bash"), "terminal")
        XCTAssertEqual(AgentCardFormat.symbol(forTool: "Mystery"), "wrench.and.screwdriver")
    }

    func testPlacementCentersOnSideAndStaysOnScreen() {
        let metrics = LiveActivityMetrics(notchWidth: 190, height: 40, earWidth: 96, hasNotch: true)
        let pill = NSRect(x: 600, y: 860, width: 400, height: 44)
        let screen = NSRect(x: 0, y: 0, width: 1_440, height: 900)
        let size = NSSize(width: 320, height: 200)
        let single = AgentDetailPlacement.frame(pillFrame: pill, metrics: metrics, hasSecondary: false, side: .leading, size: size, screenFrame: screen)
        XCTAssertEqual(single.midX, pill.midX, accuracy: 0.5)
        XCTAssertLessThan(single.maxY, pill.maxY)
        let right = AgentDetailPlacement.frame(pillFrame: pill, metrics: metrics, hasSecondary: true, side: .trailing, size: size, screenFrame: screen)
        let left = AgentDetailPlacement.frame(pillFrame: pill, metrics: metrics, hasSecondary: true, side: .leading, size: size, screenFrame: screen)
        XCTAssertGreaterThan(right.midX, left.midX)
        let edge = AgentDetailPlacement.frame(pillFrame: NSRect(x: 1_300, y: 860, width: 400, height: 44), metrics: metrics, hasSecondary: false, side: .leading, size: size, screenFrame: screen)
        XCTAssertLessThanOrEqual(edge.maxX, screen.maxX - 4)
    }

    // MARK: Çizim: taşma yok

    private func sampleDetail(rows: Int, approval: Bool = false, long: Bool = false) -> AgentCardDetail {
        let target = long ? "AVeryLongFileNameThatKeepsGoingAndGoingForever+Extensions+More.swift" : "Cart.swift"
        let now = Date()
        return AgentCardDetail(
            providerName: "Claude",
            project: long ? "an-extremely-long-project-folder-name-that-must-truncate" : "Demo",
            startedAt: now.addingTimeInterval(-3_725),
            added: 12_345, removed: 6_789,
            rows: (0..<rows).map {
                AgentCardRow(tool: $0 == 0 ? "NotebookEdit" : "Edit", target: target, added: 120 + $0, removed: 33,
                             at: now.addingTimeInterval(Double(-$0 * 40)), title: "\(target) düzenleniyor", count: $0 + 1)
            },
            approval: approval ? AgentApprovalPrompt(id: "x", tool: "Bash", target: long ? target : "git", queued: 2) : nil,
            headline: long ? "Uzun bir açıklama: ajan tüm kart görünümünü yeniden düzenliyor ve testleri çalıştırıyor, ardından derliyor" : "Testler çalıştırılıyor",
            plan: AgentPlan(done: 3, total: 7, current: "Kart yazılıyor"),
            summary: long ? "12 dosya değişti · 48 komut · 120 dosya okundu" : "2 dosya değişti · 4 komut",
            provider: .claude
        )
    }

    private func assertFits(_ detail: AgentCardDetail, name: String, file: StaticString = #filePath, line: UInt = #line) throws {
        let view = AgentDetailCardView(detail: detail, tint: .orange)
        let inner = AgentDetailCardView.width - AgentDetailCardView.padding * 2
        let measured = NSHostingView(rootView: view.content(now: Date()).frame(width: inner))
        let budget = AgentDetailCardView.height(for: detail) - AgentDetailCardView.padding * 2
        XCTAssertLessThanOrEqual(measured.fittingSize.height, budget + 0.5, "\(name): içerik kart yüksekliğini aşıyor", file: file, line: line)
        let size = NSSize(width: AgentDetailCardView.width, height: AgentDetailCardView.height(for: detail))
        let rep = try renderTestBitmap(AnyView(view), size: size, scale: 1, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.3)
        var lit = 0
        for x in 0..<rep.pixelsWide {
            for y in 0..<rep.pixelsHigh {
                if let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.5,
                   color.redComponent + color.greenComponent + color.blueComponent > 1.2 { lit += 1 }
            }
        }
        XCTAssertGreaterThan(lit, 50, "\(name): kart boş çizildi", file: file, line: line)
        if let dir = ProcessInfo.processInfo.environment["LIVE_PREVIEW_DIR"], let data = rep.representation(using: .png, properties: [:]) {
            try FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
            try data.write(to: URL(fileURLWithPath: dir).appendingPathComponent("agent-detail-\(name).png"))
        }
    }

    func testExpandedCardFitsOneStep() throws { try assertFits(sampleDetail(rows: 1), name: "one") }
    func testExpandedCardFitsSixSteps() throws { try assertFits(sampleDetail(rows: 6), name: "six") }
    func testExpandedCardFitsLongNames() throws { try assertFits(sampleDetail(rows: 6, long: true), name: "long") }
    func testExpandedCardFitsPendingApproval() throws {
        try assertFits(sampleDetail(rows: 0, approval: true), name: "approval-empty")
        try assertFits(sampleDetail(rows: 3, approval: true, long: true), name: "approval-long")
    }

    func testPillTwoLineWithCountsRenders() throws {
        let activity = LiveActivity(
            id: "agents.live", kind: .agents, priority: 18, leading: .symbol("sparkles"),
            trailing: .agentStep(tool: "Edit", target: "CartStore.swift", added: 1_204, removed: 88),
            tint: .orange, accessibilityLabel: "x"
        )
        let metrics = LiveActivityMetrics(notchWidth: 190, height: 40, earWidth: 96, hasNotch: true)
        let size = metrics.windowSize
        let rep = try renderTestBitmap(
            AnyView(LiveActivityPill(activity: activity, secondary: nil, expanded: true, metrics: metrics)),
            size: size, scale: 1, appearance: NSAppearance(named: .darkAqua), settleSeconds: 0.2
        )
        // Sağ kulakçığın dış kenarında içerik taşmamalı: son 2 pt sütun boş (siyah ya da saydam).
        for x in (rep.pixelsWide - 12)..<(rep.pixelsWide - 5) {
            for y in 0..<rep.pixelsHigh {
                guard let color = rep.colorAt(x: x, y: y)?.usingColorSpace(.deviceRGB), color.alphaComponent > 0.5 else { continue }
                XCTAssertLessThan(color.redComponent + color.greenComponent + color.blueComponent, 0.6, "Sayılar kulakçığı taşıyor")
            }
        }
    }
}
