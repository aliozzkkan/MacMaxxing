import Darwin
import MacMaxxingCore
@testable import MacMaxxingApp
import XCTest

/// Çentikten onay: protokol, soket, yardımcı betik, aracı ve settings.json birleştirme.
/// Her şey geçici klasörlerde çalışır; gerçek `~/.claude` hiç okunmaz ya da yazılmaz.
@MainActor
final class AgentApprovalTests: LocalizedTestCase {
    nonisolated(unsafe) private var cleanup: [URL] = []

    override func tearDown() {
        cleanup.forEach { try? FileManager.default.removeItem(at: $0) }
        cleanup = []
        super.tearDown()
    }

    /// Soket yolu sınırı (104 bayt) nedeniyle kısa bir geçici klasör.
    private func tempFolder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("aa-\(UUID().uuidString.prefix(6))", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        cleanup.append(url)
        return url
    }

    // MARK: Protokol

    func testRequestRoundTripAndSanitizing() throws {
        let request = AgentApprovalRequest(tool: "Edit", target: "Cart.swift", session: "abc123")
        let line = AgentApprovalProtocol.encode(request)
        XCTAssertEqual(line, "REQ\tEdit\tCart.swift\tabc123\n")
        XCTAssertEqual(AgentApprovalProtocol.decode(Data(line.utf8)), request)

        let dirty = AgentApprovalProtocol.decode(Data("REQ\tBa\u{07}sh\trm\u{1B}[0m\t\n".utf8))
        XCTAssertEqual(dirty, AgentApprovalRequest(tool: "Bash", target: "rm[0m", session: nil))
        let long = AgentApprovalProtocol.decode(Data(("REQ\t" + String(repeating: "T", count: 80) + "\t" + String(repeating: "f", count: 400) + "\ts\n").utf8))
        XCTAssertEqual(long?.tool.count, AgentApprovalProtocol.toolLimit)
        XCTAssertEqual(long?.target?.count, AgentApprovalProtocol.targetLimit)
        let bidi = AgentApprovalProtocol.decode(Data("REQ\tBash\trm \u{202E}fdp.txt\u{200B}\t\n".utf8))
        XCTAssertEqual(bidi?.target, "rm fdp.txt")
    }

    func testMalformedRequestsAreRejected() {
        XCTAssertNil(AgentApprovalProtocol.decode(Data()))
        XCTAssertNil(AgentApprovalProtocol.decode(Data("HELLO\tEdit\n".utf8)))
        XCTAssertNil(AgentApprovalProtocol.decode(Data("REQ\t\t\t\n".utf8)))
        XCTAssertNil(AgentApprovalProtocol.decode(Data("REQ".utf8)))
        XCTAssertNil(AgentApprovalProtocol.decode(Data(repeating: UInt8(ascii: "a"), count: AgentApprovalProtocol.maximumLineBytes + 1)))
    }

    func testReplyEncodingAndHookOutputIsDocumentedShape() throws {
        XCTAssertEqual(AgentApprovalProtocol.encode(reply: .allow), "allow\n")
        XCTAssertEqual(AgentApprovalProtocol.encode(reply: nil), "none\n")
        XCTAssertEqual(AgentApprovalProtocol.decode(reply: Data("deny\n".utf8)), .deny)
        XCTAssertNil(AgentApprovalProtocol.decode(reply: Data("none\n".utf8)))
        XCTAssertNil(AgentApprovalProtocol.decode(reply: Data("allow-all".utf8)))

        for (decision, behavior) in [(AgentApprovalDecision.allow, "allow"), (.deny, "deny")] {
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(AgentApprovalProtocol.hookOutput(for: decision).utf8)) as? [String: Any])
            let output = try XCTUnwrap(object["hookSpecificOutput"] as? [String: Any])
            XCTAssertEqual(output["hookEventName"] as? String, "PermissionRequest")
            XCTAssertEqual((output["decision"] as? [String: Any])?["behavior"] as? String, behavior)
        }
    }

    // MARK: Yardımcı betik + soket (uçtan uca, geçici soket)

    private struct HelperRun { var stdout: String; var status: Int32; var seconds: TimeInterval }

    private func runHelper(script: URL, stdin: String, wait: Int = 5, home: String? = nil) throws -> HelperRun {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path]
        var environment = ProcessInfo.processInfo.environment
        environment[AgentApprovalHelper.waitEnvironmentKey] = String(wait)
        if let home { environment["HOME"] = home }
        process.environment = environment
        let input = Pipe(), output = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = Pipe()
        let started = Date()
        // The helper may exit before reading stdin (missing socket): a write to the closed pipe must
        // fail quietly instead of killing the test process with SIGPIPE.
        signal(SIGPIPE, SIG_IGN)
        try process.run()
        try? input.fileHandleForWriting.write(contentsOf: Data(stdin.utf8))
        try? input.fileHandleForWriting.close()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return HelperRun(stdout: String(decoding: data, as: UTF8.self), status: process.terminationStatus, seconds: Date().timeIntervalSince(started))
    }

    private final class Recorder: @unchecked Sendable {
        private let lock = NSLock()
        private var items: [AgentApprovalRequest] = []
        func add(_ item: AgentApprovalRequest) { lock.withLock { items.append(item) } }
        var all: [AgentApprovalRequest] { lock.withLock { items } }
    }

    func testHelperRelaysMinimalSummaryAndPrintsDecision() throws {
        let folder = try tempFolder()
        let script = try AgentApprovalHelper.write(in: folder)
        let recorder = Recorder()
        let answer = ManagedAnswer(.allow)
        let server = AgentApprovalSocketServer(socketURL: folder.appendingPathComponent(AgentApprovalHelper.socketName)) { request, reply in
            recorder.add(request)
            reply(answer.value)
        }
        try server.start()
        defer { server.stop() }

        let attributes = try FileManager.default.attributesOfItem(atPath: folder.appendingPathComponent(AgentApprovalHelper.socketName).path)
        XCTAssertEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)

        let edit = #"{"session_id":"sess-123456789012345","hook_event_name":"PermissionRequest","tool_name":"Edit","tool_input":{"file_path":"/Users/x/SECRET_DIR/Cart.swift","old_string":"SECRET_BODY","new_string":"y"}}"#
        let allowed = try runHelper(script: script, stdin: edit)
        XCTAssertEqual(allowed.stdout, AgentApprovalProtocol.hookOutput(for: .allow))
        XCTAssertEqual(allowed.status, 0)

        answer.value = .deny
        let bash = #"{"session_id":"s2","tool_name":"Bash","tool_input":{"command":"  rm -rf /tmp/SECRET_ARGUMENT --force","description":"d"}}"#
        let denied = try runHelper(script: script, stdin: bash)
        XCTAssertEqual(denied.stdout, AgentApprovalProtocol.hookOutput(for: .deny))

        let requests = recorder.all
        XCTAssertEqual(requests.map(\.tool), ["Edit", "Bash"])
        XCTAssertEqual(requests.map(\.target), ["/Users/x/SECRET_DIR/Cart.swift", "rm -rf /tmp/SECRET_ARGUMENT --force"])
        XCTAssertEqual(requests.first?.session, "sess-1234567")
        XCTAssertFalse(String(describing: requests).contains("SECRET_BODY"), "Dosya içeriği soketten geçmez")
    }

    func testHelperSendsFullCommandHomeAbbreviatedPathAndBoundedTargets() throws {
        let folder = try tempFolder()
        let script = try AgentApprovalHelper.write(in: folder)
        let recorder = Recorder()
        let server = AgentApprovalSocketServer(socketURL: folder.appendingPathComponent(AgentApprovalHelper.socketName)) { request, reply in
            recorder.add(request)
            reply(.allow)
        }
        try server.start()
        defer { server.stop() }

        let home = "/Users/fixture"
        _ = try runHelper(script: script, stdin: #"{"session_id":"s","tool_name":"Write","tool_input":{"file_path":"/Users/fixture/Projects/App/Main.swift","content":"x"}}"#, home: home)
        let longPath = "/Users/fixture/" + String(repeating: "d/", count: 300) + "End.swift"
        _ = try runHelper(script: script, stdin: #"{"session_id":"s","tool_name":"Edit","tool_input":{"file_path":"\#(longPath)"}}"#, home: home)
        let longCommand = "echo " + String(repeating: "a", count: 400) + " && rm -rf ~"
        _ = try runHelper(script: script, stdin: #"{"session_id":"s","tool_name":"Bash","tool_input":{"command":"\#(longCommand)"}}"#, home: home)
        _ = try runHelper(script: script, stdin: #"{"session_id":"s","tool_name":"Bash","tool_input":{"command":"ls\ttab\nnext"}}"#, home: home)

        let targets = recorder.all.map(\.target)
        XCTAssertEqual(targets.count, 4)
        XCTAssertEqual(targets[0], "~/Projects/App/Main.swift")
        XCTAssertTrue(targets[1]?.hasPrefix("...") == true)
        XCTAssertTrue(targets[1]?.hasSuffix("End.swift") == true)
        XCTAssertLessThanOrEqual(targets[1]?.count ?? 999, AgentApprovalProtocol.targetLimit)
        XCTAssertTrue(targets[2]?.hasPrefix("echo aaa") == true)
        XCTAssertTrue(targets[2]?.hasSuffix("...") == true)
        XCTAssertLessThanOrEqual(targets[2]?.count ?? 999, AgentApprovalProtocol.targetLimit)
        XCTAssertEqual(targets[3], "ls tab next")
    }

    private final class ManagedAnswer: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: AgentApprovalDecision?
        init(_ value: AgentApprovalDecision?) { stored = value }
        var value: AgentApprovalDecision? {
            get { lock.withLock { stored } }
            set { lock.withLock { stored = newValue } }
        }
    }

    func testHelperPrintsNothingWhenNoAnswerSocketMissingOrInputInvalid() throws {
        let folder = try tempFolder()
        let script = try AgentApprovalHelper.write(in: folder)
        let input = #"{"session_id":"s","tool_name":"Bash","tool_input":{"command":"ls"}}"#

        // Soket yok: hemen çık, hiçbir şey yazdırma.
        let missing = try runHelper(script: script, stdin: input)
        XCTAssertEqual(missing.stdout, "")
        XCTAssertEqual(missing.status, 0)

        // Uygulama yanıtsız bırakır (sunucu zaman aşımı): "none" → sessiz.
        let server = AgentApprovalSocketServer(socketURL: folder.appendingPathComponent(AgentApprovalHelper.socketName), replyTimeout: 1) { _, _ in }
        try server.start()
        defer { server.stop() }
        let silent = try runHelper(script: script, stdin: input)
        XCTAssertEqual(silent.stdout, "")
        XCTAssertEqual(silent.status, 0)
        XCTAssertLessThan(silent.seconds, 8)

        // Sunucu hiç yanıt vermezse yardımcının kendi bekleme süresi sınırlar.
        let stalled = AgentApprovalSocketServer(socketURL: folder.appendingPathComponent(AgentApprovalHelper.socketName), replyTimeout: 30) { _, _ in }
        server.stop()
        try stalled.start()
        defer { stalled.stop() }
        let timedOut = try runHelper(script: script, stdin: input, wait: 1)
        XCTAssertEqual(timedOut.stdout, "")
        XCTAssertEqual(timedOut.status, 0)
        XCTAssertLessThan(timedOut.seconds, 6, "Bekleme süresi sonunda kendiliğinden çıkar")

        // Bozuk girdi.
        let garbage = try runHelper(script: script, stdin: "not json at all")
        XCTAssertEqual(garbage.stdout, "")
        XCTAssertEqual(garbage.status, 0)
    }

    func testServerRejectsOversizedAndMalformedLinesAndStops() throws {
        let folder = try tempFolder()
        let socket = folder.appendingPathComponent("s.sock")
        let called = Recorder()
        let server = AgentApprovalSocketServer(socketURL: socket, replyTimeout: 1) { request, reply in called.add(request); reply(.allow) }
        try server.start()
        XCTAssertTrue(server.isRunning)

        func exchange(_ text: String) -> String {
            let fd = Darwin.socket(AF_UNIX, SOCK_STREAM, 0)
            defer { close(fd) }
            var address = sockaddr_un()
            address.sun_family = sa_family_t(AF_UNIX)
            let capacity = MemoryLayout.size(ofValue: address.sun_path)
            withUnsafeMutablePointer(to: &address.sun_path) { $0.withMemoryRebound(to: CChar.self, capacity: capacity) { _ = strlcpy($0, socket.path, capacity) } }
            let connected = withUnsafePointer(to: &address) { $0.withMemoryRebound(to: sockaddr.self, capacity: 1) { connect(fd, $0, socklen_t(MemoryLayout<sockaddr_un>.size)) } }
            guard connected == 0 else { return "connect-failed" }
            _ = text.withCString { Darwin.write(fd, $0, strlen($0)) }
            var buffer = [UInt8](repeating: 0, count: 64)
            let count = read(fd, &buffer, 64)
            return count > 0 ? String(decoding: buffer.prefix(count), as: UTF8.self) : ""
        }

        XCTAssertEqual(exchange("garbage\n"), "")
        XCTAssertEqual(exchange(String(repeating: "x", count: 5_000) + "\n"), "")
        XCTAssertTrue(called.all.isEmpty)
        XCTAssertEqual(exchange("REQ\tRead\tA.swift\ts\n"), "allow\n")
        XCTAssertEqual(called.all.count, 1)

        server.stop()
        XCTAssertFalse(server.isRunning)
        XCTAssertFalse(FileManager.default.fileExists(atPath: socket.path))
    }

    func testSocketPathTooLongIsRejected() {
        let long = URL(fileURLWithPath: "/tmp/" + String(repeating: "a", count: 120) + "/s.sock")
        let server = AgentApprovalSocketServer(socketURL: long) { _, _ in }
        XCTAssertThrowsError(try server.start()) { XCTAssertEqual($0 as? AgentApprovalSocketError, .pathTooLong) }
    }

    func testScriptIsWrittenOnlyInsideGivenFolderWithOwnerOnlyMode() throws {
        let folder = try tempFolder()
        let script = try AgentApprovalHelper.write(in: folder)
        XCTAssertEqual(script.deletingLastPathComponent().path, folder.path)
        let mode = (try FileManager.default.attributesOfItem(atPath: script.path)[.posixPermissions] as? NSNumber)?.intValue
        XCTAssertEqual(mode, 0o700)
        let text = try String(contentsOf: script, encoding: .utf8)
        XCTAssertFalse(text.contains(".claude"), "Betik ~/.claude içine yazmaz")
        XCTAssertFalse(text.contains("\"behavior\":\"allow\"") && !text.contains("case \"$REPLY\""), "Koşulsuz onay yok")
    }

    // MARK: Aracı

    func testBrokerPostsHighPriorityActivityAnswersAndExpires() throws {
        let center = LiveActivityCenter()
        center.update(preferences: NotchExtrasPreferences(liveActivitiesEnabled: true, enabledLiveActivities: Set(LiveActivityKind.allCases)))
        var now = Date()
        let broker = AgentApprovalBroker(center: center, timeout: 25, clock: { now })
        let replies = ReplyLog()

        broker.receive(AgentApprovalRequest(tool: "Bash", target: "git", session: "s"), reply: replies.sink("a"))
        let activity = try XCTUnwrap(center.visible)
        XCTAssertEqual(activity.id, AgentApprovalBroker.activityID)
        XCTAssertGreaterThan(activity.priority, LiveActivityAgentsSource.priority)
        XCTAssertEqual(activity.agentDetail?.approval?.tool, "Bash")
        XCTAssertEqual(activity.agentDetail?.approval?.target, "git")
        XCTAssertEqual(activity.expiresAt, now.addingTimeInterval(25))

        broker.receive(AgentApprovalRequest(tool: "Edit", target: "A.swift", session: "s"), reply: replies.sink("b"))
        XCTAssertEqual(center.visible?.agentDetail?.approval?.queued, 1)

        let firstID = try XCTUnwrap(center.visible?.agentDetail?.approval?.id)
        broker.answer(id: "unknown", allow: true)
        XCTAssertTrue(replies.entries.isEmpty)
        broker.answer(id: firstID, allow: true)
        XCTAssertEqual(replies.entries, ["a:allow"])
        XCTAssertEqual(center.visible?.agentDetail?.approval?.tool, "Edit")

        now = now.addingTimeInterval(26)
        broker.expireStale()
        XCTAssertEqual(replies.entries, ["a:allow", "b:none"], "Süresi dolan istek yanıtsız düşer")
        XCTAssertNil(center.visible)

        broker.receive(AgentApprovalRequest(tool: "Write", target: nil, session: nil), reply: replies.sink("c"))
        broker.shutdown()
        XCTAssertEqual(replies.entries.last, "c:none")
        XCTAssertNil(center.visible)
    }

    private final class ReplyLog: @unchecked Sendable {
        private let lock = NSLock()
        private var log: [String] = []
        var entries: [String] { lock.withLock { log } }
        func sink(_ name: String) -> AgentApprovalServerReply {
            { decision in self.lock.withLock { self.log.append("\(name):\(decision?.rawValue ?? "none")") } }
        }
    }

    func testFeatureIsOptInDeveloperAndRegistered() {
        let feature = AgentApprovalsFeature()
        XCTAssertEqual(feature.id, "agent-approvals")
        XCTAssertFalse(feature.defaultEnabled)
        XCTAssertEqual(feature.category, .developer)
        XCTAssertEqual(feature.title, "Çentikten ajan onayı")
        XCTAssertTrue(FeatureRegistry.makeAll().contains { $0.id == "agent-approvals" })
    }

    // MARK: settings.json birleştirme (yalnızca geçici dosyalar)

    private func readJSON(_ url: URL) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    private let command = "'/tmp/x y/MacMaxxing/agent-approvals/agent-approval-hook.sh'"

    func testInstallPreservesOtherKeysAndHooksCreatesBackupAndIsIdempotent() throws {
        let folder = try tempFolder()
        let settings = folder.appendingPathComponent("settings.json")
        let original = #"{"model":"opus","permissions":{"allow":["Bash(ls)"]},"hooks":{"PreToolUse":[{"matcher":"Bash","hooks":[{"type":"command","command":"/usr/local/bin/audit"}]}],"PermissionRequest":[{"matcher":"Write","hooks":[{"type":"command","command":"/usr/local/bin/other"}]}]}}"#
        try original.write(to: settings, atomically: true, encoding: .utf8)
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        XCTAssertFalse(ClaudeHookSettingsInstaller.isInstalled(settingsURL: settings))
        let outcome = try ClaudeHookSettingsInstaller.install(settingsURL: settings, command: command, now: now)
        XCTAssertTrue(outcome.changed)
        let backup = try XCTUnwrap(outcome.backupURL)
        XCTAssertEqual(try String(contentsOf: backup, encoding: .utf8), original, "Yedek özgün içeriktir")
        XCTAssertTrue(backup.lastPathComponent.hasPrefix("settings.json.macmaxxing-backup-"))
        XCTAssertEqual(backup.deletingLastPathComponent().path, settings.deletingLastPathComponent().path)

        let merged = try readJSON(settings)
        XCTAssertEqual(merged["model"] as? String, "opus")
        XCTAssertEqual((merged["permissions"] as? [String: Any])?["allow"] as? [String], ["Bash(ls)"])
        let hooks = try XCTUnwrap(merged["hooks"] as? [String: Any])
        XCTAssertEqual((hooks["PreToolUse"] as? [[String: Any]])?.count, 1)
        let groups = try XCTUnwrap(hooks["PermissionRequest"] as? [[String: Any]])
        XCTAssertEqual(groups.count, 2, "Mevcut kanca korunur, bizimki eklenir")
        let ours = try XCTUnwrap((groups.last?["hooks"] as? [[String: Any]])?.first)
        XCTAssertEqual(ours["command"] as? String, command)
        XCTAssertEqual(ours["timeout"] as? Int, AgentApprovalProtocol.hookTimeoutSeconds)
        XCTAssertGreaterThan(AgentApprovalProtocol.hookTimeoutSeconds, AgentApprovalProtocol.helperWaitSeconds)
        XCTAssertTrue(ClaudeHookSettingsInstaller.isInstalled(settingsURL: settings))

        let again = try ClaudeHookSettingsInstaller.install(settingsURL: settings, command: command, now: now.addingTimeInterval(60))
        XCTAssertFalse(again.changed)
        XCTAssertNil(again.backupURL)
        XCTAssertEqual(((try readJSON(settings))["hooks"] as? [String: Any])?["PermissionRequest"].flatMap { $0 as? [[String: Any]] }?.count, 2)
    }

    func testRemoveDeletesOnlyOurEntryAndCleansEmptyContainers() throws {
        let folder = try tempFolder()
        let settings = folder.appendingPathComponent("settings.json")
        try #"{"hooks":{"PermissionRequest":[{"matcher":"Write","hooks":[{"type":"command","command":"/usr/local/bin/other"}]}]},"theme":"dark"}"#
            .write(to: settings, atomically: true, encoding: .utf8)
        try ClaudeHookSettingsInstaller.install(settingsURL: settings, command: command)
        let removal = try ClaudeHookSettingsInstaller.remove(settingsURL: settings, now: Date().addingTimeInterval(5))
        XCTAssertTrue(removal.changed)
        XCTAssertNotNil(removal.backupURL)
        let after = try readJSON(settings)
        XCTAssertEqual(after["theme"] as? String, "dark")
        let groups = try XCTUnwrap((after["hooks"] as? [String: Any])?["PermissionRequest"] as? [[String: Any]])
        XCTAssertEqual(groups.count, 1)
        XCTAssertEqual(((groups[0]["hooks"] as? [[String: Any]])?.first)?["command"] as? String, "/usr/local/bin/other")
        XCTAssertFalse(ClaudeHookSettingsInstaller.isInstalled(settingsURL: settings))
        XCTAssertFalse(try ClaudeHookSettingsInstaller.remove(settingsURL: settings).changed, "Tekrar kaldırmak değişiklik yapmaz")

        // Yalnızca bizim girdimiz varsa boş kapsayıcılar da temizlenir.
        let solo = folder.appendingPathComponent("solo.json")
        try ClaudeHookSettingsInstaller.install(settingsURL: solo, command: command)
        try ClaudeHookSettingsInstaller.remove(settingsURL: solo)
        XCTAssertNil(try readJSON(solo)["hooks"])
    }

    func testInstallOnMissingFileCreatesItWithoutBackupAndRefusesBrokenJSON() throws {
        let folder = try tempFolder()
        let fresh = folder.appendingPathComponent("sub/settings.json")
        let outcome = try ClaudeHookSettingsInstaller.install(settingsURL: fresh, command: command)
        XCTAssertTrue(outcome.changed)
        XCTAssertNil(outcome.backupURL)
        XCTAssertTrue(ClaudeHookSettingsInstaller.isInstalled(settingsURL: fresh))

        let broken = folder.appendingPathComponent("broken.json")
        try "{ not json".write(to: broken, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try ClaudeHookSettingsInstaller.install(settingsURL: broken, command: command)) {
            XCTAssertEqual($0 as? ClaudeHookSettingsError, .unreadableSettings)
        }
        XCTAssertEqual(try String(contentsOf: broken, encoding: .utf8), "{ not json", "Bozuk dosya değiştirilmez")

        let odd = folder.appendingPathComponent("odd.json")
        try #"{"hooks":["x"]}"#.write(to: odd, atomically: true, encoding: .utf8)
        XCTAssertThrowsError(try ClaudeHookSettingsInstaller.install(settingsURL: odd, command: command)) {
            XCTAssertEqual($0 as? ClaudeHookSettingsError, .unexpectedStructure)
        }
    }

    func testSnippetShowsExactlyWhatIsAdded() throws {
        let snippet = ClaudeHookSettingsInstaller.snippet(command: command)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(snippet.utf8)) as? [String: Any])
        let groups = try XCTUnwrap((object["hooks"] as? [String: Any])?["PermissionRequest"] as? [[String: Any]])
        XCTAssertEqual(groups.count, 1)
        XCTAssertTrue(snippet.contains("agent-approval-hook.sh"))
        XCTAssertEqual(ClaudeHookSettingsInstaller.command(forScript: URL(fileURLWithPath: "/a b/it's/x.sh")), "'/a b/it'\\''s/x.sh'")
    }
}
