import AppKit
import Combine
import MacMaxxingCore
import SwiftUI

extension SettingsPanelView {
    var dynamicIslandSection: some View {
        VStack(spacing: 14) {
            settingsCard(title: L10n.tr("Üst kapsül"), systemImage: "capsule") {
                settingRow(title: L10n.tr("Üst kapsülü göster"), subtitle: L10n.tr("Menü çubuğu altındaki mini island görünümü")) {
                    Toggle("", isOn: $showsTopBarHandle)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .appInteractiveHover(scale: 1.012)
                }

                settingRow(title: L10n.tr("Kapsül konumu"), subtitle: L10n.tr("X: sola/sağa, Y: yukarı/aşağı hareket ettirir")) {
                    VStack(alignment: .trailing, spacing: 8) {
                        topCapsuleOffsetControl(label: L10n.tr("X"), value: $topCapsuleOffsetX)
                        topCapsuleOffsetControl(label: L10n.tr("Y"), value: $topCapsuleOffsetY)

                        Button(L10n.tr("Ortala")) {
                            topCapsuleOffsetX = AppSettings.defaultTopCapsuleOffsetX
                            topCapsuleOffsetY = AppSettings.defaultTopCapsuleOffsetY
                        }
                        .buttonStyle(.borderless)
                        .font(.system(size: 11, weight: .semibold, design: .rounded))
                        .disabled(
                            topCapsuleOffsetX == AppSettings.defaultTopCapsuleOffsetX
                                && topCapsuleOffsetY == AppSettings.defaultTopCapsuleOffsetY
                        )
                    }
                }

                settingRow(title: L10n.tr("Kapsül boyutu"), subtitle: L10n.tr("Üst kapsülü orantılı olarak büyütür veya küçültür")) {
                    topCapsuleSizeControl
                }

                settingRow(title: L10n.tr("Kapsül genişliği"), subtitle: L10n.tr("Yüksekliği değiştirmeden sağa ve sola piksel bazında genişletir")) {
                    topCapsuleWidthControl
                }

                settingRow(
                    title: L10n.tr("Medya oynatıcıyı hep göster"),
                    subtitle: L10n.tr("Dashboard kapalıyken de üst çubukta kompakt oynatıcı görünür")
                ) {
                    Toggle("", isOn: $keepsMediaPlayerVisible)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .appInteractiveHover(scale: 1.012)
                }

                settingRow(
                    title: L10n.tr("Medya oynatıcı opaklığı"),
                    subtitle: L10n.tr("%100 tam siyah; kamera çentiğiyle aynı koyulukta görünür")
                ) {
                    opacitySlider(value: $mediaPlayerOpacity, range: AppSettings.mediaPlayerOpacityRange)
                }

                settingRow(title: L10n.tr("Kapsül bilgisi"), subtitle: L10n.tr("Mini island içinde hangi veri görünsün")) {
                    Picker(L10n.tr("Kapsül bilgisi"), selection: $capsuleMetric) {
                        ForEach(CapsuleMetric.allCases, id: \.self) { metric in
                            Text(title(for: metric)).tag(metric)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                    .appInteractiveHover(scale: 1.012)
                }
            }

            settingsCard(title: L10n.tr("Kaydırma hareketleri"), systemImage: "hand.draw") {
                settingRow(title: L10n.tr("Aşağı kaydırarak aç"), subtitle: L10n.tr("Çentik üzerinde iki parmakla aşağı kaydır; yukarı kaydırmak adayı kapatır")) {
                    Toggle("", isOn: $gestureOpensOnScroll).labelsHidden().toggleStyle(.switch)
                }
                settingRow(title: L10n.tr("Kaydırarak sekme değiştir"), subtitle: L10n.tr("Açık adada iki parmakla yana kaydırarak sekmeler arasında geç")) {
                    Toggle("", isOn: $gestureSwitchesTabs).labelsHidden().toggleStyle(.switch)
                }
                settingRow(title: L10n.tr("Çentikte kaydırarak şarkı değiştir"), subtitle: L10n.tr("Kapalı çentik üzerinde iki parmakla yana kaydırarak sonraki veya önceki şarkıya geç")) {
                    Toggle("", isOn: $gestureSkipsTracks).labelsHidden().toggleStyle(.switch)
                }
            }

            IslandScreenSettingsCards(textColor: primaryTextColor)

            settingsCard(title: L10n.tr("Görünüm"), systemImage: "paintpalette") {
                settingRow(
                    title: L10n.tr("Koyu dashboard katmanı"),
                    subtitle: L10n.tr("Siyah renk seçiliyken tam siyah; diğer renkleri koyulaştırır")
                ) {
                    Toggle(L10n.tr("Koyu dashboard katmanı"), isOn: $dashboardUsesDarkOverlay)
                        .labelsHidden()
                        .toggleStyle(.switch)
                }

                notchConnectorStylePicker

                settingRow(
                    title: L10n.tr("Çentik bağlantısı genişliği"),
                    subtitle: L10n.tr("Çentiği panele bağlayan üst bölümü daraltır veya genişletir")
                ) {
                    notchConnectorWidthControl
                }

            }

            settingsCard(title: L10n.tr("Davranış"), systemImage: "cursorarrow.motionlines") {
                settingRow(
                    title: L10n.tr("Açılış animasyonu"),
                    subtitle: liquidGlass.morphTransitionActive
                        ? L10n.tr("Liquid Glass açılışı kullanılıyor")
                        : dashboardOpeningAnimation.summary
                ) {
                    Picker(L10n.tr("Açılış animasyonu"), selection: $dashboardOpeningAnimation) {
                        ForEach(DashboardOpeningAnimation.allCases, id: \.self) { animation in
                            Text(animation.title).tag(animation)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 190)
                    .disabled(liquidGlass.morphTransitionActive)
                    .appInteractiveHover(scale: 1.008)
                }

                settingRow(title: L10n.tr("Tarayıcı medya kontrolleri"), subtitle: L10n.tr("YouTube ve tarayıcı oynatıcıları için medya komutları")) {
                    Toggle("", isOn: $browserMediaControlsEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .appInteractiveHover(scale: 1.012)
                }

                settingRow(title: L10n.tr("Çentiği gizle"), subtitle: L10n.tr("Duvar kâğıdının üstüne siyah bant ekler; hareketli duvar kâğıtları açıkken durağan kalır, kapatınca orijinali geri gelir")) {
                    Toggle("", isOn: $notchHiderEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .appInteractiveHover(scale: 1.012)
                }

                settingRow(title: L10n.tr("Açılma gecikmesi"), subtitle: L10n.tr("İşaretçiyle açılma ve kapanma için bekleme süresi")) {
                    Picker(L10n.tr("Açılma gecikmesi"), selection: $hoverOpenDelayMilliseconds) {
                        ForEach(AppSettings.allowedHoverOpenDelays, id: \.self) { delay in
                            Text("\(delay) ms").tag(delay)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
                settingRow(title: L10n.tr("Kapanma gecikmesi"), subtitle: L10n.tr("İşaretçiyle açılma ve kapanma için bekleme süresi")) {
                    Picker(L10n.tr("Kapanma gecikmesi"), selection: $hoverCloseDelayMilliseconds) {
                        ForEach(AppSettings.allowedHoverCloseDelays, id: \.self) { delay in
                            Text("\(delay) ms").tag(delay)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 180)
                }
                settingRow(title: L10n.tr("Dışarı tıklayınca kapat"), subtitle: L10n.tr("Panelin dışında bir yere tıklayınca ada ve menü çubuğu paneli kapanır")) {
                    Toggle("", isOn: $closesOnOutsideClick)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .appInteractiveHover(scale: 1.012)
                }
            }
        }
    }

    func topCapsuleOffsetControl(label: String, value: Binding<Int>) -> some View {
        HStack(spacing: 8) {
            Text(label)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .foregroundStyle(secondaryTextColor)
                .frame(width: 12)

            Button {
                value.wrappedValue = max(value.wrappedValue - 1, AppSettings.topCapsuleOffsetRange.lowerBound)
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(value.wrappedValue == AppSettings.topCapsuleOffsetRange.lowerBound)
            .accessibilityLabel(L10n.tr("Kapsül \(label) konumunu 1 piksel azalt"))

            Slider(
                value: Binding(
                    get: { Double(value.wrappedValue) },
                    set: { value.wrappedValue = Int($0.rounded()) }
                ),
                in: Double(AppSettings.topCapsuleOffsetRange.lowerBound)...Double(AppSettings.topCapsuleOffsetRange.upperBound)
            )
            .frame(width: 130)
            .appInteractiveHover(scale: 1.006)

            Button {
                value.wrappedValue = min(value.wrappedValue + 1, AppSettings.topCapsuleOffsetRange.upperBound)
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(value.wrappedValue == AppSettings.topCapsuleOffsetRange.upperBound)
            .accessibilityLabel(L10n.tr("Kapsül \(label) konumunu 1 piksel artır"))

            Text(verbatim: L10n.tr("\(value.wrappedValue) px"))
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .monospacedDigit()
                .foregroundStyle(secondaryTextColor)
                .frame(width: 52, alignment: .trailing)
        }
    }

    /// Canlı aktiviteler, sistem göstergesi ve karşılama turu.
    @ViewBuilder
    var notchExtrasSettings: some View {
        settingRow(
            title: L10n.tr("Canlı aktiviteler"),
            subtitle: L10n.tr("Panel kapalıyken çalan medya, şarj, cihazlar, toplantılar, AI limitleri ve zamanlayıcılar çentiğin yanında görünür.")
        ) {
            Toggle(L10n.tr("Canlı aktiviteler"), isOn: notchExtrasLiveBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .appInteractiveHover(scale: 1.012)
        }

        if notchExtras.liveActivitiesEnabled {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(LiveActivityKind.allCases.filter { $0 != .ambient }, id: \.self) { kind in
                    Toggle(kind.title, isOn: notchExtrasKindBinding(kind))
                        .toggleStyle(.switch)
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(primaryTextColor)
                        .appInteractiveHover(scale: 1.006)
                }
                LiveActivitySideBySideToggle(textColor: primaryTextColor)
                if notchExtras.enabledLiveActivities.contains(.agents) {
                    AgentProviderToggles(textColor: primaryTextColor)
                }
            }
            .padding(.leading, 18)
            .frame(maxWidth: .infinity, alignment: .leading)
        }

        settingRow(
            title: L10n.tr("Ses ve parlaklık göstergesi"),
            subtitle: L10n.tr("Ses ve parlaklık değişince çentikten büyüyen bir gösterge çıkar. Sistem göstergesini gizlemek için Erişilebilirlik izni gerekir; izin yoksa iki gösterge birlikte görünür.")
        ) {
            Toggle(L10n.tr("Ses ve parlaklık göstergesi"), isOn: notchExtrasHUDBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .appInteractiveHover(scale: 1.012)
        }

        SystemHUDOptionsSettings(textColor: primaryTextColor, hudEnabled: notchExtras.systemHUDEnabled)

        if notchExtras.systemHUDEnabled {
            HStack {
                Spacer()
                Button(L10n.tr("Erişilebilirlik iznini aç")) {
                    PermissionCenter.openAccessibilitySettings()
                }
                .buttonStyle(.bordered)
                .appInteractiveHover()
            }
            .padding(.top, 6)
        }

        settingRow(
            title: L10n.tr("Yüzen oynatıcı"),
            subtitle: L10n.tr("Masaüstünde sürükleyebileceğin, her zaman üstte duran cam bir oynatıcı. Mini, Oynatıcı ve Geniş boyutları vardır; hiçbir şey çalmıyorsa gizlenir.")
        ) {
            Toggle(L10n.tr("Yüzen oynatıcı"), isOn: notchExtrasFloatingPlayerBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .appInteractiveHover(scale: 1.012)
        }

        settingRow(
            title: L10n.tr("Dalga formu müziğe tepki versin"),
            subtitle: L10n.tr("Çentikteki dalga formu çalan müziğin gerçek ses düzeyini izler. Sistem ses kaydı izni gerekir; ses yalnızca bu Mac'te analiz edilir, hiçbir zaman kaydedilmez veya saklanmaz.")
        ) {
            VStack(alignment: .trailing, spacing: 4) {
                Toggle(L10n.tr("Dalga formu müziğe tepki versin"), isOn: notchExtrasAudioReactiveBinding)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .appInteractiveHover(scale: 1.012)
                if notchExtras.audioReactiveWaveform, !audioLevelStatus.summary.isEmpty {
                    Text(audioLevelStatus.summary)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.trailing)
                        .frame(maxWidth: 260, alignment: .trailing)
                }
            }
        }

        if let onShowOnboarding {
            settingRow(
                title: L10n.tr("Karşılama turu"),
                subtitle: L10n.tr("İlk açılıştaki tanıtım ve izin adımlarını yeniden gösterir")
            ) {
                Button(L10n.tr("Karşılama turunu göster"), action: onShowOnboarding)
                    .buttonStyle(.bordered)
                    .appInteractiveHover()
            }
        }
    }

    var notchExtrasLiveBinding: Binding<Bool> {
        Binding(
            get: { notchExtras.liveActivitiesEnabled },
            set: {
                notchExtras = notchExtras.updating(liveActivitiesEnabled: $0)
            }
        )
    }

    var notchExtrasHUDBinding: Binding<Bool> {
        Binding(
            get: { notchExtras.systemHUDEnabled },
            set: {
                notchExtras = notchExtras.updating(systemHUDEnabled: $0)
            }
        )
    }

    var notchExtrasFloatingPlayerBinding: Binding<Bool> {
        Binding(
            get: { notchExtras.floatingPlayerEnabled },
            set: { notchExtras = notchExtras.updating(floatingPlayerEnabled: $0) }
        )
    }

    var notchExtrasAudioReactiveBinding: Binding<Bool> {
        Binding(
            get: { notchExtras.audioReactiveWaveform },
            set: { notchExtras = notchExtras.updating(audioReactiveWaveform: $0) }
        )
    }

    var notchExtrasLockScreenPlayerBinding: Binding<Bool> {
        Binding(
            get: { notchExtras.lockScreenPlayerEnabled },
            set: { notchExtras = notchExtras.updating(lockScreenPlayerEnabled: $0) }
        )
    }

    // MARK: Kilit ekranı

    /// Kilit ekranı oynatıcısı ve altındaki widget çipleri; Görünüm sayfasında kendi kartında.
    @ViewBuilder
    var lockScreenSettings: some View {
        settingRow(
            title: L10n.tr("Kilit ekranı oynatıcısı"),
            subtitle: L10n.tr("Bir şey çalarken kilit ekranında cam oynatıcı gösterir. Özel bir sistem API'si kullanır; macOS güncellemelerinden sonra çalışmayabilir.")
        ) {
            Toggle(L10n.tr("Kilit ekranı oynatıcısı"), isOn: notchExtrasLockScreenPlayerBinding)
                .labelsHidden()
                .toggleStyle(.switch)
                .appInteractiveHover(scale: 1.012)
        }

        lockScreenWidgetSettings
    }

    // MARK: Kilit ekranı widgetları

    var lockScreenWidgetSettings: some View {
        let enabled = notchExtras.lockScreenWidgets
        let ordered = LockScreenWidgetKind.orderedForSettings(enabled: enabled)
        let isAvailable = notchExtras.lockScreenPlayerEnabled
        return VStack(spacing: 0) {
            settingRow(
                title: L10n.tr("Kilit ekranı widgetları"),
                subtitle: L10n.tr("Kilit ekranında cam çipler olarak görünür; açık türler sırayla dizilir (en çok 6). Yukarıdaki kilit ekranı oynatıcısı açık olmalıdır.")
            ) {
                EmptyView()
            }
            ForEach(ordered, id: \.self) { kind in
                let position = enabled.firstIndex(of: kind)
                settingRow(title: kind.title, subtitle: kind.summary) {
                    HStack(spacing: 8) {
                        if let position {
                            lockScreenWidgetMoveButton(
                                symbol: "chevron.up", label: L10n.tr("Yukarı taşı"), isEnabled: position > 0
                            ) { moveLockScreenWidget(kind, by: -1) }
                            lockScreenWidgetMoveButton(
                                symbol: "chevron.down", label: L10n.tr("Aşağı taşı"), isEnabled: position < enabled.count - 1
                            ) { moveLockScreenWidget(kind, by: 1) }
                        }
                        Toggle(kind.title, isOn: lockScreenWidgetBinding(kind))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .appInteractiveHover(scale: 1.012)
                    }
                }
            }
        }
        .disabled(!isAvailable)
        .opacity(isAvailable ? 1 : 0.5)
    }

    func lockScreenWidgetMoveButton(
        symbol: String, label: String, isEnabled: Bool, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .frame(width: 22, height: 22)
        }
        .buttonStyle(.plain)
        .foregroundStyle(isEnabled ? primaryTextColor : secondaryTextColor.opacity(0.5))
        .disabled(!isEnabled)
        .accessibilityLabel(label)
        .help(label)
    }

    func lockScreenWidgetBinding(_ kind: LockScreenWidgetKind) -> Binding<Bool> {
        Binding(
            get: { notchExtras.lockScreenWidgets.contains(kind) },
            set: { isOn in
                var kinds = notchExtras.lockScreenWidgets
                if isOn {
                    if !kinds.contains(kind) { kinds.append(kind) }
                } else {
                    kinds.removeAll { $0 == kind }
                }
                notchExtras = notchExtras.updating(lockScreenWidgets: kinds)
            }
        )
    }

    func moveLockScreenWidget(_ kind: LockScreenWidgetKind, by offset: Int) {
        var kinds = notchExtras.lockScreenWidgets
        guard let index = kinds.firstIndex(of: kind) else { return }
        let target = index + offset
        guard kinds.indices.contains(target) else { return }
        kinds.swapAt(index, target)
        notchExtras = notchExtras.updating(lockScreenWidgets: kinds)
    }

    func notchExtrasKindBinding(_ kind: LiveActivityKind) -> Binding<Bool> {
        Binding(
            get: { notchExtras.enabledLiveActivities.contains(kind) },
            set: { isOn in
                var kinds = notchExtras.enabledLiveActivities
                if isOn { kinds.insert(kind) } else { kinds.remove(kind) }
                notchExtras = notchExtras.updating(enabledLiveActivities: kinds)
            }
        )
    }

    var topCapsuleSizeControl: some View {
        HStack(spacing: 8) {
            Button {
                topCapsuleSizePercentage = max(
                    topCapsuleSizePercentage - 5,
                    AppSettings.topCapsuleSizePercentageRange.lowerBound
                )
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(topCapsuleSizePercentage == AppSettings.topCapsuleSizePercentageRange.lowerBound)
            .accessibilityLabel(L10n.tr("Kapsülü küçült"))

            Slider(
                value: Binding(
                    get: { Double(topCapsuleSizePercentage) },
                    set: { topCapsuleSizePercentage = Int(($0 / 5).rounded()) * 5 }
                ),
                in: Double(AppSettings.topCapsuleSizePercentageRange.lowerBound)...Double(AppSettings.topCapsuleSizePercentageRange.upperBound)
            )
            .frame(width: 150)
            .appInteractiveHover(scale: 1.006)

            Button {
                topCapsuleSizePercentage = min(
                    topCapsuleSizePercentage + 5,
                    AppSettings.topCapsuleSizePercentageRange.upperBound
                )
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(topCapsuleSizePercentage == AppSettings.topCapsuleSizePercentageRange.upperBound)
            .accessibilityLabel(L10n.tr("Kapsülü büyüt"))

            Button(L10n.tr("%\(topCapsuleSizePercentage)")) {
                topCapsuleSizePercentage = AppSettings.defaultTopCapsuleSizePercentage
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(secondaryTextColor)
            .frame(width: 48, alignment: .trailing)
            .help(L10n.tr("Varsayılan boyuta dön"))
        }
    }

    var topCapsuleWidthControl: some View {
        HStack(spacing: 8) {
            Button {
                topCapsuleWidthAdjustment = max(
                    topCapsuleWidthAdjustment - 1,
                    AppSettings.topCapsuleWidthAdjustmentRange.lowerBound
                )
            } label: {
                Image(systemName: "minus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(topCapsuleWidthAdjustment == AppSettings.topCapsuleWidthAdjustmentRange.lowerBound)
            .accessibilityLabel(L10n.tr("Kapsül genişliğini 1 piksel azalt"))

            Slider(
                value: Binding(
                    get: { Double(topCapsuleWidthAdjustment) },
                    set: { topCapsuleWidthAdjustment = Int($0.rounded()) }
                ),
                in: Double(AppSettings.topCapsuleWidthAdjustmentRange.lowerBound)...Double(AppSettings.topCapsuleWidthAdjustmentRange.upperBound)
            )
            .frame(width: 150)
            .appInteractiveHover(scale: 1.006)

            Button {
                topCapsuleWidthAdjustment = min(
                    topCapsuleWidthAdjustment + 1,
                    AppSettings.topCapsuleWidthAdjustmentRange.upperBound
                )
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 9, weight: .bold))
                    .frame(width: 22, height: 22)
                    .background(controlSurfaceColor, in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(topCapsuleWidthAdjustment == AppSettings.topCapsuleWidthAdjustmentRange.upperBound)
            .accessibilityLabel(L10n.tr("Kapsül genişliğini 1 piksel artır"))

            Button(L10n.tr("+\(topCapsuleWidthAdjustment) px")) {
                topCapsuleWidthAdjustment = AppSettings.defaultTopCapsuleWidthAdjustment
            }
            .buttonStyle(.borderless)
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            .monospacedDigit()
            .foregroundStyle(secondaryTextColor)
            .frame(width: 58, alignment: .trailing)
            .help(L10n.tr("Varsayılan genişliğe dön"))
        }
    }

    func title(for metric: CapsuleMetric) -> String {
        switch metric {
        case .incomingPower:
            return L10n.tr("Anlık watt")
        case .systemLoad:
            return L10n.tr("Harcanan watt")
        case .battery:
            return L10n.tr("Pil yüzdesi")
        case .chargeStatus:
            return L10n.tr("Şarj durumu")
        }
    }
}
