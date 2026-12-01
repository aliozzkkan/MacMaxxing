import Foundation

// Cursor, Gemini CLI, GitHub Copilot CLI ve OpenCode günlüklerinin ayrıştırılması ve bulunması.
// Gizlilik kuralı Claude/Codex ile aynıdır: yalnızca araç adı, dosya adı ve satır SAYILARI alınır;
// mesaj metni, komut, dosya içeriği veya tam yol asla taşınmaz.
//
// Doğrulama durumu: Cursor gerçek yerel günlükle doğrulandı (yalnızca düz metin taşıdığı için
// "Çalışıyor" etkinliği). Gemini CLI, Copilot CLI ve OpenCode belgelenmiş biçimlere göre yazıldı;
// bu Mac'te kurulu olmadıkları için yalnızca sahte (fixture) verilerle sınandı.

// MARK: - Ortak araç eşleme

extension AgentLogParser {
    private static let pathKeys = ["file_path", "filePath", "path", "target_file", "absolute_path", "file", "filename"]
    private static let readTools: Set<String> = ["read", "read_file", "readfile", "view", "cat", "read_many_files"]
    private static let editTools: Set<String> = [
        "edit", "replace", "str_replace", "strreplace", "str_replace_editor", "edit_file", "editfile", "multiedit", "apply_diff"
    ]
    private static let writeTools: Set<String> = ["write", "write_file", "writefile", "create", "create_file", "createfile"]
    private static let shellTools: Set<String> = [
        "bash", "shell", "run_shell_command", "run_terminal_cmd", "run_terminal_command", "powershell", "terminal", "execute", "write_bash"
    ]

    /// Sağlayıcıdan bağımsız araç çağrısı → adım. İçerik atılır, yalnızca ad ve sayılar kalır.
    static func genericStep(provider: AgentProvider, name: String, input: [String: Any], id: String?) -> AgentStep {
        let key = name.lowercased()
        func path() -> String? {
            for candidate in pathKeys {
                if let value = input[candidate] as? String, !value.isEmpty { return value }
            }
            return nil
        }
        func text(_ keys: [String]) -> String? {
            for candidate in keys { if let value = input[candidate] as? String { return value } }
            return nil
        }
        if readTools.contains(key) {
            return AgentStep(provider: provider, tool: "Read", target: basename(path()), id: id)
        }
        if editTools.contains(key) {
            let added = lineCount(text(["new_string", "newString", "new_str", "newText", "new_text", "replacement"]))
            let removed = lineCount(text(["old_string", "oldString", "old_str", "oldText", "old_text"]))
            return AgentStep(provider: provider, tool: "Edit", target: basename(path()), added: added, removed: removed, id: id)
        }
        if writeTools.contains(key) {
            let added = lineCount(text(["content", "file_text", "fileText", "contents"]))
            return AgentStep(provider: provider, tool: "Write", target: basename(path()), added: added, id: id)
        }
        if shellTools.contains(key) {
            var step = AgentStep(provider: provider, tool: "Bash", target: nil, id: id)
            narrate(&step, name: name, input: input)
            return step
        }
        var step = AgentStep(provider: provider, tool: label(name), target: nil, id: id)
        narrate(&step, name: name, input: input)
        return step
    }

    private static func dictionary(_ value: Any?) -> [String: Any] {
        if let dict = value as? [String: Any] { return dict }
        if let string = value as? String, let data = string.data(using: .utf8),
           let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { return dict }
        return [:]
    }

    // MARK: Cursor

    /// Cursor dökümleri bugün yalnızca düz metin taşır; ileride `tool_use` öğeleri eklenirse
    /// Claude biçimiyle aynı şekilde okunur. Düz metin için adım üretilmez (konum: yalnızca etkinlik).
    static func cursorSteps(_ object: [String: Any]) -> [AgentStep] {
        guard object["role"] as? String == "assistant",
              let message = object["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]] else { return [] }
        return content.compactMap { item in
            guard ["tool_use", "tool_call"].contains(item["type"] as? String ?? ""), let name = item["name"] as? String else { return nil }
            return genericStep(provider: .cursor, name: name, input: dictionary(item["input"] ?? item["args"]), id: item["id"] as? String)
        }
    }

    /// `Users-ali-Desktop-Demo` biçimindeki klasör adından en iyi çaba proje adı.
    static func cursorProjectName(slug: String) -> String? {
        var parts = slug.split(separator: "-").map(String.init)
        guard parts.first == "Users", parts.count > 2 else { return nil }
        parts.removeFirst(2)
        let containers: Set<String> = ["Desktop", "Documents", "Developer", "Projects", "Downloads", "Code", "Work", "Sites"]
        while parts.count > 1, let first = parts.first, containers.contains(first) { parts.removeFirst() }
        return basename(parts.joined(separator: "-"))
    }

    // MARK: Gemini CLI

    private struct Stamps {
        let fractional: ISO8601DateFormatter
        let plain = ISO8601DateFormatter()
        init() {
            fractional = ISO8601DateFormatter()
            fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        }
        func date(_ value: Any?) -> Date? {
            guard let string = value as? String else { return nil }
            return fractional.date(from: string) ?? plain.date(from: string)
        }
    }

    /// Tek parça JSON oturum dosyası (`messages` / `history`). Bütün dosya okunamadıysa `nil` döner.
    static func geminiDocument(_ data: Data) -> AgentTail? {
        guard let root = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let entries = (root["messages"] ?? root["history"]) as? [[String: Any]] else { return nil }
        let stamps = Stamps()
        var tail = AgentTail()
        for entry in entries {
            tail.steps.append(contentsOf: geminiSteps(entry, fallbackAt: nil, stamps: stamps))
        }
        return tail
    }

    static func geminiSteps(_ object: [String: Any], fallbackAt: Date?) -> [AgentStep] {
        geminiSteps(object, fallbackAt: fallbackAt, stamps: Stamps())
    }

    private static func geminiSteps(_ object: [String: Any], fallbackAt: Date?, stamps: Stamps) -> [AgentStep] {
        let entryAt = stamps.date(object["timestamp"]) ?? fallbackAt
        var steps: [AgentStep] = []
        for call in object["toolCalls"] as? [[String: Any]] ?? [] {
            guard let name = call["name"] as? String else { continue }
            var step = genericStep(provider: .gemini, name: name, input: dictionary(call["args"]), id: call["id"] as? String)
            step.at = stamps.date(call["timestamp"]) ?? entryAt
            steps.append(step)
        }
        for key in ["parts", "content"] {
            for part in object[key] as? [[String: Any]] ?? [] {
                guard let call = part["functionCall"] as? [String: Any], let name = call["name"] as? String else { continue }
                var step = genericStep(provider: .gemini, name: name, input: dictionary(call["args"]), id: call["id"] as? String)
                step.at = entryAt
                steps.append(step)
            }
        }
        return steps
    }

    // MARK: Copilot CLI

    static func copilotProject(_ object: [String: Any]) -> String? {
        guard let data = object["data"] as? [String: Any] else { return nil }
        let context = data["context"] as? [String: Any]
        return basename(context?["cwd"] as? String ?? data["cwd"] as? String ?? data["workingDirectory"] as? String)
    }

    static func copilotSteps(_ object: [String: Any]) -> [AgentStep] {
        guard object["type"] as? String == "tool.execution_start",
              let data = object["data"] as? [String: Any],
              let name = data["toolName"] as? String else { return [] }
        return [genericStep(provider: .copilot, name: name, input: dictionary(data["arguments"]), id: data["toolCallId"] as? String)]
    }

    // MARK: OpenCode

    /// `part/<msg>/prt_*.json`; bağdaştırıcı her parçayı tek satırlık JSON'a çevirdiği için
    /// buraya satır başına bir parça gelir.
    static func opencodeSteps(_ object: [String: Any]) -> [AgentStep] {
        guard object["type"] as? String == "tool", let name = object["tool"] as? String else { return [] }
        let state = object["state"] as? [String: Any] ?? [:]
        var step = genericStep(provider: .opencode, name: name, input: dictionary(state["input"]),
                               id: object["callID"] as? String ?? object["id"] as? String)
        if let time = state["time"] as? [String: Any], let start = time["start"] as? Double {
            step.at = Date(timeIntervalSince1970: start > 1e11 ? start / 1_000 : start)
        }
        return [step]
    }
}

// MARK: - Bulucu

extension AgentLogLocator {
    private static let recentFolderLimit = 5

    private static func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    private static func newestFirst(_ urls: [URL], limit: Int) -> [URL] {
        urls.compactMap { url in modified(url).map { (url, $0) } }
            .sorted { $0.1 > $1.1 }
            .prefix(limit)
            .map(\.0)
    }

    /// `url` altındaki normal dosyalar (gizliler atlanır) ve değişim tarihleri.
    private static func regularFiles(in url: URL, matching accepts: (URL) -> Bool) -> [(url: URL, modified: Date)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        let entries = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return entries.compactMap { entry in
            guard accepts(entry), let values = try? entry.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true, let date = values.contentModificationDate else { return nil }
            return (entry, date)
        }
    }

    private static func newestFile(in directories: [URL], accepts: (URL) -> Bool) -> (url: URL, modified: Date, directory: URL)? {
        var best: (url: URL, modified: Date, directory: URL)?
        for directory in directories {
            for file in regularFiles(in: directory, matching: accepts) where best == nil || file.modified > best!.modified {
                best = (file.url, file.modified, directory)
            }
        }
        return best
    }

    /// `~/.cursor/projects/<slug>/agent-transcripts/<oturum>/<oturum>.jsonl` (veya doğrudan `*.jsonl`).
    static func cursorNewest(home: URL) -> Candidate? {
        let root = home.appendingPathComponent(".cursor/projects", isDirectory: true)
        var best: Candidate?
        for project in newestFirst(subdirectories(of: root), limit: recentFolderLimit) {
            let transcripts = project.appendingPathComponent("agent-transcripts", isDirectory: true)
            let folders = newestFirst(subdirectories(of: transcripts), limit: 3) + [transcripts]
            guard let file = newestFile(in: folders, accepts: { $0.pathExtension == "jsonl" }),
                  best == nil || file.modified > best!.modified else { continue }
            best = Candidate(url: file.url, provider: .cursor, modified: file.modified,
                             projectHint: AgentLogParser.cursorProjectName(slug: project.lastPathComponent))
        }
        return best
    }

    /// `~/.gemini/tmp/<projectHash>/chats/session-*.json` (veya `.jsonl`).
    static func geminiNewest(home: URL) -> Candidate? {
        let root = home.appendingPathComponent(".gemini/tmp", isDirectory: true)
        let chats = newestFirst(subdirectories(of: root), limit: recentFolderLimit)
            .map { $0.appendingPathComponent("chats", isDirectory: true) }
        guard let file = newestFile(in: chats, accepts: {
            $0.lastPathComponent.hasPrefix("session-") && ["json", "jsonl"].contains($0.pathExtension)
        }) else { return nil }
        return Candidate(url: file.url, provider: .gemini, modified: file.modified)
    }

    /// `~/.copilot/session-state/<oturum>/events.jsonl`.
    static func copilotNewest(home: URL) -> Candidate? {
        let root = home.appendingPathComponent(".copilot/session-state", isDirectory: true)
        let sessions = newestFirst(subdirectories(of: root), limit: recentFolderLimit)
        guard let file = newestFile(in: sessions, accepts: { $0.lastPathComponent == "events.jsonl" }) else { return nil }
        return Candidate(url: file.url, provider: .copilot, modified: file.modified)
    }

    /// `~/.local/share/opencode/storage`: en yeni oturumun en yeni iletisinin en yeni ≤30 parçası.
    static func opencodeNewest(home: URL) -> Candidate? {
        let storage = home.appendingPathComponent(".local/share/opencode/storage", isDirectory: true)
        let sessions = newestFirst(subdirectories(of: storage.appendingPathComponent("message", isDirectory: true)), limit: 3)
        for session in sessions {
            guard let message = newestFile(in: [session], accepts: { $0.pathExtension == "json" }) else { continue }
            let messageID = message.url.deletingPathExtension().lastPathComponent
            let partsDirectory = storage.appendingPathComponent("part/\(messageID)", isDirectory: true)
            let parts = regularFiles(in: partsDirectory, matching: { $0.pathExtension == "json" })
                .sorted { $0.url.lastPathComponent < $1.url.lastPathComponent }
                .suffix(AgentActivityPolicy.maximumOpenCodeParts)
            guard let newestPart = parts.map(\.modified).max() else { continue }
            return Candidate(url: session, provider: .opencode, modified: max(newestPart, message.modified),
                             projectHint: opencodeProject(storage: storage, sessionID: session.lastPathComponent),
                             parts: parts.map(\.url))
        }
        return nil
    }

    private static func opencodeProject(storage: URL, sessionID: String) -> String? {
        for project in subdirectories(of: storage.appendingPathComponent("session", isDirectory: true)) {
            let file = project.appendingPathComponent("\(sessionID).json")
            guard let data = readTail(file, maximumBytes: 64 * 1_024),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { continue }
            return AgentLogParser.basename(object["directory"] as? String)
        }
        return nil
    }

    /// OpenCode parçalarını tek bir `AgentTail` verisine çevirir: araç parçaları, çıktı ve üst
    /// veri atılarak (yalnızca girdi + zaman) satır başına bir JSON nesnesi olarak birleştirilir.
    static func concatenatedParts(_ parts: [URL]) -> Data? {
        var output = Data()
        for url in parts {
            guard let data = readTail(url, maximumBytes: AgentActivityPolicy.tailBytes),
                  let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
                  object["type"] as? String == "tool" else { continue }
            let state = object["state"] as? [String: Any] ?? [:]
            var slim: [String: Any] = ["type": "tool"]
            slim["tool"] = object["tool"]
            slim["id"] = object["id"]
            slim["callID"] = object["callID"]
            slim["state"] = ["input": state["input"] ?? [:], "time": state["time"] ?? [:]] as [String: Any]
            guard let line = try? JSONSerialization.data(withJSONObject: slim) else { continue }
            output.append(line)
            output.append(UInt8(ascii: "\n"))
        }
        return output
    }
}
