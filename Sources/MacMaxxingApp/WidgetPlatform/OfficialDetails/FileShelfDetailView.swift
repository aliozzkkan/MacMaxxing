import AppKit
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SwiftUI

/// One shelf item as the detail lists it: the opaque id the capability's methods take and the
/// host-side item (name, path or link, kind).
struct FileShelfDetailEntry: Identifiable, Equatable {
    let id: String
    let item: FileShelfItem
}

/// A tray action the detail offers on one or more selected items.
enum FileShelfTrayAction: CaseIterable {
    case zip, toJPEG, toPNG, toHEIC, toTIFF, resizeLarge, resizeMedium, resizeSmall, removeBackground
    case compressVideo, mergePDF, airDrop
    case toWebP, extractAudio, toWAV, makeGIF, trim, convertMP4
    case compressTo8, compressTo25, compressTo50, compressTo100, stripMetadata, splitPDF
    case extractText

    var title: String {
        switch self {
        case .zip: return L10n.tr("Zip'le")
        case .toJPEG: return L10n.tr("JPG'ye dönüştür")
        case .toPNG: return L10n.tr("PNG'ye dönüştür")
        case .toHEIC: return L10n.tr("HEIC'e dönüştür")
        case .toTIFF: return L10n.tr("TIFF'e dönüştür")
        case .resizeLarge: return L10n.tr("Küçült: 2048 px")
        case .resizeMedium: return L10n.tr("Küçült: 1280 px")
        case .resizeSmall: return L10n.tr("Küçült: 640 px")
        case .removeBackground: return L10n.tr("Arka planı sil")
        case .compressVideo: return L10n.tr("Videoyu sıkıştır")
        case .mergePDF: return L10n.tr("PDF'te birleştir")
        case .airDrop: return L10n.tr("AirDrop ile gönder")
        case .toWebP: return L10n.tr("WebP'ye dönüştür")
        case .extractAudio: return L10n.tr("Ses çıkar / M4A'ya dönüştür")
        case .toWAV: return L10n.tr("WAV'a dönüştür")
        case .makeGIF: return L10n.tr("GIF yap")
        case .trim: return L10n.tr("Kırp…")
        case .convertMP4: return L10n.tr("MP4'e dönüştür")
        case .compressTo8: return L10n.tr("Hedef boyuta sıkıştır: 8 MB")
        case .compressTo25: return L10n.tr("Hedef boyuta sıkıştır: 25 MB")
        case .compressTo50: return L10n.tr("Hedef boyuta sıkıştır: 50 MB")
        case .compressTo100: return L10n.tr("Hedef boyuta sıkıştır: 100 MB")
        case .stripMetadata: return L10n.tr("Meta verileri sil")
        case .splitPDF: return L10n.tr("PDF'i sayfalara böl")
        case .extractText: return L10n.tr("Metni çıkar (OCR)")
        }
    }

    var symbol: String {
        switch self {
        case .zip: return "doc.zipper"
        case .toJPEG, .toPNG, .toHEIC, .toTIFF: return "photo"
        case .resizeLarge, .resizeMedium, .resizeSmall: return "arrow.down.right.and.arrow.up.left"
        case .removeBackground: return "person.and.background.dotted"
        case .compressVideo: return "film"
        case .mergePDF: return "doc.richtext"
        case .airDrop: return "airplayaudio"
        case .toWebP: return "photo"
        case .extractAudio, .toWAV: return "waveform"
        case .makeGIF: return "photo.on.rectangle.angled"
        case .trim: return "scissors"
        case .convertMP4: return "film.stack"
        case .compressTo8, .compressTo25, .compressTo50, .compressTo100: return "film"
        case .stripMetadata: return "eye.slash"
        case .splitPDF: return "rectangle.split.2x1"
        case .extractText: return "text.viewfinder"
        }
    }

    /// The resize targets; the island menu groups them under one "Küçült…" submenu.
    static let resizeActions: [FileShelfTrayAction] = [.resizeLarge, .resizeMedium, .resizeSmall]

    /// Target size (MB) of the "Hedef boyuta sıkıştır" actions.
    var targetSizeMB: Int? {
        switch self {
        case .compressTo8: return 8
        case .compressTo25: return 25
        case .compressTo50: return 50
        case .compressTo100: return 100
        default: return nil
        }
    }

    var resizeTarget: FileShelfResizeTarget? {
        switch self {
        case .resizeLarge: return .large
        case .resizeMedium: return .medium
        case .resizeSmall: return .small
        default: return nil
        }
    }

    /// The capability method and its extra arguments.
    var call: (method: String, extra: [String: JSONValue]) {
        switch self {
        case .zip: return ("zip", [:])
        case .toJPEG: return ("convertImage", ["format": .string("jpeg")])
        case .toPNG: return ("convertImage", ["format": .string("png")])
        case .toHEIC: return ("convertImage", ["format": .string("heic")])
        case .toTIFF: return ("convertImage", ["format": .string("tiff")])
        case .resizeLarge, .resizeMedium, .resizeSmall:
            return ("resizeImage", ["maxEdge": .number(Double(resizeTarget?.rawValue ?? 1280))])
        case .removeBackground: return ("removeBackground", [:])
        case .compressVideo: return ("compressVideo", [:])
        case .mergePDF: return ("mergePDF", [:])
        case .airDrop: return ("airDrop", [:])
        case .toWebP: return ("convertImage", ["format": .string("webp")])
        case .extractAudio: return ("extractAudio", [:])
        case .toWAV: return ("toWAV", [:])
        case .makeGIF: return ("makeGIF", [:])
        case .trim: return ("trim", [:])
        case .convertMP4: return ("convertMP4", [:])
        case .compressTo8, .compressTo25, .compressTo50, .compressTo100:
            return ("compressToSize", ["megabytes": .number(Double(targetSizeMB ?? 25))])
        case .stripMetadata: return ("stripMetadata", [:])
        case .splitPDF: return ("splitPDF", [:])
        case .extractText: return ("extractText", [:])
        }
    }

    func isApplicable(to items: [FileShelfItem]) -> Bool {
        let urls = items.filter { $0.kind == .file }.map { URL(fileURLWithPath: $0.path) }
        guard !urls.isEmpty else { return false }
        switch self {
        case .zip, .airDrop: return true
        case .toJPEG, .toPNG, .toHEIC, .toTIFF, .resizeLarge, .resizeMedium, .resizeSmall, .removeBackground:
            return urls.contains(where: FileShelfTransformService.isImage)
        case .toWebP: return FileShelfImageFormat.webp.isWritable && urls.contains(where: FileShelfTransformService.isImage)
        case .compressVideo, .makeGIF, .compressTo8, .compressTo25, .compressTo50, .compressTo100:
            return urls.contains(where: FileShelfTransformService.isVideo)
        case .extractAudio:
            return urls.contains { FileShelfTransformService.isVideo($0) || (FileShelfTransformService.isAudio($0) && $0.pathExtension.lowercased() != "m4a") }
        case .toWAV:
            return urls.contains { FileShelfTransformService.isAudio($0) && $0.pathExtension.lowercased() != "wav" }
        case .trim:
            return urls.count == 1 && (FileShelfTransformService.isVideo(urls[0]) || FileShelfTransformService.isAudio(urls[0]))
        case .convertMP4:
            return urls.contains { FileShelfTransformService.isMP4Convertible($0) }
        case .stripMetadata:
            return urls.contains { FileShelfTransformService.isImage($0) || FileShelfTransformService.isVideo($0) }
        case .splitPDF: return urls.contains(where: FileShelfTransformService.isPDF)
        case .extractText: return urls.contains { FileShelfTransformService.isImage($0) || FileShelfTransformService.isPDF($0) }
        case .mergePDF: return urls.contains { FileShelfTransformService.isImage($0) || FileShelfTransformService.isPDF($0) }
        }
    }
}

/// Dosya Rafı detayı (normal raf): kapasite çubuğu, öğe türleri ve rafın öğeleri. Güvenli Raf
/// ayrı bir pakettir (`SecureShelfDetailView`).
struct FileShelfDetailView: View {
    var title = L10n.text(.widgetFileShelfTitle)
    var symbol = "tray.full"
    let entries: [FileShelfDetailEntry]
    var jobs: [FileShelfJob] = []
    let onOpen: (FileShelfDetailEntry) -> Void
    var onTrayAction: (FileShelfTrayAction, [FileShelfDetailEntry]) -> Void = { _, _ in }
    var onCancelJob: (String) -> Void = { _ in }
    let onClose: () -> Void

    @State private var selection: Set<String> = []

    private var selectedEntries: [FileShelfDetailEntry] { entries.filter { selection.contains($0.id) } }

    private var state: DetailWidgetState { entries.isEmpty ? .empty : .available }
    private var accent: Color { state.tint }

    private var rows: [(entry: FileShelfDetailEntry, row: HistoryDetailRowValue)] {
        entries.map { entry in
            (entry, HistoryDetailRowValue(
                id: entry.id, title: entry.item.name, value: L10n.tr("Hazır"),
                detail: entry.item.path, searchText: entry.item.kind.rawValue
            ))
        }.filter { !$0.row.title.isEmpty && !$0.row.value.isEmpty }
    }

    private var primaryText: String {
        guard let first = entries.first else { return L10n.tr("Raf boş") }
        let remainingCount = entries.count - 1
        return remainingCount > 0
            ? L10n.tr("\(first.item.name) ve \(count: remainingCount) dosya daha")
            : first.item.name
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            popupHeader

            HStack(alignment: .top, spacing: 18) {
                VStack(alignment: .leading, spacing: 7) {
                    Text(primaryText)
                        .detailFont(size: 24, weight: .semibold)
                        .lineLimit(2)
                        .minimumScaleFactor(0.7)
                        .foregroundStyle(WidgetInk.fg(0.94))
                    Text(verbatim: L10n.tr("Raf kapasitesi"))
                        .detailFont(size: 11, weight: .semibold)
                        .foregroundStyle(WidgetInk.fg(0.46))
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule().fill(WidgetInk.fg(0.07))
                            Capsule().fill(accent.opacity(0.82))
                                .frame(width: proxy.size.width * min(CGFloat(rows.count) / 20, 1))
                        }
                    }
                    .frame(height: 7)
                    Text(verbatim: L10n.tr("\(count: max(0, 20 - rows.count)) boş yer kaldı"))
                        .detailFont(size: 12, weight: .bold)
                        .foregroundStyle(accent.opacity(0.86))
                    // Boş rafta tür listesi yok; başlık tek başına alt kenara taşıyordu.
                    if !fileShelfTypeCounts.isEmpty {
                        Text(verbatim: L10n.tr("Öğe türleri"))
                            .detailFont(size: 10, weight: .bold)
                            .foregroundStyle(WidgetInk.fg(0.44))
                    }
                    ForEach(fileShelfTypeCounts, id: \.title) { item in
                        HStack {
                            Text(item.title)
                            Spacer()
                            Text("\(item.count)")
                        }
                        .detailFont(size: 10, weight: .semibold)
                        .foregroundStyle(WidgetInk.fg(0.68))
                    }
                }
                .frame(width: 210, alignment: .topLeading)

                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(verbatim: L10n.tr("Raftaki öğeler"))
                            .detailFont(size: 13, weight: .bold)
                            .foregroundStyle(WidgetInk.fg(0.88))
                        Spacer(minLength: 4)
                        if !selection.isEmpty { actionsMenu }
                    }
                    ForEach(jobs.suffix(2)) { job in jobRow(job) }
                    if rows.isEmpty {
                        Text(verbatim: L10n.tr("Raf boş"))
                            .detailFont(size: 12, weight: .medium)
                            .foregroundStyle(WidgetInk.fg(0.50))
                    } else {
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 7) {
                                ForEach(rows, id: \.row.id) { entry in
                                    shelfRow(entry.entry, entry.row)
                                }
                            }
                        }
                        .appScrollStyle()
                    }
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
        }
        // Eski popup'ta raf gövdesi, sekmeli kapsayıcının tam boyutlu çerçevesinde duruyordu.
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func shelfRow(_ entry: FileShelfDetailEntry, _ row: HistoryDetailRowValue) -> some View {
        let isSelected = selection.contains(entry.id)
        return HStack(spacing: 6) {
            if entry.item.kind == .file {
                Button {
                    if isSelected { selection.remove(entry.id) } else { selection.insert(entry.id) }
                } label: {
                    Image(systemName: isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(isSelected ? AnyShapeStyle(accent) : AnyShapeStyle(WidgetInk.fg(0.4)))
                        .frame(width: 22, height: 28)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help(isSelected ? L10n.tr("Seçimi kaldır") : L10n.tr("Seç"))
                .accessibilityLabel(isSelected ? L10n.tr("Seçimi kaldır") : L10n.tr("Seç"))
            }
            Button {
                onOpen(entry)
            } label: {
                HistoryDetailRow(row: row, accent: accent)
            }
            .buttonStyle(.plain)
            .appInteractiveHover(cornerRadius: 12)
        }
        .contextMenu {
            trayMenuItems(for: isSelected ? selectedEntries : [entry])
        }
        .onDrag {
            entry.item.kind == .file
                ? (NSItemProvider(contentsOf: URL(fileURLWithPath: entry.item.path)) ?? NSItemProvider())
                : NSItemProvider(object: entry.item.path as NSString)
        }
    }

    /// The tray actions grouped into Görsel / Video / Ses / PDF / Arşiv submenus; AirDrop stays on top.
    @ViewBuilder
    private func trayMenuItems(for targets: [FileShelfDetailEntry]) -> some View {
        let sections = FileShelfTrayAction.menuSections(for: targets.map(\.item))
        ForEach(sections, id: \.group) { section in
            Menu(section.group.title) {
                ForEach(section.actions, id: \.self) { action in
                    Button { onTrayAction(action, targets) } label: { Label(action.title, systemImage: action.symbol) }
                }
            }
        }
        if FileShelfTrayAction.airDrop.isApplicable(to: targets.map(\.item)) {
            Button { onTrayAction(.airDrop, targets) } label: {
                Label(FileShelfTrayAction.airDrop.title, systemImage: FileShelfTrayAction.airDrop.symbol)
            }
        }
    }

    private var actionsMenu: some View {
        Menu {
            trayMenuItems(for: selectedEntries)
            Divider()
            Button(L10n.tr("Seçimi temizle")) { selection.removeAll() }
        } label: {
            Text(verbatim: L10n.tr("\(count: selection.count) seçili"))
                .detailFont(size: 11, weight: .semibold)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .foregroundStyle(accent)
    }

    private func jobRow(_ job: FileShelfJob) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: "\(job.label) · \(job.title)")
                    .detailFont(size: 11, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.78))
                    .lineLimit(1)
                if job.state == .running {
                    ProgressView(value: job.progress).progressViewStyle(.linear).tint(accent)
                }
            }
            if job.state == .running {
                Button { onCancelJob(job.id) } label: {
                    Image(systemName: "xmark.circle")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(WidgetInk.fg(0.6))
                }
                .buttonStyle(.plain)
                .help(L10n.tr("İptal"))
                .accessibilityLabel(L10n.tr("İptal"))
            }
        }
    }

    private var popupHeader: some View {
        WidgetDetailHeader(
            icon: symbol,
            title: title,
            subtitle: L10n.text(.widgetFileShelfSummary),
            statusTitle: state.statusTitle,
            statusIcon: state.statusIcon,
            tint: accent,
            onClose: onClose
        )
    }

    private var fileShelfTypeCounts: [(title: String, count: Int)] {
        let counts = Dictionary(grouping: rows) { entry in
            let row = entry.row
            if row.searchText == "link" { return L10n.tr("Bağlantı") }
            if row.searchText == "text" { return L10n.tr("Metin") }
            let extensionName = URL(fileURLWithPath: row.title).pathExtension.lowercased()
            return switch extensionName {
            case "png", "jpg", "jpeg", "heic", "gif", "webp": L10n.tr("Görsel")
            case "pdf", "pages", "doc", "docx", "txt", "md", "rtf": L10n.tr("Belge")
            case "mov", "mp4", "m4v", "avi": L10n.tr("Video")
            default: L10n.tr("Diğer")
            }
        }
        return counts.map { (title: $0.key, count: $0.value.count) }.sorted { $0.title < $1.title }
    }
}
