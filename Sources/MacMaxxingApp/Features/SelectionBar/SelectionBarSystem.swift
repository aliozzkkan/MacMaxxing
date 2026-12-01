import AppKit
import ApplicationServices
import Foundation
import MacMaxxingCore

// MARK: - Selection reading (accessibility)

/// Reads the selection of the frontmost app. Implementations must be safe to call off the main thread.
protocol SelectionReading: Sendable {
    func readSelection() -> SelectionSnapshot?
}

struct AXSelectionReader: SelectionReading {
    static let timeout: Float = 0.15
    let ownProcessID: pid_t

    init(ownProcessID: pid_t = ProcessInfo.processInfo.processIdentifier) { self.ownProcessID = ownProcessID }

    func readSelection() -> SelectionSnapshot? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let pid = app.processIdentifier
        let bundleID = app.bundleIdentifier
        // Do not even query ourselves; the policy ignores this app anyway.
        guard pid != ownProcessID else {
            return SelectionSnapshot(text: "", rect: nil, isSecure: false, bundleID: bundleID, processID: pid)
        }
        let appElement = AXUIElementCreateApplication(pid)
        AXUIElementSetMessagingTimeout(appElement, Self.timeout)
        guard let focused = element(appElement, kAXFocusedUIElementAttribute) else { return nil }
        AXUIElementSetMessagingTimeout(focused, Self.timeout)
        let subrole = string(focused, kAXSubroleAttribute)
        let role = string(focused, kAXRoleAttribute)
        let secure = subrole == "AXSecureTextField" || role == "AXSecureTextField"
        if secure {
            return SelectionSnapshot(text: "", rect: nil, isSecure: true, bundleID: bundleID, processID: pid)
        }
        guard let text = string(focused, kAXSelectedTextAttribute), !text.isEmpty else { return nil }
        return SelectionSnapshot(text: text, rect: selectionRect(of: focused), isSecure: false,
                                 bundleID: bundleID, processID: pid)
    }

    private func selectionRect(of element: AXUIElement) -> CGRect? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXValueGetTypeID() else { return nil }
        var boundsRaw: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(element, kAXBoundsForRangeParameterizedAttribute as CFString,
                                                         raw, &boundsRaw) == .success,
              let boundsRaw, CFGetTypeID(boundsRaw) == AXValueGetTypeID() else { return nil }
        var rect = CGRect.zero
        guard AXValueGetValue(boundsRaw as! AXValue, .cgRect, &rect), // swiftlint:disable:this force_cast
              rect.width > 0, rect.height > 0 else { return nil }
        let primaryHeight = NSScreen.screens.first?.frame.height ?? 0
        let converted = SelectionBarPlacement.appKitRect(fromAX: rect, primaryScreenHeight: primaryHeight)
        // Some apps report a rectangle at the origin or off every display; treat that as unknown.
        guard NSScreen.screens.contains(where: { $0.frame.intersects(converted) }) else { return nil }
        return converted
    }

    private func element(_ parent: AXUIElement, _ attribute: String) -> AXUIElement? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(parent, attribute as CFString, &raw) == .success,
              let raw, CFGetTypeID(raw) == AXUIElementGetTypeID() else { return nil }
        return (raw as! AXUIElement) // swiftlint:disable:this force_cast
    }

    private func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var raw: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &raw) == .success else { return nil }
        return raw as? String
    }
}

// MARK: - Pasteboard

struct SelectionPasteboardSnapshot: Equatable {
    var items: [[String: Data]]
}

@MainActor
protocol SelectionPasteboard: AnyObject {
    var changeCount: Int { get }
    /// Nil when the contents are too large to keep safely.
    func snapshot() -> SelectionPasteboardSnapshot?
    func readString() -> String?
    @discardableResult func write(_ text: String) -> Bool
    func restore(_ snapshot: SelectionPasteboardSnapshot)
}

@MainActor
final class SystemSelectionPasteboard: SelectionPasteboard {
    private let board: NSPasteboard
    private let maximumBytes: Int

    init(board: NSPasteboard = .general, maximumBytes: Int = 32 * 1_024 * 1_024) {
        self.board = board
        self.maximumBytes = maximumBytes
    }

    var changeCount: Int { board.changeCount }

    func snapshot() -> SelectionPasteboardSnapshot? {
        var remaining = maximumBytes
        var items: [[String: Data]] = []
        for item in board.pasteboardItems ?? [] {
            var entry: [String: Data] = [:]
            for type in item.types {
                guard let data = item.data(forType: type), data.count <= remaining else { return nil }
                remaining -= data.count
                entry[type.rawValue] = data
            }
            items.append(entry)
        }
        return SelectionPasteboardSnapshot(items: items)
    }

    func readString() -> String? { board.string(forType: .string) }

    @discardableResult
    func write(_ text: String) -> Bool {
        board.clearContents()
        return board.setString(text, forType: .string)
    }

    func restore(_ snapshot: SelectionPasteboardSnapshot) {
        board.clearContents()
        let items = snapshot.items.map { content -> NSPasteboardItem in
            let item = NSPasteboardItem()
            for (type, data) in content { item.setData(data, forType: NSPasteboard.PasteboardType(type)) }
            return item
        }
        if !items.isEmpty { board.writeObjects(items) }
    }
}

// MARK: - Replace selection

/// Replaces the selected text of the frontmost app by pasting over it, keeping the user's clipboard intact.
@MainActor
final class SelectionReplacer {
    enum Outcome: Equatable { case pasted, copiedOnly }

    struct Environment {
        var canPaste: () -> Bool
        var isTargetFrontmost: (pid_t) -> Bool
        var sendKey: (SelectionSynthKey) -> Bool
        var pauseHistory: (TimeInterval) -> Void
        var sleep: (TimeInterval) async -> Void

        @MainActor
        static func live(pauseHistory: @escaping (TimeInterval) -> Void) -> Environment {
            Environment(
                canPaste: { AXIsProcessTrusted() },
                isTargetFrontmost: { NSWorkspace.shared.frontmostApplication?.processIdentifier == $0 },
                sendKey: { SelectionKeySender.send($0) },
                pauseHistory: pauseHistory,
                sleep: { try? await Task.sleep(nanoseconds: UInt64($0 * 1_000_000_000)) })
        }
    }

    static let pauseDuration: TimeInterval = 3
    static let settleBeforePaste: TimeInterval = 0.12
    static let settleAfterPaste: TimeInterval = 0.6

    private let pasteboard: SelectionPasteboard
    private let environment: Environment

    init(pasteboard: SelectionPasteboard, environment: Environment) {
        self.pasteboard = pasteboard
        self.environment = environment
    }

    /// Sequence: pause history, snapshot, write the new text, paste, wait, restore the snapshot.
    /// Falls back to leaving the new text on the clipboard when pasting is impossible.
    func replace(with text: String, targetPID: pid_t) async -> Outcome {
        guard environment.canPaste(), environment.isTargetFrontmost(targetPID),
              let snapshot = pasteboard.snapshot() else {
            pasteboard.write(text)
            return .copiedOnly
        }
        environment.pauseHistory(Self.pauseDuration)
        guard pasteboard.write(text) else {
            pasteboard.restore(snapshot)
            return .copiedOnly
        }
        let ours = pasteboard.changeCount
        await environment.sleep(Self.settleBeforePaste)
        guard pasteboard.changeCount == ours, environment.isTargetFrontmost(targetPID),
              environment.sendKey(.paste) else {
            // Keep the result on the clipboard so nothing is lost.
            return .copiedOnly
        }
        await environment.sleep(Self.settleAfterPaste)
        if pasteboard.changeCount == ours { pasteboard.restore(snapshot) }
        return .pasted
    }
}

/// Opt-in compatibility mode: copies the selection with a synthetic ⌘C for apps that expose no AX text.
@MainActor
final class SelectionCopyFallback {
    private let pasteboard: SelectionPasteboard
    private let environment: SelectionReplacer.Environment

    init(pasteboard: SelectionPasteboard, environment: SelectionReplacer.Environment) {
        self.pasteboard = pasteboard
        self.environment = environment
    }

    func copySelection(targetPID: pid_t, bundleID: String?, excluded: [String]) async -> String? {
        if let bundleID, excluded.contains(bundleID) { return nil }
        guard environment.canPaste(), environment.isTargetFrontmost(targetPID),
              let snapshot = pasteboard.snapshot() else { return nil }
        environment.pauseHistory(SelectionReplacer.pauseDuration)
        let before = pasteboard.changeCount
        guard environment.sendKey(.copy) else { return nil }
        await environment.sleep(0.15)
        var result: String?
        if pasteboard.changeCount != before { result = pasteboard.readString() }
        if pasteboard.changeCount != before { pasteboard.restore(snapshot) }
        return result
    }
}

enum SelectionSynthKey: Equatable { case paste, copy }

enum SelectionKeySender {
    @MainActor
    static func send(_ key: SelectionSynthKey) -> Bool {
        let code: CGKeyCode = key == .paste ? 9 : 8 // V, C
        guard let down = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true),
              let up = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: false) else { return false }
        down.flags = .maskCommand
        up.flags = .maskCommand
        down.post(tap: .cghidEventTap)
        up.post(tap: .cghidEventTap)
        return true
    }
}

// MARK: - Shortcuts

enum SelectionShortcutRunner {
    /// Runs `shortcuts run <name> -i <file>` with the text as input; arguments are never passed through a shell.
    static func run(name: String, input: String) {
        DispatchQueue.global(qos: .userInitiated).async {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("selection-bar-\(UUID().uuidString)")
            let file = directory.appendingPathComponent("input.txt")
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try Data(input.utf8).write(to: file)
            } catch { return }
            defer { try? FileManager.default.removeItem(at: directory) }
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/shortcuts")
            process.arguments = ["run", name, "-i", file.path]
            process.standardOutput = FileHandle.nullDevice
            process.standardError = FileHandle.nullDevice
            do {
                try process.run()
                process.waitUntilExit()
            } catch { return }
        }
    }
}
