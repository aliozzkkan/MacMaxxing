import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

// MARK: - Pure filtering and keyboard navigation

/// What the library lists: everything, or only packages not installed yet that are new ("Yeni widgetlar": the signed
/// catalog's, and embedded ones added after the 2.0 set).
enum WidgetLibraryScope: Equatable, CaseIterable {
    case all
    case newOnly
}

/// Category chips, search and scope as one pure function so the window and its tests agree.
enum WidgetLibraryFilter {
    /// The chips after "Tümü": only categories that have at least one listed package, in the fixed category order.
    static func categoryChips(for packages: [WidgetLibraryPackageItem]) -> [WidgetCategory] {
        let present = Set(packages.map(\.category))
        return WidgetCategory.allCases.filter { present.contains($0) }
    }

    /// Whether `item` matches the trimmed search `query` (title, summary or category title).
    static func matches(_ item: WidgetLibraryPackageItem, query: String) -> Bool {
        let query = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return item.presentation.title.localizedStandardContains(query)
            || item.presentation.summary.localizedStandardContains(query)
            || item.category.title.localizedStandardContains(query)
    }

    /// Keeps the order of `items`; a nil `category` means "Tümü".
    static func apply(
        _ items: [WidgetLibraryPackageItem],
        category: WidgetCategory?,
        search: String,
        scope: WidgetLibraryScope
    ) -> [WidgetLibraryPackageItem] {
        items.filter { item in
            (category == nil || item.category == category)
                && (scope == .all || item.isNew)
                && matches(item, query: search)
        }
    }
}

/// Arrow-key movement between cards of an adaptive grid.
enum WidgetLibraryNavigation {
    enum Direction { case left, right, up, down }

    /// How many columns an adaptive grid with `minimum` wide cells fits into `width`.
    static func columns(forWidth width: CGFloat, minimum: CGFloat = 230, spacing: CGFloat = 12) -> Int {
        guard width.isFinite, width > 0 else { return 1 }
        return max(1, Int(((width + spacing) / (minimum + spacing)).rounded(.down)))
    }

    /// The index to focus after `direction`; the first card when nothing is focused; the current one at an edge.
    static func next(from index: Int?, direction: Direction, count: Int, columns: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let index, (0..<count).contains(index) else { return 0 }
        let step: Int
        switch direction {
        case .left: step = -1
        case .right: step = 1
        case .up: step = -max(columns, 1)
        case .down: step = max(columns, 1)
        }
        let target = index + step
        return (0..<count).contains(target) ? target : index
    }
}

// MARK: - Colours that stay readable on the light panel

extension Color {
    /// Orange notices: a deeper ink on the light panel, the familiar orange on dark.
    static func libraryWarning(isLight: Bool) -> Color {
        isLight ? Color(red: 0.70, green: 0.34, blue: 0.0) : Color.orange.opacity(0.85)
    }

    static func libraryDanger(isLight: Bool) -> Color {
        isLight ? Color(red: 0.72, green: 0.10, blue: 0.10) : Color.red.opacity(0.85)
    }
}

// MARK: - Window surface

/// The library window surface: an opaque system window background (light or dark with the system),
/// with a hairline edge. No Liquid Glass: a catalog window reads best on a plain surface.
struct WidgetLibrarySurface: View {
    let isLight: Bool

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous)
        shape.fill(Self.resolved(.windowBackgroundColor, isLight: isLight))
            .overlay { shape.strokeBorder(Self.resolved(.separatorColor, isLight: isLight), lineWidth: 0.5) }
    }

    /// Resolves a system colour for the given appearance, so the surface always matches the ink
    /// (which follows `isLight`) instead of whatever appearance the hosting window happens to have.
    static func resolved(_ color: NSColor, isLight: Bool) -> Color {
        var resolved = color
        NSAppearance(named: isLight ? .aqua : .darkAqua)?.performAsCurrentDrawingAppearance {
            resolved = color.usingColorSpace(.sRGB) ?? color
        }
        return Color(nsColor: resolved)
    }
}

// MARK: - Controls

/// A thin-outline capsule/rounded control. Solid look: a soft fill. Glass look: outline only,
/// brighter and faintly filled when selected or primary.
struct LibraryOutline: ViewModifier {
    let glass: Bool
    var selected = false
    var cornerRadius: CGFloat?

    func body(content: Content) -> some View {
        content
            .background { shape(fill: true) }
            .overlay { shape(fill: false) }
    }

    @ViewBuilder
    private func shape(fill: Bool) -> some View {
        if fill {
            let color: AnyShapeStyle? = selected ? AnyShapeStyle(WidgetInk.fg(glass ? 0.10 : 0.14)) : (glass ? nil : AnyShapeStyle(WidgetInk.fg(0.05)))
            if let color {
                if let cornerRadius { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).fill(color) }
                else { Capsule().fill(color) }
            }
        } else {
            let line = AnyShapeStyle(WidgetInk.fg(selected ? 0.42 : (glass ? 0.14 : 0.07)))
            if let cornerRadius { RoundedRectangle(cornerRadius: cornerRadius, style: .continuous).strokeBorder(line, lineWidth: 0.75) }
            else { Capsule().strokeBorder(line, lineWidth: 0.75) }
        }
    }
}

extension View {
    func libraryOutline(glass: Bool, selected: Bool = false, cornerRadius: CGFloat? = nil) -> some View {
        modifier(LibraryOutline(glass: glass, selected: selected, cornerRadius: cornerRadius))
    }
}

/// A glass action button (Ekle, Güncelle, Kaldır, Geri al ...) built on `IslandButtonStyle`.
struct LibraryActionButton: View {
    let title: String
    let symbol: String
    var glass = true
    var primary = false
    var height: CGFloat = 30
    var fillsWidth = false
    var tint: Color?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .font(libraryFont(10, .bold, glass: glass))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 11)
                .frame(maxWidth: fillsWidth ? .infinity : nil)
                .frame(height: height)
                .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(WidgetInk.fg(primary ? 0.96 : 0.74)))
                .libraryOutline(glass: glass, selected: primary)
                .contentShape(Capsule())
        }
        .buttonStyle(IslandButtonStyle())
    }
}

/// Segmented glass switch (used for the library's two scopes).
struct LibrarySegmentedSwitch<Value: Hashable>: View {
    struct Segment {
        let value: Value
        let title: String
        let symbol: String
    }

    let segments: [Segment]
    @Binding var selection: Value
    var glass = true
    @Namespace private var highlight
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 2) {
            ForEach(segments, id: \.value) { segment in
                let selected = selection == segment.value
                Button {
                    if reduceMotion { selection = segment.value } else {
                        withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) { selection = segment.value }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: segment.symbol).font(.system(size: 10, weight: .semibold))
                        Text(verbatim: segment.title)
                            .font(libraryFont(11, .bold, glass: glass))
                            .lineLimit(1)
                    }
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .foregroundStyle(WidgetInk.fg(selected ? 0.96 : 0.58))
                    .background {
                        if selected {
                            Capsule().fill(IslandTheme.Surface.fillStrong)
                                .matchedGeometryEffect(id: "library-scope", in: highlight)
                        }
                    }
                    .contentShape(Capsule())
                }
                .buttonStyle(IslandButtonStyle())
                .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
            }
        }
        .padding(3)
        .frame(height: 34)
        .libraryOutline(glass: glass)
        .fixedSize()
    }
}

/// A thin-outline status chip (Yüklü, Güncelleme var, Resmî, İzin gerekli ...).
struct LibraryStatusChip: View {
    let text: String
    var symbol: String?
    var emphasized = false
    var tint: Color?
    var glass = true

    var body: some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).font(.system(size: 8, weight: .semibold)) }
            Text(verbatim: text).font(libraryFont(9, .bold, glass: glass)).lineLimit(1)
        }
        .padding(.horizontal, 7)
        .frame(height: 20)
        .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(WidgetInk.fg(emphasized ? 0.82 : 0.5)))
        .overlay { Capsule().strokeBorder(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(WidgetInk.fg(emphasized ? 0.30 : 0.16)), lineWidth: 0.75) }
        .accessibilityElement(children: .combine)
    }
}

/// Wraps its children onto as many rows as the width needs, so badges never clip.
struct LibraryFlowLayout: Layout {
    var spacing: CGFloat = 5

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let result = arrange(width: bounds.width, subviews: subviews)
        for (index, origin) in result.origins.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + origin.x, y: bounds.minY + origin.y), proposal: .unspecified)
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (size: CGSize, origins: [CGPoint]) {
        var origins: [CGPoint] = []
        var x: CGFloat = 0, y: CGFloat = 0, rowHeight: CGFloat = 0, maxX: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width {
                x = 0
                y += rowHeight + spacing
                rowHeight = 0
            }
            origins.append(CGPoint(x: x, y: y))
            x += size.width + spacing
            rowHeight = max(rowHeight, size.height)
            maxX = max(maxX, x - spacing)
        }
        return (CGSize(width: width.isFinite ? min(maxX, width) : maxX, height: y + rowHeight), origins)
    }
}

// MARK: - Card surface

/// The minimal glass card: a faint neutral fill and a thin top-lit edge (no heavy outline, no accent tint).
struct LibraryGlassCardSurface: View {
    @Environment(\.widgetPanelIsLight) private var isLight
    var selected = false
    var focused = false
    var radius: CGFloat = 18

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        shape.fill(WidgetInk.fg(selected ? 0.05 : 0.03))
            .overlay {
                shape.strokeBorder(
                    LinearGradient(
                        colors: [WidgetInk.color(selected ? 0.34 : 0.26, isLight: isLight), WidgetInk.color(selected ? 0.12 : 0.07, isLight: isLight)],
                        startPoint: .top, endPoint: .bottom),
                    lineWidth: 0.75)
            }
            .overlay { if focused { shape.strokeBorder(WidgetInk.fg(0.7), lineWidth: 1.5) } }
    }
}

// MARK: - States

/// An illustration made of SF Symbols: a glass disc with a large symbol and a small accessory.
struct LibraryStateIllustration: View {
    let symbol: String
    var accessory: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            Circle().strokeBorder(WidgetInk.fg(0.06), lineWidth: 0.75).frame(width: 118, height: 118)
            Circle().strokeBorder(WidgetInk.fg(0.10), lineWidth: 0.75).frame(width: 86, height: 86)
            Circle().fill(WidgetInk.fg(0.04)).frame(width: 64, height: 64)
            Image(systemName: symbol)
                .font(.system(size: 26, weight: .light))
                .foregroundStyle(WidgetInk.fg(0.66))
            if let accessory {
                Image(systemName: accessory)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(WidgetInk.fg(0.8))
                    .frame(width: 26, height: 26)
                    .background(Circle().fill(WidgetInk.fg(0.08)))
                    .overlay(Circle().strokeBorder(WidgetInk.fg(0.22), lineWidth: 0.75))
                    .offset(x: 30, y: -30)
            }
        }
        .frame(width: 118, height: 118)
        .accessibilityHidden(true)
    }
}

/// An illustration, a title, a line of explanation and at most one action.
struct LibraryStateView: View {
    let symbol: String
    var accessory: String?
    let title: String
    let message: String
    var actionTitle: String?
    var actionSymbol = "arrow.clockwise"
    var glass = true
    var action: () -> Void = {}

    var body: some View {
        VStack(spacing: 12) {
            LibraryStateIllustration(symbol: symbol, accessory: accessory)
            Text(verbatim: title)
                .font(libraryFont(14, .bold, glass: glass))
                .foregroundStyle(IslandTheme.Text.primary)
                .multilineTextAlignment(.center)
                .lineLimit(2)
            Text(verbatim: message)
                .font(libraryFont(11, .semibold, glass: glass))
                .foregroundStyle(IslandTheme.Text.secondary)
                .multilineTextAlignment(.center)
                .lineLimit(3)
                .frame(maxWidth: 360)
            if let actionTitle {
                LibraryActionButton(title: actionTitle, symbol: actionSymbol, glass: glass, primary: true, height: 32, action: action)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 260)
        .padding(.vertical, 8)
        .accessibilityElement(children: .contain)
    }
}

/// Shimmering placeholder cards while the catalog loads; static under Reduce Motion.
struct LibrarySkeletonGrid: View {
    var count = 6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var phase: CGFloat = -1
    @Environment(\.widgetPanelIsLight) private var isLight

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 230, maximum: 280), spacing: 12)], alignment: .leading, spacing: 12) {
            ForEach(0..<count, id: \.self) { _ in skeletonCard }
        }
        .padding(.trailing, 5)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.linear(duration: 1.3).repeatForever(autoreverses: false)) { phase = 1.5 }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(L10n.tr("Widgetlar yükleniyor"))
    }

    private func bar(_ width: CGFloat?, _ height: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: height / 2, style: .continuous)
            .fill(WidgetInk.fg(0.08))
            .frame(width: width, height: height)
    }

    private var skeletonCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 9) {
                Circle().fill(WidgetInk.fg(0.08)).frame(width: 36, height: 36)
                VStack(alignment: .leading, spacing: 6) {
                    bar(110, 10)
                    bar(60, 8)
                }
            }
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(WidgetInk.fg(0.06))
                .frame(maxWidth: .infinity)
                .frame(height: 96)
            bar(nil, 8)
            bar(140, 8)
            HStack {
                bar(44, 26)
                Spacer(minLength: 0)
                bar(78, 28)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .background(LibraryGlassCardSurface())
        .overlay { shimmer }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private var shimmer: some View {
        GeometryReader { proxy in
            LinearGradient(
                colors: [.clear, WidgetInk.color(0.10, isLight: isLight), .clear],
                startPoint: .leading, endPoint: .trailing)
                .frame(width: proxy.size.width * 0.6)
                .offset(x: proxy.size.width * phase)
        }
        .allowsHitTesting(false)
        .opacity(reduceMotion ? 0 : 1)
    }
}
