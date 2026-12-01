import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

/// Kartta bir onay butonuna basılınca çağrılır; onay özelliği açıkken kendini buraya bağlar.
@MainActor
enum AgentApprovalDecisionRouter {
    static var handler: ((String, Bool) -> Void)?
    /// "Yerel ağda gönder" alma isteklerinin kartı aynı düğmeleri kullanır; kimliği `localsend:` ile başlar.
    static var localSendHandler: ((String, Bool) -> Void)?

    static func dispatch(id: String, allow: Bool) {
        if id.hasPrefix("localsend:") { localSendHandler?(id, allow) } else { handler?(id, allow) }
    }
}

/// Hapın altına sabitlenen genişleyen ajan kartı (Liquid Glass). Önce "ne yapıyor" cümlesi,
/// sonra ilerleme ve özet, en altta son adımlar ve ajanın uygulamasına geçiş düğmesi.
struct AgentDetailCardView: View {
    static let width: CGFloat = 320
    static let padding: CGFloat = 14
    static let headerHeight: CGFloat = 36
    static let headlineHeight: CGFloat = 38
    static let planHeight: CGFloat = 30
    static let summaryHeight: CGFloat = 16
    static let rowHeight: CGFloat = 22
    static let rowSpacing: CGFloat = 2
    static let sectionSpacing: CGFloat = 10
    static let approvalHeight: CGFloat = 84
    /// Each extra line of the command/path under review: monospaced 11 pt.
    static let approvalTargetLineHeight: CGFloat = 14
    static let approvalTargetMaximumLines = 6
    /// Characters per line of the monospaced target in the 320 pt card (measured with margin).
    static let approvalTargetCharactersPerLine = 42
    static let footerHeight: CGFloat = 30

    let detail: AgentCardDetail
    let tint: Color
    var icon: NSImage?
    var now: Date = Date()
    /// Düğmeye basılınca: ajanın uygulaması çalışıyorsa o, yoksa `nil` (ada açılır).
    var onOpen: (NSRunningApplication?) -> Void = { _ in }
    var onDecision: (String, Bool) -> Void = { _, _ in }

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    private static let working = Color(red: 0.36, green: 0.86, blue: 0.46)

    /// İçeriğe göre kesin yükseklik; saf, test edilir.
    static func height(for detail: AgentCardDetail) -> CGFloat {
        var sections: [CGFloat] = [headerHeight]
        if let approval = detail.approval { sections.append(approvalBlockHeight(for: approval)) }
        if detail.approval == nil, detail.headline != nil { sections.append(headlineHeight) }
        if detail.plan != nil { sections.append(planHeight) }
        if showsSummary(detail) { sections.append(summaryHeight) }
        let rows = CGFloat(detail.rows.count)
        if rows > 0 { sections.append(rows * rowHeight + (rows - 1) * rowSpacing) }
        sections.append(footerHeight)
        return padding * 2 + sections.reduce(0, +) + CGFloat(sections.count - 1) * sectionSpacing
    }

    /// The approval block grows with the command or path so the user sees what they approve.
    static func approvalBlockHeight(for approval: AgentApprovalPrompt) -> CGFloat {
        approvalHeight + CGFloat(approvalTargetLines(approval.target)) * approvalTargetLineHeight
    }

    static func approvalTargetLines(_ target: String?) -> Int {
        guard let target, !target.isEmpty else { return 0 }
        let lines = (target.count + approvalTargetCharactersPerLine - 1) / approvalTargetCharactersPerLine
        return min(max(lines, 1), approvalTargetMaximumLines)
    }

    static func showsSummary(_ detail: AgentCardDetail) -> Bool {
        detail.summary != nil || detail.added + detail.removed > 0
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 22, style: .continuous) }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            content(now: timeline.date)
        }
        .padding(Self.padding)
        .frame(width: Self.width, height: Self.height(for: detail), alignment: .topLeading)
        .background { glass }
        .clipShape(shape)
        .overlay(shape.strokeBorder(Color.white.opacity(0.14), lineWidth: 0.75))
        .environment(\.colorScheme, .dark)
        .scaleEffect(reduceMotion || appeared ? 1 : 0.94, anchor: .top)
        .opacity(appeared ? 1 : 0)
        .onAppear {
            withAnimation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.38, dampingFraction: 0.82)) {
                appeared = true
            }
        }
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private var glass: some View {
        ZStack {
            if #available(macOS 26.0, *) {
                Color.clear.glassEffect(.regular, in: shape)
            } else {
                AppGlassMaterialView()
            }
            Color.black.opacity(0.38)
        }
    }

    func content(now: Date) -> some View {
        VStack(alignment: .leading, spacing: Self.sectionSpacing) {
            header(now: now)
            if let approval = detail.approval {
                approvalBlock(approval)
            } else if let headline = detail.headline {
                Text(headline)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.96))
                    .lineLimit(2)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, maxHeight: Self.headlineHeight, alignment: .topLeading)
                    .frame(height: Self.headlineHeight, alignment: .topLeading)
                    .accessibilityAddTraits(.isHeader)
            }
            if let plan = detail.plan { planView(plan) }
            if Self.showsSummary(detail) { summaryView }
            if !detail.rows.isEmpty {
                VStack(alignment: .leading, spacing: Self.rowSpacing) {
                    ForEach(Array(detail.rows.enumerated()), id: \.offset) { _, row in
                        rowView(row)
                    }
                }
            }
            footer
        }
    }

    private func header(now: Date) -> some View {
        HStack(spacing: 10) {
            Group {
                if let icon {
                    Image(nsImage: icon).resizable().scaledToFill()
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                } else {
                    Image(systemName: "sparkles").font(.system(size: 15, weight: .semibold)).foregroundStyle(tint)
                }
            }
            .frame(width: 24, height: 24)
            VStack(alignment: .leading, spacing: 1) {
                Text(detail.providerName)
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                if let project = detail.project {
                    Text(project)
                        .font(.system(size: 11, weight: .medium, design: .rounded))
                        .foregroundStyle(.white.opacity(0.58))
                        .lineLimit(1)
                        .truncationMode(.middle)
                }
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 2) {
                statusBadge
                if let elapsed = AgentCardFormat.elapsed(since: detail.startedAt, now: now) {
                    Text(elapsed)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.6))
                        .accessibilityLabel(L10n.tr("Süre: \(elapsed)"))
                }
            }
            .layoutPriority(1)
        }
        .frame(height: Self.headerHeight)
    }

    private var statusBadge: some View {
        let waiting = detail.approval != nil
        let color = waiting ? Color.orange : Self.working
        let title = waiting ? L10n.tr("Onay bekliyor") : L10n.tr("Çalışıyor")
        return HStack(spacing: 4) {
            Circle().fill(color).frame(width: 6, height: 6)
            Text(title)
                .font(.system(size: 10, weight: .semibold, design: .rounded))
                .foregroundStyle(color)
                .lineLimit(1)
        }
        .padding(.horizontal, 7)
        .padding(.vertical, 2)
        .background(Capsule().fill(color.opacity(0.14)))
        .fixedSize()
    }

    private func planView(_ plan: AgentPlan) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Image(systemName: "checklist").font(.system(size: 10, weight: .semibold)).foregroundStyle(tint)
                Text(L10n.tr("Görev listesi"))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.7))
                Spacer(minLength: 4)
                Text(L10n.tr("\(plan.done)/\(plan.total) tamamlandı"))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(1)
            }
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.12))
                    Capsule().fill(tint).frame(width: max(4, proxy.size.width * plan.fraction))
                }
            }
            .frame(height: 4)
        }
        .frame(height: Self.planHeight, alignment: .top)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("Görev listesi: \(plan.done)/\(plan.total) tamamlandı"))
    }

    private var summaryView: some View {
        HStack(spacing: 6) {
            Text(detail.summary ?? "")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.6))
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            if detail.added + detail.removed > 0 {
                AgentChangeCountsText(added: detail.added, removed: detail.removed, size: 11).fixedSize()
            }
        }
        .frame(height: Self.summaryHeight)
    }

    private func approvalBlock(_ approval: AgentApprovalPrompt) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "hand.raised.fill").font(.system(size: 11, weight: .semibold)).foregroundStyle(.orange)
                // A short sentence for what is asked; the exact command or path follows in full below.
                Text(AgentNarration.approvalSentence(tool: approval.tool, target: nil))
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 4)
                if approval.queued > 0 {
                    Text(L10n.tr("+\(approval.queued) sırada"))
                        .font(.system(size: 10, weight: .semibold, design: .rounded))
                        .foregroundStyle(.orange)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            // The whole command or path, never just its first word: this is what the user approves.
            if let target = approval.target, !target.isEmpty {
                Text(target)
                    .font(.system(size: 11, weight: .regular, design: .monospaced))
                    .foregroundStyle(.white.opacity(0.85))
                    .lineLimit(Self.approvalTargetMaximumLines)
                    .truncationMode(.tail)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .textSelection(.enabled)
            }
            HStack(spacing: 8) {
                decisionButton(L10n.tr("Reddet"), allow: false, id: approval.id)
                decisionButton(L10n.tr("İzin ver"), allow: true, id: approval.id)
            }
        }
        .padding(10)
        .frame(height: Self.approvalBlockHeight(for: approval), alignment: .top)
        .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color.orange.opacity(0.10)))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.orange.opacity(0.32), lineWidth: 0.75))
    }

    private func decisionButton(_ title: String, allow: Bool, id: String) -> some View {
        Button { onDecision(id, allow) } label: {
            Text(title)
                .font(.system(size: 12, weight: .semibold, design: .rounded))
                .foregroundStyle(allow ? Color.black.opacity(0.85) : .white.opacity(0.92))
                .frame(maxWidth: .infinity).frame(height: 28)
                .background(Capsule().fill(allow ? Self.working : Color.white.opacity(0.14)))
        }
        .buttonStyle(IslandButtonStyle())
        .accessibilityLabel(title)
    }

    private func rowView(_ row: AgentCardRow) -> some View {
        HStack(spacing: 6) {
            Image(systemName: AgentCardFormat.symbol(forTool: row.tool))
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.45))
                .frame(width: 16)
            Text(row.title)
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.68))
                .lineLimit(1)
                .truncationMode(.middle)
                .frame(maxWidth: .infinity, alignment: .leading)
            if row.count > 1 {
                Text("×\(row.count)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.45))
                    .fixedSize()
            }
            if row.added + row.removed > 0 {
                AgentChangeCountsText(added: row.added, removed: row.removed, size: 10).fixedSize()
            }
        }
        .frame(height: Self.rowHeight)
    }

    @ViewBuilder private var footer: some View {
        let app = AgentHostResolver.runningApp(host: detail.host, provider: detail.provider)
        let title = app?.localizedName.map { L10n.tr("\($0) uygulamasına geç") } ?? L10n.tr("Adayı aç")
        Button { onOpen(app) } label: {
            HStack(spacing: 6) {
                if let image = app?.icon {
                    Image(nsImage: image).resizable().frame(width: 16, height: 16)
                }
                Text(title)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .frame(height: Self.footerHeight)
            .background(Capsule().fill(Color.white.opacity(0.12)))
            .overlay(Capsule().strokeBorder(Color.white.opacity(0.16), lineWidth: 0.5))
        }
        .buttonStyle(IslandButtonStyle())
        .accessibilityLabel(title)
    }
}

/// Esc ve dışarı tıklamayla kapanabilsin diye anahtar olabilen, uygulamayı etkinleştirmeyen panel.
private final class AgentDetailPanel: NSPanel {
    var onCancel: (() -> Void)?
    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { onCancel?() }
}

private final class AgentDetailHostingView: NSHostingView<AnyView> {
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
}

/// Kartın hapa göre yerleşimi; saf.
enum AgentDetailPlacement {
    static func frame(
        pillFrame: NSRect, metrics: LiveActivityMetrics, hasSecondary: Bool, side: LiveActivitySide,
        size: NSSize, screenFrame: NSRect?
    ) -> NSRect {
        var midX = pillFrame.midX
        if hasSecondary {
            let offset = metrics.notchWidth / 2 + metrics.earWidth / 2
            midX += side == .trailing ? offset : -offset
        }
        var x = midX - size.width / 2
        if let screenFrame { x = min(max(x, screenFrame.minX + 4), screenFrame.maxX - size.width - 4) }
        let y = pillFrame.minY + LiveActivityLayout.hoverInsetY - 4 - size.height
        return NSRect(x: x, y: y, width: size.width, height: size.height)
    }
}

struct AgentDetailAnchor {
    var pillFrame: NSRect
    var metrics: LiveActivityMetrics
    var screenFrame: NSRect?
}

/// Sabitlenen kartın penceresi: aç/kapa, hapı izleme, dışarı tıklama ve Esc ile kapanma.
@MainActor
final class AgentDetailCardController {
    private let panel: AgentDetailPanel
    private let model: LiveActivityPresentationModel
    private let pillWindow: NSWindow
    private let anchor: () -> AgentDetailAnchor?
    private var pinnedActivityID: String?
    private var lastAutoShownApproval: String?
    private var subscription: AnyCancellable?
    private var globalMonitor: Any?
    private var localMonitor: Any?

    var onOpen: () -> Void = {}
    private(set) var isVisible = false

    init(model: LiveActivityPresentationModel, pillWindow: NSWindow, anchor: @escaping () -> AgentDetailAnchor?) {
        self.model = model
        self.pillWindow = pillWindow
        self.anchor = anchor
        panel = AgentDetailPanel(
            contentRect: NSRect(x: 0, y: 0, width: AgentDetailCardView.width, height: 120),
            styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .statusBar
        panel.collectionBehavior = pillWindow.collectionBehavior
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.onCancel = { [weak self] in self?.dismiss() }
        subscription = Publishers.CombineLatest3(model.$activity, model.$secondary, model.$pinnedSide)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.refresh() } }
    }

    func toggle(side: LiveActivitySide) {
        if isVisible, model.pinnedSide == side { dismiss() } else { present(side: side) }
    }

    private func present(side: LiveActivitySide) {
        guard let activity = model.activity(on: side), activity.agentDetail != nil else { return }
        pinnedActivityID = activity.id
        model.pinnedSide = side
        model.isCardHovering = false
        refresh()
        panel.orderFrontRegardless()
        panel.makeKey()
        isVisible = true
        installMonitors()
    }

    func dismiss() {
        pinnedActivityID = nil
        if model.pinnedSide != nil { model.pinnedSide = nil }
        guard isVisible else { return }
        panel.orderOut(nil)
        isVisible = false
        removeMonitors()
    }

    /// Veri, yan ya da ekran değişince içeriği ve yerleşimi yeniler; hedef etkinlik bittiyse kapanır.
    func refresh() {
        autoPresentApprovalIfNeeded()
        guard let side = model.pinnedSide else { if isVisible { dismiss() }; return }
        guard let activity = model.activity(on: side), let detail = activity.agentDetail,
              activity.id == pinnedActivityID else { dismiss(); return }
        let size = NSSize(width: AgentDetailCardView.width, height: AgentDetailCardView.height(for: detail))
        let name = detail.providerName
        let view = AgentDetailCardView(
            detail: detail, tint: activity.tint ?? .white, icon: AIUsageProviderIconAsset.image(for: name),
            onOpen: { [weak self] app in
                guard let self else { return }
                if let app {
                    self.dismiss()
                    app.activate()
                } else {
                    self.onOpen()
                }
            },
            onDecision: { id, allow in AgentApprovalDecisionRouter.dispatch(id: id, allow: allow) }
        )
        if let host = panel.contentView as? AgentDetailHostingView {
            host.rootView = AnyView(view)
        } else {
            let host = AgentDetailHostingView(rootView: AnyView(view))
            host.autoresizingMask = [.width, .height]
            panel.contentView = host
        }
        if let anchor = anchor() {
            let frame = AgentDetailPlacement.frame(
                pillFrame: anchor.pillFrame, metrics: anchor.metrics, hasSecondary: model.secondary != nil,
                side: side, size: size, screenFrame: anchor.screenFrame
            )
            if panel.frame != frame { panel.setFrame(frame, display: true) }
        }
    }

    /// Çentikten onay isteği ilk geldiğinde kart kendiliğinden açılır (özellik açıkken).
    private func autoPresentApprovalIfNeeded() {
        for side in [LiveActivitySide.leading, .trailing] {
            guard let id = model.activity(on: side)?.agentDetail?.approval?.id else { continue }
            guard id != lastAutoShownApproval else { return }
            lastAutoShownApproval = id
            if model.pinnedSide == nil || model.pinnedSide != side { present(side: side) }
            return
        }
    }

    private func installMonitors() {
        removeMonitors()
        globalMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown]) { [weak self] _ in
            Task { @MainActor in self?.dismiss() }
        }
        localMonitor = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .keyDown]) { [weak self] event in
            guard let self else { return event }
            if event.type == .keyDown {
                if event.keyCode == 53 { self.dismiss(); return nil }
                return event
            }
            if event.window !== self.panel, event.window !== self.pillWindow { self.dismiss() }
            return event
        }
    }

    private func removeMonitors() {
        if let globalMonitor { NSEvent.removeMonitor(globalMonitor) }
        if let localMonitor { NSEvent.removeMonitor(localMonitor) }
        globalMonitor = nil
        localMonitor = nil
    }
}
