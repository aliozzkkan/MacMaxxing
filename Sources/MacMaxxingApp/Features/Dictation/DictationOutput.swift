import AppKit
import ApplicationServices
import Foundation
import MacMaxxingCore

enum DictationOutcome: Equatable {
    case empty
    case inserted
    case copied
    case shelved
    /// Typing into the app was not possible, so the text was copied instead.
    case copiedInstead(DictationFallbackReason)

    var isFallback: Bool {
        if case .copiedInstead = self { return true }
        return false
    }

    /// Short toast text; nil when nothing needs saying.
    var toastMessage: String? {
        switch self {
        case .empty: return L10n.tr("Konuşma algılanmadı.")
        case .inserted: return nil
        case .copied: return L10n.tr("Panoya kopyalandı.")
        case .shelved: return L10n.tr("Rafa eklendi.")
        case .copiedInstead(.accessibilityMissing):
            return L10n.tr("Yazılamadı: Erişilebilirlik izni yok. Metin panoya kopyalandı.")
        case .copiedInstead(.insertFailed):
            return L10n.tr("Yazılamadı. Metin panoya kopyalandı.")
        }
    }
}

enum DictationFallbackReason: Equatable {
    case accessibilityMissing, insertFailed
}

/// The system calls the router needs, replaceable in tests.
struct DictationOutputEnvironment {
    /// Whether synthetic keystrokes are allowed (Accessibility).
    var canInsert: () -> Bool
    /// Pastes into the frontmost app; true when the text went in.
    var insert: (String) async -> Bool
    var copy: (String) -> Void
    var addToShelf: (String) -> Void
}

@MainActor
struct DictationOutputRouter {
    let environment: DictationOutputEnvironment

    func route(_ text: String, to target: DictationOutputTarget) async -> DictationOutcome {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .empty }
        switch target {
        case .clipboard:
            environment.copy(text)
            return .copied
        case .shelf:
            environment.addToShelf(text)
            return .shelved
        case .activeApp:
            guard environment.canInsert() else {
                environment.copy(text)
                return .copiedInstead(.accessibilityMissing)
            }
            if await environment.insert(text) { return .inserted }
            environment.copy(text)
            return .copiedInstead(.insertFailed)
        }
    }
}

extension DictationOutputEnvironment {
    /// Pastes through the selection bar's replacer: previous clipboard restored, history capture paused.
    @MainActor
    static func live(context: FeatureContext) -> DictationOutputEnvironment {
        let pasteboard = SystemSelectionPasteboard()
        let replacer = SelectionReplacer(pasteboard: pasteboard,
                                         environment: .live(pauseHistory: context.pauseClipboardCapture))
        return DictationOutputEnvironment(
            canInsert: { AXIsProcessTrusted() },
            insert: { text in
                guard let app = NSWorkspace.shared.frontmostApplication,
                      app.processIdentifier != ProcessInfo.processInfo.processIdentifier else { return false }
                return await replacer.replace(with: text, targetPID: app.processIdentifier) == .pasted
            },
            copy: { text in _ = pasteboard.write(text) },
            addToShelf: context.addTextToShelf)
    }
}
