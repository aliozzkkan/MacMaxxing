import AppKit
import MacMaxxingCore
import SwiftUI

/// Observable state the ring window renders.
@MainActor
final class ActionRingModel: ObservableObject {
    @Published var items: [ActionRingItem] = []
    @Published var highlighted: Int?
    @Published var isShown = false
}

/// The ring: glass discs around a centre label. The view fills a square of `2 * extent` points and
/// keeps every disc, its highlight scale and its shadow inside that square.
struct ActionRingView: View {
    let items: [ActionRingItem]
    let highlighted: Int?
    var isShown = true
    var reduceTransparency = NSWorkspace.shared.accessibilityDisplayShouldReduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var count: Int { items.count }
    private var extent: CGFloat { ActionRingGeometry.extent(count: count) }
    private var radius: CGFloat { ActionRingGeometry.radius(count: count) }

    var body: some View {
        let side = extent * 2
        ZStack {
            ForEach(Array(zip(items, ActionRingGeometry.slotOffsets(count: count))), id: \.0.id) { item, offset in
                disc(item, isHighlighted: item.index == highlighted)
                    .position(x: extent + offset.x, y: extent + offset.y)
            }
            centreLabel
                .position(x: extent, y: extent)
        }
        .frame(width: side, height: side)
        .scaleEffect(isShown || reduceMotion ? 1 : 0.7)
        .opacity(isShown ? 1 : 0)
        .animation(reduceMotion ? .easeOut(duration: 0.12) : .spring(response: 0.3, dampingFraction: 0.72), value: isShown)
        .animation(reduceMotion ? nil : .spring(response: 0.22, dampingFraction: 0.7), value: highlighted)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tr("Eylem halkası"))
    }

    private func disc(_ item: ActionRingItem, isHighlighted: Bool) -> some View {
        let diameter = ActionRingGeometry.discDiameter
        return ZStack {
            surface
            if isHighlighted {
                Circle().fill(Color.accentColor.opacity(0.32))
            }
            Circle().strokeBorder(Color.primary.opacity(isHighlighted ? 0.35 : 0.14), lineWidth: 0.75)
            Image(systemName: item.symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(isHighlighted ? Color.primary : Color.primary.opacity(0.82))
        }
        .frame(width: diameter, height: diameter)
        .clipShape(Circle())
        .shadow(color: .black.opacity(isHighlighted ? 0.28 : 0.16), radius: 6, y: 2)
        .scaleEffect(isHighlighted ? ActionRingGeometry.highlightScale : 1)
        .opacity(item.isMissing ? 0.4 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(item.title)
        .accessibilityAddTraits(isHighlighted ? .isSelected : [])
    }

    @ViewBuilder
    private var surface: some View {
        if reduceTransparency {
            Circle().fill(Color(nsColor: .windowBackgroundColor))
        } else if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: Circle())
        } else {
            AppGlassMaterialView().clipShape(Circle())
        }
    }

    private var centreLabel: some View {
        let title = highlighted.flatMap { index in items.first(where: { $0.index == index })?.title }
        let maxWidth = max(40, 2 * (radius - ActionRingGeometry.discDiameter / 2) - 12)
        return Group {
            if let title {
                Text(title)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
                    .padding(.horizontal, 9).padding(.vertical, 5)
                    .frame(maxWidth: maxWidth)
                    .fixedSize(horizontal: false, vertical: true)
                    .background {
                        if reduceTransparency {
                            Capsule().fill(Color(nsColor: .windowBackgroundColor))
                        } else if #available(macOS 26.0, *) {
                            Color.clear.glassEffect(.regular, in: Capsule())
                        } else {
                            AppGlassMaterialView().clipShape(Capsule())
                        }
                    }
                    .transition(.opacity)
            }
        }
    }
}

/// Wraps the ring in the window: forwards clicks (used while pinned).
struct ActionRingHostView: View {
    @ObservedObject var model: ActionRingModel
    let onClick: () -> Void

    var body: some View {
        ActionRingView(items: model.items, highlighted: model.highlighted, isShown: model.isShown)
            .contentShape(Rectangle())
            .onTapGesture { onClick() }
    }
}
