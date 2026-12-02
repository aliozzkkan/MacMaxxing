import AppKit
import Combine
import IOKit.ps
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SonyHeadphonesKit
import Sparkle

extension AppDelegate {
    @objc func showCommandPalette() { commandPalette.show() }

    func paletteCommands() -> [PaletteCommand] {
        var result: [PaletteCommand] = [
            PaletteCommand(id: "mixer", title: L10n.tr("Uygulama sesleri"), subtitle: L10n.tr("Her uygulamanın sesini ayrı ayarla"), symbol: "slider.horizontal.3", action: { ApplicationAudioMixer.shared.show() }),
            PaletteCommand(id: "emoji-picker", title: L10n.tr("Emoji seçici"), subtitle: L10n.tr("Emoji'leri tablodan seçip yapıştırın"), symbol: "face.smiling", keywords: "emoji smiley ifade surat", action: { PaletteEmojiFeature.shared?.showPicker() }),
            PaletteCommand(id: "scratchpad", title: L10n.tr("Hızlı Notlar"), subtitle: L10n.tr("Otomatik kaydedilen notlar"), symbol: "note.text", action: { ScratchpadController.shared.show() }),
            PaletteCommand(id: "snippets", title: L10n.tr("Kısa Metinler"), subtitle: L10n.tr("Kayıtlı metinleri düzenle"), symbol: "text.badge.plus", action: { SnippetController.shared.show() }),
            PaletteCommand(id: "settingsExport", title: L10n.tr("Ayarları dışa aktar"), subtitle: L10n.tr("Görünüm ve widget düzenini yedekle"), symbol: "square.and.arrow.up", action: { SettingsTransferService.exportSettings() }),
            PaletteCommand(id: "settingsImport", title: L10n.tr("Ayarları içe aktar"), subtitle: L10n.tr("Başka Mac'teki düzeni yükle"), symbol: "square.and.arrow.down", action: { [weak self] in
                if SettingsTransferService.importSettings() { self?.apply(settings: self?.settingsStore.load() ?? .default) }
            }),
            PaletteCommand(id: "autoVolume", title: AudioOutputSafety.shared.isEnabled ? L10n.tr("Ses cihazı kopunca sesi düşür: Açık") : L10n.tr("Ses cihazı kopunca sesi düşür: Kapalı"),
                subtitle: L10n.tr("Ses çıkışı kopunca en fazla %25 ses"), symbol: "headphones", action: { AudioOutputSafety.shared.toggle() }),
            PaletteCommand(id: "read", title: L10n.tr("Ekrandan metin ve QR oku"), subtitle: L10n.tr("Bir alan seç • Cihaz üzerinde çalışır"), symbol: "text.viewfinder",
                keywords: "ocr", aliases: ["ocr"], action: { ScreenReadingService.shared.captureArea() }),
            PaletteCommand(id: "color", title: L10n.tr("Ekrandan renk kopyala"), subtitle: L10n.tr("HEX renk kodu"), symbol: "eyedropper", action: { ScreenReadingService.shared.pickColor() }),
            PaletteCommand(id: "awake30", title: L10n.tr("30 dakika uyanık tut"), subtitle: L10n.tr("Uyanık tut"), symbol: "sun.max", action: { [weak self] in self?.startAwakeControl(duration: .custom(minutes: 30)) }),
            PaletteCommand(id: "awakeOff", title: L10n.tr("Uyanık tutmayı durdur"), subtitle: L10n.tr("Uyanık tut"), symbol: "moon", action: { [weak self] in self?.stopAwakeControl(reason: .manual) }),
            PaletteCommand(id: "settings", title: L10n.tr("Ayarlar"), subtitle: "MacMaxxing", symbol: "gearshape", action: { [weak self] in self?.showSettings() }),
            PaletteCommand(id: "widgets", title: L10n.tr("Widget kütüphanesi"), subtitle: "MacMaxxing", symbol: "square.grid.2x2", action: { [weak self] in self?.showWidgetLibrary() }),
            PaletteCommand(id: "mirror", title: L10n.tr("Kamera aynası"), subtitle: L10n.tr("Kamera"), symbol: "camera", action: { [weak self] in self?.showMirror() }),
            PaletteCommand(id: "mute", title: L10n.tr("Sesi aç / kapat"), subtitle: L10n.tr("Sistem sesi"), symbol: "speaker.slash", action: { Task { _ = await SystemControlService.sendInBackground(.toggleMute) } }),
            PaletteCommand(id: "cleanLink", title: L10n.tr("Panodaki bağlantıyı temizle"), subtitle: L10n.tr("Takip parametrelerini kaldır"), symbol: "link", action: {
                guard let raw = NSPasteboard.general.string(forType: .string), let clean = TrackingLinkCleaner.clean(raw) else { NSSound.beep(); return }
                NSPasteboard.general.clearContents(); NSPasteboard.general.setString(clean, forType: .string)
            }),
            PaletteCommand(id: "shelfPaste", title: L10n.tr("Panodakini rafa ekle"), subtitle: L10n.tr("Metin veya bağlantıyı File Shelf'te sakla"), symbol: "tray.and.arrow.down", action: { [weak self] in
                guard let self, let value = NSPasteboard.general.string(forType: .string) else { NSSound.beep(); return }
                self.addToFileShelf(text: value)
            }),
            PaletteCommand(id: "plainPaste", title: L10n.tr("Biçimlendirmesiz yapıştır"), subtitle: L10n.tr("Önceki uygulamaya düz metin ekle"), symbol: "text.badge.checkmark", action: { [weak self] in
                self?.clipboardHistoryStore.suspendCapture(for: 2)
                self?.commandPalette.pastePlainText()
            })
        ]
        if let last = screenshots.items.first {
            result.append(PaletteCommand(id: "lastShot", title: L10n.tr("Son ekran görüntüsünü oku"), subtitle: last.path, symbol: "photo", action: { ScreenReadingService.shared.read(path: last.path) }))
        }
        // Placed package widgets of the active page open their details.
        for widget in settings.visibleWidgets {
            guard let id = widget.packageID, let presentation = packagePresentations[id] else { continue }
            let instance = WidgetInstanceID(pageID: settings.activeDashboardPageID, widget: widget)
            result.append(PaletteCommand(id: "widget-" + id.rawValue, title: presentation.title, subtitle: L10n.tr("Widgetı aç"), symbol: presentation.systemImageName, action: { [weak self] in
                guard let self else { return }
                self.notchPanelController.showDashboard()
                self.showPanel(on: nil)
                DispatchQueue.main.async {
                    NotificationCenter.default.post(name: .macMaxxingOpenWidget, object: instance)
                }
            }))
        }
        for item in clipboardHistoryStore.snapshot().items {
            result.append(PaletteCommand(id: "clipboard-" + item.id, title: item.title, subtitle: L10n.tr("Pano • Kopyala"), symbol: "doc.on.clipboard", action: { [weak self] in _ = self?.copyClipboardItem(id: item.id) }))
            let pinned = clipboardHistoryStore.isPinned(id: item.id)
            result.append(PaletteCommand(id: "clipboard-pin-" + item.id,
                title: pinned ? L10n.tr("Sabitlemeyi kaldır: \(item.title)") : L10n.tr("Panoda sabitle: \(item.title)"),
                subtitle: L10n.tr("Pano geçmişi"), symbol: pinned ? "pin.slash" : "pin", action: { [weak self] in
                    self?.clipboardHistoryStore.togglePin(id: item.id)
                    self?.render()
                }))
        }
        for snippet in SnippetController.shared.entries {
            result.append(PaletteCommand(id: "snippet-\(snippet.id)", title: snippet.title,
                subtitle: L10n.tr("Kısa metni kopyala"), symbol: "text.alignleft", action: {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(snippet.text, forType: .string)
                }))
        }
        for app in NSWorkspace.shared.runningApplications where app.activationPolicy == .regular {
            guard let id = app.bundleIdentifier else { continue }
            result.append(PaletteCommand(id: "app-" + id, title: app.localizedName ?? id,
                subtitle: L10n.tr("Uygulamaya geç"), symbol: "app", action: { _ = app.activate() }))
        }
        for output in AudioOutputSafety.shared.availableOutputs() {
            result.append(PaletteCommand(id: "audio-output-" + output.id, title: L10n.tr("Ses çıkışı: \(output.name)"),
                subtitle: L10n.tr("Sistem sesini bu cihaza yönlendir"), symbol: "speaker.wave.2", action: {
                    if !AudioOutputSafety.shared.selectOutput(output.id) { NSSound.beep() }
                }))
        }
        result.append(contentsOf: FeatureCenter.shared.paletteCommands())
        return result
    }
}
