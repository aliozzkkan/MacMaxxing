import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

enum WidgetSizeSelectionAxis {
    case columns
    case rows
}

enum DashboardWidgetResizeHandle: Equatable {
    case trailing
    case bottom
    case bottomTrailing
}

enum WidgetDimensionStepperMetrics {
    static let buttonWidth: CGFloat = 48
    static let buttonHeight: CGFloat = 44
    static let dividerHeight: CGFloat = 24
    static let studioPreviewAreaHeight: CGFloat = 164
}

enum DashboardWidgetResizeResolver {
    static func size(
        from startSize: AppWidgetSize,
        handle: DashboardWidgetResizeHandle,
        translation: CGSize,
        allowedSizes: [AppWidgetSize],
        columnStride: CGFloat,
        rowStride: CGFloat,
        currentSize: AppWidgetSize? = nil
    ) -> AppWidgetSize {
        let start = WidgetGridLayout.span(for: startSize)
        // A side handle must never change the perpendicular dimension, even
        // when the requested footprint is unavailable (such as 3×4).
        let candidates = allowedSizes.filter { size in
            let span = WidgetGridLayout.span(for: size)
            switch handle {
            case .trailing: return span.rows == start.rows
            case .bottom: return span.columns == start.columns
            case .bottomTrailing: return true
            }
        }
        guard !candidates.isEmpty, translation.width.isFinite, translation.height.isFinite else {
            return currentSize ?? startSize
        }
        let current = candidates.contains(currentSize ?? startSize) ? (currentSize ?? startSize) : startSize
        func distance(_ size: AppWidgetSize) -> CGFloat {
            let span = WidgetGridLayout.span(for: size)
            let dx = handle == .bottom ? 0 : CGFloat(span.columns - start.columns) * max(1, columnStride) - translation.width
            let dy = handle == .trailing ? 0 : CGFloat(span.rows - start.rows) * max(1, rowStride) - translation.height
            return hypot(dx, dy)
        }
        let nearest = candidates.min { lhs, rhs in
            let left = distance(lhs), right = distance(rhs)
            if abs(left - right) < 0.001 { return lhs == current && rhs != current }
            return left < right
        } ?? current
        // A small dead band around the midpoint prevents pointer jitter from
        // repeatedly changing the size and moving the handle back and forth.
        if candidates.contains(current), distance(current) - distance(nearest) <= 6 {
            return current
        }
        return nearest
    }
}

/// What the size selector edits: a title, a symbol and the sizes it may offer.
struct WidgetSizeSelectorSubject: Equatable {
    let title: String
    let systemImageName: String
    let allowedSizes: [AppWidgetSize]

    init(title: String, systemImageName: String, allowedSizes: [AppWidgetSize]) {
        self.title = title
        self.systemImageName = systemImageName
        self.allowedSizes = allowedSizes
    }
}

struct WidgetSizeSelectorPopover: View {
    let subject: WidgetSizeSelectorSubject
    let size: AppWidgetSize
    let canvasSize: WidgetCanvasSize
    let style: WidgetSizeSelectorStyle
    let accent: Color
    let onSizeChanged: (AppWidgetSize) -> Void
    let onDismiss: () -> Void

    @State private var draftSize: AppWidgetSize

    init(
        subject: WidgetSizeSelectorSubject,
        size: AppWidgetSize,
        canvasSize: WidgetCanvasSize,
        style: WidgetSizeSelectorStyle,
        accent: Color,
        onSizeChanged: @escaping (AppWidgetSize) -> Void,
        onDismiss: @escaping () -> Void
    ) {
        self.subject = subject
        self.size = size
        self.canvasSize = canvasSize
        self.style = style
        self.accent = accent
        self.onSizeChanged = onSizeChanged
        self.onDismiss = onDismiss
        _draftSize = State(initialValue: size)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            header

            switch style {
            case .quickPalette:
                quickPalette
            case .studio:
                sizeStudio
            }
        }
        .padding(18)
        .frame(width: style == .quickPalette ? 438 : 390)
        .background(islandPopupBackground(accent: accent))
        .preferredColorScheme(.dark)
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 12) {
            Image(systemName: style == .quickPalette ? "rectangle.grid.3x2" : "rectangle.resize")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(accent)
                .frame(width: 34, height: 34)
                .background(Circle().fill(accent.opacity(0.12)))

            VStack(alignment: .leading, spacing: 3) {
                Text(style.title)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                Text(sizeDescription(draftSize))
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.46))
            }

            Spacer()

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 10, weight: .bold))
                    .frame(width: 28, height: 28)
                    .background(Circle().fill(Color.white.opacity(0.07)))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.68))
            .accessibilityLabel(L10n.tr("Kapat"))
        }
    }

    private var quickPalette: some View {
        VStack(alignment: .leading, spacing: 13) {
            ForEach(groupedRows, id: \.row) { group in
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: L10n.tr("\(count: group.row) sıra"))
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.44))

                    HStack(spacing: 10) {
                        ForEach(group.sizes, id: \.self) { option in
                            sizeButton(option, maximumWidth: 76, maximumHeight: 48)
                        }
                    }
                }

                if group.row != groupedRows.last?.row {
                    Divider().overlay(Color.white.opacity(0.07))
                }
            }

            HStack {
                Text(verbatim: L10n.tr("Bir boyut seçtiğinde anında uygulanır."))
                    .font(.system(size: 9, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.36))
                Spacer()
                Button(L10n.tr("Bitti"), action: onDismiss)
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
        }
    }

    private var sizeStudio: some View {
        VStack(spacing: 16) {
            WidgetStudioPreviewCard(
                subject: subject,
                size: draftSize,
                accent: accent,
                maximumWidth: 178,
                maximumHeight: 156
            )
            .frame(
                maxWidth: .infinity,
                minHeight: WidgetDimensionStepperMetrics.studioPreviewAreaHeight,
                maxHeight: WidgetDimensionStepperMetrics.studioPreviewAreaHeight,
                alignment: .center
            )
            .padding(.vertical, 4)

            HStack(spacing: 10) {
                ForEach(studioPresets, id: \.title) { preset in
                    Button {
                        draftSize = preset.size
                    } label: {
                        VStack(spacing: 6) {
                            WidgetSizeSilhouette(
                                size: preset.size,
                                accent: accent,
                                isSelected: preset.size == draftSize,
                                showsGrid: false,
                                maximumWidth: 42,
                                maximumHeight: 30
                            )
                            Text(preset.title)
                                .font(.system(size: 8, weight: .bold, design: .rounded))
                                .foregroundStyle(preset.size == draftSize ? accent : .white.opacity(0.48))
                        }
                        .frame(maxWidth: .infinity)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Divider().overlay(Color.white.opacity(0.07))

            dimensionRow(title: L10n.tr("Sütun"), value: WidgetGridLayout.span(for: draftSize).columns, axis: .columns)
            dimensionRow(title: L10n.tr("Satır"), value: WidgetGridLayout.span(for: draftSize).rows, axis: .rows)

            HStack {
                Text(verbatim: L10n.tr("\(draftSize.rawValue) · Dashboard alanı"))
                    .font(.system(size: 9, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.38))
                Spacer()
                Button(L10n.tr("Vazgeç"), action: onDismiss)
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(0.55))
                Button(L10n.tr("Uygula")) {
                    onSizeChanged(draftSize)
                    onDismiss()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
            }
        }
    }

    private func dimensionRow(title: String, value: Int, axis: WidgetSizeSelectionAxis) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.76))
            Spacer()
            Text("\(value)")
                .font(.system(size: 12, weight: .bold, design: .rounded))
                .monospacedDigit()
                .frame(width: 24)
            HStack(spacing: 0) {
                dimensionButton(
                    systemImage: "minus",
                    accessibilityLabel: L10n.tr("\(title) azalt"),
                    axis: axis,
                    delta: -1
                )
                Divider()
                    .frame(height: WidgetDimensionStepperMetrics.dividerHeight)
                    .overlay(Color.white.opacity(0.10))
                    .allowsHitTesting(false)
                dimensionButton(
                    systemImage: "plus",
                    accessibilityLabel: L10n.tr("\(title) artır"),
                    axis: axis,
                    delta: 1
                )
            }
            .fixedSize()
            .background(Capsule().fill(Color.white.opacity(0.055)))
            .overlay(Capsule().stroke(Color.white.opacity(0.10), lineWidth: 1))
            .clipShape(Capsule())
        }
    }

    private func dimensionButton(
        systemImage: String,
        accessibilityLabel: String,
        axis: WidgetSizeSelectionAxis,
        delta: Int
    ) -> some View {
        let next = neighboringSize(from: draftSize, axis: axis, delta: delta)
        return Button {
            if let next { draftSize = next }
        } label: {
            ZStack {
                Color.clear
                Image(systemName: systemImage)
                    .font(.system(size: 12, weight: .bold))
            }
            .frame(
                width: WidgetDimensionStepperMetrics.buttonWidth,
                height: WidgetDimensionStepperMetrics.buttonHeight
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(next == nil ? .white.opacity(0.20) : .white.opacity(0.72))
        .contentShape(Rectangle())
        .appInteractiveHover(scale: 1, cornerRadius: 10)
        .disabled(next == nil)
        .accessibilityLabel(accessibilityLabel)
        .accessibilityValue(next.map { sizeDescription($0) } ?? L10n.tr("Sınırda"))
    }

    private func sizeButton(_ option: AppWidgetSize, maximumWidth: CGFloat, maximumHeight: CGFloat) -> some View {
        Button {
            draftSize = option
            onSizeChanged(option)
        } label: {
            VStack(spacing: 6) {
                WidgetSizeSilhouette(
                    size: option,
                    accent: accent,
                    isSelected: option == draftSize,
                    showsGrid: true,
                    maximumWidth: maximumWidth,
                    maximumHeight: maximumHeight
                )
                Text(option.rawValue)
                    .font(.system(size: 9, weight: .bold, design: .rounded))
                    .foregroundStyle(option == draftSize ? accent : .white.opacity(0.62))
            }
            .frame(width: 78)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(L10n.tr("\(option.rawValue) widget boyutu"))
        .accessibilityAddTraits(option == draftSize ? .isSelected : [])
    }

    private var allowedSizes: [AppWidgetSize] {
        subject.allowedSizes
    }

    private var groupedRows: [(row: Int, sizes: [AppWidgetSize])] {
        Dictionary(grouping: allowedSizes) { WidgetGridLayout.span(for: $0).rows }
            .map { (row: $0.key, sizes: $0.value.sorted { lhs, rhs in
                WidgetGridLayout.span(for: lhs).columns < WidgetGridLayout.span(for: rhs).columns
            }) }
            .sorted { $0.row < $1.row }
    }

    private var studioPresets: [(title: String, size: AppWidgetSize)] {
        let targets: [(String, Int, Int)] = [
            (L10n.tr("Kompakt"), 1, 1),
            (L10n.tr("Yatay"), 3, 1),
            (L10n.tr("Kare"), 3, 3),
            (L10n.tr("Dikey"), 2, 4),
            (L10n.tr("Geniş"), 4, 2)
        ]
        return targets.compactMap { title, columns, rows in
            nearestSize(columns: columns, rows: rows).map { (title, $0) }
        }
    }

    private func neighboringSize(
        from size: AppWidgetSize,
        axis: WidgetSizeSelectionAxis,
        delta: Int
    ) -> AppWidgetSize? {
        let current = WidgetGridLayout.span(for: size)
        let candidates = allowedSizes.filter { option in
            let span = WidgetGridLayout.span(for: option)
            switch axis {
            case .columns:
                return delta < 0 ? span.columns < current.columns : span.columns > current.columns
            case .rows:
                return delta < 0 ? span.rows < current.rows : span.rows > current.rows
            }
        }
        return candidates.min { lhs, rhs in
            let left = WidgetGridLayout.span(for: lhs)
            let right = WidgetGridLayout.span(for: rhs)
            switch axis {
            case .columns:
                return abs(left.columns - current.columns) * 10 + abs(left.rows - current.rows)
                    < abs(right.columns - current.columns) * 10 + abs(right.rows - current.rows)
            case .rows:
                return abs(left.rows - current.rows) * 10 + abs(left.columns - current.columns)
                    < abs(right.rows - current.rows) * 10 + abs(right.columns - current.columns)
            }
        }
    }

    private func nearestSize(columns: Int, rows: Int) -> AppWidgetSize? {
        allowedSizes.min { lhs, rhs in
            let left = WidgetGridLayout.span(for: lhs)
            let right = WidgetGridLayout.span(for: rhs)
            return abs(left.columns - columns) + abs(left.rows - rows)
                < abs(right.columns - columns) + abs(right.rows - rows)
        }
    }

    private func sizeDescription(_ size: AppWidgetSize) -> String {
        let span = WidgetGridLayout.span(for: size)
        return L10n.tr("\(count: span.columns) sütun × \(count: span.rows) sıra")
    }
}

private struct WidgetStudioPreviewCard: View {
    let subject: WidgetSizeSelectorSubject
    let size: AppWidgetSize
    let accent: Color
    let maximumWidth: CGFloat
    let maximumHeight: CGFloat

    var body: some View {
        let span = WidgetGridLayout.span(for: size)
        let unit = min(maximumWidth / CGFloat(span.columns), maximumHeight / CGFloat(span.rows))
        let width = unit * CGFloat(span.columns)
        let height = unit * CGFloat(span.rows)
        let shape = RoundedRectangle(cornerRadius: min(14, unit * 0.22), style: .continuous)

        ZStack {
            shape
                .fill(Color.white.opacity(0.045))
                .overlay(shape.stroke(accent, lineWidth: 1.6))

            VStack(spacing: height < 72 ? 2 : 6) {
                Image(systemName: subject.systemImageName)
                    .font(.system(size: min(18, max(10, unit * 0.28)), weight: .semibold))
                    .foregroundStyle(accent)

                Text(size.rawValue)
                    .font(.system(size: min(15, max(9, unit * 0.22)), weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(.white.opacity(0.92))

                if height >= 96 {
                    Text(subject.title)
                        .font(.system(size: 8, weight: .semibold, design: .rounded))
                        .foregroundStyle(.white.opacity(0.48))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
            .padding(min(10, WidgetSurfaceMetrics.safeContentInset(for: size)))
        }
        .frame(width: width, height: height)
        .clipShape(shape)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(L10n.tr("\(subject.title), \(size.rawValue) önizlemesi"))
    }
}

private struct WidgetSizeSilhouette: View {
    let size: AppWidgetSize
    let accent: Color
    let isSelected: Bool
    let showsGrid: Bool
    let maximumWidth: CGFloat
    let maximumHeight: CGFloat

    var body: some View {
        let span = WidgetGridLayout.span(for: size)
        let unit = min(maximumWidth / CGFloat(span.columns), maximumHeight / CGFloat(span.rows))
        let shape = RoundedRectangle(cornerRadius: min(10, unit * 0.20), style: .continuous)

        shape
            .fill(Color.white.opacity(isSelected ? 0.045 : 0.018))
            .overlay {
                if showsGrid {
                    WidgetSizeGrid(span: span)
                        .stroke(Color.white.opacity(0.09), lineWidth: 0.7)
                        .clipShape(shape)
                }
            }
            .overlay(shape.stroke(isSelected ? accent : Color.white.opacity(0.28), lineWidth: isSelected ? 1.6 : 1))
            .frame(width: unit * CGFloat(span.columns), height: unit * CGFloat(span.rows))
            .overlay(alignment: .bottomTrailing) {
                if isSelected {
                    Image(systemName: "checkmark")
                        .font(.system(size: 8, weight: .black))
                        .foregroundStyle(.white)
                        .frame(width: 18, height: 18)
                        .background(Circle().fill(accent))
                        .padding(3)
                }
            }
    }
}

private struct WidgetSizeGrid: Shape {
    let span: WidgetGridSpan

    func path(in rect: CGRect) -> Path {
        var path = Path()
        guard span.columns > 0, span.rows > 0 else { return path }
        for column in 1..<span.columns {
            let x = rect.minX + rect.width * CGFloat(column) / CGFloat(span.columns)
            path.move(to: CGPoint(x: x, y: rect.minY))
            path.addLine(to: CGPoint(x: x, y: rect.maxY))
        }
        for row in 1..<span.rows {
            let y = rect.minY + rect.height * CGFloat(row) / CGFloat(span.rows)
            path.move(to: CGPoint(x: rect.minX, y: y))
            path.addLine(to: CGPoint(x: rect.maxX, y: y))
        }
        return path
    }
}
