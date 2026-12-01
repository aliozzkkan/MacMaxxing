import AppKit
import MacMaxxingCore
import SwiftUI
import UniformTypeIdentifiers

// Component Kit wave B parts: images, files and media. Content never enters script state:
// parts receive a handle and look the content up through `widgetContentResolver`.

// MARK: - Host bridges

/// What a drop delivers before the host registers it.
public enum WidgetDroppedContent {
    case file(URL)
    case url(URL)
    case text(String)
    case image(NSImage)

    public var kind: WidgetDropKind {
        switch self {
        case .file: .file
        case .url: .url
        case .text: .text
        case .image: .image
        }
    }
}

/// Registers dropped content in the host's content store and returns its handle (nil: refused).
public typealias WidgetDropRegistrar = @MainActor (WidgetDroppedContent) -> String?

private struct WidgetDropRegistrarKey: EnvironmentKey {
    static var defaultValue: WidgetDropRegistrar? { nil }
}

/// Host-side text editing for a content handle (`WidgetContent.text`).
@MainActor
public protocol WidgetContentEditing: WidgetContentResolving {
    @discardableResult
    func setText(_ text: String, for handle: String) -> Bool
}

public extension EnvironmentValues {
    var widgetDropRegistrar: WidgetDropRegistrar? {
        get { self[WidgetDropRegistrarKey.self] }
        set { self[WidgetDropRegistrarKey.self] = newValue }
    }
}

// MARK: - Pure logic (unit tested)

enum ComponentKitMedia {
    /// The drag provider for a handle's file; nil (no drag) when the handle has no file URL.
    @MainActor
    static func dragProvider(handle: String, resolver: (any WidgetContentResolving)?) -> NSItemProvider? {
        guard let url = resolver?.fileURL(for: handle) else { return nil }
        return NSItemProvider(contentsOf: url)
    }

    /// Registers every dropped item the target accepts and builds the action payload
    /// `{"items": [{"kind","handle","name"?}], "text"?}`. Nil when nothing was accepted.
    @MainActor
    static func dropPayload(
        _ contents: [WidgetDroppedContent], accepts: [WidgetDropKind], register: WidgetDropRegistrar
    ) -> JSONValue? {
        var items: [JSONValue] = []
        var texts: [String] = []
        for content in contents where accepts.contains(content.kind) {
            guard let handle = register(content) else { continue }
            var item: [String: JSONValue] = ["kind": .string(content.kind.rawValue), "handle": .string(handle)]
            switch content {
            case .file(let url):
                item["name"] = .string(url.lastPathComponent)
            case .url(let url):
                item["name"] = .string(url.host ?? url.absoluteString)
                texts.append(url.absoluteString)
            case .text(let text):
                texts.append(text)
            case .image:
                break
            }
            items.append(.object(item))
        }
        guard !items.isEmpty else { return nil }
        var payload: [String: JSONValue] = ["items": .array(items)]
        if !texts.isEmpty { payload["text"] = .string(texts.joined(separator: "\n")) }
        return .object(payload)
    }

    /// Saves through the host store, then reports only the handle.
    @MainActor
    static func saveText(
        _ text: String, handle: String, resolver: (any WidgetContentResolving)?,
        action: String, emit: (String, JSONValue) -> Void
    ) -> Bool {
        guard let editor = resolver as? any WidgetContentEditing, editor.setText(text, for: handle) else { return false }
        let name = action.trimmingCharacters(in: .whitespacesAndNewlines)
        if !name.isEmpty { emit(name, .object(["handle": .string(handle)])) }
        return true
    }

    /// A seek position from a drag location along the track.
    static func seekPosition(fraction: Double, duration: Double) -> Double {
        guard fraction.isFinite, duration.isFinite, duration > 0 else { return 0 }
        return min(max(fraction, 0), 1) * duration
    }
}

// MARK: - Image

struct ComponentKitImage: View {
    let handle: String
    let fallbackSymbol: String
    let shape: WidgetImageShape
    static let maximumSide: CGFloat = 72
    @Environment(\.widgetContentResolver) private var resolver
    @Environment(\.widgetMediaArtworkTintEnabled) private var artworkTint

    var body: some View {
        let artwork = resolver?.image(for: handle)
        Group {
            if let image = artwork {
                Image(nsImage: image).resizable().scaledToFill()
            } else {
                ZStack {
                    Rectangle().fill(WidgetInk.fg(0.05))
                    Image(systemName: fallbackSymbol)
                        .widgetFont(size: 16, weight: .semibold)
                        .foregroundStyle(WidgetInk.fg(0.4))
                }
            }
        }
        // A recipe image is a thumbnail: without a cap a square in a row would take the whole width.
        // The cap comes first so the square is fitted last: in a row shorter than it is wide the frame
        // (and so the clip and border) stays square instead of stretching to the proposed height.
        .frame(maxWidth: Self.maximumSide, maxHeight: Self.maximumSide)
        .aspectRatio(1, contentMode: .fit)
        .clipShape(ComponentKitShape(shape: shape))
        .overlay(ComponentKitShape(shape: shape).strokeBorder(WidgetInk.fg(0.1), lineWidth: 1))
        .preference(
            key: MediaArtworkAccentPreferenceKey.self,
            value: artworkTint ? artwork.flatMap { ComponentKitArtworkAccent.color(for: $0, handle: handle) } : nil
        )
        .accessibilityHidden(true)
    }
}

struct ComponentKitShape: InsettableShape {
    let shape: WidgetImageShape
    var inset: CGFloat = 0

    func path(in rect: CGRect) -> Path {
        let rect = rect.insetBy(dx: inset, dy: inset)
        switch shape {
        case .circle: return Circle().path(in: rect)
        case .square: return Rectangle().path(in: rect)
        case .rounded: return RoundedRectangle(cornerRadius: 8, style: .continuous).path(in: rect)
        }
    }

    func inset(by amount: CGFloat) -> ComponentKitShape {
        var copy = self
        copy.inset += amount
        return copy
    }
}

// MARK: - Grid

struct ComponentKitGrid: View {
    struct Cell: Identifiable, Equatable {
        let id: String
        let thumbnail: String
        let title: String?
    }

    let cells: [Cell]
    let columns: Int
    let action: String?
    let menu: [WidgetMenuItem]
    let emit: (String, JSONValue) -> Void
    @Environment(\.widgetContentResolver) private var resolver
    @Environment(\.widgetConfirmPresenter) private var presenter

    static func cells(
        _ items: [JSONValue], thumbnailField: String, titleField: String?, locale: [String: String]
    ) -> [Cell] {
        var seen = Set<String>()
        return items.enumerated().map { index, item in
            var id = ComponentKitInput.scalar(item["id"]) ?? String(index)
            if !seen.insert(id).inserted { id += "#\(index)" }
            let thumbnail = item[thumbnailField]?.stringValue ?? ""
            let title = titleField.map { WidgetBindingResolver.string("{{state.\($0)}}", state: item, locale: locale) }
            return Cell(id: id, thumbnail: thumbnail, title: title?.isEmpty == false ? title : nil)
        }
    }

    var body: some View {
        if cells.isEmpty {
            Color.clear.frame(height: 1)
        } else {
            // AppKit's scroll view snaps its frame up to whole points, which pushes a half-point
            // past the inset on fractional tiles (81.5 pt rows); round the frame down instead.
            GeometryReader { proxy in
                ScrollView(.vertical, showsIndicators: false) {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(minimum: 12), spacing: 6), count: max(1, columns)),
                        spacing: 6
                    ) {
                        ForEach(cells) { cell in cellView(cell) }
                    }
                    .padding(1)
                }
                .frame(width: proxy.size.width.rounded(.down), height: proxy.size.height.rounded(.down))
            }
        }
    }

    private func cellView(_ cell: Cell) -> some View {
        Button {
            guard let action, !action.trimmingCharacters(in: .whitespaces).isEmpty else { return }
            emit(action, ComponentKitList.payload(for: cell.id))
        } label: {
            VStack(spacing: 2) {
                ComponentKitImage(handle: cell.thumbnail, fallbackSymbol: "photo", shape: .rounded)
                if let title = cell.title {
                    Text(verbatim: title)
                        .widgetFont(size: 10, weight: .semibold, design: .rounded)
                        .lineLimit(1)
                        .truncationMode(.tail)
                        .foregroundStyle(WidgetInk.fg(0.62))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .widgetInteractiveHover(cornerRadius: 8)
        .contextMenu {
            ForEach(Array(menu.enumerated()), id: \.offset) { _, item in
                Button(role: item.confirm == nil ? nil : .destructive) {
                    ComponentKitConfirmGate.run(confirm: item.confirm, presenter: presenter) {
                        emit(item.action, ComponentKitList.payload(for: cell.id))
                    }
                } label: {
                    if let symbol = item.symbol { Label(item.title, systemImage: symbol) } else { Text(verbatim: item.title) }
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(Text(verbatim: cell.title ?? ""))
    }
}

// MARK: - Drag and drop

struct ComponentKitDragSource<Content: View>: View {
    let handle: String
    @ViewBuilder let content: Content
    @Environment(\.widgetContentResolver) private var resolver

    var body: some View {
        if let provider = ComponentKitMedia.dragProvider(handle: handle, resolver: resolver) {
            content.onDrag { provider }
        } else {
            content
        }
    }
}

struct ComponentKitDropTarget<Content: View>: View {
    let accepts: [WidgetDropKind]
    let action: String
    let emit: (String, JSONValue) -> Void
    @ViewBuilder let content: Content
    @Environment(\.widgetDropRegistrar) private var registrar
    @State private var isTargeted = false

    var body: some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(WidgetInk.fg(isTargeted ? 0.45 : 0), lineWidth: 1.5)
            )
            .onDrop(of: Self.types(for: accepts), isTargeted: $isTargeted) { providers in
                guard let registrar else { return false }
                Self.load(providers, accepts: accepts) { contents in
                    guard let payload = ComponentKitMedia.dropPayload(contents, accepts: accepts, register: registrar) else { return }
                    emit(action, payload)
                }
                return true
            }
    }

    static func types(for accepts: [WidgetDropKind]) -> [UTType] {
        var types: [UTType] = []
        if accepts.contains(.file) { types.append(.fileURL) }
        if accepts.contains(.url) { types.append(.url) }
        if accepts.contains(.text) { types.append(.plainText) }
        if accepts.contains(.image) { types.append(.image) }
        return types
    }

    private static func load(
        _ providers: [NSItemProvider], accepts: [WidgetDropKind],
        completion: @escaping @MainActor ([WidgetDroppedContent]) -> Void
    ) {
        Task { @MainActor in
            var contents: [WidgetDroppedContent] = []
            for provider in providers {
                if let content = await load(provider, accepts: accepts) { contents.append(content) }
            }
            completion(contents)
        }
    }

    @MainActor
    private static func load(_ provider: NSItemProvider, accepts: [WidgetDropKind]) async -> WidgetDroppedContent? {
        if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier), accepts.contains(.file) || accepts.contains(.url),
           let url = await url(from: provider, type: .fileURL) {
            return url.isFileURL ? (accepts.contains(.file) ? .file(url) : nil) : .url(url)
        }
        if accepts.contains(.url), provider.hasItemConformingToTypeIdentifier(UTType.url.identifier),
           let url = await url(from: provider, type: .url) {
            return .url(url)
        }
        if accepts.contains(.image), provider.canLoadObject(ofClass: NSImage.self),
           let image = await withCheckedContinuation({ (continuation: CheckedContinuation<NSImage?, Never>) in
               _ = provider.loadObject(ofClass: NSImage.self) { object, _ in continuation.resume(returning: object as? NSImage) }
           }) {
            return .image(image)
        }
        if accepts.contains(.text), provider.canLoadObject(ofClass: NSString.self),
           let text = await withCheckedContinuation({ (continuation: CheckedContinuation<String?, Never>) in
               _ = provider.loadObject(ofClass: NSString.self) { object, _ in continuation.resume(returning: object as? String) }
           }) {
            return .text(text)
        }
        return nil
    }

    private static func url(from provider: NSItemProvider, type: UTType) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type.identifier, options: nil) { item, _ in
                if let url = item as? URL {
                    continuation.resume(returning: url)
                } else if let data = item as? Data {
                    continuation.resume(returning: URL(dataRepresentation: data, relativeTo: nil))
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }
}

// MARK: - Media transport and scrubber

struct ComponentKitMediaTransport: View {
    let isPlaying: Bool
    let actions: WidgetMediaActions
    let accent: WidgetAccentRole
    let emit: (String, JSONValue) -> Void
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetMediaArtworkTintEnabled) private var artworkTint
    @Environment(\.mediaArtworkAccent) private var artworkAccent

    var body: some View {
        let tint = artworkTint ? (artworkAccent ?? accent.color(actionColor: actionColor)) : accent.color(actionColor: actionColor)
        HStack(spacing: 10) {
            control("backward.fill", actions.previous, label: L10n.tr("Önceki"), size: 11)
            control("gobackward.15", actions.skipBack, label: L10n.tr("15 saniye geri"), size: 12)
            if let playPause = actions.playPause {
                Button { emit(playPause, .null) } label: {
                    Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                        .widgetFont(size: 13, weight: .bold)
                        .foregroundStyle(tint)
                        .frame(width: 30, height: 30)
                        .overlay(Circle().strokeBorder(tint.opacity(artworkTint && artworkAccent != nil ? 0.7 : 0.5), lineWidth: 1))
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .animation(artworkTint ? .easeInOut(duration: 0.4) : nil, value: artworkAccent)
                .accessibilityLabel(Text(verbatim: isPlaying ? L10n.tr("Duraklat") : L10n.tr("Oynat")))
            }
            control("goforward.15", actions.skipForward, label: L10n.tr("15 saniye ileri"), size: 12)
            control("forward.fill", actions.next, label: L10n.tr("Sonraki"), size: 11)
        }
        .padding(1)
        .lineLimit(1)
    }

    @ViewBuilder
    private func control(_ symbol: String, _ action: String?, label: String, size: CGFloat) -> some View {
        if let action {
            Button { emit(action, .null) } label: {
                Image(systemName: symbol)
                    .widgetFont(size: size, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(0.78))
                    .frame(width: 24, height: 24)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: label))
        }
    }
}

struct ComponentKitScrubber: View {
    let elapsed: Double
    let duration: Double
    let rate: Double
    let at: Double
    let action: String
    let accent: WidgetAccentRole
    let emit: (String, JSONValue) -> Void
    @State private var dragFraction: Double?
    @Environment(\.widgetActionColor) private var actionColor
    @Environment(\.widgetMediaArtworkTintEnabled) private var artworkTint
    @Environment(\.mediaArtworkAccent) private var artworkAccent

    var body: some View {
        TimelineView(.periodic(from: .now, by: ComponentKitLiveTime.tickInterval)) { timeline in
            let position = ComponentKitLiveTime.position(
                base: elapsed, rate: rate, at: at, now: timeline.date.timeIntervalSince1970, duration: duration
            )
            let live = duration > 0 ? position / duration : 0
            let shown = dragFraction ?? live
            let fill = artworkTint ? (artworkAccent ?? accent.color(actionColor: actionColor)) : accent.color(actionColor: actionColor)
            VStack(spacing: 2) {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(WidgetInk.fg(0.09))
                        Capsule().fill(fill.opacity(0.85))
                            .frame(width: proxy.size.width * min(max(shown, 0), 1))
                            .animation(artworkTint ? .easeInOut(duration: 0.4) : nil, value: artworkAccent)
                    }
                    .frame(height: 4)
                    .frame(maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { dragFraction = Double(min(max($0.location.x / max(proxy.size.width, 1), 0), 1)) }
                            .onEnded { value in
                                let fraction = Double(min(max(value.location.x / max(proxy.size.width, 1), 0), 1))
                                dragFraction = nil
                                let name = action.trimmingCharacters(in: .whitespacesAndNewlines)
                                guard !name.isEmpty else { return }
                                emit(name, .object(["position": .number(ComponentKitMedia.seekPosition(fraction: fraction, duration: duration))]))
                            }
                    )
                }
                .frame(height: 12)
                timeRow(position: position, fill: fill)
                .widgetFont(size: 9, weight: .semibold, design: .rounded)
                .monospacedDigit()
                .lineLimit(1)
                .foregroundStyle(WidgetInk.fg(0.46))
            }
            .accessibilityElement(children: .ignore)
            .accessibilityValue(Text(verbatim: "\(ComponentKitLiveTime.clock(position)) / \(ComponentKitLiveTime.clock(duration))"))
        }
    }
}

extension ComponentKitScrubber {
    /// Elapsed / duration. With Liquid Glass artwork tint the waveform sits between them inside the
    /// same row (no extra height); it is dropped when the row is too narrow.
    @ViewBuilder
    fileprivate func timeRow(position: Double, fill: Color) -> some View {
        let elapsedText = Text(verbatim: ComponentKitLiveTime.clock(dragFraction.map { $0 * duration } ?? position))
        let durationText = Text(verbatim: ComponentKitLiveTime.clock(duration))
        if artworkTint {
            ViewThatFits(in: .horizontal) {
                HStack {
                    elapsedText
                    Spacer(minLength: 8)
                    ComponentKitWaveform(isPlaying: rate != 0, color: fill)
                    Spacer(minLength: 8)
                    durationText
                }
                HStack {
                    elapsedText
                    Spacer(minLength: 4)
                    durationText
                }
            }
        } else {
            HStack {
                elapsedText
                Spacer(minLength: 4)
                durationText
            }
        }
    }
}

// MARK: - Text editor

struct ComponentKitTextEditor: View {
    let handle: String
    let action: String
    var autosave = false
    let accent: WidgetAccentRole
    let emit: (String, JSONValue) -> Void
    @Environment(\.widgetContentResolver) private var resolver
    @State private var text = ""
    @State private var loaded = false
    @State private var debouncer = ComponentKitDebouncer()

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            TextEditor(text: $text)
                .scrollContentBackground(.hidden)
                .widgetFont(size: 11, weight: .regular, design: .rounded)
                .foregroundStyle(WidgetInk.fg(0.88))
                .padding(4)
                .overlay(RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(WidgetInk.fg(0.14), lineWidth: 1))
            if !autosave {
                ComponentKitButton(title: L10n.tr("Kaydet"), symbol: "checkmark", accent: accent) {
                    _ = ComponentKitMedia.saveText(text, handle: handle, resolver: resolver, action: action, emit: emit)
                }
            }
        }
        .onAppear {
            guard !loaded else { return }
            loaded = true
            text = resolver?.text(for: handle) ?? ""
        }
        .onChange(of: handle) { _, newHandle in
            debouncer.cancel()
            text = resolver?.text(for: newHandle) ?? ""
        }
        .onChange(of: text) { _, newValue in
            // Only a real edit saves; loading a handle's text is not one.
            guard autosave, newValue != (resolver?.text(for: handle) ?? "") else { return }
            let saveHandle = handle
            debouncer.submit(newValue, delay: .milliseconds(600)) { value in
                _ = ComponentKitMedia.saveText(value, handle: saveHandle, resolver: resolver, action: action, emit: emit)
            }
        }
        .onDisappear { debouncer.flush() }
    }
}
