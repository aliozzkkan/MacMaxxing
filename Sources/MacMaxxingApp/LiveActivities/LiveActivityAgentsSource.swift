import AppKit
import Darwin
import Foundation
import MacMaxxingCore
import SwiftUI

/// Yerel oturum günlüğünü tutan ajan.
enum AgentProvider: String, Equatable, Sendable, CaseIterable {
    case claude
    case codex
    case cursor
    case gemini
    case copilot
    case opencode

    var displayName: String {
        switch self {
        case .claude: return "Claude"
        case .codex: return "Codex"
        case .cursor: return "Cursor"
        case .gemini: return "Gemini CLI"
        case .copilot: return "Copilot"
        case .opencode: return "OpenCode"
        }
    }

    var tint: Color {
        switch self {
        case .claude: return Color(red: 1.0, green: 0.55, blue: 0.32)
        case .codex: return Color(red: 0.36, green: 0.86, blue: 0.46)
        case .cursor: return Color(red: 0.62, green: 0.66, blue: 0.98)
        case .gemini: return Color(red: 0.36, green: 0.62, blue: 1.0)
        case .copilot: return Color(red: 0.74, green: 0.50, blue: 0.98)
        case .opencode: return Color(red: 0.95, green: 0.82, blue: 0.30)
        }
    }

    /// Günlüğü araç çağrısı taşımayan (yalnızca yazılıp yazılmadığı bilinen) durumlarda
    /// bu sağlayıcılar için "Çalışıyor" adımı üretilir.
    var showsActivityWithoutSteps: Bool { self != .claude && self != .codex }
}

/// Hangi ajanların izleneceği; Ayarlar'daki "İzlenen ajanlar" anahtarları. Varsayılan hepsi açık.
struct AgentProviderPreferences: @unchecked Sendable {
    static var shared: AgentProviderPreferences { AgentProviderPreferences(defaults: .standard) }
    static func key(_ provider: AgentProvider) -> String { "agentLiveProvider.\(provider.rawValue)" }

    let defaults: UserDefaults

    func isEnabled(_ provider: AgentProvider) -> Bool {
        defaults.object(forKey: Self.key(provider)) as? Bool ?? true
    }

    func setEnabled(_ enabled: Bool, for provider: AgentProvider) {
        defaults.set(enabled, forKey: Self.key(provider))
    }

    var enabledProviders: Set<AgentProvider> { Set(AgentProvider.allCases.filter(isEnabled)) }
}

/// Günlükten çıkarılan tek adım. Araç adı, dosya adı, değişen satır SAYILARI, komutun yalnızca
/// TÜRÜ ve modelin araç çağrısına yazdığı kısa açıklama taşır; mesaj, komut metni, dosya içeriği
/// veya tam yol asla alınmaz.
struct AgentStep: Equatable, Sendable {
    var provider: AgentProvider
    var tool: String
    var target: String?
    /// Bu adımda eklenen / çıkarılan satır sayısı (içerik değil).
    var added = 0
    var removed = 0
    /// Aynı adımın sonraki yoklamalarda yeniden sayılmaması için günlükteki çağrı kimliği.
    var id: String?
    var at: Date?
    /// Modelin araca yazdığı tek satırlık açıklama (`description`, `explanation`); kısaltılmış.
    var note: String?
    /// Kabuk adımlarında komutun türü (test, derleme…); komut metni değil.
    var command: AgentCommandKind?
    /// Görev listesi adımlarında planın özeti.
    var plan: AgentPlan?

    var text: String { target.map { "\(tool) \($0)" } ?? tool }
    var hasLineChanges: Bool { added + removed > 0 }
}

/// Günlük kuyruğundan okunanlar: adımlar ve (varsa) çalışma klasörünün adı.
struct AgentTail: Equatable, Sendable {
    var steps: [AgentStep] = []
    /// Oturumun çalışma klasörünün yalnızca son bileşeni.
    var project: String?
    /// Ajanın çalıştığı uygulama (günlük söylüyorsa).
    var host: AgentHost?
}

/// Günlük satırlarını adımlara çeviren saf ayrıştırıcı.
enum AgentLogParser {
    static let fileTools: Set<String> = ["Read", "Edit", "Write", "MultiEdit", "NotebookEdit"]
    private static let maximumLabelLength = 28

    /// Dosyanın kuyruk parçasındaki adımlar, eskiden yeniye. Parçanın başındaki yarım satır
    /// ve bozuk JSON satırları (JSON olmadığı için ayrıştırılamaz) atlanır.
    static func steps(fromTail data: Data, provider: AgentProvider) -> [AgentStep] {
        parse(tail: data, provider: provider).steps
    }

    static func parse(tail data: Data, provider: AgentProvider) -> AgentTail {
        if provider == .gemini, let document = geminiDocument(data) { return document }
        let lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: true)
        let fractional = ISO8601DateFormatter()
        fractional.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let plain = ISO8601DateFormatter()
        var tail = AgentTail()
        for line in lines {
            guard let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else { continue }
            let at = (object["timestamp"] as? String).flatMap { fractional.date(from: $0) ?? plain.date(from: $0) }
            switch provider {
            case .claude:
                if let cwd = object["cwd"] as? String, let name = basename(cwd) { tail.project = name }
                if let host = AgentHost.claude(entrypoint: object["entrypoint"] as? String) { tail.host = host }
                tail.steps.append(contentsOf: claudeSteps(object).map { var step = $0; step.at = at; return step })
            case .codex:
                if let payload = object["payload"] as? [String: Any], let cwd = payload["cwd"] as? String, let name = basename(cwd) {
                    tail.project = name
                }
                if let payload = object["payload"] as? [String: Any],
                   let host = AgentHost.codex(originator: payload["originator"] as? String) { tail.host = host }
                tail.steps.append(contentsOf: codexSteps(object).map { var step = $0; step.at = at; return step })
            case .cursor:
                tail.steps.append(contentsOf: cursorSteps(object).map { var step = $0; step.at = at; return step })
            case .gemini:
                tail.steps.append(contentsOf: geminiSteps(object, fallbackAt: at))
            case .copilot:
                if let name = copilotProject(object) { tail.project = name }
                tail.steps.append(contentsOf: copilotSteps(object).map { var step = $0; step.at = at; return step })
            case .opencode:
                tail.steps.append(contentsOf: opencodeSteps(object))
            }
        }
        return tail
    }

    /// Satır sayısı: boş metin 0, sondaki satır sonu fazladan satır sayılmaz.
    static func lineCount(_ text: String?) -> Int {
        guard let text, !text.isEmpty else { return 0 }
        let parts = text.split(separator: "\n", omittingEmptySubsequences: false)
        return text.hasSuffix("\n") ? parts.count - 1 : parts.count
    }

    /// Claude araç girdisinden (içerik atılarak) eklenen/çıkarılan satır sayıları.
    static func claudeCounts(tool: String, input: [String: Any]) -> (added: Int, removed: Int) {
        switch tool {
        case "Edit":
            return (lineCount(input["new_string"] as? String), lineCount(input["old_string"] as? String))
        case "MultiEdit":
            let edits = input["edits"] as? [[String: Any]] ?? []
            return edits.reduce((0, 0)) { ($0.0 + lineCount($1["new_string"] as? String), $0.1 + lineCount($1["old_string"] as? String)) }
        case "Write":
            return (lineCount(input["content"] as? String), 0)
        case "NotebookEdit":
            return input["edit_mode"] as? String == "delete" ? (0, 0) : (lineCount(input["new_source"] as? String), 0)
        default:
            return (0, 0)
        }
    }

    /// `apply_patch` gövdesinde `+` / `-` ile başlayan satırlar; başlık satırları sayılmaz.
    static func patchCounts(_ patch: String) -> (added: Int, removed: Int) {
        var added = 0, removed = 0
        for line in patch.split(whereSeparator: \.isNewline) {
            if line.hasPrefix("+++") || line.hasPrefix("---") || line.hasPrefix("***") { continue }
            if line.hasPrefix("+") { added += 1 } else if line.hasPrefix("-") { removed += 1 }
        }
        return (added, removed)
    }

    private static func claudeSteps(_ object: [String: Any]) -> [AgentStep] {
        guard object["type"] as? String == "assistant",
              let message = object["message"] as? [String: Any],
              let content = message["content"] as? [[String: Any]] else { return [] }
        return content.compactMap { item in
            guard item["type"] as? String == "tool_use", let name = item["name"] as? String else { return nil }
            let input = item["input"] as? [String: Any] ?? [:]
            var target: String?
            if fileTools.contains(name) {
                target = basename(input["file_path"] as? String ?? input["notebook_path"] as? String ?? input["path"] as? String)
            }
            let counts = claudeCounts(tool: name, input: input)
            var step = AgentStep(provider: .claude, tool: label(name), target: target,
                                 added: counts.added, removed: counts.removed, id: item["id"] as? String)
            narrate(&step, name: name, input: input)
            return step
        }
    }

    private static func codexSteps(_ object: [String: Any]) -> [AgentStep] {
        guard object["type"] as? String == "response_item",
              let payload = object["payload"] as? [String: Any],
              let kind = payload["type"] as? String else { return [] }
        let callID = payload["call_id"] as? String
        switch kind {
        case "local_shell_call":
            let action = payload["action"] as? [String: Any]
            var step = AgentStep(provider: .codex, tool: "Bash", target: nil, id: callID)
            step.command = AgentCommandClassifier.kind(arguments: action?["command"] as? [String] ?? [])
            return [step]
        case "function_call", "custom_tool_call":
            guard let name = payload["name"] as? String else { return [] }
            if name == "apply_patch" {
                let body = payload["input"] as? String ?? payload["arguments"] as? String ?? ""
                var step = patchStep(body)
                let counts = patchCounts(body)
                step.added = counts.added
                step.removed = counts.removed
                step.id = callID
                return [step]
            }
            let arguments = jsonObject(payload["arguments"] ?? payload["input"])
            if ["shell", "exec_command", "shell_command", "container.exec"].contains(name) {
                var step = AgentStep(provider: .codex, tool: "Bash", target: nil, id: callID)
                step.command = commandKind(arguments)
                step.note = AgentNarration.clean(arguments["description"] as? String)
                return [step]
            }
            var step = AgentStep(provider: .codex, tool: label(name), target: nil, id: callID)
            narrate(&step, name: name, input: arguments)
            return [step]
        default:
            return []
        }
    }

    /// Araç girdisinden kısa açıklama, komut türü ve plan; içerik dışarı taşınmaz.
    static func narrate(_ step: inout AgentStep, name: String, input: [String: Any]) {
        for key in ["description", "explanation"] {
            if let value = input[key] as? String, let note = AgentNarration.clean(value) { step.note = note; break }
        }
        if step.tool == "Bash" || ["bash", "shell", "run_shell_command", "run_terminal_cmd", "run_terminal_command",
                                   "powershell", "terminal", "execute", "write_bash"].contains(name.lowercased()) {
            step.command = commandKind(input)
        }
        if AgentPlan.toolNames.contains(name.lowercased()) { step.plan = AgentPlan.parse(input) }
    }

    /// `command` / `cmd` (metin ya da dizi) → tür. Metin saklanmaz.
    static func commandKind(_ input: [String: Any]) -> AgentCommandKind? {
        for key in ["command", "cmd", "commandLine", "script"] {
            if let text = input[key] as? String { return AgentCommandClassifier.kind(text) }
            if let parts = input[key] as? [String] { return AgentCommandClassifier.kind(arguments: parts) }
        }
        return nil
    }

    /// Sözlük ya da JSON metni → sözlük.
    static func jsonObject(_ value: Any?) -> [String: Any] {
        if let dict = value as? [String: Any] { return dict }
        if let string = value as? String, let data = string.data(using: .utf8),
           let dict = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] { return dict }
        return [:]
    }

    /// `*** Update File: a/b.swift` satırından ilk dosyayı alır.
    private static func patchStep(_ patch: String) -> AgentStep {
        for rawLine in patch.split(whereSeparator: \.isNewline) {
            let line = rawLine.drop(while: { $0 == " " })
            for (prefix, tool) in [("*** Update File: ", "Edit"), ("*** Add File: ", "Write"), ("*** Delete File: ", "Delete")]
            where line.hasPrefix(prefix) {
                return AgentStep(provider: .codex, tool: tool, target: basename(String(line.dropFirst(prefix.count))))
            }
        }
        return AgentStep(provider: .codex, tool: "Edit", target: nil)
    }

    /// Yolun son bileşeni; denetim karakterleri atılır ve uzunluk sınırlanır.
    static func basename(_ path: String?) -> String? {
        guard let path else { return nil }
        let last = path.split(separator: "/").last.map(String.init) ?? ""
        let clean = String(last.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
            .trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? nil : String(clean.prefix(48))
    }

    static func label(_ name: String) -> String {
        String(name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }.prefix(maximumLabelLength).map(Character.init))
    }
}

/// Etkinlik/bayatlık kuralları; saf.
enum AgentActivityPolicy {
    /// Bu süre içinde yazılmış günlük "izlenen" sayılır ve sık yoklanır.
    static let candidateWindow: TimeInterval = 90
    /// Günlüğe bu kadar süredir yazılmıyorsa ajan boşta; aktivite biter.
    static let idleLimit: TimeInterval = 20
    static let activePollInterval: Duration = .seconds(3)
    static let idlePollInterval: Duration = .seconds(20)
    static let tailBytes = 64 * 1_024
    /// Tek parça JSON olan oturum dosyaları (Gemini) için üst sınır.
    static let documentBytes = 4 * 1_024 * 1_024
    static let maximumOpenCodeParts = 30
    static let maximumCardLines = 3

    static func isCandidate(modified: Date, now: Date) -> Bool {
        let age = now.timeIntervalSince(modified)
        return age <= candidateWindow
    }

    static func isActive(modified: Date, now: Date) -> Bool {
        now.timeIntervalSince(modified) <= idleLimit
    }

    static func pollInterval(hasCandidate: Bool) -> Duration {
        hasCandidate ? activePollInterval : idlePollInterval
    }
}

/// En yeni günlük dosyası ve içinden okunan adımlar.
struct AgentSample: Equatable, Sendable {
    var provider: AgentProvider
    var modified: Date
    var steps: [AgentStep]
    /// Çalışma klasörünün adı (günlük gösteriyorsa).
    var project: String?
    /// Oturum dosyasının yolu; toplam sayımı oturum değişince sıfırlamak için.
    var sessionKey: String?
    /// Ajanın çalıştığı uygulama; düğme buna geçer.
    var host: AgentHost?
}

/// Oturum dosyası başına çalışan toplam (+/− satır). Kuyruk pencereleri üst üste bindiği için
/// görülen çağrı kimlikleri hatırlanır; yalnızca yeni adımlar eklenir. Oturum değişince sıfırlanır.
struct AgentSessionTally: Equatable {
    private var key: String?
    private var seen: Set<String> = []
    private(set) var added = 0
    private(set) var removed = 0

    mutating func ingest(key newKey: String?, steps: [AgentStep]) -> (added: Int, removed: Int) {
        guard let newKey else {
            self = AgentSessionTally()
            return steps.reduce((0, 0)) { ($0.0 + $1.added, $0.1 + $1.removed) }
        }
        let first = key != newKey
        if first { self = AgentSessionTally(); key = newKey }
        for step in steps {
            if let id = step.id {
                guard seen.insert(id).inserted else { continue }
            } else if !first {
                continue
            }
            added += step.added
            removed += step.removed
        }
        return (added, removed)
    }

    mutating func reset() { self = AgentSessionTally() }
}

/// Günlük dosyalarını bulan ve kuyruğunu sınırlı okuyan dosya sistemi katmanı. Salt okunur.
enum AgentLogLocator {
    struct Candidate: Equatable {
        var url: URL
        var provider: AgentProvider
        var modified: Date
        /// Günlük proje adını vermiyorsa klasör adından çıkarılan tahmin.
        var projectHint: String?
        /// Yalnızca OpenCode: ayrı dosyalardaki parçalar (eskiden yeniye).
        var parts: [URL] = []
    }

    /// Pencere içindeki en yeni günlük; yoksa `nil`. `enabled` dışındaki ajanlar taranmaz.
    static func newest(home: URL, now: Date, enabled: Set<AgentProvider> = Set(AgentProvider.allCases)) -> Candidate? {
        var found: [Candidate?] = []
        if enabled.contains(.claude) { found.append(claudeNewest(home: home)) }
        if enabled.contains(.codex) { found.append(codexNewest(home: home)) }
        if enabled.contains(.cursor) { found.append(cursorNewest(home: home)) }
        if enabled.contains(.gemini) { found.append(geminiNewest(home: home)) }
        if enabled.contains(.copilot) { found.append(copilotNewest(home: home)) }
        if enabled.contains(.opencode) { found.append(opencodeNewest(home: home)) }
        return found.compactMap { $0 }
            .filter { AgentActivityPolicy.isCandidate(modified: $0.modified, now: now) }
            .max { $0.modified < $1.modified }
    }

    /// `~/.claude/projects/*/*.jsonl`; alt ajan günlükleri (daha derin klasörler) sayılmaz.
    private static func claudeNewest(home: URL) -> Candidate? {
        let root = home.appendingPathComponent(".claude/projects", isDirectory: true)
        var best: Candidate?
        for project in subdirectories(of: root) {
            for file in jsonlFiles(in: project) where best == nil || file.modified > best!.modified {
                best = Candidate(url: file.url, provider: .claude, modified: file.modified)
            }
        }
        return best
    }

    /// `~/.codex/sessions/YYYY/MM/DD/*.jsonl`; yalnızca en yeni iki gün klasörüne bakılır.
    private static func codexNewest(home: URL) -> Candidate? {
        let directory = home.appendingPathComponent(".codex/sessions", isDirectory: true)
        var days: [URL] = []
        let years = subdirectories(of: directory).sorted { $0.lastPathComponent > $1.lastPathComponent }
        outer: for year in years.prefix(2) {
            for month in subdirectories(of: year).sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).prefix(2) {
                for day in subdirectories(of: month).sorted(by: { $0.lastPathComponent > $1.lastPathComponent }).prefix(2) {
                    days.append(day)
                    if days.count == 2 { break outer }
                }
            }
        }
        var best: Candidate?
        for day in days {
            for file in jsonlFiles(in: day) where best == nil || file.modified > best!.modified {
                best = Candidate(url: file.url, provider: .codex, modified: file.modified)
            }
        }
        return best
    }

    static func subdirectories(of url: URL) -> [URL] {
        let keys: [URLResourceKey] = [.isDirectoryKey]
        let entries = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return entries.filter { (try? $0.resourceValues(forKeys: Set(keys)))?.isDirectory == true }
    }

    private static func jsonlFiles(in url: URL) -> [(url: URL, modified: Date)] {
        let keys: [URLResourceKey] = [.contentModificationDateKey, .isRegularFileKey]
        let entries = (try? FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: keys, options: [.skipsHiddenFiles])) ?? []
        return entries.compactMap { entry in
            guard entry.pathExtension == "jsonl",
                  let values = try? entry.resourceValues(forKeys: Set(keys)),
                  values.isRegularFile == true, let modified = values.contentModificationDate else { return nil }
            return (entry, modified)
        }
    }

    /// Adayın okunacak kuyruğu: OpenCode parçaları birleştirilir, Gemini bütün JSON'u (sınırlı) okur.
    private static func tail(of candidate: Candidate) -> Data? {
        switch candidate.provider {
        case .opencode: return concatenatedParts(candidate.parts)
        case .gemini: return readTail(candidate.url, maximumBytes: AgentActivityPolicy.documentBytes)
        default: return readTail(candidate.url, maximumBytes: AgentActivityPolicy.tailBytes)
        }
    }

    /// Dosyanın son `maximumBytes` baytı; normal dosya olmayanlar reddedilir. Tamamı okunmaz.
    static func readTail(_ url: URL, maximumBytes: Int) -> Data? {
        guard maximumBytes > 0, let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(handle.fileDescriptor, &metadata) == 0, metadata.st_mode & S_IFMT == S_IFREG else { return nil }
        let size = Int(metadata.st_size)
        let offset = max(0, size - maximumBytes)
        do {
            try handle.seek(toOffset: UInt64(offset))
            return try handle.read(upToCount: maximumBytes)
        } catch {
            return nil
        }
    }

    static func sample(home: URL, now: Date, enabled: Set<AgentProvider> = Set(AgentProvider.allCases)) -> AgentSample? {
        guard let candidate = newest(home: home, now: now, enabled: enabled),
              let tail = tail(of: candidate) else { return nil }
        let parsed = AgentLogParser.parse(tail: tail, provider: candidate.provider)
        var steps = parsed.steps
        if steps.isEmpty, candidate.provider.showsActivityWithoutSteps {
            steps = [AgentStep(provider: candidate.provider, tool: L10n.tr("Çalışıyor"), target: nil)]
        }
        return AgentSample(
            provider: candidate.provider,
            modified: candidate.modified,
            steps: steps,
            project: parsed.project ?? candidate.projectHint,
            sessionKey: candidate.url.path,
            host: parsed.host ?? AgentHost.fallback(for: candidate.provider)
        )
    }
}

/// AI ajanı çalışırken adımını gösterir. Yalnızca kaynak açıkken çalışır; günlükler salt
/// okunur ve kuyruktan sınırlı okunur, içerik hiçbir yere alınmaz.
@MainActor
final class LiveActivityAgentsSource: LiveActivitySource {
    static let activityID = "agents.live"
    static let priority = 18

    private let center: LiveActivityCenter
    private let sample: @Sendable (Date) -> AgentSample?
    private var task: Task<Void, Never>?
    private var tally = AgentSessionTally()

    init(
        center: LiveActivityCenter,
        home: URL = URL(fileURLWithPath: NSHomeDirectoryForUser(NSUserName()) ?? NSHomeDirectory(), isDirectory: true),
        providers: AgentProviderPreferences = .shared,
        sample: (@Sendable (Date) -> AgentSample?)? = nil
    ) {
        self.center = center
        self.sample = sample ?? { AgentLogLocator.sample(home: home, now: $0, enabled: providers.enabledProviders) }
    }

    func start() {
        guard task == nil else { return }
        task = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let reader = self.sample
                let now = Date()
                let value = await Task.detached(priority: .utility) { reader(now) }.value
                guard !Task.isCancelled else { return }
                let interval = self.ingest(value, now: Date())
                try? await Task.sleepWhileActive(for: interval)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        center.end(id: Self.activityID)
    }

    /// Örneği aktiviteye çevirir ve sonraki yoklama aralığını döndürür.
    @discardableResult
    func ingest(_ sample: AgentSample?, now: Date) -> Duration {
        guard let sample else {
            tally.reset()
            center.end(id: Self.activityID)
            return AgentActivityPolicy.pollInterval(hasCandidate: false)
        }
        let total = tally.ingest(key: sample.sessionKey, steps: sample.steps)
        if let activity = Self.activity(for: sample, now: now, total: total) {
            center.post(activity)
        } else {
            center.end(id: Self.activityID)
        }
        return AgentActivityPolicy.pollInterval(hasCandidate: AgentActivityPolicy.isCandidate(modified: sample.modified, now: now))
    }

    static func activity(
        for sample: AgentSample, now: Date, total: (added: Int, removed: Int)? = nil,
        showNotes: Bool = AgentNarrationPreferences.shared.showsDescriptions
    ) -> LiveActivity? {
        guard AgentActivityPolicy.isActive(modified: sample.modified, now: now), let last = sample.steps.last else { return nil }
        let name = sample.provider.displayName
        let icon = AIUsageProviderIconAsset.image(for: name)
        let counts = total ?? sample.steps.reduce((0, 0)) { ($0.0 + $1.added, $0.1 + $1.removed) }
        let headline = AgentNarration.sentence(last, showNotes: showNotes)
        let verb = AgentNarration.verb(last)
        let trailing: LiveActivityTrailing = counts.0 + counts.1 > 0
            ? .agentStep(tool: verb, target: last.target, added: counts.0, removed: counts.1)
            : .twoLine(verb, last.target)
        let allRows = AgentCardRow.merged(sample.steps.reversed().map { AgentCardRow($0, showNotes: showNotes) })
        var plan = sample.steps.last(where: { $0.plan != nil })?.plan
        if !showNotes { plan?.current = nil }
        return LiveActivity(
            id: activityID,
            kind: .agents,
            priority: priority,
            leading: icon.map { .image($0) } ?? .symbol("sparkles"),
            trailing: trailing,
            tint: sample.provider.tint,
            accessibilityLabel: L10n.tr("\(name) çalışıyor: \(headline)"),
            expiresAt: sample.modified.addingTimeInterval(AgentActivityPolicy.idleLimit),
            detailLines: allRows.prefix(AgentActivityPolicy.maximumCardLines).map(\.title),
            agentDetail: AgentCardDetail(
                providerName: name,
                project: sample.project,
                startedAt: sample.steps.first?.at,
                added: counts.0,
                removed: counts.1,
                rows: Array(allRows.dropFirst().prefix(AgentCardDetail.maximumRows)),
                headline: headline,
                plan: plan,
                summary: AgentNarration.summary(sample.steps),
                provider: sample.provider,
                host: sample.host
            )
        )
    }
}
