import AppKit
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import SwiftUI

/// Pano Geçmişi detayı: arama alanı, tür ve etiket süzgeçleri ve tıklayınca kopyalanan satırlar.
/// Veri, `clipboard.history` yeteneğinin son listesinden gelir; kopyalama eylemleri yeteneğin
/// `copy` ve `copyCleanLink`, etiketler `setTags` yöntemine gider (kullanıcı eylemi).
struct ClipboardHistoryDetailView: View {
    var title = L10n.text(.widgetClipboardHistoryTitle)
    var symbol = "doc.on.clipboard"
    let entries: [ClipboardHistoryEntry]
    /// Searching is a widget setting (`showSearch`, on by default).
    var showsSearch = true
    let onCopy: (String) async -> Bool
    let onCopyCleanLink: (String) async -> Bool
    /// Replaces an entry's labels; false when the capability refused.
    var onSetTags: (String, [String]) async -> Bool = { _, _ in false }
    let onClose: () -> Void
    /// Preview/test hook: start with this filter.
    var initialFilter = ClipboardListFilter()
    /// Preview/test hook: open the new-label prompt for the first row.
    var showsTagPromptInitially = false

    @State private var copiedRowID: String?
    @State private var filter = ClipboardListFilter()
    /// Labels just written, shown until the next poll brings the stored value.
    @State private var pendingTags: [String: [String]] = [:]
    @State private var tagPromptRowID: String?
    @State private var newTagText = ""
    @State private var didApplyInitialState = false

    private var state: DetailWidgetState { entries.isEmpty ? .empty : .available }
    private var accent: Color { state.tint }

    /// A list row plus the entry it came from (the row needs the kind, pin state, labels and time).
    private struct DetailRow: Identifiable {
        let entry: ClipboardHistoryEntry
        let value: HistoryDetailRowValue
        var id: String { value.id }
    }

    private var rows: [DetailRow] {
        entries.compactMap { source in
            var entry = source
            if let pending = pendingTags[source.id] { entry.tags = pending }
            let value = HistoryDetailRowValue(
                id: entry.id,
                title: entry.title,
                value: Self.kindText(entry.kind),
                detail: entry.detail,
                searchText: entry.title
            )
            guard !value.title.isEmpty, !value.value.isEmpty else { return nil }
            return DetailRow(entry: entry, value: value)
        }
    }

    /// Every label in use, alphabetically.
    private var allTags: [String] { ClipboardTagPolicy.distinct(rows.map(\.entry.tags)) }

    /// The active filter; a tag chip whose label no longer exists is ignored.
    private var activeFilter: ClipboardListFilter {
        var result = filter
        if let tag = result.tag, !ClipboardTagPolicy.contains(allTags, tag) { result.tag = nil }
        return result
    }

    private var filteredClipboardRows: [DetailRow] {
        let current = activeFilter
        return rows.filter { current.matches($0.entry, kindLabel: $0.value.value) }
    }

    private static func kindText(_ kind: String) -> String {
        switch kind {
        case "file": return L10n.tr("Dosya")
        case "image": return L10n.tr("Görsel")
        case "link": return L10n.tr("Bağlantı")
        default: return L10n.tr("Metin")
        }
    }

    private static func kindSymbol(_ kind: String) -> String {
        switch kind {
        case "file": return "doc"
        case "image": return "photo"
        case "link": return "link"
        default: return "text.alignleft"
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            popupHeader

            if rows.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "doc.on.clipboard")
                        .font(.system(size: 26, weight: .semibold))
                        .foregroundStyle(accent.opacity(0.5))
                    Text(verbatim: L10n.tr("Pano boş"))
                        .detailFont(size: 15, weight: .bold)
                        .foregroundStyle(WidgetInk.fg(0.58))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                if showsSearch {
                    clipboardSearchField
                }
                filterChips

                if filteredClipboardRows.isEmpty {
                    VStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 20, weight: .semibold))
                            .foregroundStyle(accent.opacity(0.56))
                        Text(verbatim: L10n.tr("Sonuç bulunamadı"))
                            .detailFont(size: 14, weight: .bold)
                            .foregroundStyle(WidgetInk.fg(0.62))
                        Text(verbatim: L10n.tr("Farklı bir kelime deneyin"))
                            .detailFont(size: 11, weight: .semibold)
                            .foregroundStyle(WidgetInk.fg(0.36))
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                } else {
                    ShelfSnappedList(minimumRowHeight: 62, spacing: 8) { rowHeight in
                        ForEach(filteredClipboardRows) { row in
                            Button {
                                copyClipboardRow(row.value)
                            } label: {
                                HistoryClipboardCopyRow(
                                    row: row.value,
                                    accent: accent,
                                    isCopied: copiedRowID == row.id,
                                    symbol: Self.kindSymbol(row.entry.kind),
                                    isPinned: row.entry.pinned,
                                    date: row.entry.copiedAt,
                                    height: rowHeight,
                                    tags: row.entry.tags
                                )
                            }
                            .buttonStyle(.plain)
                            .appInteractiveHover()
                            .accessibilityLabel(L10n.tr("Pano öğesini kopyala"))
                            .help(L10n.tr("Kopyalamak için tıkla"))
                            .contextMenu { rowMenu(row) }
                        }
                    }
                }
            }
        }
        .overlay {
            if tagPromptRowID != nil {
                ClipboardTagPrompt(
                    accent: accent,
                    text: $newTagText,
                    onSubmit: submitNewTag,
                    onCancel: { tagPromptRowID = nil; newTagText = "" }
                )
                .transition(.opacity)
            }
        }
        .onChange(of: entries) { _, _ in pendingTags.removeAll() }
        .onAppear {
            guard !didApplyInitialState else { return }
            didApplyInitialState = true
            filter = initialFilter
            if showsTagPromptInitially { tagPromptRowID = rows.first?.id }
        }
    }

    // MARK: Row menu

    @ViewBuilder
    private func rowMenu(_ row: DetailRow) -> some View {
        Button(L10n.tr("Temiz bağlantıyı kopyala")) {
            Task { @MainActor in
                let copied = await onCopyCleanLink(row.id)
                if !copied { NSSound.beep() }
            }
        }
        Menu(L10n.tr("Etiketler")) {
            ForEach(allTags, id: \.self) { tag in
                let isOn = ClipboardTagPolicy.contains(row.entry.tags, tag)
                Toggle(tag, isOn: Binding(
                    get: { isOn },
                    set: { _ in applyTags(ClipboardTagPolicy.toggled(row.entry.tags, tag), to: row.id) }
                ))
                .disabled(!isOn && row.entry.tags.count >= ClipboardTagPolicy.maximumPerItem)
            }
            if !allTags.isEmpty { Divider() }
            Button(L10n.tr("Yeni etiket…")) {
                newTagText = ""
                tagPromptRowID = row.id
            }
            .disabled(row.entry.tags.count >= ClipboardTagPolicy.maximumPerItem)
            if !row.entry.tags.isEmpty {
                Button(L10n.tr("Etiketleri temizle")) { applyTags([], to: row.id) }
            }
        }
    }

    private func applyTags(_ tags: [String], to id: String) {
        let cleaned = ClipboardTagPolicy.normalize(tags)
        pendingTags[id] = cleaned
        Task { @MainActor in
            if await !onSetTags(id, cleaned) {
                pendingTags[id] = nil
                NSSound.beep()
            }
        }
    }

    private func submitNewTag() {
        guard let id = tagPromptRowID, let tag = ClipboardTagPolicy.cleaned(newTagText),
              let row = rows.first(where: { $0.id == id }) else { return }
        tagPromptRowID = nil
        newTagText = ""
        applyTags(ClipboardTagPolicy.normalize(row.entry.tags + [tag]), to: id)
    }

    // MARK: Filter chips

    private var filterChips: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(ClipboardTypeFilter.allCases, id: \.self) { type in
                    ClipboardFilterChip(title: type.title, isSelected: activeFilter.type == type, accent: accent) {
                        filter.type = type
                    }
                }
                if !allTags.isEmpty {
                    Rectangle()
                        .fill(WidgetInk.fg(0.14))
                        .frame(width: 1, height: 14)
                        .padding(.horizontal, 3)
                        .accessibilityHidden(true)
                    ForEach(allTags, id: \.self) { tag in
                        let isSelected = activeFilter.tag.map { ClipboardTagPolicy.key($0) == ClipboardTagPolicy.key(tag) } ?? false
                        ClipboardFilterChip(title: "#\(tag)", isSelected: isSelected, accent: accent, maximumWidth: 140) {
                            filter.tag = isSelected ? nil : tag
                        }
                    }
                }
            }
            .padding(.vertical, 1)
        }
        .frame(height: 26)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(L10n.tr("Pano süzgeçleri"))
    }

    private var clipboardSearchField: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(accent.opacity(0.76))

            TextField(L10n.tr("Pano geçmişinde ara"), text: $filter.query)
                .textFieldStyle(.plain)
                .appInteractiveHover(scale: 1.006, cornerRadius: 8)
                .detailFont(size: 12, weight: .semibold)
                .foregroundStyle(WidgetInk.fg(0.88))

            Text("\(filteredClipboardRows.count)")
                .detailFont(size: 11, weight: .bold)
                .monospacedDigit()
                .foregroundStyle(WidgetInk.fg(0.42))

            if !filter.query.isEmpty {
                Button {
                    filter.query = ""
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(WidgetInk.fg(0.42))
                }
                .buttonStyle(.plain)
                .appInteractiveHover()
                .accessibilityLabel(L10n.tr("Aramayı temizle"))
                .help(L10n.tr("Aramayı temizle"))
            }
        }
        .padding(.horizontal, 12)
        .frame(height: 36)
        .background(HistoryCardBackground(cornerRadius: 12, accent: accent, intensity: 0.045))
        .accessibilityElement(children: .contain)
    }

    private var popupHeader: some View {
        WidgetDetailHeader(
            icon: symbol,
            title: title,
            subtitle: L10n.text(.widgetClipboardHistorySummary),
            statusTitle: state.statusTitle,
            statusIcon: state.statusIcon,
            tint: accent,
            onClose: onClose
        )
    }

    private func copyClipboardRow(_ row: HistoryDetailRowValue) {
        Task { @MainActor in
            guard await onCopy(row.id) else { return }
            withAnimation(.easeOut(duration: 0.12)) {
                copiedRowID = row.id
            }
            try? await Task.sleep(for: .milliseconds(900))
            guard copiedRowID == row.id else {
                return
            }

            withAnimation(.easeIn(duration: 0.18)) {
                copiedRowID = nil
            }
        }
    }
}

/// A filter chip: thin, low-contrast outline; the selected state shows in the outline and text
/// colour only (no filled box).
private struct ClipboardFilterChip: View {
    let title: String
    let isSelected: Bool
    let accent: Color
    var maximumWidth: CGFloat?
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(verbatim: title)
                .detailFont(size: 11, weight: .semibold)
                .lineLimit(1)
                .truncationMode(.tail)
                .foregroundStyle(isSelected ? AnyShapeStyle(accent) : AnyShapeStyle(WidgetInk.fg(0.58)))
                .padding(.horizontal, 10)
                .frame(maxWidth: maximumWidth)
                .frame(height: 24)
                .overlay(
                    Capsule().strokeBorder(
                        isSelected ? AnyShapeStyle(accent.opacity(0.8)) : AnyShapeStyle(WidgetInk.fg(0.16)), lineWidth: 0.75
                    )
                )
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .appInteractiveHover()
        .accessibilityLabel(title)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

/// The small "Yeni etiket" prompt: a neutral dark card over a scrim, inside the detail.
private struct ClipboardTagPrompt: View {
    let accent: Color
    @Binding var text: String
    let onSubmit: () -> Void
    let onCancel: () -> Void
    @FocusState private var focused: Bool

    private var canSubmit: Bool { ClipboardTagPolicy.cleaned(text) != nil }

    var body: some View {
        ZStack {
            Color.black.opacity(0.38)
                .contentShape(Rectangle())
                .onTapGesture(perform: onCancel)
            VStack(alignment: .leading, spacing: 10) {
                Text(verbatim: L10n.tr("Yeni etiket"))
                    .detailFont(size: 13, weight: .bold)
                    .foregroundStyle(WidgetInk.fg(0.92))
                TextField(L10n.tr("Etiket adı"), text: $text)
                    .textFieldStyle(.plain)
                    .detailFont(size: 12, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.9))
                    .focused($focused)
                    .onSubmit { if canSubmit { onSubmit() } }
                    .onChange(of: text) { _, value in
                        if value.count > ClipboardTagPolicy.maximumLength {
                            text = String(value.prefix(ClipboardTagPolicy.maximumLength))
                        }
                    }
                    .padding(.horizontal, 10)
                    .frame(height: 32)
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(WidgetInk.fg(0.2), lineWidth: 0.75))
                Text(verbatim: L10n.tr("En fazla 24 karakter; her öğeye en çok 5 etiket."))
                    .detailFont(size: 10, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.42))
                    .fixedSize(horizontal: false, vertical: true)
                HStack(spacing: 8) {
                    Spacer(minLength: 0)
                    promptButton(L10n.tr("Vazgeç"), isPrimary: false, action: onCancel)
                    promptButton(L10n.tr("Ekle"), isPrimary: true, action: onSubmit)
                        .disabled(!canSubmit)
                        .opacity(canSubmit ? 1 : 0.45)
                }
            }
            .padding(16)
            .frame(width: 300)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Color(white: 0.11)))
            .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).strokeBorder(WidgetInk.fg(0.16), lineWidth: 0.75))
        }
        .onAppear { focused = true }
        .onExitCommand(perform: onCancel)
        .accessibilityElement(children: .contain)
    }

    private func promptButton(_ title: String, isPrimary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(verbatim: title)
                .detailFont(size: 11, weight: .semibold)
                .foregroundStyle(isPrimary ? AnyShapeStyle(accent) : AnyShapeStyle(WidgetInk.fg(0.6)))
                .padding(.horizontal, 12)
                .frame(height: 26)
                .overlay(Capsule().strokeBorder(
                    isPrimary ? AnyShapeStyle(accent.opacity(0.8)) : AnyShapeStyle(WidgetInk.fg(0.16)), lineWidth: 0.75
                ))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .appInteractiveHover()
    }
}
