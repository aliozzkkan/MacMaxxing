import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Explicit local hit rectangles: expanding a handle's frame before attaching
/// its gesture used to turn almost the entire card into a corner drag target.
struct WidgetResizeOverlayLayout {
    let cancel: CGRect
    let done: CGRect
    let sizeLabel: CGRect
    let corner: CGRect
    let trailing: CGRect?
    let bottom: CGRect?
    /// Geniş kartlarda boyut rozeti üst araç çubuğunun ortasında durur.
    let showsWideToolbar: Bool

    static let buttonSide: CGFloat = 26
    static let cornerSide: CGFloat = 44
    /// Grips are drawn on this line, measured from the card edge, so the corner arc
    /// stays concentric with the card corner; the hit targets cover the drawn grips.
    static let gripEdgeDistance: CGFloat = 10
    static let grabberLength: CGFloat = 72
    static let grabberThickness: CGFloat = 30
    /// Drawn grip length; the hit target around it is larger so it is easy to grab.
    static let gripVisualLength: CGFloat = 30

    init(frame: CGSize, size: AppWidgetSize) {
        let inset = WidgetSurfaceMetrics.safeContentInset(for: size)
        let safe = CGRect(origin: CGPoint(x: inset, y: inset), size: CGSize(
            width: max(0, frame.width - inset * 2), height: max(0, frame.height - inset * 2)
        ))
        let side = Self.buttonSide
        showsWideToolbar = safe.width >= 170
        let doneWidth: CGFloat = showsWideToolbar ? 60 : side
        cancel = CGRect(x: safe.minX, y: safe.minY, width: side, height: side)
        done = CGRect(x: safe.maxX - doneWidth, y: safe.minY, width: doneWidth, height: side)
        sizeLabel = showsWideToolbar
            ? CGRect(x: safe.midX - 28, y: safe.minY, width: 56, height: side)
            : CGRect(x: safe.minX, y: safe.maxY - 24, width: 26, height: 24)
        // Grips sit on the card edge, where they are drawn, and are as large as the
        // room allows without touching the toolbar, the size label or each other.
        let gap: CGFloat = 2
        let edge: CGFloat = 1
        let thickness = Self.grabberThickness
        let cornerSide = max(24, min(
            Self.cornerSide,
            frame.height - edge - (safe.minY + side) - gap,
            frame.width - edge - (showsWideToolbar ? safe.minX : sizeLabel.maxX) - gap
        ))
        corner = CGRect(x: frame.width - edge - cornerSide, y: frame.height - edge - cornerSide,
                        width: cornerSide, height: cornerSide)
        let lowerLimit = min(corner.minY, frame.height - edge - thickness) - gap
        let trailingLength = min(Self.grabberLength, 2 * min(lowerLimit - safe.midY, safe.midY - (done.maxY + gap)))
        trailing = trailingLength >= 24
            ? CGRect(x: frame.width - edge - thickness, y: safe.midY - trailingLength / 2,
                     width: thickness, height: trailingLength)
            : nil
        let leftLimit = (showsWideToolbar ? safe.minX : sizeLabel.maxX) + gap
        let rightLimit = min(corner.minX, frame.width - edge - thickness) - gap
        let bottomLength = min(Self.grabberLength, 2 * min(rightLimit - safe.midX, safe.midX - leftLimit))
        bottom = bottomLength >= 24
            ? CGRect(x: safe.midX - bottomLength / 2, y: frame.height - edge - thickness,
                     width: bottomLength, height: thickness)
            : nil
    }

    var hitTargets: [CGRect] { [cancel, done, corner] + [trailing, bottom].compactMap { $0 } }
}

/// iOS ana ekranındaki widget düzenlemesine benzer doğrudan boyutlandırma:
/// içerik buzlu camın arkasında görünür kalır, köşedeki kavisli tutamaç ve
/// kenar tutamaçları sürüklenir, boyut sürükleme sırasında ortada gösterilir.
struct WidgetDirectResizeControls: View {
    let size: AppWidgetSize
    let accent: Color
    let onChanged: (DashboardWidgetResizeHandle, CGSize) -> Void
    let onEnded: () -> Void
    let onCancel: () -> Void
    var onDragEnded: () -> Void = {}
    @State private var activeHandle: DashboardWidgetResizeHandle?
    @State private var hoveredHandle: DashboardWidgetResizeHandle?
    @FocusState private var keyboardFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var sizeText: String { size.rawValue.replacingOccurrences(of: "x", with: " × ") }

    var body: some View {
        GeometryReader { geometry in
            let layout = WidgetResizeOverlayLayout(frame: geometry.size, size: size)
            let shape = RoundedRectangle(cornerRadius: WidgetSurfaceMetrics.outerCornerRadius, style: .continuous)
            ZStack(alignment: .topLeading) {
                // The live widget stays visible underneath, so each size shows its real design.
                shape.fill(Color.black.opacity(activeHandle == nil ? 0.08 : 0.14))
                .overlay(shape.strokeBorder(accent.opacity(0.95), lineWidth: 2))
                .contentShape(shape)
                .onTapGesture {} // editing owns this card; don't activate content underneath
                .accessibilityHidden(true)

                circleButton(symbol: "xmark", title: L10n.tr("İptal"), frame: layout.cancel, action: onCancel)
                doneButton(frame: layout.done, isWide: layout.showsWideToolbar)

                Text(verbatim: layout.showsWideToolbar ? sizeText : size.rawValue.replacingOccurrences(of: "x", with: "×"))
                    .font(.system(size: layout.showsWideToolbar ? 11 : 10, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
                    .foregroundStyle(.white.opacity(0.92))
                    .frame(width: layout.sizeLabel.width, height: layout.sizeLabel.height)
                    .background(Capsule().fill(Color.black.opacity(0.6)))
                    .position(x: layout.sizeLabel.midX, y: layout.sizeLabel.midY)
                    .contentTransition(.numericText())
                    .allowsHitTesting(false)
                    .accessibilityLabel(L10n.tr("Boyut") + ": " + size.rawValue)

                // Retain gesture identity when shrinking across the compact
                // breakpoint. An in-flight side drag must still receive its end.
                handle(.trailing, frame: layout.trailing ?? layout.corner, card: geometry.size)
                    .opacity(layout.trailing == nil ? 0 : 1)
                    .allowsHitTesting(layout.trailing != nil || activeHandle == .trailing)
                    .accessibilityHidden(layout.trailing == nil)
                handle(.bottom, frame: layout.bottom ?? layout.corner, card: geometry.size)
                    .opacity(layout.bottom == nil ? 0 : 1)
                    .allowsHitTesting(layout.bottom != nil || activeHandle == .bottom)
                    .accessibilityHidden(layout.bottom == nil)
                handle(.bottomTrailing, frame: layout.corner, card: geometry.size)
            }
            .animation(reduceMotion ? nil : .spring(response: 0.28, dampingFraction: 0.82), value: activeHandle)
        }
        .widgetOuterBoundary()
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tr("Widget boyutlandırma modu"))
        .help(L10n.tr("Köşeden veya kenarlardan sürükleyerek widget boyutunu değiştir"))
        .focusable()
        .focusEffectDisabled()
        .focused($keyboardFocused)
        .onAppear { keyboardFocused = true }
        .onExitCommand(perform: onCancel)
        .onKeyPress(.return) { onEnded(); return .handled }
    }

    private func circleButton(symbol: String, title: String, frame: CGRect, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .bold))
                .frame(width: frame.width, height: frame.height)
                .background(Circle().fill(.black.opacity(0.6)))
                .overlay(Circle().strokeBorder(.white.opacity(0.2), lineWidth: 1))
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(0.9))
        .widgetInteractiveHover(scale: 1.05, cornerRadius: frame.height / 2)
        .accessibilityLabel(title)
        .help(title + " · Esc")
        .position(x: frame.midX, y: frame.midY)
    }

    /// Birincil eylem: iOS'taki "Bitti" gibi dolu vurgu kapsülü.
    private func doneButton(frame: CGRect, isWide: Bool) -> some View {
        Button(action: onEnded) {
            Group {
                if isWide {
                    Text(verbatim: L10n.tr("Bitti")).font(.system(size: 11, weight: .bold, design: .rounded))
                } else {
                    Image(systemName: "checkmark").font(.system(size: 11, weight: .bold))
                }
            }
            .frame(width: frame.width, height: frame.height)
            .background(Capsule().fill(accent))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .widgetInteractiveHover(scale: 1.05, cornerRadius: frame.height / 2)
        .accessibilityLabel(L10n.tr("Bitti"))
        .help(L10n.tr("Bitti") + " · ↩")
        .position(x: frame.midX, y: frame.midY)
    }

    private func handle(_ handle: DashboardWidgetResizeHandle, frame: CGRect, card: CGSize) -> some View {
        let active = activeHandle == handle
        let emphasized = active || hoveredHandle == handle
        let edge = WidgetResizeOverlayLayout.gripEdgeDistance
        return ZStack {
            switch handle {
            case .bottomTrailing:
                WidgetResizeCornerArc(
                    center: CGPoint(
                        x: card.width - WidgetSurfaceMetrics.outerCornerRadius - frame.minX,
                        y: card.height - WidgetSurfaceMetrics.outerCornerRadius - frame.minY
                    ),
                    radius: WidgetSurfaceMetrics.outerCornerRadius - edge
                )
                    .stroke(.white, style: StrokeStyle(lineWidth: emphasized ? 5.5 : 4.5, lineCap: .round))
                    .shadow(color: .black.opacity(0.45), radius: 3, y: 1)
                    .shadow(color: active ? accent.opacity(0.8) : .clear, radius: 5)
            case .trailing:
                Capsule()
                    .fill(.white.opacity(emphasized ? 1 : 0.8))
                    .frame(width: emphasized ? 5.5 : 4.5, height: WidgetResizeOverlayLayout.gripVisualLength)
                    .shadow(color: .black.opacity(0.4), radius: 2)
                    .offset(x: card.width - edge - frame.midX)
            case .bottom:
                Capsule()
                    .fill(.white.opacity(emphasized ? 1 : 0.8))
                    .frame(width: WidgetResizeOverlayLayout.gripVisualLength, height: emphasized ? 5.5 : 4.5)
                    .shadow(color: .black.opacity(0.4), radius: 2)
                    .offset(y: card.height - edge - frame.midY)
            }
        }
        .frame(width: frame.width, height: frame.height)
        .contentShape(Rectangle())
        .overlay {
            WidgetResizePointerCapture(
                cursor: handle.cursor,
                onChanged: { translation in
                    if activeHandle != handle { activeHandle = handle }
                    onChanged(handle, translation)
                },
                onEnded: {
                    activeHandle = nil
                    onDragEnded()
                }
            )
        }
        .onHover { hovering in
            hoveredHandle = hovering ? handle : (hoveredHandle == handle ? nil : hoveredHandle)
            if hovering {
                handle.cursor.set()
            } else if activeHandle == nil { NSCursor.arrow.set() }
        }
        .onDisappear { NSCursor.arrow.set() }
        .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: emphasized)
        .accessibilityLabel(handle.accessibilityTitle)
        .help(handle.accessibilityTitle)
        .position(x: frame.midX, y: frame.midY)
    }
}

/// Kartın yuvarlatılmış köşesini izleyen çeyrek yay; iOS widget tutamacı gibi.
private struct WidgetResizeCornerArc: Shape {
    /// Card-corner centre in the grip's local coordinates.
    let center: CGPoint
    let radius: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.addArc(
            center: center,
            radius: radius,
            startAngle: .degrees(0),
            endAngle: .degrees(90),
            clockwise: false
        )
        return path
    }
}

private extension DashboardWidgetResizeHandle {
    var cursor: NSCursor {
        switch self {
        case .trailing: return .resizeLeftRight
        case .bottom: return .resizeUpDown
        case .bottomTrailing: return .crosshair
        }
    }

    var accessibilityTitle: String {
        switch self {
        case .trailing: return L10n.tr("Widget genişliğini değiştir")
        case .bottom: return L10n.tr("Widget yüksekliğini değiştir")
        case .bottomTrailing: return L10n.tr("Widget genişlik ve yüksekliğini değiştir")
        }
    }
}

/// Keeps pointer capture while SwiftUI moves or shrinks the resize handle.
/// Screen coordinates stay fixed when the grip's local frame changes.
private struct WidgetResizePointerCapture: NSViewRepresentable {
    let cursor: NSCursor
    let onChanged: (CGSize) -> Void
    let onEnded: () -> Void

    func makeNSView(context: Context) -> WidgetResizePointerView {
        let view = WidgetResizePointerView()
        view.resizeCursor = cursor
        view.onChanged = onChanged
        view.onEnded = onEnded
        return view
    }

    func updateNSView(_ view: WidgetResizePointerView, context: Context) {
        view.resizeCursor = cursor
        view.onChanged = onChanged
        view.onEnded = onEnded
    }
}

final class WidgetResizePointerView: NSView {
    var onChanged: (CGSize) -> Void = { _ in }
    var onEnded: () -> Void = {}
    var resizeCursor: NSCursor = .crosshair
    private var startPoint: CGPoint?
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window == nil {
            startPoint = nil
            NSCursor.arrow.set()
        }
    }

    override func mouseDown(with event: NSEvent) {
        startPoint = screenPoint(for: event)
        resizeCursor.set()
        onChanged(.zero)
    }

    override func mouseDragged(with event: NSEvent) { reportTranslation(for: event) }

    override func mouseUp(with event: NSEvent) {
        guard startPoint != nil else { return }
        reportTranslation(for: event)
        startPoint = nil
        onEnded()
        NSCursor.arrow.set()
    }

    private func reportTranslation(for event: NSEvent) {
        guard let startPoint else { return }
        resizeCursor.set()
        let point = screenPoint(for: event)
        // AppKit screen Y points upward; dashboard resize Y points downward.
        onChanged(CGSize(width: point.x - startPoint.x, height: startPoint.y - point.y))
    }

    private func screenPoint(for event: NSEvent) -> CGPoint {
        window?.convertPoint(toScreen: event.locationInWindow) ?? event.locationInWindow
    }
}
