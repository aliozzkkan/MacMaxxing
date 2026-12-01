import AppKit
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import SwiftUI

/// Eylemler: yeteneğin yöntemleri (`preview`, `trash`, `requestFolderAccess`) ve ana makinenin
/// eski dosya eylemleri (Finder, pano, metin okuma).
struct ScreenshotShelfDetailActions {
    var preview: (ScreenshotDetailItem) -> Void = { _ in }
    var readText: (String) -> Void = { _ in }
    var reveal: (String) -> Void = { _ in }
    var copyImage: (String) async -> Bool = { _ in false }
    var copyPath: (String) -> Void = { _ in }
    var trash: (ScreenshotDetailItem) async -> Bool = { _ in false }
    var requestAccess: () async -> Void = {}
    var retry: () async -> Void = {}
    /// Eski popup'taki `ScreenshotHistoryReader.actionablePath`: yalnız kesin yok olan dosya eylemlerini gizler.
    var actionablePath: (String) -> String? = { $0 }
}

/// Ekran Görüntüsü Rafı detayı: taranan klasör durumu ve seçilebilir görüntü satırları.
struct ScreenshotShelfDetailView: View {
    var title = L10n.text(.widgetScreenshotsTitle)
    var symbol = "photo.on.rectangle"
    let items: [ScreenshotDetailItem]
    let scanStatus: ScreenshotScanStatus
    let actions: ScreenshotShelfDetailActions
    let onClose: () -> Void

    @State private var selectedScreenshotRowID: String?

    private var state: DetailWidgetState {
        if scanStatus.isReady { return items.isEmpty ? .empty : .available }
        return scanStatus.needsFolderPermission ? .needsPermission : .unavailable
    }

    private var accent: Color { state.tint }

    /// "Desktop": the folder the screenshot lives in, without the long path.
    private static func folderName(of path: String) -> String {
        URL(fileURLWithPath: path).deletingLastPathComponent().lastPathComponent
    }

    private var statusText: String {
        if !scanStatus.isReady { return scanStatus.title }
        return state.statusTitle
    }

    private var screenshotFileRows: [(item: ScreenshotDetailItem, row: HistoryDetailRowValue)] {
        items.map { item in
            (item, HistoryDetailRowValue(
                id: item.id, title: item.name, value: L10n.tr("Ekran görüntüsü"), detail: item.path
            ))
        }.filter { !$0.row.title.isEmpty }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            popupHeader

            if !scanStatus.isReady {
                screenshotFolderStatus(scanStatus)
            }

            HStack {
                Text(verbatim: L10n.tr("Ekran görüntüsü"))
                    .detailFont(size: 13, weight: .bold)
                Spacer()
            }
            .foregroundStyle(WidgetInk.fg(0.76))

            if screenshotFileRows.isEmpty && scanStatus.isReady {
                Text(L10n.tr("Ekran görüntüsü yok"))
                    .detailFont(size: 13, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.55))
                    .frame(maxWidth: .infinity, minHeight: 100)
            }
            ShelfSnappedList(minimumRowHeight: 72, spacing: 8) { rowHeight in
                    ForEach(screenshotFileRows, id: \.row.id) { entry in
                        let row = entry.row
                        HistoryScreenshotRow(
                            row: row,
                            accent: accent,
                            isSelected: selectedScreenshotRowID == row.id,
                            dateText: ShelfDetailFormat.dayTime(entry.item.modifiedAt),
                            folderText: Self.folderName(of: entry.item.path),
                            sizeText: ShelfDetailFormat.fileSummary(path: entry.item.path),
                            height: rowHeight,
                            onThumbnailDoubleClick: {
                                selectScreenshot(row)
                                guard let path = actions.actionablePath(entry.item.path) else {
                                    return
                                }
                                actions.preview(entry.item)
                            }
                        )
                        .onTapGesture {
                            selectScreenshot(row)
                        }
                        .appInteractiveHover(scale: 1.008, cornerRadius: 12)
                        .contextMenu {
                            screenshotContextMenu(for: entry.item, row: row)
                        }
                        .accessibilityElement(children: .combine)
                        .accessibilityLabel(L10n.tr("\(row.title), ekran görüntüsü"))
                        .accessibilityAddTraits(selectedScreenshotRowID == row.id ? .isSelected : [])
                        .accessibilityAction {
                            selectScreenshot(row)
                        }
                        .help(L10n.tr("Seçmek için tıkla; küçük görsele çift tıklayarak Preview’da aç"))
                    }
            }
            .frame(maxHeight: .infinity)
        }
    }

    private func screenshotFolderStatus(_ status: ScreenshotScanStatus) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(status.title)
                .detailFont(size: 13, weight: .bold)
            if let explanation = status.explanation {
                Text(explanation)
                    .detailFont(size: 11, weight: .medium)
                    .foregroundStyle(WidgetInk.fg(0.65))
                    .fixedSize(horizontal: false, vertical: true)
            }
            if case .unavailable(let directory, _) = status {
                Text(directory)
                    .font(.system(size: 10, weight: .medium, design: .monospaced))
                    .foregroundStyle(WidgetInk.fg(0.5))
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .textSelection(.enabled)
                HStack(spacing: 10) {
                    if status.needsFolderPermission {
                        Button(L10n.tr("Erişim Ver")) {
                            Task { @MainActor in await actions.requestAccess() }
                        }
                    }
                    Button(L10n.tr("Yeniden dene")) {
                        Task { @MainActor in await actions.retry() }
                    }
                }
                .buttonStyle(AppWindowButtonStyle())
            }
        }
        .foregroundStyle(WidgetInk.fg(0.9))
    }

    private var popupHeader: some View {
        WidgetDetailHeader(
            icon: symbol,
            title: title,
            subtitle: items.isEmpty
                ? L10n.text(.widgetScreenshotsSummary)
                : L10n.tr("Rafta \(items.count) ekran görüntüsü var"),
            statusTitle: statusText,
            statusIcon: state.statusIcon,
            tint: accent,
            onClose: onClose
        )
    }

    private func selectScreenshot(_ row: HistoryDetailRowValue) {
        withAnimation(.spring(response: 0.22, dampingFraction: 0.82)) {
            selectedScreenshotRowID = row.id
        }
    }

    @ViewBuilder
    private func screenshotContextMenu(for item: ScreenshotDetailItem, row: HistoryDetailRowValue) -> some View {
        if let path = actions.actionablePath(item.path) {
            Button(L10n.tr("Metin ve QR oku")) {
                actions.readText(path)
            }

            Button {
                selectScreenshot(row)
                actions.preview(item)
            } label: {
                Label(L10n.tr("Önizle"), systemImage: "eye")
            }

            Button {
                selectScreenshot(row)
                actions.reveal(path)
            } label: {
                Label(L10n.tr("Finder'da Göster"), systemImage: "folder")
            }

            Divider()

            Button {
                selectScreenshot(row)
                Task {
                    if await actions.copyImage(path) == false {
                        NSSound.beep()
                    }
                }
            } label: {
                Label(L10n.tr("Görseli Kopyala"), systemImage: "doc.on.doc")
            }

            Button {
                selectScreenshot(row)
                actions.copyPath(path)
            } label: {
                Label(L10n.tr("Dosya Yolunu Kopyala"), systemImage: "link")
            }

            Divider()

            Button(role: .destructive) {
                // Bağlam menüsü kapanırken ana paneli eşzamanlı yenilemek AppKit'in
                // menü eylemini yarıda kesebiliyor. Silmeyi bir sonraki döngüye bırak.
                Task { @MainActor in
                    _ = await actions.trash(item)
                }
            } label: {
                Label(L10n.tr("Çöp Sepetine Taşı"), systemImage: "trash")
            }
        } else {
            Text(verbatim: L10n.tr("Dosya bulunamadı"))
        }
    }
}
