import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// Ajan adımlarının kullanıcıya dönük cümleleri: komut türü, plan, açıklamalar, uygulama ve gizlilik.
@MainActor
final class AgentNarrationTests: LocalizedTestCase {
    private func jsonl(_ lines: [String]) -> Data { Data(lines.joined(separator: "\n").utf8) }

    // MARK: Komut türü

    func testCommandClassifier() {
        let cases: [(String, AgentCommandKind)] = [
            ("swift test --filter Agent", .test),
            ("cd App && npm run test:unit", .test),
            ("xcodebuild -scheme App build", .build),
            ("bash -lc 'swift build 2>&1 | tail'", .build),
            ("cd /x && git status --short", .git),
            ("FOO=1 gh pr view", .git),
            ("npm install", .install),
            ("brew upgrade", .install),
            ("ls -la /tmp", .inspect),
            ("cd a; grep -rn foo .", .inspect),
            ("curl -s https://example.com", .network),
            ("python3 run.py", .run)
        ]
        for (command, kind) in cases {
            XCTAssertEqual(AgentCommandClassifier.kind(command), kind, command)
        }
        XCTAssertEqual(AgentCommandClassifier.kind(arguments: ["bash", "-lc", "git log"]), .git)
        XCTAssertNil(AgentCommandClassifier.kind(nil))
    }

    // MARK: Plan

    func testPlanParsingAcrossShapes() {
        let claude = AgentPlan.parse(["todos": [
            ["content": "Kodu oku", "status": "completed", "activeForm": "Kod okunuyor"],
            ["content": "Kartı yaz", "status": "in_progress", "activeForm": "Kart yazılıyor"],
            ["content": "Test et", "status": "pending"]
        ]])
        XCTAssertEqual(claude, AgentPlan(done: 1, total: 3, current: "Kart yazılıyor"))

        let codex = AgentPlan.parse(["plan": [["step": "a", "status": "completed"], ["step": "b", "status": "completed"]]])
        XCTAssertEqual(codex, AgentPlan(done: 2, total: 2, current: nil))
        XCTAssertEqual(codex?.fraction, 1)

        let checklist = AgentPlan.parse(["todos": "- [x] one\n- [ ] two\n- [ ] three"])
        XCTAssertEqual(checklist, AgentPlan(done: 1, total: 3, current: "Two"))
        XCTAssertNil(AgentPlan.parse(["other": 1]))
    }

    // MARK: Sağlayıcılar

    func testEveryProviderGetsDescriptionsAndCommandKinds() {
        let claude = AgentLogParser.parse(tail: jsonl([
            #"{"type":"assistant","entrypoint":"cli","message":{"content":[{"type":"tool_use","id":"1","name":"Bash","input":{"command":"swift test SECRET_CMD","description":"Ajan testlerini çalıştırır"}}]}}"#
        ]), provider: .claude)
        let codex = AgentLogParser.parse(tail: jsonl([
            #"{"type":"session_meta","payload":{"originator":"Codex Desktop"}}"#,
            #"{"type":"response_item","payload":{"type":"function_call","name":"exec_command","arguments":"{\"cmd\":\"git commit -m SECRET_CMD\"}","call_id":"1"}}"#
        ]), provider: .codex)
        let cursor = AgentLogParser.parse(tail: jsonl([
            #"{"role":"assistant","message":{"content":[{"type":"tool_use","id":"1","name":"run_terminal_cmd","input":{"command":"npm install SECRET_CMD","explanation":"Install dependencies"}}]}}"#
        ]), provider: .cursor)
        let gemini = AgentLogParser.parse(tail: Data(
            #"{"messages":[{"toolCalls":[{"id":"1","name":"run_shell_command","args":{"command":"make SECRET_CMD","description":"Build the app"}}]}]}"#.utf8
        ), provider: .gemini)
        let copilot = AgentLogParser.parse(tail: jsonl([
            #"{"type":"tool.execution_start","data":{"toolCallId":"1","toolName":"bash","arguments":{"command":"ls SECRET_CMD","description":"List files"}}}"#
        ]), provider: .copilot)
        let opencode = AgentLogParser.parse(tail: jsonl([
            #"{"type":"tool","tool":"bash","callID":"1","state":{"input":{"command":"curl SECRET_CMD","description":"Fetch the page"}}}"#
        ]), provider: .opencode)

        XCTAssertEqual(claude.steps.first?.note, "Ajan testlerini çalıştırır")
        XCTAssertEqual(claude.steps.first?.command, .test)
        XCTAssertEqual(claude.host, .terminal)
        XCTAssertEqual(codex.steps.first?.command, .git)
        XCTAssertNil(codex.steps.first?.note)
        XCTAssertEqual(codex.host, .codexDesktop)
        XCTAssertEqual(cursor.steps.first?.note, "Install dependencies")
        XCTAssertEqual(cursor.steps.first?.command, .install)
        XCTAssertEqual(gemini.steps.first?.note, "Build the app")
        XCTAssertEqual(gemini.steps.first?.command, .build)
        XCTAssertEqual(copilot.steps.first?.note, "List files")
        XCTAssertEqual(copilot.steps.first?.command, .inspect)
        XCTAssertEqual(opencode.steps.first?.note, "Fetch the page")
        XCTAssertEqual(opencode.steps.first?.command, .network)

        for tail in [claude, codex, cursor, gemini, copilot, opencode] {
            XCTAssertFalse(String(describing: tail).contains("SECRET_CMD"), "Komut metni taşınmaz: \(tail)")
        }
    }

    func testPlanToolsAcrossProviders() {
        let claude = AgentLogParser.parse(tail: jsonl([
            #"{"type":"assistant","message":{"content":[{"type":"tool_use","id":"1","name":"TodoWrite","input":{"todos":[{"content":"A","status":"completed"},{"content":"B","status":"in_progress","activeForm":"B yapılıyor"}]}}]}}"#
        ]), provider: .claude)
        let codex = AgentLogParser.parse(tail: jsonl([
            #"{"type":"response_item","payload":{"type":"function_call","name":"update_plan","arguments":"{\"plan\":[{\"step\":\"a\",\"status\":\"completed\"},{\"step\":\"b\",\"status\":\"in_progress\"},{\"step\":\"c\",\"status\":\"pending\"}]}","call_id":"1"}}"#
        ]), provider: .codex)
        let opencode = AgentLogParser.parse(tail: jsonl([
            #"{"type":"tool","tool":"todowrite","callID":"1","state":{"input":{"todos":[{"content":"x","status":"completed"}]}}}"#
        ]), provider: .opencode)
        XCTAssertEqual(claude.steps.first?.plan, AgentPlan(done: 1, total: 2, current: "B yapılıyor"))
        XCTAssertEqual(codex.steps.first?.plan, AgentPlan(done: 1, total: 3, current: "B"))
        XCTAssertEqual(opencode.steps.first?.plan, AgentPlan(done: 1, total: 1, current: nil))
    }

    // MARK: Cümleler

    func testSentencesPreferNotesAndFallBackToKinds() {
        var bash = AgentStep(provider: .codex, tool: "Bash", target: nil)
        bash.command = .test
        XCTAssertEqual(AgentNarration.sentence(bash, showNotes: true), "Testler çalıştırılıyor")
        bash.note = "Ajan testlerini çalıştırır"
        XCTAssertEqual(AgentNarration.sentence(bash, showNotes: true), "Ajan testlerini çalıştırır")
        XCTAssertEqual(AgentNarration.sentence(bash, showNotes: false), "Testler çalıştırılıyor")
        XCTAssertEqual(AgentNarration.shortLabel(bash), "Testler")

        let read = AgentStep(provider: .gemini, tool: "Read", target: "Cart.swift")
        XCTAssertEqual(AgentNarration.sentence(read, showNotes: true), "Cart.swift okunuyor")
        XCTAssertEqual(AgentNarration.verb(read), "Okuyor")
        XCTAssertEqual(AgentNarration.sentence(AgentStep(provider: .copilot, tool: "web_search", target: nil), showNotes: true), "Webde arama yapılıyor")
        XCTAssertEqual(AgentNarration.sentence(AgentStep(provider: .claude, tool: "Grep", target: nil), showNotes: true), "Projede arama yapılıyor")
        XCTAssertEqual(AgentNarration.sentence(AgentStep(provider: .claude, tool: "mcp__github__create_issue", target: nil), showNotes: true), "github aracı kullanılıyor")
        XCTAssertEqual(AgentNarration.approvalSentence(tool: "Bash", target: "git"), "“git” komutunu çalıştırmak istiyor")
        XCTAssertEqual(AgentNarration.approvalSentence(tool: "Dosya alımı", target: "a.zip"), "Dosya alımı a.zip")
    }

    func testCleanFlattensAndLimitsNotes() {
        XCTAssertEqual(AgentNarration.clean("  run\nthe   tests "), "Run the tests")
        XCTAssertNil(AgentNarration.clean(" \n "))
        let long = AgentNarration.clean(String(repeating: "a", count: 200))
        XCTAssertEqual(long?.count, AgentNarration.maximumNoteLength)
        XCTAssertEqual(long?.last, "…")
    }

    func testSummaryCountsDistinctFiles() {
        let steps = [
            AgentStep(provider: .claude, tool: "Edit", target: "A.swift"),
            AgentStep(provider: .claude, tool: "Edit", target: "A.swift"),
            AgentStep(provider: .claude, tool: "Write", target: "B.swift"),
            AgentStep(provider: .claude, tool: "Bash", target: nil),
            AgentStep(provider: .claude, tool: "Read", target: "C.swift"),
            AgentStep(provider: .claude, tool: "Grep", target: nil)
        ]
        XCTAssertEqual(AgentNarration.summary(steps), "2 dosya değişti · 1 komut · 1 dosya okundu")
        XCTAssertNil(AgentNarration.summary([AgentStep(provider: .claude, tool: "TodoWrite", target: nil)]))
    }

    // MARK: Uygulama

    func testHostDetection() {
        XCTAssertEqual(AgentHost.claude(entrypoint: "claude-desktop"), .claudeDesktop)
        XCTAssertEqual(AgentHost.claude(entrypoint: "claude-vscode"), .editor)
        XCTAssertEqual(AgentHost.claude(entrypoint: "cli"), .terminal)
        XCTAssertNil(AgentHost.claude(entrypoint: "sdk-ts"))
        XCTAssertEqual(AgentHost.codex(originator: "Codex Desktop"), .codexDesktop)
        XCTAssertEqual(AgentHost.codex(originator: "codex_vscode"), .editor)
        XCTAssertEqual(AgentHost.codex(originator: "codex_cli_rs"), .terminal)
        XCTAssertEqual(AgentHost.fallback(for: .gemini), .terminal)
        XCTAssertEqual(AgentHost.fallback(for: .cursor), .cursor)
        XCTAssertEqual(AgentHostResolver.bundleIDs(host: .claudeDesktop, provider: .claude), ["com.anthropic.claudefordesktop"])
    }

    // MARK: Etkinlik

    func testActivityBuildsHeadlinePlanSummaryAndMergedRows() throws {
        let now = Date()
        var test = AgentStep(provider: .gemini, tool: "Bash", target: nil)
        test.command = .test
        var plan = AgentStep(provider: .gemini, tool: "write_todos", target: nil)
        plan.plan = AgentPlan(done: 2, total: 5, current: "Kartı bitir")
        let steps = [
            AgentStep(provider: .gemini, tool: "Read", target: "A.swift"),
            plan,
            AgentStep(provider: .gemini, tool: "Edit", target: "A.swift", added: 3, removed: 1),
            AgentStep(provider: .gemini, tool: "Edit", target: "A.swift", added: 2, removed: 0),
            test
        ]
        let sample = AgentSample(provider: .gemini, modified: now, steps: steps, project: "Demo", host: .terminal)
        let activity = try XCTUnwrap(LiveActivityAgentsSource.activity(for: sample, now: now, showNotes: true))
        let detail = try XCTUnwrap(activity.agentDetail)
        XCTAssertEqual(detail.headline, "Testler çalıştırılıyor")
        XCTAssertEqual(activity.trailing, .agentStep(tool: "Testler", target: nil, added: 5, removed: 1))
        XCTAssertEqual(detail.plan, AgentPlan(done: 2, total: 5, current: "Kartı bitir"))
        XCTAssertEqual(detail.summary, "1 dosya değişti · 1 komut · 1 dosya okundu")
        XCTAssertEqual(detail.rows.map(\.title), ["A.swift düzenleniyor", "Kartı bitir", "A.swift okunuyor"])
        XCTAssertEqual(detail.rows.first?.count, 2)
        XCTAssertEqual(detail.rows.first?.added, 5)
        XCTAssertEqual(detail.host, .terminal)
        XCTAssertEqual(activity.detailLines.first, "Testler çalıştırılıyor")

        let quiet = try XCTUnwrap(LiveActivityAgentsSource.activity(for: sample, now: now, showNotes: false)?.agentDetail)
        XCTAssertNil(quiet.plan?.current, "Açıklamalar kapalıyken plan başlığı gösterilmez")
        XCTAssertEqual(quiet.rows.map(\.title)[1], "Plan güncelleniyor")
    }
}
