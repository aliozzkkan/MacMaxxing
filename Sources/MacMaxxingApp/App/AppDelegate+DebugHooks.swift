import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

#if DEBUG
extension AppDelegate {
    /// Gerçek ekran kontrolleri için yalnızca debug derlemede paneli dışarıdan açıp kapatır.
    func configureDebugPanelToggle() {
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.local.MacMaxxing.debug.togglePanel"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.togglePanel(on: nil)
            }
        }
        DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.local.MacMaxxing.debug.selectIslandTab"),
            object: nil,
            queue: .main
        ) { notification in
            let name = notification.object as? String
            MainActor.assumeIsolated {
                if let tab = IslandTab.allCases.first(where: { "\($0)" == name }) {
                    IslandModel.shared.select(tab)
                }
            }
        }
        // Gerçek ekran kontrolleri: pencereleri, paleti ve araçları fare/klavye olmadan açar.
        // `open`: "settings[:bölüm]", "palette[:sorgu]", "widgetLibrary". `runCommand`: palet komut kimliği.
        // `setFeature`: "kimlik=on|off". `dumpCommands`: komut listesini geçici klasöre yazar.
        // `scroll`: "0…1" oranı, görünen pencerelerin en büyük kaydırma alanını kaydırır. `closeWindows`: başlıklı pencereleri kapatır.
        // `click`: "x,y" ekran noktası (sol üst orijinli, screencapture ile aynı); o noktadaki pencereye basma/bırakma gönderir.
        for action in ["open", "runCommand", "setFeature", "dumpCommands", "scroll", "closeWindows", "click"] {
            DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.local.MacMaxxing.debug.\(action)"),
                object: nil,
                queue: .main
            ) { [weak self] notification in
                let argument = notification.object as? String ?? ""
                MainActor.assumeIsolated {
                    self?.handleDebugAction(action, argument: argument)
                }
            }
        }
    }

    static func debugLargestScrollView(in view: NSView?) -> NSScrollView? {
        guard let view else { return nil }
        var best: NSScrollView?
        var stack = [view]
        while let next = stack.popLast() {
            if let scroll = next as? NSScrollView, scroll.frame.height > (best?.frame.height ?? 0),
               (scroll.documentView?.frame.height ?? 0) > scroll.contentView.bounds.height {
                best = scroll
            }
            stack.append(contentsOf: next.subviews)
        }
        return best
    }

    func handleDebugAction(_ action: String, argument: String) {
        let parts = argument.split(separator: ":", maxSplits: 1).map(String.init)
        switch action {
        case "open":
            switch parts.first {
            case "settings":
                let section = SettingsSection.allCases.first { "\($0)" == parts.dropFirst().first } ?? .general
                showSettings(section: section)
            case "palette":
                commandPalette.show(initialQuery: parts.dropFirst().first ?? "")
            case "widgetLibrary":
                showWidgetLibrary()
            default:
                break
            }
        case "runCommand":
            paletteCommands().first { $0.id == argument }?.action()
        case "setFeature":
            let pair = argument.split(separator: "=", maxSplits: 1).map(String.init)
            guard pair.count == 2 else { return }
            FeatureCenter.shared.setEnabled(pair[0], pair[1] == "on")
        case "scroll":
            let fraction = min(max(CGFloat(Double(argument) ?? 0), 0), 1)
            for window in NSApp.windows where window.isVisible && window.styleMask.contains(.titled) {
                guard let scrollView = Self.debugLargestScrollView(in: window.contentView),
                      let document = scrollView.documentView else { continue }
                let range = max(document.frame.height - scrollView.contentView.bounds.height, 0)
                let y = document.isFlipped ? range * fraction : range * (1 - fraction)
                scrollView.contentView.scroll(to: NSPoint(x: 0, y: y))
                scrollView.reflectScrolledClipView(scrollView.contentView)
            }
        case "closeWindows":
            for window in NSApp.windows where window.isVisible && window.styleMask.contains(.titled) {
                window.close()
            }
        case "click":
            // Fare olayını pencerenin kendi `sendEvent` yoluyla verir; Erişilebilirlik izni gerektirmez.
            let numbers = argument.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
            guard numbers.count == 2, let primary = NSScreen.screens.first else { return }
            let screenPoint = NSPoint(x: numbers[0], y: primary.frame.height - numbers[1])
            let candidates = NSApp.windows.filter { $0.isVisible && !$0.ignoresMouseEvents && $0.frame.contains(screenPoint) }
            guard let window = candidates.max(by: { $0.level.rawValue < $1.level.rawValue }) else { return }
            let local = window.convertPoint(fromScreen: screenPoint)
            let time = ProcessInfo.processInfo.systemUptime
            let events: [(NSEvent.EventType, Float)] = [(.leftMouseDown, 1), (.leftMouseUp, 0)]
            for (type, pressure) in events {
                guard let event = NSEvent.mouseEvent(
                    with: type, location: local, modifierFlags: [], timestamp: time,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: pressure
                ) else { continue }
                window.sendEvent(event)
            }
        case "dumpCommands":
            // Pano kayıtları kullanıcı verisidir; dosyaya yazılmaz.
            let lines = paletteCommands().filter { !$0.id.hasPrefix("clipboard-") }
                .map { "\($0.id)\t\($0.title)\t\($0.subtitle)" }
            let url = FileManager.default.temporaryDirectory.appendingPathComponent("macmaxxing-debug-commands.txt")
            try? lines.joined(separator: "\n").write(to: url, atomically: true, encoding: .utf8)
        default:
            break
        }
    }
}
#endif
