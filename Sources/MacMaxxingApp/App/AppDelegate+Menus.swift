import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

extension AppDelegate {
    func configureStatusItem() {
        guard let button = statusItem.button else {
            return
        }

        button.image = AppIconPreferences.load().statusSymbol.image()
        button.imagePosition = .imageLeading
        button.title = L10n.tr("W")
        button.sendAction(on: [.leftMouseUp, .rightMouseUp])
        button.action = #selector(handleStatusItemClick)
        button.target = self
        AppIconPersonalization.shared.attach(statusItem: statusItem)
    }

    @objc func handleStatusItemClick() {
        if NSApp.currentEvent?.type == .rightMouseUp {
            showStatusItemContextMenu()
        } else if !MenuBarCenterFeature.handleStatusItemClick(optionHeld: NSEvent.modifierFlags.contains(.option)) {
            togglePanelFromStatusItem()
        }
    }

    func showStatusItemContextMenu() {
        guard let button = statusItem.button else {
            return
        }

        let menu = NSMenu(title: L10n.tr("MacMaxxing"))
        let commands = NSMenuItem(title: L10n.tr("Komut ara…") + (commandPalette.shortcutAvailable ? "  " + (CommandPaletteHotkeyModel.shared.hotkey?.displayString ?? "") : ""), action: #selector(showCommandPalette), keyEquivalent: "")
        commands.target = self
        menu.addItem(commands)
        menu.addItem(.separator())
        for item in TopBarHandleMenuItem.defaultItems {
            if item.action == .quit {
                let welcome = NSMenuItem(title: L10n.tr("Karşılama turunu göster"), action: #selector(showOnboardingFromMenu), keyEquivalent: "")
                welcome.target = self
                welcome.image = NSImage(systemSymbolName: "sparkles", accessibilityDescription: welcome.title)
                menu.addItem(welcome)
                menu.addItem(.separator())
            }
            let menuItem = NSMenuItem(
                title: item.title,
                action: #selector(handleStatusItemMenuItem(_:)),
                keyEquivalent: ""
            )
            menuItem.target = self
            menuItem.representedObject = item.action
            menuItem.image = NSImage(systemSymbolName: item.systemImageName, accessibilityDescription: item.title)
            menu.addItem(menuItem)

            if item.action == .widgetLibrary || item.action == .settings {
                menu.addItem(.separator())
            }
        }

        let origin = NSPoint(x: 0, y: button.bounds.minY)
        menu.popUp(positioning: nil, at: origin, in: button)
    }

    @objc func handleStatusItemMenuItem(_ sender: NSMenuItem) {
        guard let action = sender.representedObject as? TopBarHandleMenuAction else {
            return
        }

        guard let button = statusItem.button else {
            return
        }

        handleTopBarMenuAction(action, anchorView: button)
    }
}
