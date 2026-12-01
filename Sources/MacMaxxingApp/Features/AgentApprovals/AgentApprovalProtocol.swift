import Foundation

/// Kancanın (hook) çentiğe ilettiği özet: araç adı, komutun tamamı (kısaltılmış) ya da dosya yolu
/// (ev klasörü `~` olarak, kısaltılmış), oturum kimliğinin başı. Dosya içeriği asla taşınmaz.
struct AgentApprovalRequest: Equatable, Sendable {
    var tool: String
    var target: String?
    var session: String?
}

enum AgentApprovalDecision: String, Equatable, Sendable {
    case allow, deny
}

/// Yardımcı betik ile uygulama arasındaki tek satırlık, sekmeyle ayrılmış yerel protokol.
///
/// İstek: `REQ<TAB>araç<TAB>hedef<TAB>oturum<LF>`  Yanıt: `allow<LF>`, `deny<LF>` ya da `none<LF>`.
enum AgentApprovalProtocol {
    static let maximumLineBytes = 1_024
    static let toolLimit = 28
    static let targetLimit = 300
    static let sessionLimit = 12
    /// Yardımcının uygulamayı bekleme süresi; Claude Code kanca zaman aşımı bundan büyük olmalı.
    static let helperWaitSeconds = 25
    static let hookTimeoutSeconds = 30

    static func encode(_ request: AgentApprovalRequest) -> String {
        let fields = [
            "REQ", clean(request.tool, limit: toolLimit), clean(request.target ?? "", limit: targetLimit),
            clean(request.session ?? "", limit: sessionLimit)
        ]
        return fields.joined(separator: "\t") + "\n"
    }

    /// Tek satırı çözer; biçim bozuksa ya da araç adı boşsa `nil`.
    static func decode(_ data: Data) -> AgentApprovalRequest? {
        guard data.count <= maximumLineBytes else { return nil }
        let text = String(decoding: data, as: UTF8.self)
        let line = text.split(separator: "\n", maxSplits: 1, omittingEmptySubsequences: true).first.map(String.init) ?? ""
        let parts = line.split(separator: "\t", omittingEmptySubsequences: false).map(String.init)
        guard parts.count >= 2, parts[0] == "REQ" else { return nil }
        let tool = clean(parts[1], limit: toolLimit)
        guard !tool.isEmpty else { return nil }
        let target = parts.count > 2 ? clean(parts[2], limit: targetLimit) : ""
        let session = parts.count > 3 ? clean(parts[3], limit: sessionLimit) : ""
        return AgentApprovalRequest(tool: tool, target: target.isEmpty ? nil : target, session: session.isEmpty ? nil : session)
    }

    static func encode(reply: AgentApprovalDecision?) -> String { (reply?.rawValue ?? "none") + "\n" }

    static func decode(reply data: Data) -> AgentApprovalDecision? {
        AgentApprovalDecision(rawValue: String(decoding: data, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines))
    }

    /// Denetim karakterleri atılır, uzunluk sınırlanır.
    static func clean(_ value: String, limit: Int) -> String {
        // Biçim karakterleri (çift yönlü yazı denetimi, sıfır genişlikli boşluk) onay metnini yanıltabilir.
        let filtered = value.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format
        }
        return String(String.UnicodeScalarView(filtered)).trimmingCharacters(in: .whitespaces).prefix(limit).description
    }

    /// Claude Code'un `PermissionRequest` kancası için belgelenmiş çıktı JSON'u.
    static func hookOutput(for decision: AgentApprovalDecision) -> String {
        switch decision {
        case .allow:
            return #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"allow"}}}"#
        case .deny:
            return #"{"hookSpecificOutput":{"hookEventName":"PermissionRequest","decision":{"behavior":"deny","message":"Denied from the MacMaxxing notch"}}}"#
        }
    }
}

/// Uygulamanın kendi Application Support klasörüne yazdığı yardımcı betik. `~/.claude` içine
/// hiçbir şey yazmaz. Uygulama yanıtlamazsa, soket yoksa ya da herhangi bir hata olursa hiçbir şey
/// yazdırmadan 0 koduyla çıkar; böylece Claude Code normal izin istemine döner. Kendiliğinden onaylamaz.
enum AgentApprovalHelper {
    static let scriptName = "agent-approval-hook.sh"
    static let socketName = "approval.sock"
    /// Testlerde bekleme süresini kısaltmak için.
    static let waitEnvironmentKey = "MACMAXXING_APPROVAL_WAIT"

    static func folder(in applicationSupport: URL) -> URL {
        applicationSupport.appendingPathComponent("MacMaxxing", isDirectory: true)
            .appendingPathComponent("agent-approvals", isDirectory: true)
    }

    static func shellQuoted(_ value: String) -> String {
        "'" + value.replacingOccurrences(of: "'", with: "'\\''") + "'"
    }

    static func scriptContents(socketPath: String) -> String {
        """
        #!/bin/sh
        # MacMaxxing: Claude Code PermissionRequest helper. It never approves by itself:
        # unless the app answers within the wait time it prints nothing and exits 0,
        # so Claude Code falls back to its normal permission prompt.
        SOCK=\(shellQuoted(socketPath))
        WAIT="${\(waitEnvironmentKey):-\(AgentApprovalProtocol.helperWaitSeconds)}"
        [ -S "$SOCK" ] || exit 0
        INPUT=$(cat) || exit 0
        field() { printf '%s' "$INPUT" | /usr/bin/plutil -extract "$1" raw -o - - 2>/dev/null; }
        clean() { printf '%s' "$1" | LC_ALL=C tr '\\t\\r\\n' '   ' | LC_ALL=C tr -d '\\000-\\037\\177'; }
        # Bayt cinsinden sınır; kesilince ASCII "..." eklenir (head: başı tut, tail: sonu tut).
        clip() {
          N=$(printf '%s' "$1" | wc -c | tr -d ' ')
          if [ "$N" -le "$2" ]; then printf '%s' "$1"
          elif [ "$3" = tail ]; then printf '...%s' "$(printf '%s' "$1" | LC_ALL=C tail -c $(($2 - 3)))"
          else printf '%s...' "$(printf '%s' "$1" | LC_ALL=C cut -c1-$(($2 - 3)))"
          fi
        }
        TOOL=$(field tool_name) || exit 0
        [ -n "$TOOL" ] || exit 0
        SESSION=$(field session_id) || SESSION=""
        TARGET=$(field tool_input.file_path) || TARGET=""
        [ -n "$TARGET" ] || TARGET=$(field tool_input.notebook_path) || TARGET=""
        if [ -n "$TARGET" ]; then
          TARGET=$(clean "$TARGET")
          if [ -n "${HOME:-}" ]; then
            case "$TARGET" in
              "$HOME"/*) TARGET="~${TARGET#"$HOME"}" ;;
            esac
          fi
          TARGET=$(clip "$TARGET" \(AgentApprovalProtocol.targetLimit) tail)
        else
          CMD=$(field tool_input.command) || CMD=""
          TARGET=$(clip "$(clean "$CMD")" \(AgentApprovalProtocol.targetLimit) head)
        fi
        TOOL=$(clean "$TOOL" | cut -c1-48); SESSION=$(clean "$SESSION" | cut -c1-48)
        REPLY=$(printf 'REQ\\t%s\\t%s\\t%s\\n' "$TOOL" "$TARGET" "$SESSION" | /usr/bin/nc -U -w "$WAIT" "$SOCK" 2>/dev/null) || exit 0
        case "$REPLY" in
          allow) printf '%s' '\(AgentApprovalProtocol.hookOutput(for: .allow))' ;;
          deny) printf '%s' '\(AgentApprovalProtocol.hookOutput(for: .deny))' ;;
        esac
        exit 0

        """
    }

    /// Betiği (yalnızca sahibi okuyup çalıştırabilir) yazar ve yolunu döndürür.
    @discardableResult
    static func write(in folder: URL, fileManager: FileManager = .default) throws -> URL {
        try fileManager.createDirectory(at: folder, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        let socket = folder.appendingPathComponent(socketName).path
        let script = folder.appendingPathComponent(scriptName)
        try scriptContents(socketPath: socket).write(to: script, atomically: true, encoding: .utf8)
        try fileManager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: script.path)
        return script
    }
}
