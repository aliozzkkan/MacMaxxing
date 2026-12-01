import AppKit
import MacMaxxingCore
import SwiftUI

/// Liquid Glass on macOS 26, material fallback otherwise and when Reduce Transparency is on.
struct SelectionGlassBackground<S: Shape>: View {
    let shape: S
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        if reduceTransparency {
            shape.fill(Color(white: 0.16, opacity: 0.96))
        } else if #available(macOS 26.0, *) {
            Color.clear.glassEffect(.regular, in: shape)
        } else {
            AppGlassMaterialView().clipShape(shape)
        }
    }
}

struct SelectionBarView: View {
    let items: [SelectionBarItem]
    var onSelect: (SelectionBarItem) -> Void = { _ in }
    var onHover: (Bool) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared: Bool

    init(items: [SelectionBarItem], animated: Bool = true,
         onSelect: @escaping (SelectionBarItem) -> Void = { _ in }, onHover: @escaping (Bool) -> Void = { _ in }) {
        self.items = items
        self.onSelect = onSelect
        self.onHover = onHover
        _appeared = State(initialValue: !animated)
    }

    var body: some View {
        HStack(spacing: SelectionBarLayout.spacing) {
            ForEach(items) { item in
                Button { onSelect(item) } label: {
                    Image(systemName: item.symbol)
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: SelectionBarLayout.buttonSize, height: SelectionBarLayout.buttonSize)
                        .contentShape(Circle())
                }
                .buttonStyle(IslandButtonStyle())
                .help(item.title)
                .accessibilityLabel(item.title)
            }
        }
        .padding(SelectionBarLayout.padding)
        .background { SelectionGlassBackground(shape: Capsule()) }
        .overlay { Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75) }
        .clipShape(Capsule())
        .scaleEffect(appeared || reduceMotion ? 1 : 0.9)
        .opacity(appeared || reduceMotion ? 1 : 0)
        .onHover(perform: onHover)
        .onAppear {
            guard !appeared else { return }
            if reduceMotion { appeared = true } else { withAnimation(.easeOut(duration: 0.16)) { appeared = true } }
        }
    }
}

struct SelectionToastView: View {
    let message: String

    var body: some View {
        Text(message)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .foregroundStyle(.primary)
            .lineLimit(2)
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .padding(.vertical, 8)
            .frame(maxWidth: 280)
            .background { SelectionGlassBackground(shape: Capsule()) }
            .overlay { Capsule().strokeBorder(Color.white.opacity(0.22), lineWidth: 0.75) }
            .clipShape(Capsule())
    }
}
