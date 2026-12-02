import MacMaxxingCore
import AppKit
import SwiftUI

enum OnboardingWindowLayout {
    static let sizing = AppWindowSizing(
        defaultSize: NSSize(width: 640, height: 600),
        minimumSize: NSSize(width: 560, height: 420),
        maximumSize: NSSize(width: 880, height: 760)
    )
}

@MainActor
final class OnboardingWindowController: NSWindowController, NSWindowDelegate {
    var onApplySelections: ((OnboardingSelections) -> Void)?
    var onRequestPermissions: (() -> Void)?
    var onOpenCamera: (() -> Void)?
    var onOpenPanel: (() -> Void)?
    var onOpenSettings: (() -> Void)?
    var onFinish: (() -> Void)?
    var permissionsProvider: () -> [PermissionItem] = { [] }
    private var didFinish = false

    convenience init(selections: OnboardingSelections) {
        let window = NSWindow(
            contentRect: NSRect(origin: .zero, size: OnboardingWindowLayout.sizing.defaultSize),
            styleMask: [.titled, .closable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = L10n.tr("MacMaxxing'e Hoş Geldin")
        AppWindowChrome.configure(window)
        self.init(window: window)
        window.delegate = self
        window.setSwiftUIContent(
            AppWindowShell(title: L10n.tr("MacMaxxing'e Hoş Geldin"), symbol: "sparkles", onClose: { [weak self] in self?.window?.close() }) {
                OnboardingView(
                    initialSelections: selections,
                    permissionsProvider: { [weak self] in self?.permissionsProvider() ?? [] },
                    onSelectionsChanged: { [weak self] in self?.onApplySelections?($0) },
                    onRequestPermissions: { [weak self] in self?.onRequestPermissions?() },
                    onOpenCamera: { [weak self] in self?.onOpenCamera?() },
                    onOpenPanel: { [weak self] in
                        self?.window?.close()
                        self?.onOpenPanel?()
                    },
                    onOpenSettings: { [weak self] in
                        self?.window?.close()
                        self?.onOpenSettings?()
                    },
                    onClose: { [weak self] in self?.window?.close() }
                )
            }
        )
    }

    /// Pencereyi verilen ekrana sığacak boyutta ortalar.
    func place(on screen: NSScreen?) {
        window?.place(OnboardingWindowLayout.sizing, on: screen)
    }

    func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        OnboardingWindowLayout.sizing.clamped(frameSize, on: sender.screen?.visibleFrame)
    }

    func windowWillClose(_ notification: Notification) {
        guard !didFinish else { return }
        didFinish = true
        onFinish?()
    }
}

enum OnboardingStep: Int, CaseIterable {
    case welcome, appearance, notchFeatures, permissions, ready
}

struct OnboardingView: View {
    var initialStep: OnboardingStep = .welcome
    let initialSelections: OnboardingSelections
    var permissionsProvider: () -> [PermissionItem] = { [] }
    var onSelectionsChanged: (OnboardingSelections) -> Void = { _ in }
    var onRequestPermissions: () -> Void = {}
    var onOpenCamera: () -> Void = {}
    var onOpenPanel: () -> Void = {}
    var onOpenSettings: () -> Void = {}
    var onClose: () -> Void = {}

    @State private var step: OnboardingStep
    @State private var selections: OnboardingSelections
    @State private var movingForward = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(
        initialStep: OnboardingStep = .welcome,
        initialSelections: OnboardingSelections = OnboardingSelections(),
        permissionsProvider: @escaping () -> [PermissionItem] = { [] },
        onSelectionsChanged: @escaping (OnboardingSelections) -> Void = { _ in },
        onRequestPermissions: @escaping () -> Void = {},
        onOpenCamera: @escaping () -> Void = {},
        onOpenPanel: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onClose: @escaping () -> Void = {}
    ) {
        self.initialStep = initialStep
        self.initialSelections = initialSelections
        self.permissionsProvider = permissionsProvider
        self.onSelectionsChanged = onSelectionsChanged
        self.onRequestPermissions = onRequestPermissions
        self.onOpenCamera = onOpenCamera
        self.onOpenPanel = onOpenPanel
        self.onOpenSettings = onOpenSettings
        self.onClose = onClose
        _step = State(initialValue: initialStep)
        _selections = State(initialValue: initialSelections)
    }

    private var stepTransition: AnyTransition {
        if reduceMotion { return .opacity }
        let offset: CGFloat = movingForward ? 56 : -56
        return .asymmetric(
            insertion: .offset(x: offset).combined(with: .opacity),
            removal: .offset(x: -offset).combined(with: .opacity)
        )
    }

    private var transitionAnimation: Animation {
        reduceMotion ? .easeInOut(duration: 0.12) : .spring(response: 0.46, dampingFraction: 0.84)
    }

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                OnboardingStepViewport { currentStepView }
                    .id(step)
                    .transition(stepTransition)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            footer
        }
        .background(keyboardShortcuts)
        .onChange(of: selections) { _, newValue in onSelectionsChanged(newValue) }
    }

    @ViewBuilder private var currentStepView: some View {
        switch step {
        case .welcome: OnboardingWelcomeStep()
        case .appearance: OnboardingAppearanceStep(selections: $selections)
        case .notchFeatures: OnboardingNotchFeaturesStep(selections: $selections)
        case .permissions:
            OnboardingPermissionsStep(
                permissionsProvider: permissionsProvider,
                onRequestPermissions: onRequestPermissions,
                onOpenCamera: onOpenCamera
            )
        case .ready: OnboardingReadyStep(selections: selections)
        }
    }

    // MARK: Navigation

    private func go(to target: OnboardingStep) {
        guard target != step else { return }
        movingForward = target.rawValue > step.rawValue
        withAnimation(transitionAnimation) { step = target }
    }

    private func goNext() {
        guard let next = OnboardingStep(rawValue: step.rawValue + 1) else { return }
        go(to: next)
    }

    private func goBack() {
        guard let previous = OnboardingStep(rawValue: step.rawValue - 1) else { return }
        go(to: previous)
    }

    private var keyboardShortcuts: some View {
        Group {
            Button("", action: goBack).keyboardShortcut(.leftArrow, modifiers: [])
            Button("", action: goNext).keyboardShortcut(.rightArrow, modifiers: [])
            Button("") { step == .welcome ? onClose() : goBack() }.keyboardShortcut(.cancelAction)
        }
        .opacity(0)
        .frame(width: 0, height: 0)
        .accessibilityHidden(true)
    }

    // MARK: Footer

    private var footer: some View {
        ZStack {
            HStack {
                if step != .welcome {
                    Button { goBack() } label: {
                        Label(L10n.tr("Geri"), systemImage: "chevron.left")
                    }
                    .accessibilityLabel(L10n.tr("Geri"))
                    .transition(.opacity)
                }
                Spacer()
                trailingButtons
            }
            OnboardingStepDots(current: step, onSelect: go(to:))
        }
        .padding(.horizontal, 28)
        .padding(.top, 14)
        .padding(.bottom, 22)
        .overlay(alignment: .top) {
            Rectangle().fill(.white.opacity(0.08)).frame(height: 1).padding(.horizontal, 22)
        }
    }

    @ViewBuilder private var trailingButtons: some View {
        switch step {
        case .welcome:
            primaryButton(L10n.tr("Başla"), action: goNext)
        case .permissions:
            Button { goNext() } label: { Text(verbatim: L10n.tr("Şimdilik atla")) }
                .accessibilityLabel(L10n.tr("Şimdilik atla"))
            primaryButton(L10n.tr("Devam"), action: goNext)
        case .ready:
            Button { onOpenSettings() } label: {
                Label(L10n.tr("Ayarlar"), systemImage: "gearshape")
            }
            .accessibilityLabel(L10n.tr("Ayarlar"))
            primaryButton(L10n.tr("Paneli aç"), action: onOpenPanel)
        default:
            primaryButton(L10n.tr("Devam"), action: goNext)
        }
    }

    private func primaryButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title).foregroundStyle(Color.accentColor)
        }
        .keyboardShortcut(.defaultAction)
        .accessibilityLabel(title)
    }
}

// MARK: - Shared pieces

/// Adım sığıyorsa olduğu gibi gösterir; pencere küçülünce içerik kesilmek
/// yerine kayar, alttaki düğmeler yerinde kalır.
private struct OnboardingStepViewport<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView(.vertical) {
                content.padding(.bottom, 16)
            }
            .scrollIndicators(.visible)
        }
    }
}

private struct OnboardingStepDots: View {
    let current: OnboardingStep
    let onSelect: (OnboardingStep) -> Void

    var body: some View {
        HStack(spacing: 7) {
            ForEach(OnboardingStep.allCases, id: \.rawValue) { item in
                Button { onSelect(item) } label: {
                    Capsule()
                        .fill(item == current ? Color.accentColor : Color.white.opacity(0.22))
                        .frame(width: item == current ? 20 : 7, height: 7)
                        .frame(height: 16)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(L10n.tr("Adım") + " \(item.rawValue + 1)")
                .accessibilityAddTraits(item == current ? .isSelected : [])
            }
        }
        .animation(.spring(response: 0.34, dampingFraction: 0.8), value: current)
    }
}

private struct OnboardingHeading: View {
    let title: String
    let subtitle: String

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: title)
                .font(.system(size: 24, weight: .bold, design: .rounded))
            Text(verbatim: subtitle)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Düşük kontrastlı çerçeveli seçilebilir yüzey.
private struct OnboardingOutlined: ViewModifier {
    var selected = false
    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(Color.white.opacity(selected ? 0.05 : 0.02))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(selected ? Color.accentColor.opacity(0.9) : Color.white.opacity(0.12), lineWidth: selected ? 1.5 : 1)
            )
    }
}

private extension View {
    func onboardingOutlined(selected: Bool = false) -> some View { modifier(OnboardingOutlined(selected: selected)) }
}

// MARK: - Step 1

private struct OnboardingWelcomeStep: View {
    @State private var glow = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 0)
            ZStack {
                Circle()
                    .fill(RadialGradient(colors: [Color.accentColor.opacity(0.55), .clear], center: .center, startRadius: 4, endRadius: 100))
                    .frame(width: 200, height: 200)
                    .scaleEffect(glow ? 1.12 : 0.88)
                    .opacity(glow ? 0.95 : 0.55)
                    .blur(radius: 6)
                Image(nsImage: NSApp?.applicationIconImage ?? NSImage())
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 96, height: 96)
                    .shadow(color: Color.accentColor.opacity(glow ? 0.5 : 0.2), radius: glow ? 22 : 10)
            }
            .frame(height: 150)
            .accessibilityHidden(true)
            VStack(spacing: 8) {
                Text(verbatim: L10n.tr("MacMaxxing"))
                    .font(.system(size: 32, weight: .bold, design: .rounded))
                Text(verbatim: L10n.tr("Mac'in güç, medya ve günlük kontrol paneli"))
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                Text(verbatim: L10n.tr("Çentiğin altında; güç, medya, takvim ve hızlı kontroller tek yerde. Birkaç adımda kendine göre ayarlayalım."))
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary.opacity(0.85))
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: 420)
                    .padding(.top, 4)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 2.4).repeatForever(autoreverses: true)) { glow = true }
        }
    }
}

// MARK: - Step 2

private struct OnboardingAppearanceStep: View {
    @Binding var selections: OnboardingSelections

    var body: some View {
        VStack(spacing: 14) {
            OnboardingHeading(title: L10n.tr("Görünümünü seç"), subtitle: L10n.tr("Panelin çentikten nasıl açılacağını ve nasıl görüneceğini seç. İstediğin zaman Ayarlar'dan değiştirebilirsin."))
            OnboardingNotchPanelMock(style: previewStyle)
                .frame(height: 168)
                .frame(maxWidth: .infinity)
                .accessibilityHidden(true)
            HStack(spacing: 12) {
                choiceCard(title: L10n.tr("Klasik"), summary: L10n.tr("Bugünkü sade, koyu panel."), symbol: "rectangle.fill", selected: !selections.usesLiquidGlass) {
                    selections.usesLiquidGlass = false
                }
                choiceCard(title: L10n.tr("Liquid Glass"), summary: L10n.tr("Çentikten büyüyen, cam yüzeyli panel."), symbol: "sparkles.rectangle.stack", selected: selections.usesLiquidGlass) {
                    selections.usesLiquidGlass = true
                }
            }
            HStack(spacing: 8) {
                ForEach(LiquidGlassMaterial.allCases, id: \.rawValue) { material in
                    Button { selections.material = material } label: {
                        Text(verbatim: material.title)
                            .frame(maxWidth: .infinity)
                            .foregroundStyle(selections.material == material ? Color.accentColor : Color.white.opacity(0.85))
                    }
                    .accessibilityLabel(material.title)
                    .accessibilityAddTraits(selections.material == material ? .isSelected : [])
                }
            }
            .opacity(selections.usesLiquidGlass ? 1 : 0.0)
            .allowsHitTesting(selections.usesLiquidGlass)
            .accessibilityHidden(!selections.usesLiquidGlass)
        }
        .padding(.horizontal, 32)
        .padding(.top, 20)
        .animation(.easeInOut(duration: 0.2), value: selections.usesLiquidGlass)
    }

    private var previewStyle: OnboardingNotchPanelMock.Style {
        selections.usesLiquidGlass ? .glass(selections.material) : .classic
    }

    private func choiceCard(title: String, summary: String, symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: symbol)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(selected ? Color.accentColor : .secondary)
                    .frame(width: 30)
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title).font(.system(size: 14, weight: .semibold, design: .rounded))
                    Text(verbatim: summary)
                        .font(.system(size: 11.5, weight: .medium, design: .rounded))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selected ? Color.accentColor : Color.white.opacity(0.25))
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
            .onboardingOutlined(selected: selected)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .appInteractiveHover(cornerRadius: 14)
        .accessibilityLabel(title)
        .accessibilityHint(summary)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Çentikten panele büyüyen küçük, döngülü taklit.
struct OnboardingNotchPanelMock: View {
    enum Style: Equatable {
        case classic
        case glass(LiquidGlassMaterial)
    }

    let style: Style
    @State private var expanded = true
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private let notch = CGSize(width: 74, height: 16)
    private let panel = CGSize(width: 250, height: 118)

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.30, blue: 0.62), Color(red: 0.55, green: 0.22, blue: 0.55), Color(red: 0.95, green: 0.55, blue: 0.35)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(.white.opacity(0.12)))
            panelShape
                .frame(width: expanded ? panel.width : notch.width, height: expanded ? panel.height : notch.height)
                .overlay(alignment: .top) { cards }
        }
        .frame(maxWidth: 330)
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .task(id: reduceMotion) {
            guard !reduceMotion else { expanded = true; return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(expanded ? 2.4 : 0.9))
                if Task.isCancelled { return }
                withAnimation(expanded ? .spring(response: 0.32, dampingFraction: 0.95) : .spring(response: 0.46, dampingFraction: 0.78)) {
                    expanded.toggle()
                }
            }
        }
    }

    @ViewBuilder private var panelShape: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: 0,
            bottomLeadingRadius: expanded ? 22 : 8,
            bottomTrailingRadius: expanded ? 22 : 8,
            topTrailingRadius: 0,
            style: .continuous
        )
        switch style {
        case .classic:
            shape.fill(Color.black.opacity(0.94))
                .overlay(shape.strokeBorder(.white.opacity(0.08)))
        case .glass(.deep):
            shape.fill(LinearGradient(colors: [.black, .black.opacity(0.35)], startPoint: .top, endPoint: .bottom))
                .background(GlassBackdropView(role: .thin).clipShape(shape))
                .overlay(shape.strokeBorder(LinearGradient(colors: [.clear, .white.opacity(0.28)], startPoint: .top, endPoint: .bottom)))
        case .glass(.solid):
            shape.fill(Color.black)
                .overlay(shape.strokeBorder(.white.opacity(0.1)))
        case .glass(.clear):
            shape.fill(Color.white.opacity(0.06))
                .background(GlassBackdropView(role: .thin).clipShape(shape))
                .overlay(shape.strokeBorder(.white.opacity(0.3)))
        }
    }

    private var isGlass: Bool { if case .glass = style { return true } else { return false } }

    private var cards: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                card(0.10)
                card(0.10)
            }
            .frame(height: 44)
            card(0.10).frame(height: 36)
        }
        .padding(.top, 24)
        .padding(.horizontal, 14)
        .frame(width: panel.width, height: panel.height, alignment: .top)
        .opacity(expanded ? 1 : 0)
        .blur(radius: expanded || !isGlass ? 0 : 8)
        .scaleEffect(expanded ? 1 : 0.94, anchor: .top)
        .animation(expanded ? .easeOut(duration: 0.32).delay(0.08) : .easeIn(duration: 0.14), value: expanded)
    }

    private func card(_ opacity: Double) -> some View {
        RoundedRectangle(cornerRadius: 10, style: .continuous)
            .fill(Color.white.opacity(isGlass ? opacity : 0.07))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(.white.opacity(isGlass ? 0.18 : 0.08)))
            .overlay(alignment: .leading) {
                VStack(alignment: .leading, spacing: 4) {
                    Capsule().fill(.white.opacity(0.55)).frame(width: 34, height: 4)
                    Capsule().fill(.white.opacity(0.25)).frame(width: 52, height: 4)
                }
                .padding(.leading, 10)
            }
    }
}

// MARK: - Step 3

private struct OnboardingNotchFeaturesStep: View {
    @Binding var selections: OnboardingSelections

    var body: some View {
        VStack(spacing: 14) {
            OnboardingHeading(title: L10n.tr("Çentik özellikleri"), subtitle: L10n.tr("Panel kapalıyken çentiğin yanında işe yarayan ekstralar. İkisi de isteğe bağlı."))
            featureRow(
                kind: .live,
                title: L10n.tr("Canlı aktiviteler"),
                text: L10n.tr("Çalan müzik, şarj, zamanlayıcılar ve toplantılar çentiğin iki yanında küçük bir hap olarak belirir."),
                isOn: $selections.liveActivitiesEnabled
            )
            featureRow(
                kind: .hud,
                title: L10n.tr("Ses/parlaklık göstergesi"),
                text: L10n.tr("Ses veya parlaklığı değiştirdiğinde gösterge çentikten büyüyerek açılır."),
                isOn: $selections.systemHUDEnabled
            )
        }
        .padding(.horizontal, 32)
        .padding(.top, 20)
    }

    private func featureRow(kind: OnboardingNotchExtraMock.Kind, title: String, text: String, isOn: Binding<Bool>) -> some View {
        HStack(spacing: 16) {
            OnboardingNotchExtraMock(kind: kind, active: isOn.wrappedValue)
                .frame(width: 190, height: 96)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 5) {
                Text(verbatim: title).font(.system(size: 14, weight: .semibold, design: .rounded))
                Text(verbatim: text)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityLabel(title)
        }
        .padding(14)
        .onboardingOutlined(selected: isOn.wrappedValue)
        .animation(.easeInOut(duration: 0.2), value: isOn.wrappedValue)
    }
}

/// Çentiğin yanındaki hap ve çentikten büyüyen göstergenin döngülü çizimi.
struct OnboardingNotchExtraMock: View {
    enum Kind { case live, hud }

    let kind: Kind
    var active = true
    @State private var phase = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var shown: Bool { reduceMotion ? true : phase }

    var body: some View {
        ZStack(alignment: .top) {
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(LinearGradient(colors: [Color(red: 0.16, green: 0.30, blue: 0.62), Color(red: 0.55, green: 0.22, blue: 0.55)], startPoint: .topLeading, endPoint: .bottomTrailing))
            switch kind {
            case .live: live
            case .hud: hud
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .opacity(active ? 1 : 0.5)
        .saturation(active ? 1 : 0.3)
        .task(id: reduceMotion) {
            guard !reduceMotion else { return }
            while !Task.isCancelled {
                withAnimation(.spring(response: 0.5, dampingFraction: 0.78)) { phase.toggle() }
                try? await Task.sleep(for: .seconds(1.8))
            }
        }
    }

    private var notchShape: some Shape {
        UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: 9, bottomTrailingRadius: 9, topTrailingRadius: 0, style: .continuous)
    }

    private var live: some View {
        HStack(spacing: 0) {
            Capsule().fill(Color.black)
                .overlay(Image(systemName: "music.note").font(.system(size: 9, weight: .bold)).foregroundStyle(.pink).opacity(shown ? 1 : 0))
                .frame(width: shown ? 34 : 8, height: 18)
            notchShape.fill(Color.black).frame(width: 52, height: 18)
            Capsule().fill(Color.black)
                .overlay(
                    HStack(spacing: 2) {
                        ForEach(0..<3, id: \.self) { index in
                            Capsule().fill(Color.green).frame(width: 2.5, height: shown ? CGFloat(5 + (index * 3) % 7) : 3)
                        }
                    }
                    .opacity(shown ? 1 : 0)
                )
                .frame(width: shown ? 34 : 8, height: 18)
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }

    private var hud: some View {
        ZStack(alignment: .top) {
            let shape = UnevenRoundedRectangle(topLeadingRadius: 0, bottomLeadingRadius: shown ? 16 : 9, bottomTrailingRadius: shown ? 16 : 9, topTrailingRadius: 0, style: .continuous)
            shape.fill(Color.black)
                .frame(width: shown ? 150 : 52, height: shown ? 40 : 18)
            HStack(spacing: 8) {
                Image(systemName: "speaker.wave.2.fill").font(.system(size: 10)).foregroundStyle(.white)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25)).frame(width: 82, height: 4)
                    Capsule().fill(.white).frame(width: shown ? 58 : 14, height: 4)
                }
            }
            .padding(.top, 14)
            .opacity(shown ? 1 : 0)
        }
    }
}

// MARK: - Step 4

private struct OnboardingPermissionsStep: View {
    let permissionsProvider: () -> [PermissionItem]
    let onRequestPermissions: () -> Void
    let onOpenCamera: () -> Void
    @State private var items: [PermissionItem] = []

    private static let shown: [PermissionKind] = [.calendar, .reminders, .camera, .screenCapture, .accessibility]

    var body: some View {
        VStack(spacing: 12) {
            OnboardingHeading(title: L10n.tr("İzinler"), subtitle: L10n.tr("Hepsi isteğe bağlı. İzin verdiğin özellikler çalışır; geri kalanı sonra Ayarlar'dan da açabilirsin."))
            VStack(spacing: 0) {
                ForEach(Array(visibleItems.enumerated()), id: \.element.kind) { index, item in
                    if index > 0 { Rectangle().fill(.white.opacity(0.07)).frame(height: 1) }
                    row(item)
                }
            }
            .onboardingOutlined()
            HStack(spacing: 10) {
                Button { onRequestPermissions(); scheduleRefresh() } label: {
                    Label(L10n.tr("İzinleri kontrol et"), systemImage: "lock.shield")
                }
                .accessibilityLabel(L10n.tr("İzinleri kontrol et"))
                Button { onOpenCamera() } label: {
                    Label(L10n.tr("Kamerayı dene"), systemImage: "camera")
                }
                .accessibilityLabel(L10n.tr("Kamerayı dene"))
                Spacer()
            }
            Text(verbatim: L10n.tr("macOS her izni ayrıca sorar; hiçbirini vermeden de devam edebilirsin."))
                .font(.system(size: 11.5, weight: .medium, design: .rounded))
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 32)
        .padding(.top, 20)
        .onAppear { items = permissionsProvider() }
    }

    private var visibleItems: [PermissionItem] {
        Self.shown.compactMap { kind in items.first { $0.kind == kind } }
    }

    private func scheduleRefresh() {
        Task { @MainActor in
            for delay in [1.0, 3.0] {
                try? await Task.sleep(for: .seconds(delay))
                items = permissionsProvider()
            }
        }
    }

    private func row(_ item: PermissionItem) -> some View {
        HStack(spacing: 12) {
            Image(systemName: item.kind.systemImage)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(.secondary)
                .frame(width: 24)
            Text(verbatim: item.kind.title).font(.system(size: 13, weight: .semibold, design: .rounded))
            Spacer()
            Text(verbatim: item.level.label)
                .font(.system(size: 11.5, weight: .semibold, design: .rounded))
                .foregroundStyle(item.level == .allowed ? Color.green : Color.secondary)
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Step 5

private struct OnboardingReadyStep: View {
    let selections: OnboardingSelections

    var body: some View {
        VStack(spacing: 16) {
            Spacer(minLength: 0)
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 52, weight: .semibold))
                .foregroundStyle(Color.accentColor)
                .accessibilityHidden(true)
            VStack(spacing: 6) {
                Text(verbatim: L10n.tr("Hazırsın"))
                    .font(.system(size: 26, weight: .bold, design: .rounded))
                Text(verbatim: L10n.tr("Seçimlerin kaydedildi. Hepsini Ayarlar'dan değiştirebilirsin."))
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.secondary)
            }
            VStack(spacing: 0) {
                summaryRow(L10n.tr("Görünüm"), appearanceSummary)
                Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
                summaryRow(L10n.tr("Canlı aktiviteler"), selections.liveActivitiesEnabled ? L10n.tr("Açık") : L10n.tr("Kapalı"))
                Rectangle().fill(.white.opacity(0.07)).frame(height: 1)
                summaryRow(L10n.tr("Ses/parlaklık göstergesi"), selections.systemHUDEnabled ? L10n.tr("Açık") : L10n.tr("Kapalı"))
            }
            .onboardingOutlined()
            .frame(maxWidth: 420)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 32)
        .frame(maxWidth: .infinity)
    }

    private var appearanceSummary: String {
        selections.usesLiquidGlass
            ? L10n.tr("Liquid Glass") + " · " + selections.material.title
            : L10n.tr("Klasik")
    }

    private func summaryRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(verbatim: title).font(.system(size: 13, weight: .medium, design: .rounded)).foregroundStyle(.secondary)
            Spacer()
            Text(verbatim: value).font(.system(size: 13, weight: .semibold, design: .rounded))
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
    }
}
