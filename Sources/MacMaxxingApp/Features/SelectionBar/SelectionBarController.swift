import AppKit
import MacMaxxingCore
import SwiftUI

/// Floating panel that never becomes key or main, so the source app keeps its selection and focus.
final class SelectionBarPanel: NSPanel {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }

    static func make(size: CGSize) -> SelectionBarPanel {
        let panel = SelectionBarPanel(contentRect: CGRect(origin: .zero, size: size),
                                      styleMask: [.borderless, .nonactivatingPanel],
                                      backing: .buffered, defer: false)
        panel.isOpaque = false
        panel.backgroundColor = .clear
        panel.hasShadow = true
        panel.level = .floating
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .ignoresCycle, .transient]
        panel.isReleasedWhenClosed = false
        panel.hidesOnDeactivate = false
        panel.animationBehavior = .none
        panel.becomesKeyOnlyIfNeeded = true
        return panel
    }
}

private final class ClosureMenuItem: NSMenuItem {
    private let handler: () -> Void

    init(title: String, symbol: String?, handler: @escaping () -> Void) {
        self.handler = handler
        super.init(title: title, action: #selector(fire), keyEquivalent: "")
        target = self
        if let symbol { image = NSImage(systemSymbolName: symbol, accessibilityDescription: nil) }
    }

    required init(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    @objc private func fire() { handler() }
}

/// Owns the watcher, the bar, the translate popover and the toast.
@MainActor
final class SelectionBarController {
    private let context: FeatureContext
    private let preferences: SelectionBarPreferences
    private let reader: SelectionReading
    private let pasteboard: SelectionPasteboard
    private let environment: SelectionReplacer.Environment
    private let replacer: SelectionReplacer
    private let copyFallback: SelectionCopyFallback

    private var state = SelectionBarDismissalState()
    private var panel: SelectionBarPanel?
    private var popoverPanel: SelectionBarPanel?
    private var toastPanel: SelectionBarPanel?
    private var toastTask: Task<Void, Never>?
    private var pending: Task<Void, Never>?
    private var monitors: [Any] = []
    private var tickTimer: Timer?
    private var activationObserver: NSObjectProtocol?
    private var mouseDownLocation: CGPoint = .zero
    private var current: (text: String, pid: pid_t)?
    private var translateModel: QuickTranslateModel?

    private var now: TimeInterval { ProcessInfo.processInfo.systemUptime }
    private var reduceMotion: Bool { NSWorkspace.shared.accessibilityDisplayShouldReduceMotion }

    init(context: FeatureContext, preferences: SelectionBarPreferences,
         reader: SelectionReading = AXSelectionReader(),
         pasteboard: SelectionPasteboard = SystemSelectionPasteboard()) {
        self.context = context
        self.preferences = preferences
        self.reader = reader
        self.pasteboard = pasteboard
        let environment = SelectionReplacer.Environment.live(pauseHistory: context.pauseClipboardCapture)
        self.environment = environment
        replacer = SelectionReplacer(pasteboard: pasteboard, environment: environment)
        copyFallback = SelectionCopyFallback(pasteboard: pasteboard, environment: environment)
    }

    // MARK: Lifecycle

    func start() {
        stop()
        let global: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown, .otherMouseDown, .leftMouseUp, .scrollWheel, .keyDown]
        if let monitor = NSEvent.addGlobalMonitorForEvents(matching: global, handler: { [weak self] event in
            let type = event.type, flags = event.modifierFlags, keyCode = event.keyCode
            MainActor.assumeIsolated { self?.handleGlobal(type: type, flags: flags, keyCode: keyCode, clickCount: event.clickCount) }
        }) { monitors.append(monitor) }
        // Clicks on other windows of this app (settings, palette) count as "outside" as well.
        if let monitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown], handler: { [weak self] event in
            MainActor.assumeIsolated { self?.handleLocalClick(event) }
            return event
        }) { monitors.append(monitor) }
        activationObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dispatch(.appSwitch) }
        }
    }

    /// Boşta kapanma sayacı yalnızca seçim çubuğu görünürken çalışır; görünmüyorsa zamanlayıcı yoktur.
    private func syncTickTimer() {
        if state.isVisible {
            guard tickTimer == nil else { return }
            let timer = Timer.scheduledTimer(withTimeInterval: 0.5, repeats: true) { [weak self] _ in
                MainActor.assumeIsolated { self?.dispatch(.tick) }
            }
            timer.tolerance = 0.25
            tickTimer = timer
        } else {
            tickTimer?.invalidate()
            tickTimer = nil
        }
    }

    func stop() {
        monitors.forEach { NSEvent.removeMonitor($0) }
        monitors = []
        if let activationObserver { NSWorkspace.shared.notificationCenter.removeObserver(activationObserver) }
        activationObserver = nil
        tickTimer?.invalidate()
        tickTimer = nil
        pending?.cancel()
        hideAll(animated: false)
        toastTask?.cancel()
        toastPanel?.orderOut(nil)
    }

    // MARK: Events

    private func handleGlobal(type: NSEvent.EventType, flags: NSEvent.ModifierFlags, keyCode: UInt16, clickCount: Int) {
        switch type {
        case .leftMouseDown:
            mouseDownLocation = NSEvent.mouseLocation
            pending?.cancel()
            if !isInsideOurPanels(NSEvent.mouseLocation) { dispatch(.clickOutside) }
        case .rightMouseDown, .otherMouseDown:
            pending?.cancel()
            if !isInsideOurPanels(NSEvent.mouseLocation) { dispatch(.clickOutside) }
        case .leftMouseUp:
            handleMouseUp(flags: flags, clickCount: clickCount)
        case .scrollWheel:
            dispatch(.scroll)
        case .keyDown:
            dispatch(keyCode == 53 ? .escape : .keyPress)
        default:
            break
        }
    }

    private func handleLocalClick(_ event: NSEvent) {
        guard let window = event.window, window !== panel, window !== popoverPanel else { return }
        dispatch(.clickOutside)
    }

    private func isInsideOurPanels(_ point: CGPoint) -> Bool {
        [panel, popoverPanel].contains { $0?.isVisible == true && $0?.frame.contains(point) == true }
    }

    private func dispatch(_ event: SelectionBarDismissalState.Event) {
        if state.handle(event, now: now) { hideAll(animated: true) }
        syncTickTimer()
    }

    private func handleMouseUp(flags: NSEvent.ModifierFlags, clickCount: Int) {
        let up = NSEvent.mouseLocation
        let distance = hypot(up.x - mouseDownLocation.x, up.y - mouseDownLocation.y)
        guard SelectionTriggerPolicy.gestureDecision(dragDistance: distance, clickCount: clickCount, modifiers: flags) == nil else { return }
        pending?.cancel()
        pending = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard !Task.isCancelled else { return }
            await self?.process(anchor: up)
        }
    }

    private func process(anchor: CGPoint) async {
        let settings = preferences.settings
        let reader = self.reader
        var snapshot = await Task.detached(priority: .userInitiated) { reader.readSelection() }.value
        guard !Task.isCancelled else { return }
        if (snapshot?.text.isEmpty ?? true), snapshot?.isSecure != true, settings.compatibilityMode,
           let app = NSWorkspace.shared.frontmostApplication,
           app.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            if let text = await copyFallback.copySelection(targetPID: app.processIdentifier, bundleID: app.bundleIdentifier,
                                                          excluded: settings.excludedBundleIDs) {
                snapshot = SelectionSnapshot(text: text, rect: nil, isSecure: false,
                                             bundleID: app.bundleIdentifier, processID: app.processIdentifier)
            }
        }
        guard !Task.isCancelled, let snapshot else { return }
        switch SelectionTriggerPolicy.evaluate(snapshot: snapshot, settings: settings, ownBundleID: Bundle.main.bundleIdentifier) {
        case .show(let text): present(text: text, snapshot: snapshot, anchor: anchor)
        case .ignore: break
        }
    }

    // MARK: Bar

    private func screen(containing point: CGPoint) -> NSScreen? {
        NSScreen.screens.first { $0.frame.contains(point) } ?? NSScreen.main
    }

    private func present(text: String, snapshot: SelectionSnapshot, anchor: CGPoint) {
        hideAll(animated: false)
        let settings = preferences.settings
        let items = SelectionBarItem.items(for: text, settings: settings, translationAvailable: QuickTranslateSupport.isAvailable)
        let size = SelectionBarLayout.size(itemCount: items.count)
        guard let visible = screen(containing: snapshot.rect?.origin ?? anchor)?.visibleFrame else { return }
        let placement = SelectionBarPlacement.place(selection: snapshot.rect, anchor: anchor, size: size, visible: visible)
        let panel = self.panel ?? SelectionBarPanel.make(size: size)
        self.panel = panel
        current = (text, snapshot.processID)
        let view = SelectionBarView(items: items, animated: !reduceMotion,
                                    onSelect: { [weak self] item in self?.perform(item) },
                                    onHover: { [weak self] in self?.dispatch(.hover($0)) })
        panel.contentView = NSHostingView(rootView: view)
        panel.setFrame(placement.frame, display: false)
        panel.alphaValue = 1
        state.show(now: now)
        syncTickTimer()
        panel.orderFrontRegardless()
    }

    private func hideAll(animated: Bool) {
        state.hide()
        syncTickTimer()
        translateModel = nil
        for target in [panel, popoverPanel] {
            guard let target, target.isVisible else { continue }
            if animated && !reduceMotion {
                NSAnimationContext.runAnimationGroup({ context in
                    context.duration = 0.12
                    target.animator().alphaValue = 0
                }, completionHandler: { MainActor.assumeIsolated {
                    if !self.state.isVisible { target.orderOut(nil) }
                } })
            } else {
                target.orderOut(nil)
            }
        }
        if popoverPanel?.isVisible != true { popoverPanel?.contentView = nil }
    }

    // MARK: Actions

    private func perform(_ item: SelectionBarItem) {
        guard let current else { return }
        let text = current.text
        switch item {
        case .open(let kind):
            switch kind {
            case .url(let url): NSWorkspace.shared.open(url)
            case .email(let address):
                if let url = URL(string: "mailto:" + address) { NSWorkspace.shared.open(url) }
            case .plain: break
            }
            dispatch(.escape)
        case .builtIn(.copy):
            copyToPasteboard(text)
            showToast(L10n.tr("Kopyalandı"))
            dispatch(.escape)
        case .builtIn(.search):
            let query = String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1_000))
            if let url = SelectionTemplate.url(from: preferences.settings.searchTemplate, query: query) { NSWorkspace.shared.open(url) }
            dispatch(.escape)
        case .builtIn(.translate):
            showTranslate(text: text)
        case .builtIn(.shelf):
            context.addTextToShelf(text)
            showToast(L10n.tr("Rafa eklendi"))
            dispatch(.escape)
        case .builtIn(.more):
            showMoreMenu(text: text, pid: current.pid)
        }
    }

    private func copyToPasteboard(_ text: String) {
        pasteboard.write(text)
    }

    private func showMoreMenu(text: String, pid: pid_t) {
        guard let panel else { return }
        let menu = NSMenu()
        menu.autoenablesItems = false
        for transform in SelectionTextTransform.allCases {
            let symbol = transform == .cleanWhitespace ? "text.alignleft" : "textformat"
            menu.addItem(ClosureMenuItem(title: transform.title, symbol: symbol) { [weak self] in
                self?.replaceSelection(with: transform.apply(to: text), pid: pid)
            })
        }
        menu.addItem(.separator())
        menu.addItem(ClosureMenuItem(title: L10n.tr("Karakter ve sözcük sayısı"), symbol: "number") { [weak self] in
            self?.showToast(SelectionTextTools.statsDescription(SelectionTextTools.stats(for: text)), duration: 3.5)
            self?.dispatch(.escape)
        })
        let customs = preferences.settings.customActions
        if !customs.isEmpty {
            menu.addItem(.separator())
            for action in customs {
                menu.addItem(ClosureMenuItem(title: action.name, symbol: action.symbol) { [weak self] in
                    self?.run(custom: action, text: text)
                })
            }
        }
        state.handle(.menu(true), now: now)
        // Blocks until the menu closes; the dismissal state keeps the bar alive meanwhile.
        menu.popUp(positioning: nil, at: CGPoint(x: panel.frame.maxX - SelectionBarLayout.buttonSize - 4, y: panel.frame.minY - 4), in: nil)
        if state.handle(.menu(false), now: now) { hideAll(animated: true) }
    }

    private func run(custom action: SelectionCustomAction, text: String) {
        switch action.kind {
        case .openURL:
            if let url = SelectionTemplate.url(from: action.template, query: String(text.prefix(1_000))) { NSWorkspace.shared.open(url) }
        case .shortcut:
            SelectionShortcutRunner.run(name: action.template, input: text)
            showToast(L10n.tr("Kısayol çalıştırıldı"))
        case .copyTemplate:
            copyToPasteboard(SelectionTemplate.expandCopy(action.template, query: text))
            showToast(L10n.tr("Kopyalandı"))
        }
        dispatch(.escape)
    }

    private func replaceSelection(with newText: String, pid: pid_t) {
        let anchor = panel?.frame
        dispatch(.escape)
        Task { [weak self] in
            guard let self else { return }
            let outcome = await self.replacer.replace(with: newText, targetPID: pid)
            if outcome == .copiedOnly {
                self.showToast(L10n.tr("Yapıştırılamadı; sonuç panoya kopyalandı."), near: anchor, duration: 3)
            }
        }
    }

    // MARK: Translate

    private func showTranslate(text: String) {
        guard let panel, let visible = screen(containing: panel.frame.origin)?.visibleFrame, let current else { return }
        let model = QuickTranslateModel(sourceText: text, rememberedTarget: preferences.settings.translateTarget)
        model.onTargetChanged = { [weak self] code in self?.preferences.settings.translateTarget = code }
        translateModel = model
        let size = CGSize(width: QuickTranslateLayout.width, height: model.preferredHeight)
        let placement = SelectionBarPlacement.place(selection: panel.frame, anchor: CGPoint(x: panel.frame.midX, y: panel.frame.midY),
                                                    size: size, visible: visible, gap: 6)
        let popover = popoverPanel ?? SelectionBarPanel.make(size: size)
        popoverPanel = popover
        let view = QuickTranslateView(model: model,
                                      onCopy: { [weak self] in
                                          guard let result = model.translatedText else { return }
                                          self?.copyToPasteboard(result)
                                          self?.showToast(L10n.tr("Kopyalandı"))
                                      },
                                      onReplace: { [weak self] in
                                          guard let result = model.translatedText else { return }
                                          self?.replaceSelection(with: result, pid: current.pid)
                                      },
                                      onClose: { [weak self] in self?.dispatch(.escape) })
            .onHover { [weak self] in self?.dispatch(.hover($0)) }
        popover.contentView = NSHostingView(rootView: view)
        popover.setFrame(placement.frame, display: false)
        popover.alphaValue = 1
        state.handle(.translatePopover(true), now: now)
        popover.orderFrontRegardless()
    }

    // MARK: Toast

    private func showToast(_ message: String, near: CGRect? = nil, duration: TimeInterval = 1.6) {
        let hosting = NSHostingView(rootView: SelectionToastView(message: message))
        let size = hosting.fittingSize
        let anchorFrame = near ?? panel?.frame ?? CGRect(origin: NSEvent.mouseLocation, size: .zero)
        guard let visible = screen(containing: anchorFrame.origin)?.visibleFrame else { return }
        let placement = SelectionBarPlacement.place(selection: anchorFrame, anchor: CGPoint(x: anchorFrame.midX, y: anchorFrame.midY),
                                                    size: size, visible: visible)
        let toast = toastPanel ?? SelectionBarPanel.make(size: size)
        toastPanel = toast
        toast.ignoresMouseEvents = true
        toast.contentView = hosting
        toast.setFrame(placement.frame, display: false)
        toast.alphaValue = reduceMotion ? 1 : 0
        toast.orderFrontRegardless()
        if !reduceMotion {
            NSAnimationContext.runAnimationGroup { context in
                context.duration = 0.14
                toast.animator().alphaValue = 1
            }
        }
        toastTask?.cancel()
        toastTask = Task { [weak toast] in
            try? await Task.sleep(nanoseconds: UInt64(duration * 1_000_000_000))
            guard !Task.isCancelled else { return }
            toast?.orderOut(nil)
        }
    }
}
