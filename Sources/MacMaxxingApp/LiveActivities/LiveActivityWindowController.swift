import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

/// İlk tıklamayı da yutmadan işleyen barındırıcı: panel etkinleşmediği için gerekli.
private final class LiveActivityHostingView: NSHostingView<LiveActivityPillView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Hapa tıklayınca adanın hangi sekmeyle açılacağı; saf eşleme.
enum LiveActivityTapTarget {
    static func tab(for kind: LiveActivityKind) -> IslandTab? {
        switch kind {
        case .media: return .media
        case .meetings, .agents, .ambient: return .home
        case .charging, .devices, .aiUsage, .timers, .downloads, .recording, .builds, .calls, .notifications,
             .clipboard, .privacy, .systemAlerts: return nil
        }
    }
}

/// Üzerine gelince hapın altında açılan ajan adımları kartı.
struct LiveActivityAgentCard: View {
    static let width: CGFloat = 250
    static let rowHeight: CGFloat = 18
    static let padding: CGFloat = 12
    static let rowSpacing: CGFloat = 6

    @ObservedObject var model: LiveActivityPresentationModel
    var onTap: () -> Void = {}

    static func height(lineCount: Int) -> CGFloat {
        let count = CGFloat(max(1, lineCount))
        return padding * 2 + count * rowHeight + (count - 1) * rowSpacing
    }

    static func height(for activity: LiveActivity?) -> CGFloat {
        if let headphone = activity?.headphoneDetail { return HeadphoneCardContent.height(for: headphone) }
        return height(lineCount: activity?.detailLines.count ?? 0)
    }

    var body: some View {
        Group {
            if let headphone = model.cardActivity?.headphoneDetail {
                HeadphoneCardContent(detail: headphone, tint: model.cardActivity?.tint ?? .green)
                    .id(model.cardRevealID)
            } else {
                linesBody
            }
        }
        .background(Color.black, in: RoundedRectangle(cornerRadius: IslandTheme.Radius.card, style: .continuous))
        .contentShape(Rectangle())
        .onHover { model.isCardHovering = $0 }
        .onTapGesture(perform: onTap)
    }

    @ViewBuilder private var linesBody: some View {
        let lines = model.cardActivity?.detailLines ?? []
        let tint = model.cardActivity?.tint ?? .white
        VStack(alignment: .leading, spacing: Self.rowSpacing) {
            ForEach(Array(lines.enumerated()), id: \.offset) { index, line in
                HStack(spacing: 8) {
                    Circle()
                        .fill(tint.opacity(index == 0 ? 1 : 0.4))
                        .frame(width: 6, height: 6)
                    Text(line)
                        .font(.system(size: 12, weight: index == 0 ? .semibold : .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(index == 0 ? 0.95 : 0.6))
                        .lineLimit(1)
                        .truncationMode(.middle)
                    if index == 0, let detail = model.cardActivity?.agentDetail, detail.added + detail.removed > 0 {
                        Spacer(minLength: 4)
                        AgentChangeCountsText(added: detail.added, removed: detail.removed, size: 11).fixedSize()
                    }
                }
                .frame(height: Self.rowHeight)
            }
        }
        .padding(Self.padding)
        .frame(width: Self.width, height: Self.height(lineCount: lines.count), alignment: .topLeading)
    }
}

private final class LiveActivityCardHostingView: NSHostingView<LiveActivityAgentCard> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Panel kapalıyken çentiğin iki yanında canlı aktiviteyi gösteren etkinleşmeyen panel.
/// Görünür aktivite yokken pencere ekrandan tamamen kalkar; yalnızca kendi çerçevesini kaplar.
@MainActor
final class LiveActivityWindowController {
    private static let retractDelay: Duration = .milliseconds(520)
    private static let cardShowDelay: Duration = .milliseconds(400)
    private static let cardHideDelay: Duration = .milliseconds(200)

    private let window: NSPanel
    private let suppressor: TopSurfaceSuppressor
    private let model = LiveActivityPresentationModel()
    private let center: LiveActivityCenter
    private var cancellable: AnyCancellable?
    private var retractTask: Task<Void, Never>?
    private var expandTask: Task<Void, Never>?
    private let cardWindow: NSPanel
    private var cardShowTask: Task<Void, Never>?
    private var cardHideTask: Task<Void, Never>?
    private var hoverCancellable: AnyCancellable?
    private(set) var isCardVisible = false
    private var metrics = LiveActivityMetrics(notchWidth: 190, height: 32 + LiveActivityLayout.pillExtraHeight, earWidth: LiveActivityLayout.earWidth, hasNotch: true)
    private var hostingView: LiveActivityHostingView?
    private var screenProvider: () -> NSScreen? = { IslandScreenResolver.currentTarget() }
    private var detail: AgentDetailCardController!
    private var appearanceObserver: NSObjectProtocol?

    /// Pil tıklanınca (panel kapalıyken) kontrol paneli açılsın. Eşleşen sekme önceden seçilir.
    var onOpen: (NSScreen?) -> Void = { _ in }
    /// Görünür aktivite var/yok değişince çağrılır; hap yerini alırken üst çubuk hapı bastırılır.
    var onShowingChanged: (Bool) -> Void = { _ in }

    private(set) var isShowing = false

    /// Test seam for the backing panel.
    var panelWindow: NSPanel { window }

    init(center: LiveActivityCenter = .shared) {
        self.center = center
        window = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 300, height: 32),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        window.backgroundColor = .clear
        window.isOpaque = false
        window.hasShadow = false
        window.level = .statusBar
        window.collectionBehavior = [.canJoinAllSpaces, .stationary, .fullScreenAuxiliary, .ignoresCycle]
        window.hidesOnDeactivate = false
        window.isReleasedWhenClosed = false
        suppressor = TopSurfaceSuppressor(window: window)
        cardWindow = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: LiveActivityAgentCard.width, height: 60),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        cardWindow.backgroundColor = .clear
        cardWindow.isOpaque = false
        cardWindow.hasShadow = true
        cardWindow.level = .statusBar
        cardWindow.collectionBehavior = window.collectionBehavior
        cardWindow.hidesOnDeactivate = false
        cardWindow.isReleasedWhenClosed = false
        installContent()
        detail = AgentDetailCardController(model: model, pillWindow: window, anchor: { [weak self] in
            guard let self else { return nil }
            return AgentDetailAnchor(pillFrame: self.window.frame, metrics: self.metrics, screenFrame: self.window.screen?.frame)
        })
        detail.onOpen = { [weak self] in self?.openIsland(side: self?.model.pinnedSide ?? .leading) }
        appearanceObserver = NotificationCenter.default.addObserver(
            forName: LiveActivityAppearancePreferences.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.reposition() }
        }
    }

    private func handleTap(side: LiveActivitySide) {
        if let action = model.activity(on: side)?.tapAction {
            action()
            return
        }
        if let tapped = model.activity(on: side), tapped.kind == .agents, tapped.agentDetail != nil {
            hideCard()
            detail.toggle(side: side)
            return
        }
        openIsland(side: side)
    }

    private func openIsland(side: LiveActivitySide) {
        detail.dismiss()
        if let kind = model.activity(on: side)?.kind, let tab = LiveActivityTapTarget.tab(for: kind) {
            IslandModel.shared.select(tab)
        }
        hideCard()
        onOpen(window.screen)
    }

    private func installContent() {
        let view = LiveActivityHostingView(
            rootView: LiveActivityPillView(model: model, metrics: metrics, onTap: { [weak self] in self?.handleTap(side: $0) })
        )
        view.frame = NSRect(origin: .zero, size: window.frame.size)
        view.autoresizingMask = [.width, .height]
        window.contentView = view
        hostingView = view

        let card = LiveActivityCardHostingView(rootView: LiveActivityAgentCard(model: model, onTap: { [weak self] in
            guard let self else { return }
            self.handleTap(side: self.model.hoveredSide)
        }))
        card.frame = NSRect(origin: .zero, size: cardWindow.frame.size)
        card.autoresizingMask = [.width, .height]
        cardWindow.contentView = card
    }

    // MARK: Yaşam döngüsü

    /// Merkezi izlemeye başlar. Ayarlar kapalıyken çağrılmaz ve hiçbir iş yapılmaz.
    func start() {
        guard cancellable == nil else { return }
        cancellable = center.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.reconcile() }
            }
        hoverCancellable = Publishers.CombineLatest(
            Publishers.CombineLatest4(model.$isHovering, model.$isCardHovering, model.$activity, model.$hoveredSide),
            model.$secondary
        )
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                MainActor.assumeIsolated { self?.updateCard() }
            }
        reconcile()
    }

    func stop() {
        cancellable = nil
        hoverCancellable = nil
        hideCard()
        detail.dismiss()
        model.isHovering = false
        retractTask?.cancel()
        expandTask?.cancel()
        model.isExpanded = false
        model.activity = nil
        model.secondary = nil
        model.hoveredSide = .leading
        suppressor.hide()
        setShowing(false)
    }

    /// Kontrol paneli açılırken pencere soluklaşır, kapanınca geri gelir.
    func setSuppressed(_ suppressed: Bool, animated: Bool) {
        suppressor.setSuppressed(suppressed, animated: animated)
        if suppressed { hideCard(); detail.dismiss() }
    }

    // MARK: Ajan kartı

    private var wantsCard: Bool {
        let activity = model.cardActivity
        let autoOpen = activity?.headphoneDetail != nil
        let hasLines = !(activity?.detailLines.isEmpty ?? true)
        let wanted = autoOpen || ((model.isHovering || model.isCardHovering) && hasLines)
        return wanted && isShowing && model.isExpanded && !suppressor.isSuppressed && model.pinnedSide == nil
    }

    private func updateCard() {
        if wantsCard {
            cardHideTask?.cancel()
            cardHideTask = nil
            if isCardVisible {
                positionCard()
            } else if cardShowTask == nil {
                cardShowTask = Task { @MainActor [weak self] in
                    try? await Task.sleep(for: Self.cardShowDelay)
                    guard !Task.isCancelled, let self else { return }
                    self.cardShowTask = nil
                    if self.wantsCard { self.showCard() }
                }
            }
        } else {
            cardShowTask?.cancel()
            cardShowTask = nil
            guard isCardVisible, cardHideTask == nil else { return }
            cardHideTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: Self.cardHideDelay)
                guard !Task.isCancelled, let self else { return }
                self.cardHideTask = nil
                if !self.wantsCard { self.hideCard() }
            }
        }
    }

    private func showCard() {
        model.cardRevealID += 1
        positionCard()
        cardWindow.orderFrontRegardless()
        isCardVisible = true
    }

    private func hideCard() {
        cardShowTask?.cancel()
        cardShowTask = nil
        cardHideTask?.cancel()
        cardHideTask = nil
        model.isCardHovering = false
        guard isCardVisible else { return }
        cardWindow.orderOut(nil)
        isCardVisible = false
    }

    /// Kart hapın hemen altında durur; yan yana gösterimde imlecin altındaki kulakçığa ortalanır.
    private func positionCard() {
        let height = LiveActivityAgentCard.height(for: model.cardActivity)
        let frame = window.frame
        var midX = frame.midX
        if model.secondary != nil {
            let offset = metrics.notchWidth / 2 + metrics.earWidth / 2
            midX += model.hoveredSide == .trailing ? offset : -offset
        }
        var x = midX - LiveActivityAgentCard.width / 2
        if let screenFrame = window.screen?.frame {
            x = min(max(x, screenFrame.minX + 4), screenFrame.maxX - LiveActivityAgentCard.width - 4)
        }
        let origin = NSPoint(
            x: x,
            y: frame.minY + LiveActivityLayout.hoverInsetY - 4 - height
        )
        cardWindow.setFrame(NSRect(origin: origin, size: NSSize(width: LiveActivityAgentCard.width, height: height)), display: true)
    }

    /// Ekran değişince çerçeveyi yeniden hesaplar.
    func reposition() {
        guard isShowing else { return }
        applyGeometry()
        detail.refresh()
    }

    // MARK: Sunum

    private func reconcile() {
        guard cancellable != nil else { return }
        if let next = center.commitPair() {
            present(next.primary, secondary: next.secondary)
        } else {
            retract()
        }
    }

    private func present(_ activity: LiveActivity, secondary: LiveActivity?) {
        retractTask?.cancel()
        retractTask = nil
        if !isShowing {
            applyGeometry()
            model.activity = activity
            model.secondary = secondary
            model.isExpanded = false
            window.ignoresMouseEvents = suppressor.isSuppressed
            suppressor.show()
            setShowing(true)
            // Çentik genişliğinde başlayıp bir sonraki turda yayla dışarı açılır.
            expandTask?.cancel()
            expandTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .milliseconds(30))
                guard !Task.isCancelled, let self, self.isShowing else { return }
                self.model.isExpanded = true
            }
        } else {
            if model.activity != activity { model.activity = activity }
            if model.secondary != secondary { model.secondary = secondary }
            if !model.isExpanded { model.isExpanded = true }
            window.ignoresMouseEvents = suppressor.isSuppressed
        }
    }

    private func retract() {
        guard isShowing, retractTask == nil else { return }
        expandTask?.cancel()
        model.isExpanded = false
        model.isHovering = false
        hideCard()
        detail.dismiss()
        window.ignoresMouseEvents = true
        retractTask = Task { @MainActor [weak self] in
            try? await Task.sleep(for: Self.retractDelay)
            guard !Task.isCancelled, let self else { return }
            self.retractTask = nil
            guard self.center.visible == nil else { return }
            self.suppressor.hide()
            self.model.activity = nil
            self.model.secondary = nil
            self.setShowing(false)
        }
    }

    private func setShowing(_ showing: Bool) {
        guard isShowing != showing else { return }
        isShowing = showing
        onShowingChanged(showing)
    }

    private func applyGeometry() {
        guard let screen = screenProvider() ?? NSScreen.main else { return }
        metrics = LiveActivityLayout.metrics(for: screen)
        hostingView?.rootView = LiveActivityPillView(model: model, metrics: metrics, onTap: { [weak self] in self?.handleTap(side: $0) })
        let frame = LiveActivityLayout.frame(on: screen.frame, visibleFrame: screen.visibleFrame, metrics: metrics)
        window.setFrame(frame, display: true)
    }
}
