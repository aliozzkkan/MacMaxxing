import Foundation
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// Cursor, Gemini CLI, Copilot CLI ve OpenCode günlükleri (fixture verisiyle).
final class AgentLogParserProvidersTests: XCTestCase {
    private func jsonl(_ lines: [String]) -> Data { Data(lines.joined(separator: "\n").utf8) }

    // MARK: Cursor

    func testCursorProseOnlyTranscriptYieldsNoStepsButToolUseIsParsed() {
        let prose = jsonl([
            #"{"role":"user","message":{"content":[{"type":"text","text":"SECRET PROMPT /Users/x/App"}]}}"#,
            #"{"role":"assistant","message":{"content":[{"type":"text","text":"SECRET REPLY"}]}}"#
        ])
        XCTAssertTrue(AgentLogParser.parse(tail: prose, provider: .cursor).steps.isEmpty)

        let tools = jsonl([
            #"{"role":"assistant","message":{"content":[{"type":"tool_use","id":"c1","name":"StrReplace","input":{"path":"/Users/x/App/Cart.swift","old_string":"a\nb","new_string":"1\n2\n3"}}]}}"#,
            #"{"role":"assistant","message":{"content":[{"type":"tool_use","id":"c2","name":"Shell","input":{"command":"rm -rf SECRET"}}]}}"#
        ])
        let steps = AgentLogParser.parse(tail: tools, provider: .cursor).steps
        XCTAssertEqual(steps.map(\.text), ["Edit Cart.swift", "Bash"])
        XCTAssertEqual([steps[0].added, steps[0].removed], [3, 2])
    }

    func testCursorProjectNameFromSlug() {
        XCTAssertEqual(AgentLogParser.cursorProjectName(slug: "Users-ali-RefereeRank"), "RefereeRank")
        XCTAssertEqual(AgentLogParser.cursorProjectName(slug: "Users-ali-Desktop-APP-Nebu"), "APP-Nebu")
        XCTAssertNil(AgentLogParser.cursorProjectName(slug: "var-folders-y-abc"))
    }

    // MARK: Gemini CLI

    func testGeminiDocumentToolCallsAndFunctionCalls() throws {
        let doc = #"""
        {"sessionId":"s","messages":[
          {"id":"1","timestamp":"2026-11-05T10:00:00.000Z","type":"user","content":"SECRET PROMPT"},
          {"id":"2","timestamp":"2026-11-05T10:00:01.000Z","type":"gemini","content":"SECRET REPLY","toolCalls":[
            {"id":"t1","name":"read_file","args":{"file_path":"/Users/x/App/Package.swift"}},
            {"id":"t2","name":"replace","args":{"file_path":"/Users/x/App/Cart.swift","old_string":"SECRET_OLD","new_string":"x\ny"}},
            {"id":"t3","name":"write_file","args":{"file_path":"/Users/x/App/New.swift","content":"1\n2\n3\n"}},
            {"id":"t4","name":"run_shell_command","args":{"command":"curl SECRET_URL"}}
          ]},
          {"role":"model","parts":[{"functionCall":{"name":"web_search","args":{"query":"SECRET"}}}]}
        ]}
        """#
        let tail = AgentLogParser.parse(tail: Data(doc.utf8), provider: .gemini)
        XCTAssertEqual(tail.steps.map(\.text), ["Read Package.swift", "Edit Cart.swift", "Write New.swift", "Bash", "web_search"])
        XCTAssertEqual(tail.steps.map { [$0.added, $0.removed] }, [[0, 0], [2, 1], [3, 0], [0, 0], [0, 0]])
        XCTAssertEqual(tail.steps.first?.id, "t1")
        XCTAssertNotNil(tail.steps.first?.at)
        XCTAssertNil(tail.project)
    }

    // MARK: Copilot CLI

    func testCopilotEventsAndProject() {
        let data = jsonl([
            #"{"type":"session.start","data":{"context":{"cwd":"/Users/x/Work/Shop"}}}"#,
            #"{"type":"user.message","data":{"content":"SECRET PROMPT"}}"#,
            #"{"type":"tool.execution_start","timestamp":"2026-11-05T10:00:00Z","data":{"toolCallId":"k1","toolName":"view","arguments":{"path":"/Users/x/Work/Shop/Cart.swift"}}}"#,
            #"{"type":"tool.execution_start","data":{"toolCallId":"k2","toolName":"edit","arguments":{"path":"/Users/x/Work/Shop/Cart.swift","old_str":"a","new_str":"b\nc"}}}"#,
            #"{"type":"tool.execution_start","data":{"toolCallId":"k3","toolName":"create","arguments":{"path":"/Users/x/Work/Shop/N.swift","file_text":"1\n2"}}}"#,
            #"{"type":"tool.execution_start","data":{"toolCallId":"k4","toolName":"bash","arguments":{"command":"echo SECRET"}}}"#,
            #"{"type":"tool.execution_complete","data":{"toolCallId":"k4","result":"SECRET"}}"#
        ])
        let tail = AgentLogParser.parse(tail: data, provider: .copilot)
        XCTAssertEqual(tail.project, "Shop")
        XCTAssertEqual(tail.steps.map(\.text), ["Read Cart.swift", "Edit Cart.swift", "Write N.swift", "Bash"])
        XCTAssertEqual(tail.steps.map { [$0.added, $0.removed] }, [[0, 0], [2, 1], [2, 0], [0, 0]])
        XCTAssertEqual(tail.steps.map(\.id), ["k1", "k2", "k3", "k4"])
        XCTAssertNotNil(tail.steps.first?.at)
    }

    // MARK: OpenCode

    func testOpenCodePartsAreParsed() {
        let data = jsonl([
            #"{"type":"tool","tool":"read","callID":"o1","state":{"input":{"filePath":"/Users/x/App/Package.swift"},"time":{"start":1762336800000}}}"#,
            #"{"type":"tool","tool":"edit","callID":"o2","state":{"input":{"filePath":"/Users/x/App/Cart.swift","oldString":"SECRET\nOLD","newString":"n1\nn2\nn3"}}}"#,
            #"{"type":"tool","tool":"write","id":"prt_3","state":{"input":{"filePath":"/Users/x/App/W.swift","content":"1\n2\n3\n4"}}}"#,
            #"{"type":"tool","tool":"bash","callID":"o4","state":{"input":{"command":"SECRET"}}}"#,
            #"{"type":"text","text":"SECRET REPLY"}"#
        ])
        let steps = AgentLogParser.parse(tail: data, provider: .opencode).steps
        XCTAssertEqual(steps.map(\.text), ["Read Package.swift", "Edit Cart.swift", "Write W.swift", "Bash"])
        XCTAssertEqual(steps.map { [$0.added, $0.removed] }, [[0, 0], [3, 2], [4, 0], [0, 0]])
        XCTAssertEqual(steps.map(\.id), ["o1", "o2", "prt_3", "o4"])
        XCTAssertEqual(steps.first?.at, Date(timeIntervalSince1970: 1_762_336_800))
    }

    // MARK: Gizlilik

    func testNoProviderLeaksPathsOrMessageText() {
        let fixtures: [(AgentProvider, Data)] = [
            (.cursor, jsonl([#"{"role":"assistant","message":{"content":[{"type":"tool_use","name":"Write","input":{"path":"/Users/x/SECRET_DIR/A.swift","content":"SECRET_BODY"}},{"type":"text","text":"SECRET_TEXT"}]}}"#])),
            (.gemini, Data(#"{"messages":[{"type":"gemini","content":"SECRET_TEXT","toolCalls":[{"id":"1","name":"write_file","args":{"file_path":"/Users/x/SECRET_DIR/A.swift","content":"SECRET_BODY"}},{"id":"2","name":"run_shell_command","args":{"command":"SECRET_CMD /Users/x"}}]}]}"#.utf8)),
            (.copilot, jsonl([#"{"type":"tool.execution_start","data":{"toolCallId":"1","toolName":"create","arguments":{"path":"/Users/x/SECRET_DIR/A.swift","file_text":"SECRET_BODY"}}}"#,
                              #"{"type":"tool.execution_start","data":{"toolCallId":"2","toolName":"bash","arguments":{"command":"SECRET_CMD /Users/x"}}}"#])),
            (.opencode, jsonl([#"{"type":"tool","tool":"write","callID":"1","state":{"input":{"filePath":"/Users/x/SECRET_DIR/A.swift","content":"SECRET_BODY"}}}"#,
                               #"{"type":"tool","tool":"bash","callID":"2","state":{"input":{"command":"SECRET_CMD /Users/x"}}}"#]))
        ]
        for (provider, data) in fixtures {
            let steps = AgentLogParser.parse(tail: data, provider: provider).steps
            XCTAssertFalse(steps.isEmpty, "\(provider)")
            for step in steps {
                XCTAssertFalse(step.text.contains("/"), "\(provider): \(step.text)")
                XCTAssertFalse(step.text.contains("SECRET"), "\(provider): \(step.text)")
            }
            XCTAssertFalse(String(describing: steps).contains("SECRET"), "\(provider)")
        }
    }

    // MARK: Bulucu

    private func makeHome() throws -> (home: URL, now: Date) {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("agent-home-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: home) }
        return (home, Date())
    }

    @discardableResult
    private func write(_ text: String, to url: URL, age: TimeInterval, now: Date) throws -> URL {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try text.write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.modificationDate: now.addingTimeInterval(-age)], ofItemAtPath: url.path)
        return url
    }

    func testLocatesCursorTranscript() throws {
        let (home, now) = try makeHome()
        let file = home.appendingPathComponent(".cursor/projects/Users-ali-Demo/agent-transcripts/abc/abc.jsonl")
        try write(#"{"role":"assistant","message":{"content":[{"type":"text","text":"SECRET"}]}}"#, to: file, age: 3, now: now)
        let sample = try XCTUnwrap(AgentLogLocator.sample(home: home, now: now))
        XCTAssertEqual(sample.provider, .cursor)
        XCTAssertEqual(sample.project, "Demo")
        XCTAssertEqual(sample.steps.map(\.tool), [L10n.tr("Çalışıyor")], "Düz metin dökümü yalnızca etkinlik gösterir")
        XCTAssertNil(sample.steps.first?.target)
    }

    func testLocatesGeminiSession() throws {
        let (home, now) = try makeHome()
        let doc = #"{"messages":[{"type":"gemini","toolCalls":[{"id":"1","name":"write_file","args":{"file_path":"/x/Out.swift","content":"a\nb"}}]}]}"#
        try write(doc, to: home.appendingPathComponent(".gemini/tmp/h1/chats/session-2026-11-05.json"), age: 4, now: now)
        try write("{}", to: home.appendingPathComponent(".gemini/tmp/h1/chats/notes.json"), age: 1, now: now)
        let sample = try XCTUnwrap(AgentLogLocator.sample(home: home, now: now))
        XCTAssertEqual(sample.provider, .gemini)
        XCTAssertEqual(sample.steps.map(\.text), ["Write Out.swift"])
        XCTAssertEqual(sample.steps.first?.added, 2)
    }

    func testLocatesCopilotEvents() throws {
        let (home, now) = try makeHome()
        let events = #"{"type":"tool.execution_start","data":{"toolCallId":"1","toolName":"edit","arguments":{"path":"/x/Cart.swift","old_str":"a","new_str":"b"}}}"#
        try write(events + "\n", to: home.appendingPathComponent(".copilot/session-state/sess-1/events.jsonl"), age: 5, now: now)
        try write("{}", to: home.appendingPathComponent(".copilot/logs/process.log"), age: 1, now: now)
        let sample = try XCTUnwrap(AgentLogLocator.sample(home: home, now: now))
        XCTAssertEqual(sample.provider, .copilot)
        XCTAssertEqual(sample.steps.map(\.text), ["Edit Cart.swift"])
    }

    func testLocatesOpenCodePartsFromNewestMessage() throws {
        let (home, now) = try makeHome()
        let storage = home.appendingPathComponent(".local/share/opencode/storage")
        try write(#"{"id":"ses_1","directory":"/Users/x/Work/Shop"}"#, to: storage.appendingPathComponent("session/proj/ses_1.json"), age: 5, now: now)
        try write("{}", to: storage.appendingPathComponent("message/ses_1/msg_old.json"), age: 40, now: now)
        try write("{}", to: storage.appendingPathComponent("message/ses_1/msg_new.json"), age: 6, now: now)
        try write(#"{"type":"tool","tool":"read","callID":"old","state":{"input":{"filePath":"/x/Old.swift"}}}"#,
                  to: storage.appendingPathComponent("part/msg_old/prt_001.json"), age: 40, now: now)
        for index in 1...35 {
            let part = #"{"type":"tool","tool":"edit","callID":"n\#(index)","state":{"input":{"filePath":"/x/F\#(index).swift","oldString":"SECRET","newString":"a\nb"},"output":"SECRET_OUTPUT"}}"#
            try write(part, to: storage.appendingPathComponent("part/msg_new/prt_\(String(format: "%03d", index)).json"), age: 6, now: now)
        }
        try write(#"{"type":"text","text":"SECRET"}"#, to: storage.appendingPathComponent("part/msg_new/prt_099.json"), age: 5, now: now)

        let candidate = try XCTUnwrap(AgentLogLocator.newest(home: home, now: now))
        XCTAssertEqual(candidate.provider, .opencode)
        XCTAssertLessThanOrEqual(candidate.parts.count, AgentActivityPolicy.maximumOpenCodeParts)

        let sample = try XCTUnwrap(AgentLogLocator.sample(home: home, now: now))
        XCTAssertEqual(sample.project, "Shop")
        XCTAssertFalse(sample.steps.isEmpty)
        XCTAssertTrue(sample.steps.allSatisfy { $0.tool == "Edit" && $0.added == 2 && $0.removed == 1 })
        XCTAssertFalse(sample.steps.contains { $0.target == "Old.swift" })
        XCTAssertFalse(String(describing: sample).contains("SECRET"))
    }

    func testDisabledProvidersAreNotScannedAndStaleLogsIgnored() throws {
        let (home, now) = try makeHome()
        try write("{}\n", to: home.appendingPathComponent(".copilot/session-state/s/events.jsonl"), age: 3, now: now)
        try write("{}\n", to: home.appendingPathComponent(".cursor/projects/Users-a-P/agent-transcripts/x/x.jsonl"), age: 200, now: now)
        XCTAssertEqual(AgentLogLocator.newest(home: home, now: now)?.provider, .copilot)
        XCTAssertNil(AgentLogLocator.newest(home: home, now: now, enabled: [.claude, .codex, .cursor]))
        XCTAssertNil(AgentLogLocator.newest(home: home, now: now, enabled: []))
    }

    func testProviderPreferencesDefaultOnAndPersist() throws {
        let suite = "agent-provider-prefs-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(InMemoryTestDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AgentProviderPreferences(defaults: defaults)
        XCTAssertEqual(preferences.enabledProviders, Set(AgentProvider.allCases))
        preferences.setEnabled(false, for: .cursor)
        XCTAssertFalse(preferences.isEnabled(.cursor))
        XCTAssertTrue(preferences.isEnabled(.gemini))
        XCTAssertEqual(Set(AgentProvider.allCases).count, 6)
        XCTAssertEqual(Set(AgentProvider.allCases.map(\.displayName)).count, 6)
    }
}
