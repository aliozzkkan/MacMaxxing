import MacMaxxingCore
import SwiftUI

/// Black HUD that merges with the notch (flat top, rounded bottom) or, without a
/// notch, a top-center capsule. `isPresented` drives the spring grow-out from the notch.
/// `style == .slim` shows a thin strip (levels) or a compact chip (text) instead.
struct SystemHUDView: View {
    let state: SystemHUDState
    /// Physical notch size, nil on screens without a notch.
    let notchSize: CGSize?
    let isPresented: Bool
    var style: SystemHUDStyle = .full

    private var expandedSize: CGSize {
        SystemHUDLayout.panelSize(for: state, style: style, notch: notchSize)
    }

    private var collapsedSize: CGSize {
        notchSize ?? CGSize(width: SystemHUDLayout.noNotchSize.width * 0.5, height: SystemHUDLayout.noNotchSize.height * 0.6)
    }

    var body: some View {
        Group {
            if style == .slim { slimBody } else { fullBody }
        }
        .animation(isPresented ? .spring(response: 0.38, dampingFraction: 0.74) : .spring(response: 0.28, dampingFraction: 0.95),
                   value: isPresented)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(accessibilityText))
    }

    // MARK: Full

    private var fullBody: some View {
        let size = isPresented ? expandedSize : collapsedSize
        return ZStack(alignment: .top) {
            if let notchSize {
                notchLayout(notchSize)
                    .frame(width: expandedSize.width, height: expandedSize.height, alignment: .top)
                    .opacity(isPresented ? 1 : 0)
                    .frame(width: size.width, height: size.height, alignment: .top)
                    .background(UnevenRoundedRectangle(bottomLeadingRadius: SystemHUDLayout.bottomCornerRadius,
                                                       bottomTrailingRadius: SystemHUDLayout.bottomCornerRadius).fill(.black))
                    .clipShape(UnevenRoundedRectangle(bottomLeadingRadius: SystemHUDLayout.bottomCornerRadius,
                                                      bottomTrailingRadius: SystemHUDLayout.bottomCornerRadius))
            } else {
                capsuleLayout
                    .frame(width: expandedSize.width, height: expandedSize.height)
                    .opacity(isPresented ? 1 : 0)
                    .frame(width: size.width, height: size.height)
                    .background(Capsule().fill(.black))
                    .overlay(Capsule().strokeBorder(Color.white.opacity(0.08), lineWidth: 1))
                    .clipShape(Capsule())
            }
        }
        .frame(width: expandedSize.width, height: expandedSize.height, alignment: .top)
    }

    private func notchLayout(_ notch: CGSize) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 0) {
                icon.frame(width: SystemHUDLayout.wingWidth + 20, alignment: .center)
                Spacer(minLength: notch.width)
                if state.hasLevel {
                    percentLabel.frame(width: SystemHUDLayout.wingWidth + 20, alignment: .center)
                } else {
                    statusDot.frame(width: SystemHUDLayout.wingWidth + 20, alignment: .center)
                }
            }
            .frame(height: max(notch.height, 24))
            if state.hasLevel {
                bar.padding(.horizontal, 22).frame(height: SystemHUDLayout.barRowHeight)
            } else {
                titleLabel(size: 12).padding(.horizontal, 22).frame(height: SystemHUDLayout.barRowHeight)
            }
        }
    }

    @ViewBuilder
    private var capsuleLayout: some View {
        if state.hasLevel {
            HStack(spacing: 10) {
                icon.frame(width: 22)
                bar
                percentLabel.frame(width: 38, alignment: .trailing)
            }
            .padding(.horizontal, 14)
        } else {
            HStack(spacing: 10) {
                icon.frame(width: 22)
                titleLabel(size: 13)
                statusDot
            }
            .padding(.horizontal, 16)
        }
    }

    // MARK: Slim

    private var slimBody: some View {
        let size = expandedSize
        return slimContent
            .frame(width: size.width, height: size.height)
            .background(slimShape.fill(.black))
            .overlay(slimShape.strokeBorder(Color.white.opacity(notchSize == nil ? 0.08 : 0), lineWidth: 1))
            .clipShape(slimShape)
            .opacity(isPresented ? 1 : 0)
            .scaleEffect(isPresented ? 1 : 0.85, anchor: .top)
            .frame(width: size.width, height: size.height, alignment: .top)
    }

    private var slimShape: AnyInsettableShape {
        if notchSize == nil { return AnyInsettableShape(Capsule()) }
        let radius = state.hasLevel ? SystemHUDLayout.slimBottomCornerRadius : SystemHUDLayout.chipHeight / 2
        return AnyInsettableShape(UnevenRoundedRectangle(bottomLeadingRadius: radius, bottomTrailingRadius: radius))
    }

    @ViewBuilder
    private var slimContent: some View {
        if state.hasLevel {
            HStack(spacing: 7) {
                Image(systemName: state.symbolName)
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 12)
                    .contentTransition(.symbolEffect(.replace))
                slimLine
            }
            .padding(.horizontal, 14)
        } else {
            HStack(spacing: 7) {
                Image(systemName: state.symbolName)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(.white)
                    .contentTransition(.symbolEffect(.replace))
                titleLabel(size: 12)
            }
            .padding(.horizontal, 14)
        }
    }

    private var slimLine: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(Color.white)
                    .frame(width: max(SystemHUDLayout.slimLineHeight, proxy.size.width * state.barLevel))
                    .animation(.snappy(duration: 0.16), value: state.barLevel)
            }
        }
        .frame(height: SystemHUDLayout.slimLineHeight)
    }

    // MARK: Shared

    private var accessibilityText: String {
        switch state.kind {
        case .volume: return state.isMuted ? L10n.tr("Ses kapalı") : "\(L10n.tr("Ses")) \(state.percent)%"
        case .brightness: return "\(L10n.tr("Parlaklık")) \(state.percent)%"
        case .keyboardBacklight: return "\(L10n.tr("Klavye aydınlatması")) \(state.percent)%"
        case .capsLock, .focus: return state.title ?? ""
        }
    }

    private func titleLabel(size: CGFloat) -> some View {
        Text(state.title ?? "")
            .font(.system(size: size, weight: .semibold, design: .rounded))
            .foregroundStyle(.white.opacity(0.95))
            .lineLimit(1)
            .truncationMode(.tail)
            .frame(maxWidth: .infinity, alignment: .center)
    }

    private var statusDot: some View {
        Circle()
            .fill(state.isOn ? Color.white : Color.white.opacity(0.0))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.5), lineWidth: 1))
            .frame(width: 7, height: 7)
    }

    private var icon: some View {
        Image(systemName: state.symbolName)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.white)
            .contentTransition(.symbolEffect(.replace))
    }

    private var percentLabel: some View {
        Text("\(state.percent)%")
            .font(.system(size: 12, weight: .semibold).monospacedDigit())
            .foregroundStyle(.white.opacity(0.9))
            .contentTransition(.numericText())
            .animation(.snappy(duration: 0.18), value: state.percent)
    }

    private var bar: some View {
        GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.18))
                Capsule().fill(Color.white)
                    .frame(width: max(5, proxy.size.width * state.barLevel))
                    .animation(.snappy(duration: 0.16), value: state.barLevel)
            }
        }
        .frame(height: 5)
    }
}

/// Type-erased insettable shape so the slim style can switch between capsule and notch strip.
struct AnyInsettableShape: InsettableShape {
    private let pathBuilder: @Sendable (CGRect) -> Path
    private let insetBuilder: @Sendable (CGFloat) -> AnyInsettableShape

    init<S: InsettableShape>(_ shape: S) {
        pathBuilder = { shape.path(in: $0) }
        insetBuilder = { AnyInsettableShape(shape.inset(by: $0)) }
    }

    func path(in rect: CGRect) -> Path { pathBuilder(rect) }
    func inset(by amount: CGFloat) -> AnyInsettableShape { insetBuilder(amount) }
}
