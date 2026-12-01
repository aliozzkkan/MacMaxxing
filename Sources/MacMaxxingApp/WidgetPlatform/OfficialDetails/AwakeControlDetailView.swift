import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

struct AwakeControlDetailView: View {
    enum PlanMode: String, CaseIterable {
        case duration
        case endTime
        case indefinite

        var title: String {
            switch self {
            case .duration: return L10n.tr("Süre")
            case .endTime: return L10n.tr("Bitiş saati")
            case .indefinite: return L10n.tr("Süresiz")
            }
        }

        var icon: String {
            switch self {
            case .duration: return "clock"
            case .endTime: return "calendar.badge.clock"
            case .indefinite: return "infinity"
            }
        }
    }

    /// `system.awake` yeteneğinin oturum durumu ve kayıtlı seçenekleri; eylemler yeteneğin
    /// `activate`, `deactivate` ve `configure` yöntemlerine gider.
    let status: AwakeSessionStatus
    let options: AwakeOptions
    let onClose: () -> Void
    let onActivate: (_ minutes: Int?, _ indefinite: Bool) -> Void
    let onDeactivate: () -> Void
    let onConfigure: (AwakeOptions) -> Void
    /// Where the last chosen plan (mode, duration, end time) is kept; nil keeps nothing (previews).
    let planDefaults: UserDefaults?

    @State private var planMode: PlanMode
    @State private var durationMinutes: Int
    @State private var endTime: Date
    @State private var customMinutes = "90"
    @State private var showsCustomDuration = false
    @State private var editableOptions: AwakeOptions

    init(
        status: AwakeSessionStatus,
        options: AwakeOptions,
        onClose: @escaping () -> Void,
        onActivate: @escaping (_ minutes: Int?, _ indefinite: Bool) -> Void,
        onDeactivate: @escaping () -> Void,
        onConfigure: @escaping (AwakeOptions) -> Void,
        planDefaults: UserDefaults? = AppPreferences.shared
    ) {
        self.status = status
        self.options = options
        self.onClose = onClose
        self.onActivate = onActivate
        self.onDeactivate = onDeactivate
        self.onConfigure = onConfigure
        self.planDefaults = planDefaults

        let initial = Self.initialPlan(from: status, saved: planDefaults.flatMap(PlanMemory.load))
        _planMode = State(initialValue: initial.mode)
        _durationMinutes = State(initialValue: initial.minutes)
        _endTime = State(initialValue: initial.endTime)
        _editableOptions = State(initialValue: options)
    }

    private var isActive: Bool { status.isActive }
    private let accent = Color.green

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.horizontal, 22)
                .padding(.top, 12)
                .padding(.bottom, 10)

            heroCommandBar
                .padding(.horizontal, 18)

            HStack(alignment: .top, spacing: 20) {
                sessionPlan
                    .frame(maxWidth: .infinity)

                protectionSettings
                    .frame(maxWidth: .infinity)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)

            safetyNote
                .padding(.horizontal, 18)
                .padding(.top, 10)
                .padding(.bottom, 10)
        }
        .onChange(of: options) { _, value in
            editableOptions = value
        }
        .background(
            RoundedRectangle(cornerRadius: 28, style: .continuous)
                .fill(DetailInsetFill(0.48))
                .allowsHitTesting(false)
        )
    }

    private var header: some View {
        WidgetDetailHeader(
            icon: "cup.and.saucer.fill",
            title: L10n.tr("Uyanık Tut"),
            subtitle: L10n.tr("Mac'in uykuya geçmesini geçici olarak engeller"),
            statusTitle: isActive ? L10n.tr("Etkin") : L10n.tr("Kapalı"),
            statusIcon: isActive ? "bolt.fill" : "moon.zzz",
            tint: accent,
            onClose: onClose
        )
    }

    private var heroCommandBar: some View {
        HStack(spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(isActive ? L10n.tr("Uyanık") : L10n.tr("Kapalı"))
                    .detailFont(size: 24, weight: .bold)
                    .foregroundStyle(WidgetInk.fg(0.96))
                Text(isActive ? L10n.tr("Mac uykuya geçmeyecek") : L10n.tr("Mac normal şekilde uyuyabilir"))
                    .detailFont(size: 11, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.48))
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: performPrimaryAction) {
                Label(isActive ? L10n.tr("Oturumu bitir") : L10n.tr("Başlat"), systemImage: isActive ? "stop.fill" : "play.fill")
                    .detailFont(size: 15, weight: .bold)
                    .frame(width: 142, height: 44)
                    .background(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(isActive ? Color.orange.opacity(0.18) : accent.opacity(0.72))
                    )
                    .overlay {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(isActive ? Color.orange.opacity(0.32) : accent.opacity(0.85), lineWidth: 0.8)
                    }
            }
            .buttonStyle(.plain)
            .appInteractiveHover(scale: 1.018, cornerRadius: 12)
            .foregroundStyle(isActive ? AnyShapeStyle(Color.orange.opacity(0.95)) : AnyShapeStyle(WidgetInk.fg(1)))

            Divider()
                .frame(height: 44)
                .overlay(WidgetInk.fg(0.10))

            HStack(spacing: 9) {
                Image(systemName: "clock")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(accent.opacity(0.92))
                VStack(alignment: .leading, spacing: 1) {
                    Text(isActive ? L10n.tr("Kalan") : L10n.tr("Plan"))
                        .detailFont(size: 10, weight: .semibold)
                        .foregroundStyle(WidgetInk.fg(0.45))
                    Text(planSummary)
                        .detailFont(size: 17, weight: .bold)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                        .foregroundStyle(WidgetInk.fg(0.94))
                }
            }
            .frame(width: 100, alignment: .leading)
        }
        .padding(.horizontal, 16)
        .frame(height: 68)
        .background(detailSurface(cornerRadius: 15, accentIntensity: 0.06))
    }

    private var sessionPlan: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: L10n.tr("Oturum planı"))
                .detailFont(size: 13, weight: .bold)
                .foregroundStyle(WidgetInk.fg(0.86))

            HStack(spacing: 0) {
                ForEach(PlanMode.allCases, id: \.self) { mode in
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            planMode = mode
                            showsCustomDuration = false
                        }
                    } label: {
                        Label(mode.title, systemImage: mode.icon)
                            .detailFont(size: 10, weight: .bold)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity)
                            .frame(height: 33)
                            .foregroundStyle(planMode == mode ? AnyShapeStyle(accent) : AnyShapeStyle(WidgetInk.fg(0.56)))
                            .background {
                                if planMode == mode {
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(accent.opacity(0.15))
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                .stroke(accent.opacity(0.42), lineWidth: 0.8)
                                        }
                                        .padding(3)
                                }
                            }
                    }
                    .buttonStyle(.plain)
                    .appInteractiveHover(scale: 1.01, cornerRadius: 10)
                }
            }
            .background(detailSurface(cornerRadius: 12, accentIntensity: 0.02))

            planEditor
                .frame(height: 50)

            if planMode == .duration {
                durationPresets
            } else {
                modeHint
            }

            HStack(spacing: 7) {
                Image(systemName: "clock")
                    .foregroundStyle(accent.opacity(0.84))
                Text(previewPrefix)
                    .foregroundStyle(WidgetInk.fg(0.52))
                Text(previewValue)
                    .foregroundStyle(accent.opacity(0.95))
                Spacer(minLength: 0)
            }
            .detailFont(size: 10, weight: .semibold)
            .padding(.horizontal, 12)
            .frame(height: 34)
            .background(detailSurface(cornerRadius: 12, accentIntensity: 0.025))
        }
        .onChange(of: planMode) { _, _ in savePlan() }
        .onChange(of: durationMinutes) { _, _ in savePlan() }
        .onChange(of: endTime) { _, _ in savePlan() }
    }

    @ViewBuilder
    private var planEditor: some View {
        switch planMode {
        case .duration:
            if showsCustomDuration {
                HStack(spacing: 9) {
                    TextField(L10n.tr("Dakika"), text: $customMinutes)
                        .textFieldStyle(.plain)
                        .detailFont(size: 23, weight: .bold)
                        .monospacedDigit()
                        .multilineTextAlignment(.trailing)
                        .frame(width: 92)
                        .onChange(of: customMinutes) { _, newValue in
                            customMinutes = String(newValue.filter(\.isNumber).prefix(4))
                        }
                    Text(verbatim: L10n.tr("dk"))
                        .detailFont(size: 12, weight: .bold)
                        .foregroundStyle(WidgetInk.fg(0.45))
                    Button(L10n.tr("Uygula")) {
                        if let minutes = Int(customMinutes), minutes > 0 {
                            durationMinutes = min(minutes, SystemAwakeCapability.maximumMinutes)
                            showsCustomDuration = false
                        }
                    }
                    .buttonStyle(.plain)
                    .detailFont(size: 10, weight: .bold)
                    .foregroundStyle(accent)
                    Spacer()
                }
            } else {
                HStack(spacing: 12) {
                    stepButton(systemImage: "minus", delta: -15)
                    Spacer(minLength: 0)
                    durationReadout
                    Spacer(minLength: 0)
                    stepButton(systemImage: "plus", delta: 15)
                }
            }
        case .endTime:
            HStack {
                Spacer()
                DatePicker(L10n.tr("Bitiş saati"), selection: $endTime, displayedComponents: [.hourAndMinute])
                    .datePickerStyle(.field)
                    .labelsHidden()
                    .detailFont(size: 18, weight: .bold)
                Spacer()
            }
        case .indefinite:
            HStack(spacing: 10) {
                Spacer()
                Image(systemName: "infinity")
                    .font(.system(size: 28, weight: .bold))
                    .foregroundStyle(accent)
                Text(verbatim: L10n.tr("Siz kapatana kadar"))
                    .detailFont(size: 15, weight: .bold)
                    .foregroundStyle(WidgetInk.fg(0.9))
                Spacer()
            }
        }
    }

    private var durationReadout: some View {
        let hours = durationMinutes / 60
        let minutes = durationMinutes % 60
        return HStack(alignment: .lastTextBaseline, spacing: 5) {
            Text(String(format: "%02d", hours))
                .detailFont(size: 30, weight: .bold)
                .monospacedDigit()
            Text(verbatim: L10n.tr("sa"))
                .detailFont(size: 11, weight: .bold)
                .foregroundStyle(WidgetInk.fg(0.45))
            Text(String(format: "%02d", minutes))
                .detailFont(size: 30, weight: .bold)
                .monospacedDigit()
            Text(verbatim: L10n.tr("dk"))
                .detailFont(size: 11, weight: .bold)
                .foregroundStyle(WidgetInk.fg(0.45))
        }
        .foregroundStyle(WidgetInk.fg(0.96))
    }

    private func stepButton(systemImage: String, delta: Int) -> some View {
        Button {
            durationMinutes = min(max(15, durationMinutes + delta), SystemAwakeCapability.maximumMinutes)
        } label: {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .bold))
                .frame(width: 38, height: 38)
                .background(detailSurface(cornerRadius: 12, accentIntensity: 0.025))
        }
        .buttonStyle(.plain)
        .appInteractiveHover(cornerRadius: 12)
        .foregroundStyle(WidgetInk.fg(0.86))
    }

    private var durationPresets: some View {
        HStack(spacing: 7) {
            presetButton(title: L10n.tr("15 dk"), minutes: 15)
            presetButton(title: L10n.tr("30 dk"), minutes: 30)
            presetButton(title: L10n.tr("1 saat"), minutes: 60)
            Button {
                customMinutes = String(durationMinutes)
                showsCustomDuration.toggle()
            } label: {
                Label(L10n.tr("Özel"), systemImage: "slider.horizontal.3")
                    .detailFont(size: 10, weight: .bold)
                    .frame(maxWidth: .infinity)
                    .frame(height: 30)
                    .background(detailSurface(cornerRadius: 10, accentIntensity: 0.02))
            }
            .buttonStyle(.plain)
            .appInteractiveHover(cornerRadius: 10)
            .foregroundStyle(WidgetInk.fg(0.7))
        }
    }

    private func presetButton(title: String, minutes: Int) -> some View {
        let selected = durationMinutes == minutes && !showsCustomDuration
        return Button {
            durationMinutes = minutes
            showsCustomDuration = false
        } label: {
            Text(title)
                .detailFont(size: 10, weight: .bold)
                .frame(maxWidth: .infinity)
                .frame(height: 30)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(selected ? AnyShapeStyle(accent.opacity(0.20)) : AnyShapeStyle(WidgetInk.fg(0.045)))
                )
                .overlay {
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .stroke(selected ? AnyShapeStyle(accent.opacity(0.52)) : AnyShapeStyle(WidgetInk.fg(0.06)), lineWidth: 0.8)
                }
        }
        .buttonStyle(.plain)
        .appInteractiveHover(cornerRadius: 10)
        .foregroundStyle(selected ? AnyShapeStyle(WidgetInk.fg(1)) : AnyShapeStyle(WidgetInk.fg(0.6)))
    }

    private var modeHint: some View {
        Text(planMode == .endTime ? L10n.tr("Saat seçerek oturumu kesin bir zamanda bitirin.") : L10n.tr("Süre sınırı olmadan uyanık tutun."))
            .detailFont(size: 10, weight: .semibold)
            .foregroundStyle(WidgetInk.fg(0.42))
            .frame(maxWidth: .infinity, minHeight: 30, alignment: .leading)
    }

    private var protectionSettings: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(verbatim: L10n.tr("Koruma ayarları"))
                .detailFont(size: 13, weight: .bold)
                .foregroundStyle(WidgetInk.fg(0.86))

            VStack(spacing: 0) {
                preferenceToggleRow(
                    icon: "display",
                    title: L10n.tr("Ekran uyuyabilsin"),
                    subtitle: L10n.tr("Ekran kapanabilir, sistem uyanık kalır"),
                    option: \.allowsDisplaySleep
                )
                rowDivider
                preferenceToggleRow(
                    icon: "laptopcomputer",
                    title: L10n.tr("Kapak kapalı devam"),
                    subtitle: L10n.tr("Kapak kapalıyken uyanık tut"),
                    option: \.lidClosed
                )
                rowDivider
                lowBatteryRow
                rowDivider
                preferenceToggleRow(
                    icon: "bell",
                    title: L10n.tr("Bildirimler"),
                    subtitle: L10n.tr("Başlangıç ve bitişte bildir"),
                    option: \.notifications
                )
            }
            .background(detailSurface(cornerRadius: 15, accentIntensity: 0.025))
        }
    }

    private func preferenceToggleRow(
        icon: String,
        title: String,
        subtitle: String,
        option: WritableKeyPath<AwakeOptions, Bool>
    ) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accent.opacity(0.88))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .detailFont(size: 11, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.9))
                Text(subtitle)
                    .detailFont(size: 8.5, weight: .medium)
                    .foregroundStyle(WidgetInk.fg(0.46))
                    .lineLimit(1)
                    .minimumScaleFactor(0.74)
            }
            Spacer(minLength: 5)
            Toggle("", isOn: booleanBinding(option))
                .labelsHidden()
                .toggleStyle(.switch)
                .controlSize(.mini)
                .tint(accent)
        }
        .padding(.horizontal, 13)
        .frame(height: 43)
    }

    private var lowBatteryRow: some View {
        HStack(spacing: 10) {
            Image(systemName: "battery.25percent")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(accent.opacity(0.88))
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: L10n.tr("Düşük pil koruması"))
                    .detailFont(size: 11, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.9))
                Text(verbatim: L10n.tr("Eşikte oturumu durdurur"))
                    .detailFont(size: 8.5, weight: .medium)
                    .foregroundStyle(WidgetInk.fg(0.46))
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 5)
            Menu {
                Button(L10n.tr("Kapalı")) { setLowBatteryProtection(enabled: false) }
                Divider()
                ForEach([10, 15, 20, 25, 30, 40, 50], id: \.self) { threshold in
                    Button(L10n.tr("%\(threshold)")) {
                        setLowBatteryProtection(enabled: true, threshold: threshold)
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(lowBatteryMenuTitle)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                }
                .detailFont(size: 10, weight: .bold)
                .foregroundStyle(WidgetInk.fg(0.62))
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 66)
        }
        .padding(.horizontal, 13)
        .frame(height: 43)
    }

    private var rowDivider: some View {
        Divider()
            .overlay(WidgetInk.fg(0.075))
            .padding(.leading, 45)
    }

    private var safetyNote: some View {
        HStack(spacing: 10) {
            Image(systemName: "checkmark.shield.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(WidgetInk.fg(0.92))
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.indigo.opacity(0.38)))

            Text(verbatim: L10n.tr("Uyanık Tut, Mac’in uykuya geçmesini engeller. Güç bağlıyken güvenle kullanın.\nDüşük pil koruması etkin olduğunda otomatik olarak durur."))
                .detailFont(size: 9.5, weight: .semibold)
                .foregroundStyle(WidgetInk.fg(0.52))
                .fixedSize(horizontal: false, vertical: true)
            Spacer()
        }
        .padding(.horizontal, 12)
        .frame(height: 44)
        .background(detailSurface(cornerRadius: 14, accentIntensity: 0.02))
    }

    private var planSummary: String {
        if isActive {
            return remainingText
        }
        switch planMode {
        case .duration: return durationTitle
        case .endTime: return Self.timeText(endTime)
        case .indefinite: return L10n.tr("Süresiz")
        }
    }

    private var durationTitle: String {
        if durationMinutes % 60 == 0 {
            return L10n.tr("\(count: durationMinutes / 60) saat")
        }
        if durationMinutes > 60 {
            return L10n.tr("\(count: durationMinutes / 60) sa \(count: durationMinutes % 60) dk")
        }
        return L10n.tr("\(count: durationMinutes) dk")
    }

    private var previewPrefix: String {
        if isActive { return status.endsAt == nil ? L10n.tr("Oturum") : L10n.tr("Bitiş saati") }
        return L10n.tr("Şimdi başlarsa")
    }

    private var previewValue: String {
        if isActive {
            if let end = status.endsAt { return Self.timeText(end) }
            return L10n.tr("siz kapatana kadar sürer")
        }
        switch planMode {
        case .duration:
            return L10n.tr("\(Self.timeText(Date().addingTimeInterval(TimeInterval(durationMinutes * 60))))'de sona erer")
        case .endTime:
            return L10n.tr("\(Self.timeText(resolvedEndTime))'de sona erer")
        case .indefinite:
            return L10n.tr("siz kapatana kadar sürer")
        }
    }

    private var resolvedEndTime: Date {
        if endTime > Date() { return endTime }
        return Calendar.current.date(byAdding: .day, value: 1, to: endTime) ?? endTime
    }

    private var lowBatteryMenuTitle: String {
        guard editableOptions.lowBatteryProtection else {
            return L10n.tr("Kapalı")
        }
        return L10n.tr("%\(editableOptions.lowBatteryThreshold)")
    }

    private func performPrimaryAction() {
        if isActive {
            onDeactivate()
            return
        }
        switch planMode {
        case .duration:
            onActivate(durationMinutes, false)
        case .endTime:
            let seconds = resolvedEndTime.timeIntervalSinceNow
            let minutes = min(max(Int((seconds / 60).rounded(.up)), 1), SystemAwakeCapability.maximumMinutes)
            onActivate(minutes, false)
        case .indefinite:
            onActivate(nil, true)
        }
    }

    /// Etkin oturumun kalan süresi: sayaç `mm:ss`, bir saati aşınca `s:mm:ss`; süresiz oturum "Süresiz".
    private var remainingText: String {
        guard let seconds = status.remainingSeconds else { return L10n.tr("Süresiz") }
        return Self.remainingClock(seconds)
    }

    static func remainingClock(_ seconds: Int) -> String {
        let clamped = max(1, seconds)
        let hours = clamped / 3_600
        let minutes = (clamped % 3_600) / 60
        let remainder = clamped % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, remainder)
            : String(format: "%02d:%02d", minutes, remainder)
    }

    private func booleanBinding(_ option: WritableKeyPath<AwakeOptions, Bool>) -> Binding<Bool> {
        Binding(
            get: { editableOptions[keyPath: option] },
            set: { value in
                editableOptions[keyPath: option] = value
                onConfigure(editableOptions)
            }
        )
    }

    private func setLowBatteryProtection(enabled: Bool, threshold: Int? = nil) {
        editableOptions.lowBatteryProtection = enabled
        if let threshold {
            editableOptions.lowBatteryThreshold = AwakeOptions.clampedThreshold(threshold)
        }
        onConfigure(editableOptions)
    }

    private func detailSurface(cornerRadius: CGFloat, accentIntensity: Double) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(DetailInsetFill(0.22))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(WidgetInk.fg(0.035))
            }
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(accent.opacity(accentIntensity), lineWidth: 0.8)
            }
    }

    static func initialPlan(
        from status: AwakeSessionStatus,
        saved: PlanMemory? = nil,
        now: Date = Date()
    ) -> (mode: PlanMode, minutes: Int, endTime: Date) {
        let fallbackEnd = saved?.endTime(after: now) ?? now.addingTimeInterval(60 * 60)
        guard status.isActive else {
            return (saved?.mode ?? .duration, saved?.minutes ?? 15, fallbackEnd)
        }
        if let remaining = status.remainingSeconds {
            let minutes = min(max(Int((Double(remaining) / 60).rounded(.up)), 1), SystemAwakeCapability.maximumMinutes)
            return (.duration, minutes, status.endsAt ?? fallbackEnd)
        }
        return (.indefinite, 60, fallbackEnd)
    }

    private func savePlan() {
        guard let planDefaults else { return }
        PlanMemory(mode: planMode, minutes: durationMinutes, endTime: endTime).save(to: planDefaults)
    }

    /// The plan the user last chose, kept until they change it (app restarts included).
    struct PlanMemory: Equatable {
        static let modeKey = "awakeControl.plan.mode"
        static let minutesKey = "awakeControl.plan.minutes"
        static let endMinuteKey = "awakeControl.plan.endMinuteOfDay"

        var mode: PlanMode
        var minutes: Int
        /// Minutes after midnight of the chosen end time; nil when never chosen.
        var endMinuteOfDay: Int?

        init(mode: PlanMode, minutes: Int, endMinuteOfDay: Int?) {
            self.mode = mode
            self.minutes = min(max(minutes, 1), SystemAwakeCapability.maximumMinutes)
            self.endMinuteOfDay = endMinuteOfDay.map { min(max($0, 0), 24 * 60 - 1) }
        }

        init(mode: PlanMode, minutes: Int, endTime: Date) {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: endTime)
            self.init(mode: mode, minutes: minutes, endMinuteOfDay: (parts.hour ?? 0) * 60 + (parts.minute ?? 0))
        }

        static func load(from defaults: UserDefaults) -> PlanMemory? {
            guard let raw = defaults.string(forKey: modeKey), let mode = PlanMode(rawValue: raw) else { return nil }
            let minutes = defaults.object(forKey: minutesKey) as? Int ?? 15
            let endMinute = defaults.object(forKey: endMinuteKey) as? Int
            return PlanMemory(mode: mode, minutes: minutes, endMinuteOfDay: endMinute)
        }

        func save(to defaults: UserDefaults) {
            defaults.set(mode.rawValue, forKey: Self.modeKey)
            defaults.set(minutes, forKey: Self.minutesKey)
            if let endMinuteOfDay {
                defaults.set(endMinuteOfDay, forKey: Self.endMinuteKey)
            }
        }

        /// The saved clock time on the day of `now` (the plan rolls a past time to tomorrow itself).
        func endTime(after now: Date) -> Date? {
            guard let endMinuteOfDay else { return nil }
            return Calendar.current.date(
                bySettingHour: endMinuteOfDay / 60, minute: endMinuteOfDay % 60, second: 0, of: now)
        }
    }

    private static func timeText(_ date: Date) -> String {
        let components = Calendar.current.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", components.hour ?? 0, components.minute ?? 0)
    }

    private static func timeTextDate(_ text: String) -> Date? {
        let parts = text.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: Date())
    }
}
