import AppKit
import Carbon
import SwiftUI
import MacMaxxingCore

@MainActor
final class PaletteWindowCommands: ObservableObject {
    @Published var commands: [PaletteCommand] = []

    func apply(_ outcome: WindowSearchService.Outcome,
               openSettings: @escaping @MainActor () -> Void = PermissionCenter.openAccessibilitySettings) {
        switch outcome {
        case .permissionRequired:
            commands = [PaletteCommand(id: "window-accessibility-permission",
                title: L10n.tr("Pencere araması için Erişilebilirlik izni gerekiyor"),
                subtitle: L10n.tr("MacMaxxing için izin ayarlarını aç"), symbol: "lock.shield", action: openSettings)]
        case .windows(let results):
            commands = results.map { result in
                PaletteCommand(id: "window-" + result.id, title: result.title,
                    subtitle: L10n.tr("Pencere • \(result.applicationName)"), symbol: "macwindow",
                    section: L10n.tr("Pencereler"), action: result.activate)
            }
        }
    }
}

extension Notification.Name {
    static let macMaxxingPaletteMove = Notification.Name("MacMaxxing.PaletteMove")
    static let macMaxxingOpenWidget = Notification.Name("MacMaxxing.OpenWidgetFromCommand")
}

/// An extra action shown in a row's context menu (right click).
struct PaletteContextAction: Identifiable {
    let id: String
    let title: String
    let symbol: String
    let action: @MainActor () -> Void

    init(id: String, title: String, symbol: String, action: @escaping @MainActor () -> Void) {
        self.id = id
        self.title = title
        self.symbol = symbol
        self.action = action
    }
}

struct PaletteCommand: Identifiable {
    let id: String
    let title: String
    let subtitle: String
    let symbol: String
    let action: @MainActor () -> Void
    /// Section caption in the palette list; `nil` falls back to "Hesap" for the calculator and "Komutlar" otherwise.
    var section: String?
    /// Replaces the SF Symbol when set (file and app icons).
    var icon: NSImage?
    /// A large text glyph (emoji) drawn instead of the symbol.
    var glyph: String?
    /// Runs on Command + Return.
    var secondaryAction: (@MainActor () -> Void)?
    /// Short label of the secondary action shown as a key hint.
    var secondaryHint: String?
    /// The palette stays open after the action ran.
    var keepsPaletteOpen: Bool
    /// Right-click menu entries.
    var contextActions: [PaletteContextAction]
    /// Extra words the search matches but the row never shows (other forms of the title's words).
    var keywords = ""
    /// Short names that, typed exactly, put this command first ("ocr" → screen text reading).
    var aliases: [String] = []

    init(id: String, title: String, subtitle: String, symbol: String,
         section: String? = nil, icon: NSImage? = nil, glyph: String? = nil,
         secondaryAction: (@MainActor () -> Void)? = nil, secondaryHint: String? = nil,
         keepsPaletteOpen: Bool = false, contextActions: [PaletteContextAction] = [],
         keywords: String = "", aliases: [String] = [],
         action: @escaping @MainActor () -> Void) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.symbol = symbol
        self.action = action
        self.section = section
        self.icon = icon
        self.glyph = glyph
        self.secondaryAction = secondaryAction
        self.secondaryHint = secondaryHint
        self.keepsPaletteOpen = keepsPaletteOpen
        self.contextActions = contextActions
        self.keywords = keywords
        self.aliases = aliases
    }

    /// The command Command + Return runs: the secondary action as a plain command.
    var secondaryCommand: PaletteCommand? {
        guard let secondaryAction else { return nil }
        return PaletteCommand(id: id + "#secondary", title: title, subtitle: subtitle, symbol: symbol,
                              action: secondaryAction)
    }
}

/// The application that was frontmost before the palette opened; features paste into it.
@MainActor
enum PaletteContext {
    static var previousApplication: NSRunningApplication?
}

@MainActor
final class CommandPaletteController {
    var commands: () -> [PaletteCommand] = { [] }
    /// Panel theme and glass kind; defaults to the saved Liquid Glass settings.
    var appearance: @MainActor () -> DashboardAppearance = { SettingsStore().load().dashboardAppearance }
    private var window: NSPanel?
    static let hotkeyID = "command-palette"
    private var localMonitor: Any?
    private var previousApplication: NSRunningApplication?
    private(set) var shortcutAvailable = false
    private let windowCommands = PaletteWindowCommands()
    private var searchTask: Task<Void, Never>?
    private var searchTicket = UUID()

    func registerShortcut() {
        guard localMonitor == nil else { return }
        let model = CommandPaletteHotkeyModel.shared
        model.onChange = { [weak self] in self?.applyShortcut() }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            if CommandPaletteHotkeyModel.shared.matches(keyCode: event.keyCode, flags: event.modifierFlags) {
                self?.show(); return nil
            }
            if self?.window?.isKeyWindow == true {
                if event.keyCode == 125 || event.keyCode == 126 {
                    NotificationCenter.default.post(name: .macMaxxingPaletteMove, object: event.keyCode == 125 ? 1 : -1)
                    return nil
                }
                if event.keyCode == 53 { self?.hide(); return nil }
            }
            return event
        }
        applyShortcut()
    }

    /// (Re)registers the stored shortcut; a cleared shortcut leaves no global key behind.
    private func applyShortcut() {
        let model = CommandPaletteHotkeyModel.shared
        GlobalHotkeyCenter.shared.unregister(id: Self.hotkeyID)
        guard let hotkey = model.hotkey else {
            shortcutAvailable = false
            model.registrationFailed = false
            return
        }
        shortcutAvailable = GlobalHotkeyCenter.shared.register(id: Self.hotkeyID, hotkey: hotkey) { [weak self] in self?.show() }
        model.registrationFailed = !shortcutAvailable
    }

    func stop() {
        searchTask?.cancel()
        searchTicket = UUID()
        GlobalHotkeyCenter.shared.unregister(id: Self.hotkeyID)
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        localMonitor = nil
        shortcutAvailable = false
    }

    static let windowSize = NSSize(width: 600, height: 460)

    /// Fades the panel out (no animation with Reduce Motion).
    func hide() {
        guard let window, window.isVisible else { return }
        if NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            window.orderOut(nil)
            return
        }
        NSAnimationContext.runAnimationGroup({ context in
            context.duration = 0.12
            window.animator().alphaValue = 0
        }, completionHandler: {
            MainActor.assumeIsolated {
                // A show() during the fade restored the alpha; leave that window alone.
                guard window.alphaValue < 0.05 else { return }
                window.orderOut(nil)
                window.alphaValue = 1
            }
        })
    }

    func show(initialQuery: String = "") {
        searchTask?.cancel()
        let ticket = UUID()
        searchTicket = ticket
        windowCommands.commands = []
        let frontmost = NSWorkspace.shared.frontmostApplication
        previousApplication = frontmost == NSRunningApplication.current ? nil : frontmost
        PaletteContext.previousApplication = previousApplication
        if window == nil {
            let panel = NSPanel(contentRect: NSRect(origin: .zero, size: Self.windowSize),
                                styleMask: [.titled, .closable, .utilityWindow], backing: .buffered, defer: false)
            panel.title = L10n.tr("MacMaxxing Komutlar")
            panel.isReleasedWhenClosed = false
            AppWindowChrome.configure(panel)
            window = panel
        }
        window?.alphaValue = 1
        window?.contentView = AppWindowHostingView(rootView: CommandPaletteView(
            commands: commands(), windowCommands: windowCommands, appearance: appearance(),
            initialQuery: initialQuery,
            dismiss: { [weak self] in self?.hide() }
        ) { [weak self] command in
            if !command.keepsPaletteOpen { self?.hide() }
            // Capture selection and menus must get a chance to dismiss first.
            DispatchQueue.main.asyncAfter(deadline: .now() + (command.keepsPaletteOpen ? 0 : 0.15)) { command.action() }
        })
        window?.setContentSize(Self.windowSize)
        window?.center()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        searchTask = Task { [weak self] in
            let results = await WindowSearchService.openWindows()
            guard let self, searchTicket == ticket, !Task.isCancelled, window?.isVisible == true else { return }
            windowCommands.apply(results)
        }
    }

    func pastePlainText() { PlainTextPasteService.paste(into: previousApplication) }
}
