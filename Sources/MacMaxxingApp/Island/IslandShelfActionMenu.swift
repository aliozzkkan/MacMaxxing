import AppKit
import AVFoundation
import Foundation
import MacMaxxingCore

/// Grouping of the shelf's tray actions into Görsel / Video / Ses / PDF / Arşiv submenus, shared by
/// the island's item menu and the detail window. Action ids stay unchanged.
extension FileShelfTrayAction {
    enum MenuGroup: Int, CaseIterable, Hashable {
        case image, video, audio, pdf, archive

        var title: String {
            switch self {
            case .image: return L10n.tr("Görsel")
            case .video: return L10n.tr("Video")
            case .audio: return L10n.tr("Ses")
            case .pdf: return L10n.tr("PDF")
            case .archive: return L10n.tr("Arşiv")
            }
        }
    }

    struct MenuSection {
        let group: MenuGroup
        let actions: [FileShelfTrayAction]
    }

    /// The submenu this action lives in for `items`; nil for AirDrop, which stays at the top level.
    func menuGroup(for items: [FileShelfItem]) -> MenuGroup? {
        let urls = items.filter { $0.kind == .file }.map { URL(fileURLWithPath: $0.path) }
        switch self {
        case .airDrop: return nil
        case .zip: return .archive
        case .toJPEG, .toPNG, .toHEIC, .toTIFF, .toWebP, .resizeLarge, .resizeMedium, .resizeSmall, .removeBackground:
            return .image
        case .stripMetadata: return urls.contains(where: FileShelfTransformService.isImage) ? .image : .video
        case .compressVideo, .compressTo8, .compressTo25, .compressTo50, .compressTo100, .makeGIF, .convertMP4:
            return .video
        case .trim: return urls.contains(where: FileShelfTransformService.isVideo) ? .video : .audio
        case .extractAudio, .toWAV: return .audio
        case .mergePDF, .splitPDF: return .pdf
        case .extractText: return urls.contains(where: FileShelfTransformService.isImage) ? .image : .pdf
        }
    }

    /// Applicable actions grouped in menu order; `excluding` drops actions a surface does not want.
    static func menuSections(for items: [FileShelfItem], excluding: Set<FileShelfTrayAction> = []) -> [MenuSection] {
        let applicable = allCases.filter { !excluding.contains($0) && $0.isApplicable(to: items) }
        return MenuGroup.allCases.compactMap { group in
            let actions = applicable.filter { $0.menuGroup(for: items) == group }
            return actions.isEmpty ? nil : MenuSection(group: group, actions: actions)
        }
    }
}

/// The small glass form of the "Kırp…" action: two time fields (m:ss, h:mm:ss or seconds).
@MainActor
enum FileShelfTrimPrompt {
    /// Returns the validated range, or nil when the user cancelled.
    static func present(for url: URL) async -> (start: Double, end: Double)? {
        guard let duration = await FileShelfTransformService.duration(of: url) else { return nil }
        let startField = NSTextField(string: FileShelfTransformService.timeText(0))
        let endField = NSTextField(string: FileShelfTransformService.timeText(duration))
        for (field, label) in [(startField, L10n.tr("Başlangıç")), (endField, L10n.tr("Bitiş"))] {
            field.placeholderString = "0:00"
            field.setAccessibilityLabel(label)
            field.alignment = .right
        }
        func row(_ title: String, _ field: NSTextField) -> NSStackView {
            let label = NSTextField(labelWithString: title)
            label.textColor = .white
            label.widthAnchor.constraint(equalToConstant: 90).isActive = true
            let stack = NSStackView(views: [label, field])
            stack.orientation = .horizontal
            stack.spacing = 12
            field.widthAnchor.constraint(equalToConstant: 150).isActive = true
            return stack
        }
        let form = NSStackView(views: [row(L10n.tr("Başlangıç"), startField), row(L10n.tr("Bitiş"), endField)])
        form.orientation = .vertical
        form.alignment = .leading
        form.spacing = 10
        form.frame = NSRect(x: 0, y: 0, width: 420, height: 70)

        var message = L10n.tr("Süre: \(FileShelfTransformService.timeText(duration)). Saniye veya dakika:saniye yazabilirsin.")
        while true {
            let alert = AppThemedAlert()
            alert.messageText = L10n.tr("Kırp")
            alert.informativeText = message
            alert.accessoryView = form
            alert.window.initialFirstResponder = startField
            alert.addButton(withTitle: L10n.tr("Kırp"))
            alert.addButton(withTitle: L10n.tr("Vazgeç"))
            guard alert.runModal() == .alertFirstButtonReturn else { return nil }
            if let start = FileShelfTransformService.parseTimeText(startField.stringValue),
               let end = FileShelfTransformService.parseTimeText(endField.stringValue),
               FileShelfTransformService.isValidTrimRange(start: start, end: end, duration: duration) {
                return (start, min(end, duration))
            }
            message = L10n.tr("Geçersiz aralık: başlangıç, bitişten küçük ve süre içinde olmalı.")
        }
    }
}
