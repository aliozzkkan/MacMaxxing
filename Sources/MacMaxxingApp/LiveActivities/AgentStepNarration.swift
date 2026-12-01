import AppKit
import Foundation
import MacMaxxingCore

// MARK: - Komut türü

/// Kabuk komutunun yalnızca TÜRÜ. Komut metni asla saklanmaz; türetilen tek bilgi budur.
enum AgentCommandKind: String, Equatable, Sendable {
    case test, build, install, git, network, inspect, run
}

/// Komut metnini türe çevirir; saf. Metin bu fonksiyonun dışına çıkmaz.
enum AgentCommandClassifier {
    private static let wrappers: Set<String> = ["bash", "sh", "zsh", "-lc", "-c", "-l", "sudo", "env", "time", "command", "exec", "nohup"]
    private static let setup: Set<String> = ["cd", "export", "source", ".", "set", "pushd", "popd"]
    private static let testWords: Set<String> = ["test", "tests", "pytest", "jest", "vitest", "xctest", "rspec", "mocha", "phpunit", "ctest"]
    private static let buildWords: Set<String> = ["build", "xcodebuild", "make", "tsc", "cmake", "ninja", "gradle", "gradlew", "./gradlew", "compile", "webpack", "archive"]
    private static let inspectWords: Set<String> = [
        "ls", "find", "grep", "rg", "cat", "head", "tail", "sed", "wc", "tree", "pwd", "file", "stat", "du", "awk", "less",
        "which", "fd", "diff", "jq", "mdls", "plutil", "defaults", "readlink", "realpath", "echo", "printf", "sort", "uniq", "nl"
    ]

    static func kind(_ command: String?) -> AgentCommandKind? {
        guard let command, !command.isEmpty else { return nil }
        let lower = command.lowercased()
        let separators = CharacterSet(charactersIn: " \t\n;&|()\"'`")
        let tokens = Set(lower.components(separatedBy: separators).filter { !$0.isEmpty })
        if !tokens.isDisjoint(with: testWords) || tokens.contains(where: { $0.hasPrefix("test:") }) { return .test }
        if !tokens.isDisjoint(with: buildWords) { return .build }
        if tokens.contains("install") || tokens.contains("upgrade") { return .install }
        guard let first = firstProgram(lower) else { return .run }
        switch first {
        case "git", "gh": return .git
        case "curl", "wget", "http", "ping": return .network
        default: return inspectWords.contains(first) ? .inspect : .run
        }
    }

    static func kind(arguments: [String]) -> AgentCommandKind? {
        arguments.isEmpty ? nil : kind(arguments.joined(separator: " "))
    }

    /// İlk anlamlı programın adı: kabuk sarmalayıcıları ve `cd …` gibi hazırlık bölümleri atlanır.
    private static func firstProgram(_ command: String) -> String? {
        let segments = command.components(separatedBy: CharacterSet(charactersIn: ";&|\n"))
        for segment in segments {
            var words = segment.split(whereSeparator: { $0 == " " || $0 == "\t" || $0 == "\"" || $0 == "'" || $0 == "(" })
                .map(String.init)
            while let word = words.first, wrappers.contains(word) || word.contains("=") { words.removeFirst() }
            guard let word = words.first else { continue }
            if setup.contains(word) { continue }
            return word.split(separator: "/").last.map(String.init) ?? word
        }
        return nil
    }
}

// MARK: - Plan

/// Ajanın görev listesi özeti: kaç adım bitti, şu anki adım.
struct AgentPlan: Equatable, Sendable {
    var done: Int
    var total: Int
    /// Sürmekte olan adımın modelin yazdığı başlığı; açıklamalar kapalıyken atılır.
    var current: String?

    var fraction: Double { total > 0 ? min(1, Double(done) / Double(total)) : 0 }

    static let toolNames: Set<String> = ["todowrite", "update_plan", "write_todos", "todo_write", "update_todo", "updatetodo", "todo"]

    /// Görev listesi araçlarının girdisinden plan; tanınmazsa `nil`.
    static func parse(_ input: [String: Any]) -> AgentPlan? {
        for key in ["todos", "plan", "items", "tasks"] {
            if let items = input[key] as? [[String: Any]] { return fromItems(items) }
            if let markdown = input[key] as? String { return fromChecklist(markdown) }
        }
        return nil
    }

    private static func fromItems(_ items: [[String: Any]]) -> AgentPlan? {
        guard !items.isEmpty else { return nil }
        let doneStates: Set<String> = ["completed", "complete", "done", "finished", "cancelled", "canceled"]
        let done = items.filter { doneStates.contains(($0["status"] as? String ?? "").lowercased()) }.count
        let active = items.first { ["in_progress", "inprogress", "active", "running"].contains(($0["status"] as? String ?? "").lowercased()) }
        let title = active.flatMap { item in
            ["activeForm", "content", "step", "description", "title", "text"].lazy.compactMap { item[$0] as? String }.first
        }
        return AgentPlan(done: done, total: items.count, current: AgentNarration.clean(title))
    }

    /// `- [x] a` / `- [ ] b` biçimindeki liste.
    private static func fromChecklist(_ text: String) -> AgentPlan? {
        var done = 0, total = 0
        var current: String?
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            guard line.hasPrefix("- [") || line.hasPrefix("* ["), line.count >= 5 else { continue }
            total += 1
            let mark = line[line.index(line.startIndex, offsetBy: 3)]
            if mark == "x" || mark == "X" {
                done += 1
            } else if current == nil {
                current = String(line.dropFirst(5)).trimmingCharacters(in: .whitespaces)
            }
        }
        return total > 0 ? AgentPlan(done: done, total: total, current: AgentNarration.clean(current)) : nil
    }
}

// MARK: - Uygulama

/// Ajanın çalıştığı yer; karttaki düğme bu uygulamaya geçer.
enum AgentHost: String, Equatable, Sendable {
    case claudeDesktop, codexDesktop, cursor, editor, terminal

    /// Claude `entrypoint` alanı (`claude-desktop`, `cli`, `claude-vscode`, `sdk-…`).
    static func claude(entrypoint: String?) -> AgentHost? {
        guard let value = entrypoint?.lowercased() else { return nil }
        if value.contains("desktop") { return .claudeDesktop }
        if value.contains("vscode") || value.contains("jetbrains") || value.contains("ide") { return .editor }
        if value == "cli" { return .terminal }
        return nil
    }

    /// Codex `originator` alanı (`Codex Desktop`, `codex_vscode`, `codex_cli_rs`, `codex_exec`).
    static func codex(originator: String?) -> AgentHost? {
        guard let value = originator?.lowercased() else { return nil }
        if value.contains("desktop") { return .codexDesktop }
        if value.contains("vscode") || value.contains("ide") { return .editor }
        if value.contains("cli") || value.contains("exec") { return .terminal }
        return nil
    }

    static func fallback(for provider: AgentProvider) -> AgentHost? {
        switch provider {
        case .cursor: return .cursor
        case .gemini, .copilot, .opencode: return .terminal
        case .claude, .codex: return nil
        }
    }
}

/// Uygulama kimliği adaylarını çalışan uygulamalar arasında arar.
@MainActor
enum AgentHostResolver {
    private static let claude = ["com.anthropic.claudefordesktop"]
    private static let codex = ["com.openai.codex"]
    private static let cursor = ["com.todesktop.230313mzl4w4u92"]
    private static let editors = ["com.microsoft.VSCode", "com.microsoft.VSCodeInsiders", "com.todesktop.230313mzl4w4u92",
                                  "com.exafunction.windsurf", "com.vscodium", "dev.zed.Zed"]
    private static let terminals = ["com.mitchellh.ghostty", "com.googlecode.iterm2", "dev.warp.Warp-Stable", "com.github.wez.wezterm",
                                    "net.kovidgoyal.kitty", "org.alacritty", "co.zeit.hyper", "com.apple.Terminal"]

    static func bundleIDs(host: AgentHost?, provider: AgentProvider?) -> [String] {
        switch host {
        case .claudeDesktop: return claude
        case .codexDesktop: return codex
        case .cursor: return cursor
        case .editor: return editors
        case .terminal: return terminals
        case nil:
            switch provider {
            case .claude: return claude + terminals + editors
            case .codex: return codex + editors + terminals
            default: return terminals
            }
        }
    }

    static func runningApp(host: AgentHost?, provider: AgentProvider?) -> NSRunningApplication? {
        let running = NSWorkspace.shared.runningApplications
        for id in bundleIDs(host: host, provider: provider) {
            if let app = running.first(where: { $0.bundleIdentifier == id && !$0.isTerminated }) { return app }
        }
        return nil
    }
}

// MARK: - Kategori ve cümle

enum AgentStepCategory: Equatable, Sendable {
    case read, edit, write, delete, command, search, web, fetch, subagent, plan, working, other
}

/// Kullanıcı ayarı: modelin yazdığı kısa açıklamalar (komut açıklaması, plan adımı) gösterilsin mi.
struct AgentNarrationPreferences: @unchecked Sendable {
    static let key = "agentLiveDescriptions"
    static var shared: AgentNarrationPreferences { AgentNarrationPreferences(defaults: .standard) }
    let defaults: UserDefaults

    var showsDescriptions: Bool {
        get { defaults.object(forKey: Self.key) as? Bool ?? true }
        nonmutating set { defaults.set(newValue, forKey: Self.key) }
    }
}

/// Adımları kullanıcının anlayacağı cümlelere çevirir; saf.
enum AgentNarration {
    static let maximumNoteLength = 90
    private static let searchTools: Set<String> = [
        "grep", "glob", "search", "codebase_search", "find", "list", "ls", "list_directory", "list_dir", "search_file_content",
        "rg", "file_search", "grep_search", "find_files", "semantic_search", "toolsearch"
    ]
    private static let webTools: Set<String> = ["websearch", "web_search", "google_web_search", "search_web"]
    private static let fetchTools: Set<String> = ["webfetch", "web_fetch", "fetch", "read_url", "fetch_url"]
    private static let subagentTools: Set<String> = ["task", "agent", "spawn_agent", "subagent", "dispatch_agent"]

    /// Modelin yazdığı açıklamayı tek satıra indirir, uzunluğu sınırlar.
    static func clean(_ text: String?) -> String? {
        guard let text else { return nil }
        let flat = String(text.unicodeScalars.map { CharacterSet.controlCharacters.contains($0) ? " " : Character($0) })
            .split(separator: " ", omittingEmptySubsequences: true).joined(separator: " ")
        guard !flat.isEmpty else { return nil }
        let first = flat.prefix(1).uppercased() + flat.dropFirst()
        return first.count > maximumNoteLength ? String(first.prefix(maximumNoteLength - 1)) + "…" : first
    }

    static func category(_ step: AgentStep) -> AgentStepCategory {
        let key = step.tool.lowercased()
        switch step.tool {
        case "Read": return .read
        case "Edit", "MultiEdit", "NotebookEdit": return .edit
        case "Write": return .write
        case "Delete": return .delete
        case "Bash": return .command
        default: break
        }
        if step.plan != nil || AgentPlan.toolNames.contains(key) { return .plan }
        if searchTools.contains(key) { return .search }
        if webTools.contains(key) { return .web }
        if fetchTools.contains(key) { return .fetch }
        if subagentTools.contains(key) { return .subagent }
        if step.tool == L10n.tr("Çalışıyor") { return .working }
        return .other
    }

    /// Kartın başlığı ve satırları için tam cümle.
    static func sentence(_ step: AgentStep, showNotes: Bool) -> String {
        let category = category(step)
        if showNotes, category != .plan, let note = step.note { return note }
        let file = step.target
        switch category {
        case .read: return file.map { L10n.tr("\($0) okunuyor") } ?? L10n.tr("Dosya okunuyor")
        case .edit: return file.map { L10n.tr("\($0) düzenleniyor") } ?? L10n.tr("Dosya düzenleniyor")
        case .write: return file.map { L10n.tr("\($0) oluşturuluyor") } ?? L10n.tr("Yeni dosya oluşturuluyor")
        case .delete: return file.map { L10n.tr("\($0) siliniyor") } ?? L10n.tr("Dosya siliniyor")
        case .command: return commandSentence(step.command)
        case .search: return L10n.tr("Projede arama yapılıyor")
        case .web: return L10n.tr("Webde arama yapılıyor")
        case .fetch: return L10n.tr("Web sayfası okunuyor")
        case .subagent: return L10n.tr("Yardımcı ajan çalışıyor")
        case .plan:
            if showNotes, let current = step.plan?.current { return current }
            return L10n.tr("Plan güncelleniyor")
        case .working: return L10n.tr("Çalışıyor")
        case .other: return L10n.tr("\(toolName(step.tool)) aracı kullanılıyor")
        }
    }

    static func commandSentence(_ kind: AgentCommandKind?) -> String {
        switch kind {
        case .test: return L10n.tr("Testler çalıştırılıyor")
        case .build: return L10n.tr("Proje derleniyor")
        case .install: return L10n.tr("Paketler kuruluyor")
        case .git: return L10n.tr("Git işlemi yapılıyor")
        case .network: return L10n.tr("İnternetten veri alınıyor")
        case .inspect: return L10n.tr("Dosyalar inceleniyor")
        case .run, nil: return L10n.tr("Komut çalıştırılıyor")
        }
    }

    /// Hap için kısa etiket: dosya adı varsa o, yoksa tek sözcük.
    static func shortLabel(_ step: AgentStep) -> String {
        if let target = step.target { return target }
        switch category(step) {
        case .command:
            switch step.command {
            case .test: return L10n.tr("Testler")
            case .build: return L10n.tr("Derleme")
            case .install: return L10n.tr("Kurulum")
            case .git: return "Git"
            case .network: return L10n.tr("İnternet")
            case .inspect: return L10n.tr("İnceleme")
            case .run, nil: return L10n.tr("Komut")
            }
        case .search: return L10n.tr("Arama")
        case .web, .fetch: return "Web"
        case .subagent: return L10n.tr("Alt ajan")
        case .plan: return step.plan.map { "\($0.done)/\($0.total)" } ?? L10n.tr("Plan")
        case .read: return L10n.tr("Okuma")
        case .edit, .write, .delete: return L10n.tr("Dosya")
        case .working: return L10n.tr("Çalışıyor")
        case .other: return toolName(step.tool)
        }
    }

    /// Hapın üst satırı: dosya adı gösterilirken ne yapıldığı.
    static func verb(_ step: AgentStep) -> String {
        switch category(step) {
        case .read: return L10n.tr("Okuyor")
        case .edit: return L10n.tr("Düzenliyor")
        case .write: return L10n.tr("Oluşturuyor")
        case .delete: return L10n.tr("Siliyor")
        default: return shortLabel(step)
        }
    }

    /// `mcp__github__create_issue` → `github`; `web_search` → `web search`.
    static func toolName(_ tool: String) -> String {
        if tool.hasPrefix("mcp__") {
            let parts = tool.split(separator: "_", omittingEmptySubsequences: true)
            if parts.count >= 2 { return String(parts[1]) }
        }
        return tool.replacingOccurrences(of: "_", with: " ")
    }

    /// "4 komut · 3 dosya okundu · 2 dosya değişti"; en fazla üç parça.
    static func summary(_ steps: [AgentStep]) -> String? {
        var commands = 0, reads = Set<String>(), changed = Set<String>(), searches = 0, anonymousReads = 0, anonymousChanges = 0
        for step in steps {
            switch category(step) {
            case .command: commands += 1
            case .read: if let t = step.target { reads.insert(t) } else { anonymousReads += 1 }
            case .edit, .write, .delete: if let t = step.target { changed.insert(t) } else { anonymousChanges += 1 }
            case .search, .web, .fetch: searches += 1
            default: break
            }
        }
        var parts: [String] = []
        let changes = changed.count + anonymousChanges
        if changes > 0 { parts.append(L10n.tr("\(count: changes) dosya değişti")) }
        if commands > 0 { parts.append(L10n.tr("\(count: commands) komut")) }
        let readCount = reads.count + anonymousReads
        if readCount > 0 { parts.append(L10n.tr("\(count: readCount) dosya okundu")) }
        if searches > 0 { parts.append(L10n.tr("\(count: searches) arama")) }
        return parts.isEmpty ? nil : parts.prefix(3).joined(separator: " · ")
    }

    /// Onay isteğinin cümlesi: "“git” komutunu çalıştırmak istiyor".
    static func approvalSentence(tool: String, target: String?) -> String {
        switch tool {
        case "Bash":
            return target.map { L10n.tr("“\($0)” komutunu çalıştırmak istiyor") } ?? L10n.tr("Bir komut çalıştırmak istiyor")
        case "Edit", "MultiEdit", "Write", "NotebookEdit":
            return target.map { L10n.tr("\($0) dosyasını değiştirmek istiyor") } ?? L10n.tr("Bir dosyayı değiştirmek istiyor")
        case "Read":
            return target.map { L10n.tr("\($0) dosyasını okumak istiyor") } ?? L10n.tr("Bir dosyayı okumak istiyor")
        case "WebFetch", "WebSearch":
            return L10n.tr("İnternete erişmek istiyor")
        default:
            return [tool, target].compactMap { $0 }.joined(separator: " ")
        }
    }
}
