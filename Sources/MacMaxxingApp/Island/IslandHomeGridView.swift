import AppKit
import MacMaxxingCore
import MacMaxxingWidgetFoundation
import SwiftUI

/// Ana sekmenin satırı: `IslandHomeLayout` öğelerini yan yana dizer. Düzenleme modunda sabit
/// 4 birimlik ızgara, çerçeveli karolar, sürükle-bırak sıralama, boyut / kaldır düğmeleri ve
/// kalan yer için bir "+" karosu gösterir.
struct IslandHomeGridView: View {
    @ObservedObject var model: IslandModel
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.widgetPanelIsLight) private var panelIsLight
    @Environment(\.islandAccent) private var accent

    @State private var draggingID: String?
    @State private var dragOffset: CGFloat = 0
    @State private var showsPicker: Bool

    init(model: IslandModel, showsPicker: Bool = false) {
        self.model = model
        _showsPicker = State(initialValue: showsPicker)
    }

    private static let rowSpace = "islandHomeRow"
    private static let tileRadius: CGFloat = 16

    private var layout: IslandHomeLayout { model.homeLayout }
    private var editing: Bool { model.isEditingHome }
    private var picking: Bool { editing && showsPicker }
    private var rowWidth: CGFloat { IslandLayoutMetrics.compactWidth - 2 * IslandLayoutMetrics.outerPadding }
    private var rowHeight: CGFloat { layout.contentHeight(model.contentHint) }
    private var frames: [CGRect] { editing ? layout.editFrames(width: rowWidth) : layout.frames(width: rowWidth) }
    private var animation: Animation? { IslandMotion.layout }

    var body: some View {
        let frames = frames
        let height = rowHeight
        ZStack(alignment: .topLeading) {
            ForEach(Array(layout.items.enumerated()), id: \.element.id) { index, item in
                if index < frames.count {
                    tile(item, frame: frames[index], height: height)
                }
            }
            if !editing {
                ForEach(layout.items.indices, id: \.self) { index in
                    if layout.hasDivider(after: index), index + 1 < frames.count {
                        IslandColumnDivider()
                            .frame(width: layout.gap(after: index), height: height)
                            .offset(x: frames[index].maxX)
                            .transition(.opacity)
                    }
                }
            }
            if editing {
                editingExtras(frames: frames, height: height)
            }
        }
        .frame(width: rowWidth, height: height, alignment: .topLeading)
        .coordinateSpace(name: Self.rowSpace)
        // Seçici satırın üstüne binmez, onun yerini alır: arkasında okunan içerik kalmaz.
        .opacity(picking ? 0 : 1)
        .scaleEffect(picking ? 0.98 : 1)
        .allowsHitTesting(!picking)
        .overlay(alignment: .topLeading) {
            if picking {
                picker(height: height)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .offset(y: 6)))
            }
        }
        .overlay(alignment: .top) { if editing { editingHeader } }
        .animation(animation, value: layout)
        .animation(animation, value: editing)
        .animation(animation, value: showsPicker)
        .onChange(of: editing) { _, now in if !now { showsPicker = false; draggingID = nil } }
    }

    // MARK: Karo

    @ViewBuilder
    private func tile(_ item: IslandHomeItem, frame: CGRect, height: CGFloat) -> some View {
        let dragging = draggingID == item.id
        ZStack(alignment: .topLeading) {
            // Düzenlemede karo çerçevesi çizildiği için yüzeysiz içerik kenara yapışmasın.
            let inset: CGFloat = editing && !item.kind.hasSurface ? 10 : 0
            content(for: item, width: frame.width - inset * 2, height: height)
                .frame(width: frame.width - inset * 2, height: height, alignment: item.kind.hasSurface ? .topLeading : .leading)
                .padding(.horizontal, inset)
                .allowsHitTesting(!editing)
            if editing {
                // Denetimler öne çıksın diye içerik hafifçe geri çekilir; temaya uyar, içerik görünür kalır.
                RoundedRectangle(cornerRadius: Self.tileRadius, style: .continuous)
                    .fill(IslandTheme.Accent.scrim(panelIsLight: panelIsLight))
                    .frame(width: frame.width, height: height)
                    .allowsHitTesting(false)
                RoundedRectangle(cornerRadius: Self.tileRadius, style: .continuous)
                    .strokeBorder(dragging ? IslandTheme.Text.secondary : IslandTheme.Surface.outline, lineWidth: dragging ? 1.25 : 0.75)
                    .frame(width: frame.width, height: height)
                    .allowsHitTesting(false)
                controls(for: item)
                    .frame(width: frame.width, height: height, alignment: .topTrailing)
            }
        }
        .frame(width: frame.width, height: height, alignment: .topLeading)
        .contentShape(Rectangle())
        .scaleEffect(dragging ? 1.02 : 1)
        .offset(x: frame.minX + (dragging ? dragOffset : 0))
        .zIndex(dragging ? 2 : 0)
        .gesture(dragGesture(for: item), including: Self.dragGestureMask(editing: editing))
    }

    /// Sürükleme yalnızca düzenlemede açılır. Normal modda `.subviews`: karo içeriğinin kendi jestleri
    /// (widget düğmeleri, başlığa tıklayınca detay) çalışır, sürükleme kapalı kalır. `.none` alt
    /// görünümlerin jestlerini de kapattığı için karo içindeki hiçbir düğme tıklanamaz oluyordu.
    static func dragGestureMask(editing: Bool) -> GestureMask { editing ? .all : .subviews }

    @ViewBuilder
    private func content(for item: IslandHomeItem, width: CGFloat, height: CGFloat) -> some View {
        switch item.kind {
        case .player:
            if item.size == .wide {
                IslandMediaPlayerView(model: model, style: .home)
            } else {
                IslandHomeCompactPlayer(model: model)
            }
        case .calendar:
            IslandCalendarView(model: model)
                .frame(maxHeight: .infinity, alignment: .center)
                .islandStagger(3, trigger: model.openCount)
        case .quickSettings:
            IslandQuickSettingsTile(size: item.size, width: width, height: height)
        case .focusTimer:
            IslandFocusTimerTile(size: item.size, width: width, height: height)
        case .package(let id):
            IslandHomePackageTile(packageID: id, width: width, height: height)
        }
    }

    // MARK: Düzenleme

    private func controls(for item: IslandHomeItem) -> some View {
        HStack(spacing: 6) {
            let target = item.size.toggled
            let canResize = layout.canResize(item.kind, to: target)
            chip(
                target == .wide ? "arrow.left.and.right" : "arrow.down.right.and.arrow.up.left",
                label: target == .wide ? L10n.tr("Geniş yap") : L10n.tr("Küçült"),
                enabled: canResize
            ) { model.toggleHomeSize(item.kind) }
            chip("xmark", label: L10n.tr("Kaldır"), enabled: layout.items.count > 1) {
                model.removeHomeItem(item.kind)
            }
        }
        .padding(6)
    }

    private func chip(_ symbol: String, label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .islandFont(IslandTheme.Typography.badge)
                .foregroundStyle(enabled ? IslandTheme.Text.primary : IslandTheme.Text.tertiary)
                .frame(width: 22, height: 22)
                .background(Circle().fill(IslandTheme.Accent.chipFill(panelIsLight: panelIsLight)))
                .overlay(Circle().strokeBorder(IslandTheme.Surface.outline, lineWidth: 0.75))
                .contentShape(Circle())
        }
        .buttonStyle(IslandButtonStyle())
        .disabled(!enabled)
        .accessibilityLabel(Text(verbatim: label))
        .help(label)
    }

    @ViewBuilder
    private func editingExtras(frames: [CGRect], height: CGFloat) -> some View {
        if let add = layout.addTileFrame(width: rowWidth) {
            Button(action: { showsPicker.toggle() }) {
                ZStack {
                    // Kesik çizgi burasının dolu bir karo değil, boş bir yer olduğunu söyler.
                    RoundedRectangle(cornerRadius: Self.tileRadius, style: .continuous)
                        .strokeBorder(IslandTheme.Surface.outline, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
                    ViewThatFits(in: .vertical) {
                        VStack(spacing: 7) { addBadge; addLabels(alignment: .center) }
                        HStack(spacing: 9) { addBadge; addLabels(alignment: .leading) }
                    }
                    .padding(.horizontal, 6)
                }
                .frame(width: add.width, height: height)
                .contentShape(Rectangle())
            }
            .buttonStyle(IslandButtonStyle())
            .offset(x: add.minX)
            .accessibilityLabel(Text(verbatim: L10n.tr("Widget ekle")))
        }
        if let dragging = draggingID, let marker = insertionX(for: dragging, frames: frames) {
            Capsule()
                .fill(IslandTheme.Text.primary)
                .frame(width: 2.5, height: height - 12)
                .offset(x: marker - 1.25, y: 6)
                .allowsHitTesting(false)
        }
    }

    private var addBadge: some View {
        ZStack {
            Circle().fill(accent)
            Image(systemName: "plus")
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(IslandTheme.Accent.onControl)
        }
        .frame(width: 32, height: 32)
        .accessibilityHidden(true)
    }

    private func addLabels(alignment: HorizontalAlignment) -> some View {
        VStack(alignment: alignment, spacing: 1) {
            Text(verbatim: L10n.tr("Widget ekle"))
                .islandFont(IslandTheme.Typography.bodyStrong)
                .foregroundStyle(IslandTheme.Text.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            Text(verbatim: Self.freeSlotsLabel(layout.freeUnits))
                .islandFont(IslandTheme.Typography.caption)
                .foregroundStyle(IslandTheme.Text.secondary)
                .lineLimit(1)
        }
    }

    static func freeSlotsLabel(_ units: Int) -> String {
        switch units {
        case 1: return L10n.tr("1 boş yer")
        case 2: return L10n.tr("2 boş yer")
        default: return L10n.tr("3 boş yer")
        }
    }

    /// Düzenleme başlığındaki yönerge. Satır doluysa ekleme karosu yoktur; ne yapılacağını söyler.
    static func editingHint(for layout: IslandHomeLayout) -> String {
        layout.canAddItem
            ? L10n.tr("Sürükleyerek sırala")
            : L10n.tr("Satır dolu. Eklemek için bir widget'ı küçült veya kaldır.")
    }

    /// Üstteki ince şerit (20 pt'lik dış boşlukta): yönerge ya da seçicide geri düğmesi, ve "Bitti".
    private var editingHeader: some View {
        HStack(spacing: 8) {
            if picking {
                Button(action: { showsPicker = false }) {
                    HStack(spacing: 4) {
                        Image(systemName: "chevron.left")
                            .islandFont(IslandTheme.Typography.badge)
                        Text(verbatim: L10n.tr("Widget ekle"))
                            .islandFont(IslandTheme.Typography.captionBold)
                            .lineLimit(1)
                    }
                    .foregroundStyle(IslandTheme.Text.primary)
                    .frame(height: 18)
                    .contentShape(Rectangle())
                }
                .buttonStyle(IslandButtonStyle())
                .accessibilityLabel(Text(verbatim: L10n.tr("Geri")))
                Text(verbatim: L10n.tr("Eklemek için bir widget'a tıkla"))
                    .islandFont(IslandTheme.Typography.caption)
                    .foregroundStyle(IslandTheme.Text.secondary)
                    .lineLimit(1)
            } else {
                Text(verbatim: Self.editingHint(for: layout))
                    .islandFont(IslandTheme.Typography.caption)
                    .foregroundStyle(layout.canAddItem ? IslandTheme.Text.tertiary : IslandTheme.Text.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button(action: { model.endEditingHome() }) {
                Text(verbatim: L10n.tr("Bitti"))
                    .islandFont(IslandTheme.Typography.captionBold)
                    .foregroundStyle(IslandTheme.Text.primary)
                    .padding(.horizontal, 10)
                    .frame(height: 18)
                    .overlay(IslandCapsuleOutline(color: IslandTheme.Surface.outline))
                    .contentShape(Capsule())
            }
            .buttonStyle(IslandButtonStyle())
        }
        .frame(width: rowWidth, height: 18)
        .offset(y: -(IslandLayoutMetrics.outerPadding - 1))
    }

    // MARK: Sürükleme

    private func dragGesture(for item: IslandHomeItem) -> some Gesture {
        DragGesture(minimumDistance: 6, coordinateSpace: .named(Self.rowSpace))
            .onChanged { value in
                if draggingID != item.id { draggingID = item.id }
                dragOffset = value.translation.width
            }
            .onEnded { value in
                let target = targetIndex(for: item.id, translation: value.translation.width)
                draggingID = nil
                dragOffset = 0
                model.moveHomeItem(item.kind, toIndex: target)
            }
    }

    /// Sürüklenen karonun merkezinin solunda kalan diğer öğe sayısı = yeni sıra.
    private func targetIndex(for id: String, translation: CGFloat) -> Int {
        let frames = layout.editFrames(width: rowWidth)
        guard let from = layout.items.firstIndex(where: { $0.id == id }), from < frames.count else { return 0 }
        let center = frames[from].midX + translation
        return layout.items.indices.filter { $0 != from && frames[$0].midX < center }.count
    }

    private func insertionX(for id: String, frames: [CGRect]) -> CGFloat? {
        guard let from = layout.items.firstIndex(where: { $0.id == id }) else { return nil }
        let target = targetIndex(for: id, translation: dragOffset)
        let others = layout.items.indices.filter { $0 != from }
        guard !others.isEmpty, frames.count == layout.items.count else { return nil }
        if target >= others.count { return frames[others[others.count - 1]].maxX + IslandHomeLayout.gap / 2 }
        return frames[others[target]].minX - IslandHomeLayout.gap / 2
    }

    // MARK: Seçici

    private func picker(height: CGFloat) -> some View {
        IslandHomePickerContent(model: model, width: rowWidth, height: height) { showsPicker = false }
    }
}

/// Küçük oynatıcı (1 birim): kapak + başlık, altında önceki / oynat / sonraki.
struct IslandHomeCompactPlayer: View {
    @ObservedObject var model: IslandModel
    @Environment(\.widgetPanelIsLight) private var panelIsLight

    private var snapshot: NowPlayingSnapshot? { model.nowPlaying ?? model.lastPlayed }
    private var isPlaying: Bool { model.nowPlaying?.state == .playing }

    var body: some View {
        if snapshot == nil {
            IslandMediaIdleView(model: model, artworkSize: 48)
        } else {
            player
        }
    }

    private var player: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .center, spacing: 9) {
                artwork
                VStack(alignment: .leading, spacing: 1) {
                    Text(verbatim: snapshot?.title ?? L10n.tr("Şu an çalan bir şey yok"))
                        .islandFont(IslandTheme.Typography.bodyStrong)
                        .foregroundStyle(IslandTheme.Text.primary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)
                    if let artist = snapshot?.artist ?? snapshot?.albumTitle {
                        Text(verbatim: artist)
                            .islandFont(IslandTheme.Typography.caption)
                            .foregroundStyle(IslandTheme.Text.secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
            }
            transport
        }
    }

    private var artwork: some View {
        let shape = RoundedRectangle(cornerRadius: IslandTheme.Radius.control, style: .continuous)
        return ZStack {
            if let artwork = model.artwork {
                Image(nsImage: artwork).resizable().aspectRatio(contentMode: .fill)
            } else {
                Rectangle().fill(IslandTheme.Surface.fill)
                Image(systemName: "music.note")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(IslandTheme.Text.tertiary)
            }
        }
        .frame(width: 48, height: 48)
        .clipShape(shape)
        .overlay(shape.strokeBorder(WidgetInk.fg(0.14), lineWidth: 0.5))
        .opacity(isPlaying ? 1 : 0.72)
        .accessibilityHidden(true)
    }

    private var transport: some View {
        HStack(spacing: 14) {
            Spacer(minLength: 0)
            IslandIconButton(symbol: "backward.fill", size: 14, label: L10n.tr("Önceki")) { model.previous() }
            Button(action: { model.togglePlayPause() }) {
                ZStack {
                    Circle().fill(WidgetInk.fg(0.94))
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .islandFont(IslandTheme.Typography.bodyBold)
                        .foregroundStyle(IslandTheme.Accent.onControlFill(panelIsLight: panelIsLight))
                        .offset(x: isPlaying ? 0 : 1)
                }
                .frame(width: 32, height: 32)
            }
            .buttonStyle(IslandButtonStyle())
            .accessibilityLabel(isPlaying ? L10n.tr("Duraklat") : L10n.tr("Oynat"))
            IslandIconButton(symbol: "forward.fill", size: 14, label: L10n.tr("Sonraki")) { model.next() }
            Spacer(minLength: 0)
        }
    }
}

/// Paket widgetının Ana karosu: paketin gerçek tarifi, izin verilen boyutlardan karoya en yakın
/// en-boy oranlı olanla çizilir ve karoya sığacak kadar küçültülür.
struct IslandHomePackageTile: View {
    @Environment(\.packageWidgetHost) private var host
    /// Ayarlardaki widget özelleştirmeleri; karo, dashboard kartlarıyla aynı renk ve opaklığı okur.
    @Environment(\.dashboardWidgetPreferences) private var widgetPreferences
    let packageID: WidgetPackageID
    let width: CGFloat
    let height: CGFloat

    private var instance: WidgetInstanceID {
        WidgetInstanceID(pageID: IslandHomeLayout.hostPageID, widget: .package(packageID))
    }

    var body: some View {
        let fit = Self.fit(allowed: allowedSizes, width: width, height: height)
        PackageWidgetInstanceView(instance: instance, size: fit.size, appearance: appearance, onOpenDetails: {
            IslandModel.shared.openPackageDetail(instance)
        })
            .frame(width: width / fit.scale, height: height / fit.scale)
            .scaleEffect(fit.scale, anchor: .topLeading)
            .frame(width: width, height: height, alignment: .topLeading)
    }

    /// `widgetPreferences[.package(id)]`: paket widget'ın rengi, opaklığı ve yazı boyutu. Kayıt yoksa
    /// varsayılan tercihler geçilir ki kart, dashboard'daki gibi ayarları her zaman uygulasın.
    private var appearance: WidgetPreferences {
        widgetPreferences[.package(packageID)] ?? WidgetPreferences()
    }

    private var allowedSizes: [AppWidgetSize] {
        let sizes = host?.record(for: packageID)?.envelope.manifest.presentation.allowedSizes ?? []
        return sizes.isEmpty ? [.twoByTwo] : sizes
    }

    /// Bu orandan fazla küçülen tarifler cezalandırılır; 146 pt'lik ada karosunda 2x2 (171 pt)
    /// %85'e iner ve okunur kalır, 4x4 gibi tarifler ise %42'ye düşüp okunmaz olur.
    static let minimumScale: CGFloat = 0.75

    /// Karoya en uygun tarif boyutu ve küçültme oranı (en çok 1). Karoyu dolduran tarif kazanır:
    /// küçük 1x1 tarifi 146 pt'lik karonun yalnızca üçte birini kaplarken 2x2 tarifi %85
    /// ölçekle tamamını doldurur; aşırı küçülme ve en-boy uyumsuzluğu puan düşürür.
    static func fit(allowed: [AppWidgetSize], width: CGFloat, height: CGFloat) -> (size: AppWidgetSize, scale: CGFloat) {
        let unit = CGFloat(NotchPanelLayout.dashboardGridRowHeight)
        let gap = CGFloat(NotchPanelLayout.dashboardGridRowSpacing)
        func frame(_ size: AppWidgetSize) -> CGSize {
            let span = WidgetGridLayout.span(for: size)
            return CGSize(
                width: CGFloat(span.columns) * unit + CGFloat(span.columns - 1) * gap,
                height: CGFloat(span.rows) * unit + CGFloat(span.rows - 1) * gap
            )
        }
        var best: (size: AppWidgetSize, scale: CGFloat, score: CGFloat)?
        for size in allowed {
            let f = frame(size)
            let scale = min(1, width / f.width, height / f.height)
            let aspect = abs(log((width / height) / (f.width / f.height)))
            let coverage = (f.width * scale * f.height * scale) / (width * height)
            let shrink = scale < Self.minimumScale ? log(Self.minimumScale / scale) : 0
            let score = aspect * 2 + (1 - coverage) + shrink * 2
            if best == nil || score < best!.score { best = (size, scale, score) }
        }
        let result = best ?? (AppWidgetSize.twoByTwo, 1, 0)
        return (result.size, max(result.scale, 0.1))
    }
}

/// Eklenebilir widgetlar: kullanılmayan yerleşikler ve kurulu paketler.
struct IslandHomePickerContent: View {
    @ObservedObject var model: IslandModel
    @Environment(\.packageWidgetHost) private var host
    let width: CGFloat
    let height: CGFloat
    let onPicked: () -> Void

    private var choices: [IslandHomePicker.Choice] {
        var result: [IslandHomePicker.Choice] = []
        if !model.homeLayout.contains(.player) {
            result.append(.init(kind: .player, title: L10n.tr("Oynatıcı"), symbol: "play.circle.fill"))
        }
        if !model.homeLayout.contains(.calendar) {
            result.append(.init(kind: .calendar, title: L10n.tr("Takvim"), symbol: "calendar"))
        }
        if !model.homeLayout.contains(.quickSettings) {
            result.append(.init(kind: .quickSettings, title: L10n.tr("Hızlı ayarlar"), symbol: "switch.2"))
        }
        if !model.homeLayout.contains(.focusTimer) {
            result.append(.init(kind: .focusTimer, title: L10n.tr("Odak zamanlayıcısı"), symbol: "timer"))
        }
        let packages: [IslandHomePicker.Choice] = (host?.presentations.keys.sorted { $0.rawValue < $1.rawValue } ?? []).compactMap { id in
            guard !model.homeLayout.contains(.package(id)) else { return nil }
            let presentation = host?.record(for: id).map { PackageWidgetLocale.presentation(of: $0.envelope) }
                ?? host?.presentations[id]
            guard let presentation else { return nil }
            return .init(kind: .package(id), title: presentation.title, symbol: presentation.systemImageName)
        }
        return result + packages.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    var body: some View {
        IslandHomePicker(
            choices: choices,
            width: width,
            height: height,
            onPick: { kind in
                model.addHomeItem(kind)
                onPicked()
            },
            onOpenLibrary: model.onRequestWidgetLibrary
        )
    }
}

/// Düzenleme satırının yerini alan seçim ızgarası. Sığmayan satırlar kesilmez, alta doğru solar.
struct IslandHomePicker: View {
    struct Choice: Identifiable {
        let kind: IslandHomeKind
        let title: String
        let symbol: String
        var id: String { kind.storageKey }
    }

    static let columns = 4
    static let itemHeight: CGFloat = 40
    static let spacing: CGFloat = 8
    private static let fadeHeight: CGFloat = 20

    let choices: [Choice]
    let width: CGFloat
    let height: CGFloat
    let onPick: (IslandHomeKind) -> Void
    /// Kurulu olmayan widgetlar için listenin sonundaki Widget Kütüphanesi bağlantısı.
    var onOpenLibrary: (() -> Void)?

    private var itemCount: Int { choices.count + (onOpenLibrary == nil ? 0 : 1) }

    private var overflows: Bool {
        let rows = CGFloat((itemCount + Self.columns - 1) / Self.columns)
        return rows * Self.itemHeight + max(rows - 1, 0) * Self.spacing > height
    }

    var body: some View {
        Group {
            if itemCount == 0 {
                Text(verbatim: L10n.tr("Eklenecek başka widget yok"))
                    .islandFont(IslandTheme.Typography.body)
                    .foregroundStyle(IslandTheme.Text.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: Self.spacing), count: Self.columns),
                        spacing: Self.spacing
                    ) {
                        ForEach(choices) { item($0) }
                        if let onOpenLibrary { libraryItem(onOpenLibrary) }
                    }
                    .padding(.bottom, overflows ? Self.fadeHeight : 0)
                }
                .scrollDisabled(!overflows)
                .mask { fadeMask }
            }
        }
        .frame(width: width, height: height, alignment: .topLeading)
    }

    @ViewBuilder
    private var fadeMask: some View {
        if overflows {
            VStack(spacing: 0) {
                Color.black
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: Self.fadeHeight)
            }
        } else {
            Color.black
        }
    }

    private func item(_ choice: Choice) -> some View {
        Button(action: { onPick(choice.kind) }) {
            label(title: choice.title, symbol: choice.symbol, trailing: "plus")
        }
        .buttonStyle(IslandButtonStyle())
        .accessibilityLabel(Text(verbatim: choice.title))
        .accessibilityHint(Text(verbatim: L10n.tr("Widget ekle")))
        .help(choice.title)
    }

    private func libraryItem(_ action: @escaping () -> Void) -> some View {
        let title = L10n.tr("Widget Kütüphanesi")
        return Button(action: action) {
            label(title: title, symbol: "square.grid.2x2", trailing: "arrow.up.right")
        }
        .buttonStyle(IslandButtonStyle())
        .accessibilityLabel(Text(verbatim: title))
        .help(title)
    }

    private func label(title: String, symbol: String, trailing: String) -> some View {
        HStack(spacing: 7) {
            Image(systemName: symbol)
                .islandFont(IslandTheme.Typography.headlineMedium)
                .foregroundStyle(IslandTheme.Text.secondary)
                .frame(width: 18)
            Text(verbatim: title)
                .islandFont(IslandTheme.Typography.bodyStrong)
                .foregroundStyle(IslandTheme.Text.primary)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
                .truncationMode(.tail)
            Spacer(minLength: 0)
            Image(systemName: trailing)
                .islandFont(IslandTheme.Typography.microBold)
                .foregroundStyle(IslandTheme.Text.tertiary)
        }
        .padding(.horizontal, 10)
        .frame(height: Self.itemHeight)
        .overlay(
            RoundedRectangle(cornerRadius: IslandTheme.Radius.control + 2, style: .continuous)
                .strokeBorder(IslandTheme.Surface.hairline, lineWidth: 0.75)
        )
        .contentShape(Rectangle())
    }
}
