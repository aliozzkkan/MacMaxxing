import AppKit
import Combine
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

struct TeleprompterEditorView: View {
    @ObservedObject var model: TeleprompterModel
    @State private var availableMics: [TeleprompterAudioInputDevice] = []
    @State private var showsShortcuts = false
    let onStart: () -> Void
    let onOpenCameraStudio: () -> Void
    let onOpenDocument: () -> Void
    let onSaveDocument: () -> Void
    let onClose: () -> Void

    var body: some View {
        GeometryReader { geometry in
            let compact = geometry.size.width < 1_060

            VStack(spacing: 12) {
                header

                HStack(spacing: 10) {
                    pageRail(compact: compact)
                        .frame(width: compact ? 108 : 116)
                    editorCanvas
                    settingsInspector
                        .frame(width: compact ? 292 : 326)
                }

                commandBar(compact: compact)
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 12)
        }
        .foregroundStyle(.white)
        .preferredColorScheme(.dark)
        .background(AppWindowDragArea())
        .background(AppDetailGlassBackground(accent: .clear))
        .clipShape(RoundedRectangle(cornerRadius: AppWindowChrome.cornerRadius, style: .continuous))
        .ignoresSafeArea()
        .onAppear {
            availableMics = TeleprompterAudioInputDevice.allInputDevices()
            model.detectLanguageIfNeeded()
        }
        .onChange(of: model.script) { _, _ in model.detectLanguageIfNeeded() }
    }

    private var header: some View {
        HStack(spacing: 12) {
            Image(systemName: "text.bubble.fill")
                .font(.system(size: 24, weight: .bold))
                .frame(width: 34, height: 34)

            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: L10n.tr("Teleprompter"))
                    .font(.system(size: 20, weight: .bold, design: .rounded))
                Text(verbatim: L10n.tr("Okuyacağın metni yaz veya buraya yapıştır."))
                    .font(.system(size: 10.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.48))
            }

            Spacer()

            HStack(spacing: 5) {
                Text(model.documentName)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.72))
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.white.opacity(0.62))
            }
            .padding(.trailing, 8)

            glassIconButton(L10n.tr("folder"), help: L10n.tr("Dosya aç"), action: onOpenDocument)
            glassIconButton(L10n.tr("square.and.arrow.down"), help: L10n.tr("Dosyayı kaydet"), action: onSaveDocument)

            Menu {
                Button(L10n.tr("Sayfa ekle"), systemImage: "plus", action: model.addPage)
                Button(L10n.tr("Sayfayı sil"), systemImage: "trash", action: model.deleteCurrentPage)
                    .disabled(model.pages.count == 1 && model.script.isEmpty)
                Divider()
                Button(L10n.tr("Teleprompter'ı kapat"), systemImage: "xmark", action: onClose)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .bold))
                    .frame(width: 34, height: 34)
                    .teleprompterGlassSurface(cornerRadius: 11, fillOpacity: 0.09)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .frame(width: 34)
            .appInteractiveHover(scale: 1.02, cornerRadius: 11)

            glassIconButton(L10n.tr("xmark"), help: L10n.tr("Teleprompter'ı kapat"), action: onClose)
        }
        .frame(height: 46)
    }

    private func pageRail(compact: Bool) -> some View {
        VStack(spacing: 10) {
            HStack {
                Text(verbatim: L10n.tr("Sayfalar"))
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                Spacer()
                Button(action: model.addPage) {
                    Image(systemName: "plus")
                        .font(.system(size: 13, weight: .semibold))
                        .frame(width: 24, height: 24)
                }
                .buttonStyle(.plain)
                .appInteractiveHover(scale: 1.04, cornerRadius: 8)
                .help(L10n.tr("Sayfa ekle"))
            }

            ScrollView {
                LazyVStack(spacing: 10) {
                    ForEach(Array(model.pages.indices), id: \.self) { index in
                        pageThumbnail(index: index, compact: compact)
                    }
                }
            }
            .scrollIndicators(.hidden)

            Button(action: model.deleteCurrentPage) {
                Label(L10n.tr("Sil"), systemImage: "trash")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 7)
                    .background(Color.white.opacity(0.045), in: RoundedRectangle(cornerRadius: 9))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.58))
            .disabled(model.pages.count == 1 && model.script.isEmpty)
            .appInteractiveHover(scale: 1.01, cornerRadius: 9)
        }
        .padding(10)
        .teleprompterGlassSurface(cornerRadius: 14, fillOpacity: 0.055)
    }

    private func pageThumbnail(index: Int, compact: Bool) -> some View {
        let isSelected = index == model.currentPageIndex
        return Button {
            model.selectPage(index)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                Text("\(index + 1)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.82))
                Text(model.pages[index].isEmpty ? L10n.tr("Boş sayfa") : model.pages[index])
                    .font(.system(size: compact ? 7.5 : 8.5, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(model.pages[index].isEmpty ? 0.28 : 0.54))
                    .lineLimit(4)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, minHeight: compact ? 62 : 72, alignment: .topLeading)
            .padding(9)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(Color.white.opacity(isSelected ? 0.07 : 0.025))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .stroke(isSelected ? Color.blue.opacity(0.95) : Color.white.opacity(0.13), lineWidth: isSelected ? 1.5 : 1)
            )
        }
        .buttonStyle(.plain)
        .appInteractiveHover(scale: 1.012, cornerRadius: 9)
    }

    private var editorCanvas: some View {
        VStack(spacing: 0) {
            TextEditor(text: $model.script)
                .font(.system(size: editorFontSize, weight: .regular, design: .rounded))
                .lineSpacing(editorFontSize * 0.22)
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 42)
                .padding(.vertical, 34)
                .overlay(alignment: .topLeading) {
                    if model.script.isEmpty {
                        Text(verbatim: L10n.tr("Okuyacağın metni yaz veya buraya yapıştır…"))
                            .font(.system(size: editorFontSize, weight: .regular, design: .rounded))
                            .foregroundStyle(.white.opacity(0.20))
                            .padding(.horizontal, 48)
                            .padding(.vertical, 40)
                            .allowsHitTesting(false)
                    }
                }

            Divider().overlay(Color.white.opacity(0.08))

            HStack(spacing: 10) {
                Button {
                    model.selectPage(model.currentPageIndex - 1)
                } label: {
                    Image(systemName: "chevron.left")
                        .frame(width: 26, height: 26)
                }
                .disabled(model.currentPageIndex == 0)

                Text(verbatim: L10n.tr("Sayfa \(model.currentPageIndex + 1) / \(model.pages.count)"))
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .monospacedDigit()

                Button {
                    model.selectPage(model.currentPageIndex + 1)
                } label: {
                    Image(systemName: "chevron.right")
                        .frame(width: 26, height: 26)
                }
                .disabled(!model.hasNextPage)

                Spacer()

                Button(L10n.tr("Sayfa ekle"), systemImage: "plus", action: model.addPage)
                Button(L10n.tr("Sayfayı sil"), systemImage: "trash", action: model.deleteCurrentPage)
                    .disabled(model.pages.count == 1 && model.script.isEmpty)
            }
            .font(.system(size: 10.5, weight: .semibold, design: .rounded))
            .buttonStyle(.plain)
            .foregroundStyle(.white.opacity(0.72))
            .padding(.horizontal, 14)
            .frame(height: 42)
        }
        .teleprompterGlassSurface(cornerRadius: 14, fillOpacity: 0.025)
    }

    private var settingsInspector: some View {
        VStack(spacing: 8) {
            ScrollView {
                VStack(spacing: 8) {
                    modeSection
                    appearanceSection
                    screenAndSoundSection
                    automationSection
                }
            }
            .scrollIndicators(.hidden)

            Button(action: resetSettings) {
                Label(L10n.tr("Ayarları sıfırla"), systemImage: "arrow.counterclockwise")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 11)
                    .frame(height: 32)
                    .teleprompterGlassSurface(cornerRadius: 9, fillOpacity: 0.055)
            }
            .buttonStyle(.plain)
            .appInteractiveHover(scale: 1.008, cornerRadius: 9)
        }
        .padding(10)
        .teleprompterGlassSurface(cornerRadius: 14, fillOpacity: 0.06)
    }

    private var modeSection: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(verbatim: L10n.tr("Çalışma modu"))
                .font(.system(size: 13, weight: .bold, design: .rounded))
            Picker(L10n.tr("Çalışma modu"), selection: $model.playbackMode) {
                ForEach(TeleprompterPlaybackMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.menu)
            .frame(maxWidth: .infinity, alignment: .leading)
            .labelsHidden()
            Text(modeDescription)
                .font(.system(size: 10.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.52))
                .lineLimit(2)
        }
        .padding(.bottom, 2)
    }

    private var appearanceSection: some View {
        inspectorGroup(L10n.tr("Görünüm")) {
            settingRowPicker(L10n.tr("Pencere"), selection: $model.windowMode) {
                ForEach(TeleprompterWindowMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            settingRowPicker(L10n.tr("Yazı tipi"), selection: $model.fontFamily) {
                ForEach(TeleprompterFontFamily.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            settingRowPicker(L10n.tr("Vurgu rengi"), selection: $model.textColor) {
                ForEach(TeleprompterTextColor.allCases, id: \.self) { Text($0.title).tag($0) }
            }
        }
    }

    private var screenAndSoundSection: some View {
        inspectorGroup(L10n.tr("Ekran ve Ses")) {
            settingRowPicker(L10n.tr("Ekran"), selection: $model.selectedDisplayID) {
                Text(verbatim: L10n.tr("Otomatik")).tag(UInt32(0))
                ForEach(NSScreen.screens, id: \.teleprompterDisplayID) { screen in
                    Text(screen.localizedName).tag(screen.teleprompterDisplayID)
                }
            }
            settingRowPicker(L10n.tr("Harici ekran"), selection: $model.externalDisplayMode) {
                ForEach(TeleprompterExternalDisplayMode.allCases, id: \.self) { Text($0.title).tag($0) }
            }
            if model.externalDisplayMode != .off {
                settingRowPicker(L10n.tr("Ekran seçimi"), selection: $model.externalDisplayID) {
                    Text(verbatim: L10n.tr("Otomatik")).tag(UInt32(0))
                    ForEach(NSScreen.screens, id: \.teleprompterDisplayID) { screen in
                        Text(screen.localizedName).tag(screen.teleprompterDisplayID)
                    }
                }
            }
            if model.playbackMode.requiresMicrophone {
                settingRowPicker(L10n.tr("Mikrofon"), selection: $model.selectedMicUID) {
                    Text(verbatim: L10n.tr("Sistem varsayılanı")).tag("")
                    ForEach(availableMics) { mic in Text(mic.name).tag(mic.uid) }
                }
            }
            settingSlider(
                title: L10n.tr("Pencere genişliği"),
                value: $model.windowWidth,
                range: TeleprompterConfiguration.windowWidthRange,
                valueText: "\(Int(model.windowWidth)) px"
            )
            settingSlider(
                title: L10n.tr("Pencere yüksekliği"),
                value: $model.windowHeight,
                range: TeleprompterConfiguration.windowHeightRange,
                valueText: "\(Int(model.windowHeight)) px"
            )
            toggleRow(L10n.tr("Ekran paylaşımında gizle"), isOn: $model.hideFromScreenShare)
            toggleRow(L10n.tr("Dili otomatik algıla"), isOn: $model.autoDetectLanguage)
            if model.playbackMode.requiresMicrophone {
                toggleRow(L10n.tr("Mikrofonu sessize al"), isOn: $model.isMuted)
            }
            Toggle(L10n.tr("Başlatınca kamera kaydı al"), isOn: $model.autoStartCameraRecording)
                .toggleStyle(.switch)
                .controlSize(.mini)
                .font(.system(size: 11, weight: .semibold, design: .rounded))
                .help(L10n.tr("Teleprompter başladığında Kamera Stüdyosu'nu açar ve kaydı otomatik başlatır"))
        }
    }

    private var automationSection: some View {
        inspectorGroup(L10n.tr("Otomasyon")) {
            settingSlider(
                title: L10n.tr("Kaydırma hızı"),
                value: $model.speed,
                range: TeleprompterConfiguration.speedRange,
                valueText: L10n.tr("\(Int(model.speed)) px/sn")
            )
            settingSlider(
                title: L10n.tr("Yazı boyutu"),
                value: $model.fontSize,
                range: TeleprompterConfiguration.fontSizeRange,
                valueText: "\(Int(model.fontSize)) pt"
            )
            settingSlider(
                title: L10n.tr("Arka plan"),
                value: $model.opacity,
                range: TeleprompterConfiguration.opacityRange,
                valueText: L10n.tr("%\(Int(model.opacity * 100))")
            )
            toggleRow(L10n.tr("Sayfaları otomatik geçir"), isOn: $model.autoAdvancePages)
            if model.autoAdvancePages {
                HStack(spacing: 8) {
                    settingRowPicker(L10n.tr("Geçiş"), selection: $model.pageTransition) {
                        ForEach(TeleprompterPageTransition.allCases, id: \.self) { Text($0.title).tag($0) }
                    }
                    settingRowPicker(L10n.tr("Geri sayım"), selection: $model.pageCountdownSeconds) {
                        Text(verbatim: L10n.tr("Yok")).tag(0)
                        Text(verbatim: L10n.tr("3 sn")).tag(3)
                        Text(verbatim: L10n.tr("5 sn")).tag(5)
                        Text(verbatim: L10n.tr("10 sn")).tag(10)
                    }
                }
            }
            if let detectedLanguageName = model.detectedLanguageName {
                Label(L10n.tr("Algılanan dil: \(detectedLanguageName)"), systemImage: "character.bubble.fill")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .foregroundStyle(.green.opacity(0.88))
            }
        }
    }

    private func commandBar(compact: Bool) -> some View {
        HStack(spacing: 10) {
            Button {
                showsShortcuts.toggle()
            } label: {
                Label(compact ? L10n.tr("Kısayol") : L10n.tr("Kısayollar"), systemImage: "keyboard")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 13)
                    .frame(height: 38)
                    .teleprompterGlassSurface(cornerRadius: 12, fillOpacity: 0.08)
            }
            .buttonStyle(.plain)
            .appInteractiveHover(scale: 1.018, cornerRadius: 12)
            .popover(isPresented: $showsShortcuts) {
                VStack(alignment: .leading, spacing: 8) {
                    Text(verbatim: L10n.tr("Global kısayollar"))
                        .font(.system(size: 12, weight: .bold, design: .rounded))
                    Text(verbatim: L10n.tr("⌘⇧Boşluk  Oynat / durdur"))
                    Text(verbatim: L10n.tr("⌘⇧←  Başa dön"))
                    Text(verbatim: L10n.tr("⌘⇧↑ / ↓  Hızı değiştir"))
                }
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .padding(16)
            }

            Button(action: onOpenCameraStudio) {
                Label(compact ? L10n.tr("Kamera") : L10n.tr("Kamera Stüdyosu"), systemImage: "camera.fill")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 13)
                    .frame(height: 38)
                    .teleprompterGlassSurface(cornerRadius: 12, fillOpacity: 0.08)
            }
            .buttonStyle(.plain)
            .appInteractiveHover(scale: 1.018, cornerRadius: 12)
            .help(L10n.tr("Dahili veya harici kamerayla video kaydı aç"))

            Spacer()

            Text(verbatim: L10n.tr("Metin ve ayarlar otomatik kaydedilir."))
                .font(.system(size: 9.5, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.32))
                .lineLimit(1)

            Spacer()

            Button(action: onStart) {
                Label(L10n.tr("Önizleme"), systemImage: "play.fill")
                    .font(.system(size: 10.5, weight: .semibold, design: .rounded))
                    .padding(.horizontal, 15)
                    .frame(height: 38)
                    .teleprompterGlassSurface(cornerRadius: 12, fillOpacity: 0.08)
            }
            .buttonStyle(.plain)
            .appInteractiveHover(scale: 1.018, cornerRadius: 12)
            .disabled(!model.hasScript)

            Button(action: onStart) {
                Label(L10n.tr("Teleprompter'ı Başlat"), systemImage: "play.fill")
                    .font(.system(size: 12, weight: .bold, design: .rounded))
                    .padding(.horizontal, 20)
                    .frame(height: 42)
                    .background(
                        LinearGradient(
                            colors: [Color(red: 0.16, green: 0.52, blue: 1), Color(red: 0.04, green: 0.38, blue: 0.94)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 13, style: .continuous)
                            .stroke(Color.white.opacity(0.22), lineWidth: 0.8)
                    )
                    .shadow(color: Color.blue.opacity(0.28), radius: 14, y: 5)
            }
            .buttonStyle(.plain)
            .appInteractiveHover(scale: 1.018, cornerRadius: 13)
            .disabled(!model.hasScript)
            .opacity(model.hasScript ? 1 : 0.42)
            .keyboardShortcut(.return, modifiers: [.command])
        }
        .padding(.horizontal, 14)
        .frame(width: 900, height: 62)
        .teleprompterGlassSurface(cornerRadius: 19, fillOpacity: 0.085)
    }

    private func glassIconButton(_ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .medium))
                .frame(width: 34, height: 34)
                .teleprompterGlassSurface(cornerRadius: 11, fillOpacity: 0.09)
        }
        .buttonStyle(.plain)
        .appInteractiveHover(scale: 1.02, cornerRadius: 11)
        .help(help)
    }

    private func inspectorGroup<Content: View>(
        _ title: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title)
                .font(.system(size: 12.5, weight: .bold, design: .rounded))
            content()
        }
        .padding(10)
        .teleprompterGlassSurface(cornerRadius: 10, fillOpacity: 0.045)
    }

    private func settingSlider(
        title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        valueText: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text(valueText).monospacedDigit().foregroundStyle(.white.opacity(0.5))
            }
            .font(.system(size: 11, weight: .semibold, design: .rounded))
            Slider(value: value, in: range)
                .accessibilityLabel(title)
                .accessibilityValue(valueText)
                .controlSize(.mini)
        }
        .frame(maxWidth: .infinity)
    }

    private func settingRowPicker<Selection: Hashable, Content: View>(
        _ title: String,
        selection: Binding<Selection>,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(spacing: 7) {
            Text(title)
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(.white.opacity(0.76))
                .lineLimit(1)
            Spacer(minLength: 2)
            Picker(title, selection: selection, content: content)
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 158, alignment: .trailing)
        }
        .frame(maxWidth: .infinity)
    }

    private func toggleRow(_ title: String, isOn: Binding<Bool>) -> some View {
        Toggle(title, isOn: isOn)
            .toggleStyle(.checkbox)
            .font(.system(size: 11, weight: .medium, design: .rounded))
    }

    private var editorFontSize: CGFloat {
        CGFloat(max(27, min(model.fontSize * 1.45, 48)))
    }

    private func resetSettings() {
        model.speed = TeleprompterConfiguration.defaultSpeed
        model.fontSize = TeleprompterConfiguration.defaultFontSize
        model.opacity = TeleprompterConfiguration.defaultOpacity
        model.playbackMode = .classic
        model.windowMode = .notch
        model.fontFamily = .sans
        model.textColor = .yellow
        model.selectedDisplayID = 0
        model.externalDisplayMode = .off
        model.externalDisplayID = 0
        model.autoStartCameraRecording = false
        model.selectedMicUID = ""
        model.windowWidth = TeleprompterConfiguration.defaultWindowWidth
        model.windowHeight = TeleprompterConfiguration.defaultWindowHeight
        model.hideFromScreenShare = false
        model.autoDetectLanguage = true
        model.isMuted = false
        model.autoAdvancePages = true
        model.pageTransition = .smooth
        model.pageCountdownSeconds = 3
    }

    private var modeDescription: String {
        switch model.playbackMode {
        case .wordTracking:
            L10n.tr("Söylediğin kelimeleri dinler, okunan bölümü renklendirir.")
        case .classic:
            L10n.tr("Mikrofon kullanmadan seçtiğin hızda otomatik kaydırır.")
        case .voiceActivated:
            L10n.tr("Konuşurken kaydırır, sustuğunda otomatik duraklar.")
        }
    }
}
