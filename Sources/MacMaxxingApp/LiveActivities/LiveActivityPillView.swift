import AppKit
import SwiftUI

/// Hap şeklinin ölçüleri: çentik genişliği, yükseklik ve kulakçık genişliği.
struct LiveActivityMetrics: Equatable {
    /// Gerçek çentik genişliği; çentiksiz ekranda iki kulakçık arasındaki boşluk.
    var notchWidth: CGFloat
    var height: CGFloat
    var earWidth: CGFloat
    var hasNotch: Bool
    /// Hapın çentik altına taştığı pay (Ayarlar'dan değişir).
    var extraHeight: CGFloat = LiveActivityLayout.pillExtraHeight
    /// Kulakçık içeriğinin (yazı, simge) ölçeği.
    var contentScale: CGFloat = 1

    /// İçerik ölçeği uygulanmadan önceki koordinatlar: içerik bu ölçülerle çizilip `contentScale` ile büyütülür.
    var unscaledContent: LiveActivityMetrics {
        guard contentScale != 1, contentScale > 0 else { return self }
        var copy = self
        copy.notchWidth = notchWidth / contentScale
        copy.earWidth = earWidth / contentScale
        copy.height = height / contentScale
        copy.contentScale = 1
        return copy
    }

    var expandedWidth: CGFloat { notchWidth + earWidth * 2 }
    /// Çentik (menü çubuğu) yüksekliği; çentikli ekranda hap bunun altına `pillExtraHeight` taşar.
    var notchHeight: CGFloat { hasNotch ? height - extraHeight : height }
    /// Penceremizin boyutu: hap + üzerine gelince büyümesi için şeffaf pay.
    var windowSize: CGSize {
        CGSize(
            width: expandedWidth + LiveActivityLayout.hoverInsetX * 2,
            height: height + LiveActivityLayout.hoverInsetY
        )
    }
}

/// Pencere yerleşimi ve çentik algılama; saf hesaplar olduğu için test edilebilir.
enum LiveActivityLayout {
    static let earWidth: CGFloat = 96
    /// Hap çentikten bu kadar aşağı uzar (menü çubuğundan fazlasını örtmemek için küçük tutulur).
    static let pillExtraHeight: CGFloat = 8
    static let bottomCornerRadius: CGFloat = 14
    /// Üzerine gelince hapın her yana büyüdüğü pay (pencerede şeffaf olarak ayrılır).
    static let hoverInsetX: CGFloat = 5
    static let hoverInsetY: CGFloat = 4
    static let fallbackNotchWidth: CGFloat = 190
    static let notchlessGap: CGFloat = 20
    static let notchlessHeight: CGFloat = 32
    static let notchlessTopGap: CGFloat = 6

    static func metrics(
        safeAreaTop: CGFloat,
        screenWidth: CGFloat,
        leftAreaWidth: CGFloat?,
        rightAreaWidth: CGFloat?,
        menuBarHeight: CGFloat = 0,
        style: IslandNotchlessStyle = .island
    ) -> LiveActivityMetrics {
        metrics(notch: IslandScreenResolver.notchMetrics(
            safeAreaTop: safeAreaTop, screenWidth: screenWidth, leftAreaWidth: leftAreaWidth,
            rightAreaWidth: rightAreaWidth, menuBarHeight: menuBarHeight, style: style
        ))
    }

    /// Çentik kararı (gerçek, sanal ya da yok) `IslandScreenResolver.notchMetrics` içinde verilir.
    static func metrics(
        notch: IslandNotchMetrics?,
        appearance: LiveActivityAppearancePreferences = .shared
    ) -> LiveActivityMetrics {
        let ears = appearance.earWidth
        let scale = appearance.contentScale
        guard let notch else {
            return LiveActivityMetrics(
                notchWidth: notchlessGap, height: notchlessHeight, earWidth: ears, hasNotch: false,
                extraHeight: 0, contentScale: scale
            )
        }
        let extra = appearance.extraHeight
        return LiveActivityMetrics(
            notchWidth: notch.width, height: notch.height + extra, earWidth: ears, hasNotch: true,
            extraHeight: extra, contentScale: scale
        )
    }

    @MainActor
    static func metrics(for screen: NSScreen) -> LiveActivityMetrics {
        metrics(notch: IslandScreenResolver.notchMetrics(for: screen))
    }

    /// Çentikli ekranda ekranın en üstüne yapışık; çentiksizde menü çubuğunun hemen altında.
    static func frame(on screenFrame: NSRect, visibleFrame: NSRect, metrics: LiveActivityMetrics) -> NSRect {
        let size = metrics.windowSize
        let top = metrics.hasNotch ? screenFrame.maxY : visibleFrame.maxY - notchlessTopGap
        return NSRect(x: screenFrame.midX - size.width / 2, y: top - size.height, width: size.width, height: size.height)
    }
}

/// `D:HH:MM` yerine kısa süre biçimi: 9:05, 1:02:03.
enum LiveActivityFormat {
    static func countdown(_ interval: TimeInterval) -> String {
        let total = max(0, Int(interval.rounded(.up)))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        if hours > 0 { return String(format: "%d:%02d:%02d", hours, minutes, seconds) }
        return String(format: "%d:%02d", minutes, seconds)
    }
}

/// Yan yana gösterimde hapın hangi yanı.
enum LiveActivitySide: Equatable {
    case leading, trailing
}

/// Pencere denetleyicisinin SwiftUI'ye beslediği durum.
@MainActor
final class LiveActivityPresentationModel: ObservableObject {
    /// Birincil (sol) aktivite; tek aktivitede çentiğin iki yanını kaplar.
    @Published var activity: LiveActivity?
    /// İkincil (sağ) aktivite; `nil` ise tek aktivite gösterilir.
    @Published var secondary: LiveActivity?
    /// İmlecin en son üzerinde durduğu yan; kart bunu izler.
    @Published var hoveredSide: LiveActivitySide = .leading
    /// Genişleyen ajan kartının sabitlendiği yan; `nil` ise kart kapalı.
    @Published var pinnedSide: LiveActivitySide?

    /// Hover kartı ve dokunma için imlecin altındaki aktivite.
    func activity(on side: LiveActivitySide) -> LiveActivity? {
        side == .trailing ? (secondary ?? activity) : activity
    }

    var cardActivity: LiveActivity? { activity(on: hoveredSide) }
    /// Kulakçıklar çentikten dışarı çıkmış mı.
    @Published var isExpanded = false
    /// İmleç hapın üzerinde mi; hap hafifçe büyür, ajan kartı bunu izler.
    @Published var isHovering = false
    /// İmleç ajan kartının üzerinde mi (kart hover'la kapanmasın).
    @Published var isCardHovering = false
    /// Kart her açıldığında artar; kart içi giriş animasyonu yeniden oynar.
    @Published var cardRevealID = 0
}

struct LiveActivityPillView: View {
    @ObservedObject var model: LiveActivityPresentationModel
    let metrics: LiveActivityMetrics
    var onTap: (LiveActivitySide) -> Void = { _ in }

    var body: some View {
        LiveActivityPill(
            activity: model.activity, secondary: model.secondary, expanded: model.isExpanded, metrics: metrics,
            hovered: model.isHovering, hoveredSide: model.hoveredSide, onTap: onTap,
            onHover: { model.isHovering = $0 },
            onHoverSide: { if model.hoveredSide != $0 { model.hoveredSide = $0 } }
        )
    }
}

/// Siyah hap: kapalıyken çentik genişliğinde, açıkken iki yana kulakçık uzatır ve çentikten
/// biraz aşağı taşar. Üzerine gelince yaylanarak hafifçe büyür.
struct LiveActivityPill: View {
    static let hoverWidthGrowth = LiveActivityLayout.hoverInsetX * 2
    static let hoverHeightGrowth = LiveActivityLayout.hoverInsetY

    let activity: LiveActivity?
    /// Doluysa iki kulakçık birer aktiviteyi taşır (birincil solda).
    var secondary: LiveActivity?
    let expanded: Bool
    let metrics: LiveActivityMetrics
    var hovered = false
    var hoveredSide: LiveActivitySide = .leading
    var onTap: (LiveActivitySide) -> Void = { _ in }
    var onHover: (Bool) -> Void = { _ in }
    var onHoverSide: (LiveActivitySide) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var grown: Bool { hovered && expanded }
    private var pillWidth: CGFloat {
        (expanded ? metrics.expandedWidth : metrics.notchWidth) + (grown ? Self.hoverWidthGrowth : 0)
    }
    private var pillHeight: CGFloat {
        (expanded ? metrics.height : metrics.notchHeight) + (grown ? Self.hoverHeightGrowth : 0)
    }
    private var shape: UnevenRoundedRectangle {
        let radius: CGFloat = metrics.hasNotch
            ? min(LiveActivityLayout.bottomCornerRadius, metrics.height * 0.46, max(6, metrics.extraHeight + 6))
            : metrics.height / 2
        return UnevenRoundedRectangle(
            topLeadingRadius: metrics.hasNotch ? 0 : radius,
            bottomLeadingRadius: radius,
            bottomTrailingRadius: radius,
            topTrailingRadius: metrics.hasNotch ? 0 : radius,
            style: .continuous
        )
    }

    private var motion: Animation {
        reduceMotion ? .easeInOut(duration: 0.15) : .spring(response: 0.42, dampingFraction: 0.8)
    }

    private var hoverMotion: Animation {
        reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.3, dampingFraction: 0.62)
    }

    var body: some View {
        ZStack {
            shape.fill(Color.black)
            if let activity {
                let content = metrics.unscaledContent
                Group {
                    if let secondary {
                        LiveActivityPairEars(
                            primary: activity, secondary: secondary, metrics: content,
                            highlighted: grown ? hoveredSide : nil, onTap: onTap
                        )
                    } else {
                        LiveActivityEars(activity: activity, metrics: content)
                            .id(activity.id)
                    }
                }
                .frame(width: content.expandedWidth, height: content.height)
                .scaleEffect(metrics.contentScale)
                .transition(.opacity.combined(with: reduceMotion ? .identity : .modifier(
                    active: LiveActivityBlurModifier(radius: 6), identity: LiveActivityBlurModifier(radius: 0)
                )))
                .frame(width: metrics.expandedWidth, height: metrics.height)
                .opacity(expanded ? 1 : 0)
                .blur(radius: expanded || reduceMotion ? 0 : 6)
            }
        }
        .frame(width: pillWidth, height: pillHeight)
        .clipShape(shape)
        .frame(width: metrics.windowSize.width, height: metrics.windowSize.height, alignment: .top)
        .contentShape(Rectangle())
        .gesture(SpatialTapGesture().onEnded { onTap(side(atX: $0.location.x)) })
        .onContinuousHover { phase in
            switch phase {
            case .active(let location):
                onHover(true)
                if secondary != nil { onHoverSide(side(atX: location.x)) }
            case .ended:
                onHover(false)
            }
        }
        .animation(motion, value: expanded)
        .animation(hoverMotion, value: hovered)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .easeInOut(duration: 0.28), value: activity?.id)
        .animation(reduceMotion ? .easeInOut(duration: 0.15) : .easeInOut(duration: 0.28), value: secondary?.id)
        .help([activity?.accessibilityLabel, secondary?.accessibilityLabel].compactMap { $0 }.joined(separator: ", "))
        .accessibilityElement(children: secondary == nil ? .ignore : .contain)
        .accessibilityLabel(secondary == nil ? (activity?.accessibilityLabel ?? "") : "")
        .accessibilityAddTraits(secondary == nil ? .isButton : [])
        .accessibilityAction { onTap(.leading) }
    }

    /// Penceredeki yatay konuma göre hapın hangi yanı; tek aktivitede hep birincil.
    private func side(atX x: CGFloat) -> LiveActivitySide {
        secondary != nil && x > metrics.windowSize.width / 2 ? .trailing : .leading
    }
}

/// Yan yana iki aktivite: birincil sol, ikincil sağ kulakçıkta, her biri yoğun tek kulak biçiminde.
/// Çentiksiz ekranda ikisinin arasına ince bir ayırıcı çizgi girer. Yeni gelen çentik kenarından kayar.
struct LiveActivityPairEars: View {
    let primary: LiveActivity
    let secondary: LiveActivity
    let metrics: LiveActivityMetrics
    var highlighted: LiveActivitySide?
    var onTap: (LiveActivitySide) -> Void = { _ in }
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: 0) {
            ear(primary, side: .leading)
            ZStack {
                if !metrics.hasNotch {
                    Rectangle()
                        .fill(Color.white.opacity(0.18))
                        .frame(width: 1, height: metrics.height * 0.5)
                }
            }
            .frame(width: metrics.notchWidth, height: metrics.height)
            ear(secondary, side: .trailing)
        }
        .frame(width: metrics.expandedWidth, height: metrics.height)
    }

    private func ear(_ activity: LiveActivity, side: LiveActivitySide) -> some View {
        LiveActivityCondensedEar(activity: activity, metrics: metrics, side: side, highlighted: highlighted == side)
            .id(activity.id)
            .transition(reduceMotion ? .opacity : .asymmetric(
                insertion: .modifier(
                    active: LiveActivityNotchSlideModifier(offsetX: side == .leading ? Self.slide : -Self.slide, hidden: true),
                    identity: LiveActivityNotchSlideModifier(offsetX: 0, hidden: false)
                ),
                removal: .opacity
            ))
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(activity.accessibilityLabel)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onTap(side) }
    }

    /// Yeni aktivite çentik tarafına doğru bu kadar içeriden başlayıp yerine kayar.
    static let slide: CGFloat = 36
}

private struct LiveActivityNotchSlideModifier: ViewModifier {
    let offsetX: CGFloat
    let hidden: Bool
    func body(content: Content) -> some View {
        content.offset(x: offsetX).opacity(hidden ? 0 : 1).blur(radius: hidden ? 4 : 0)
    }
}

/// Tek kulakçıklık yoğun biçim: kimlik simgesi + en bilgilendirici kısa durum öğesi.
struct LiveActivityCondensedEar: View {
    static let outerPadding: CGFloat = 12
    static let innerPadding: CGFloat = 8
    static let glyphSide: CGFloat = 20

    let activity: LiveActivity
    let metrics: LiveActivityMetrics
    let side: LiveActivitySide
    var highlighted = false

    private var tint: Color { activity.tint ?? .accentColor }

    var body: some View {
        HStack(spacing: 6) {
            LiveActivityGlyphView(glyph: activity.leading, tint: tint, height: metrics.height, maxSide: Self.glyphSide)
            LiveActivityCondensedTrailingView(trailing: activity.trailing, tint: tint)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, side == .leading ? Self.outerPadding : Self.innerPadding)
        .padding(.trailing, side == .leading ? Self.innerPadding : Self.outerPadding)
        .frame(width: metrics.earWidth, height: metrics.height)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(Color.white.opacity(highlighted ? 0.09 : 0))
                .padding(.horizontal, 3)
                .padding(.vertical, 5)
        )
        .clipped()
    }
}

/// Yoğun kulakta tek satırlık durum: halka etiketsiz, iki satırlı metin tek satıra iner.
struct LiveActivityCondensedTrailingView: View {
    let trailing: LiveActivityTrailing
    let tint: Color

    var body: some View {
        switch trailing {
        case .text(let value):
            compact(value)
        case .ring(let progress, _):
            LiveActivityRing(progress: progress, tint: tint, diameter: 18)
        case .countdown(let date):
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                compact(LiveActivityFormat.countdown(date.timeIntervalSince(timeline.date)), monospaced: true)
            }
        case .waveform(let isPlaying):
            LiveActivityWaveform(isPlaying: isPlaying, color: tint)
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(tint)
        case .twoLine(let top, let bottom):
            compact(bottom ?? top)
        case .agentStep(let tool, let target, _, _):
            compact(target ?? tool)
        case .elapsed(let start):
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                compact(LiveActivityFormat.elapsed(timeline.date.timeIntervalSince(start)), monospaced: true)
            }
        }
    }

    private func compact(_ value: String, monospaced: Bool = false) -> some View {
        Text(value)
            .font(.system(size: 12, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(tint)
            .lineLimit(1)
            .truncationMode(.middle)
            .minimumScaleFactor(0.75)
    }
}

private struct LiveActivityBlurModifier: ViewModifier {
    let radius: CGFloat
    func body(content: Content) -> some View { content.blur(radius: radius) }
}

/// Sol kulakçıkta kimlik, sağda durum.
struct LiveActivityEars: View {
    let activity: LiveActivity
    let metrics: LiveActivityMetrics

    private var tint: Color { activity.tint ?? .accentColor }

    var body: some View {
        HStack(spacing: 0) {
            LiveActivityGlyphView(glyph: activity.leading, tint: tint, height: metrics.height)
                .padding(.leading, 16)
                .frame(width: metrics.earWidth, alignment: .leading)
            Color.clear.frame(width: metrics.notchWidth)
            LiveActivityTrailingView(trailing: activity.trailing, tint: tint)
                .padding(.trailing, 16)
                .frame(width: metrics.earWidth, alignment: .trailing)
        }
        .frame(width: metrics.expandedWidth, height: metrics.height)
    }
}

struct LiveActivityGlyphView: View {
    let glyph: LiveActivityGlyph
    let tint: Color
    let height: CGFloat
    /// Yoğun (yan yana) kulakta daha küçük bir üst sınır verilir.
    var maxSide: CGFloat = 26

    /// Kapak/ikon kenarı: yüksek hapta 26 pt, düşükte orantılı küçülür.
    static func side(forHeight height: CGFloat, maxSide: CGFloat = 26) -> CGFloat {
        min(maxSide, max(min(18, maxSide), height - 14))
    }

    var body: some View {
        let side = Self.side(forHeight: height, maxSide: maxSide)
        switch glyph {
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: maxSide < 26 ? 14 : 16, weight: .semibold))
                .foregroundStyle(tint)
                .frame(width: side, height: side)
        case .image(let image):
            Image(nsImage: image)
                .resizable()
                .scaledToFill()
                .frame(width: side, height: side)
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        }
    }
}

struct LiveActivityTrailingView: View {
    let trailing: LiveActivityTrailing
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        switch trailing {
        case .text(let value):
            Text(value)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(tint)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        case .ring(let progress, let label):
            HStack(spacing: 5) {
                if let label {
                    Text(label)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.9))
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                }
                LiveActivityRing(progress: progress, tint: tint)
            }
        case .countdown(let date):
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Text(LiveActivityFormat.countdown(date.timeIntervalSince(timeline.date)))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        case .elapsed(let start):
            TimelineView(.periodic(from: .now, by: 1)) { timeline in
                Text(LiveActivityFormat.elapsed(timeline.date.timeIntervalSince(start)))
                    .font(.system(size: 13, weight: .semibold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(tint)
                    .lineLimit(1)
                    .minimumScaleFactor(0.7)
            }
        case .waveform(let isPlaying):
            LiveActivityWaveform(isPlaying: isPlaying, color: tint)
        case .symbol(let name):
            Image(systemName: name)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(tint)
        case .agentStep(let tool, let target, let added, let removed):
            VStack(alignment: .trailing, spacing: 1) {
                AgentChangeCountsText(added: added, removed: removed, prefix: tool, size: 10)
                Text(target ?? tool)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(tint)
                    .truncationMode(.middle)
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        case .twoLine(let top, let bottom):
            VStack(alignment: .trailing, spacing: 1) {
                Text(top)
                    .font(.system(size: bottom == nil ? 12 : 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(bottom == nil ? tint : .white.opacity(0.6))
                if let bottom {
                    Text(bottom)
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(tint)
                        .truncationMode(.middle)
                }
            }
            .lineLimit(1)
            .minimumScaleFactor(0.75)
        }
    }
}

struct LiveActivityRing: View {
    let progress: Double
    let tint: Color
    var diameter: CGFloat = 20

    var body: some View {
        let lineWidth: CGFloat = diameter < 20 ? 2.5 : 3
        ZStack {
            Circle().stroke(tint.opacity(0.25), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: CGFloat(min(max(progress, 0), 1)))
                .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(-90))
        }
        .frame(width: diameter, height: diameter)
    }
}

/// `ComponentKitWaveform` ile aynı görünüm; o tür modül dışına açık olmadığından küçük bir kopya.
struct LiveActivityWaveform: View {
    let isPlaying: Bool
    let color: Color
    static let barCount = 5
    static let size = CGSize(width: 26, height: 14)
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    static func heights(phase: Double, animated: Bool, live: [Float]? = nil) -> [Double] {
        (0..<barCount).map { index in
            guard animated else { return [0.4, 0.7, 1, 0.62, 0.45][index] }
            if let live { return AudioLevelFallback.barHeight(live: live, index: index, canned: 0) }
            let wave = sin(phase * 3.4 + Double(index) * 1.15) * 0.5 + 0.5
            return 0.28 + 0.72 * wave
        }
    }

    var body: some View {
        let animated = isPlaying && !reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 20, paused: !animated)) { timeline in
            let heights = Self.heights(phase: timeline.date.timeIntervalSinceReferenceDate, animated: animated,
                                       live: animated ? AudioLevelMonitor.shared.levels() : nil)
            HStack(alignment: .center, spacing: 2) {
                ForEach(0..<Self.barCount, id: \.self) { index in
                    Capsule()
                        .fill(color.opacity(isPlaying ? 0.95 : 0.45))
                        .frame(width: 3, height: Self.size.height * heights[index])
                }
            }
            .frame(width: Self.size.width, height: Self.size.height)
        }
        .accessibilityHidden(true)
    }
}
