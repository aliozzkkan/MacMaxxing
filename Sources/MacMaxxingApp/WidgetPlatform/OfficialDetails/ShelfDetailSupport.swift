import AppKit
import MacMaxxingWidgetFoundation
import MacMaxxingCore
import SwiftUI

/// The state language of the old built-in detail header (`NotchPanelWidget.detailStatusTitle`,
/// `detailStatusIcon`, `detailStateTint`), used by the restored Clipboard, Screenshots, File Shelf,
/// Video Downloader, Camera and Teleprompter details.
enum DetailWidgetState: Equatable {
    case available
    case empty
    case needsPermission
    case unavailable

    var statusTitle: String {
        switch self {
        case .available: return L10n.tr("Canlı")
        case .empty: return L10n.tr("Boş")
        case .needsPermission: return L10n.tr("İzin")
        case .unavailable: return L10n.tr("Kapalı")
        }
    }

    var statusIcon: String {
        switch self {
        case .available: return "dot.radiowaves.left.and.right"
        case .empty: return "tray"
        case .needsPermission: return "lock.shield"
        case .unavailable: return "exclamationmark.circle"
        }
    }

    var tint: Color {
        switch self {
        case .available: return .green
        case .empty: return .blue
        case .needsPermission: return .orange
        case .unavailable: return .red
        }
    }
}

/// A row of the old history lists (title plus a one-line detail).
struct HistoryDetailRowValue: Identifiable, Equatable {
    let id: String
    let title: String
    let value: String
    var detail: String?
    var searchText: String?

    func matchesSearch(_ rawQuery: String) -> Bool {
        let query = rawQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return true }
        return title.localizedCaseInsensitiveContains(query)
            || value.localizedCaseInsensitiveContains(query)
            || (detail?.localizedCaseInsensitiveContains(query) ?? false)
            || (searchText?.localizedCaseInsensitiveContains(query) ?? false)
    }
}

struct HistoryDetailRow: View {
    let row: HistoryDetailRowValue
    let accent: Color

    var body: some View {
        HStack(alignment: .top, spacing: 9) {
            Circle()
                .fill(accent.opacity(0.8))
                .frame(width: 6, height: 6)
                .padding(.top, 7)

            VStack(alignment: .leading, spacing: 2) {
                Text(row.title)
                    .detailFont(size: 12, weight: .semibold)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .foregroundStyle(WidgetInk.fg(0.82))
                Text(row.detail ?? row.value)
                    .detailFont(size: 10, weight: .semibold)
                    .lineLimit(2)
                    .minimumScaleFactor(0.72)
                    .foregroundStyle(WidgetInk.fg(0.44))
            }

            Spacer(minLength: 0)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(WidgetInk.fg(0.045))
        )
    }
}

struct HistoryScreenshotRow: View {
    let row: HistoryDetailRowValue
    let accent: Color
    let isSelected: Bool
    /// "Bugün 10:14"-style capture time, shown on the right.
    var dateText: String?
    /// The folder the file lives in, shown under the name.
    var folderText: String?
    /// "PNG · 1,2 MB", shown under the date.
    var sizeText: String?
    var height: CGFloat?
    let onThumbnailDoubleClick: () -> Void

    private var thumbnailHeight: CGFloat { max(40, (height ?? 60) - 14) }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            HistoryScreenshotThumbnail(path: row.detail, height: thumbnailHeight)
                .contentShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .onTapGesture(count: 2, perform: onThumbnailDoubleClick)
                .appInteractiveHover(scale: 1.025, cornerRadius: 8)

            VStack(alignment: .leading, spacing: 3) {
                Text(row.title)
                    .detailFont(size: 13, weight: .semibold)
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(WidgetInk.fg(isSelected ? 0.97 : 0.86))
                if let folderText, !folderText.isEmpty {
                    HStack(spacing: 4) {
                        Image(systemName: "folder")
                            .font(.system(size: 9, weight: .semibold))
                        Text(folderText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    .detailFont(size: 11, weight: .semibold)
                    .foregroundStyle(WidgetInk.fg(isSelected ? 0.6 : 0.42))
                }
            }

            Spacer(minLength: 8)

            VStack(alignment: .trailing, spacing: 3) {
                if let dateText {
                    Text(dateText)
                        .detailFont(size: 12, weight: .semibold)
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(WidgetInk.fg(isSelected ? 0.85 : 0.7))
                }
                if let sizeText, !sizeText.isEmpty {
                    Text(sizeText)
                        .detailFont(size: 11, weight: .semibold)
                        .monospacedDigit()
                        .lineLimit(1)
                        .foregroundStyle(WidgetInk.fg(isSelected ? 0.62 : 0.46))
                }
            }

            if isSelected {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(accent.opacity(0.95))
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(isSelected ? AnyShapeStyle(accent.opacity(0.12)) : AnyShapeStyle(WidgetInk.fg(0.045)))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(isSelected ? accent.opacity(0.72) : Color.clear, lineWidth: 1.25)
        )
        .shadow(color: accent.opacity(isSelected ? 0.18 : 0), radius: 8)
        .scaleEffect(isSelected ? 1.008 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
    }
}

struct HistoryScreenshotThumbnail: View {
    let path: String?
    var height: CGFloat = 44

    private var image: NSImage? {
        guard let path else {
            return nil
        }
        return NSImage(contentsOfFile: path)
    }

    var body: some View {
        Group {
            if let image {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Image(systemName: "photo")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(WidgetInk.fg(0.34))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(WidgetInk.fg(0.05))
            }
        }
        .frame(width: (height * 1.34).rounded(), height: height)
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(WidgetInk.fg(0.12), lineWidth: 1)
        )
    }
}

struct HistoryClipboardCopyRow: View {
    let row: HistoryDetailRowValue
    let accent: Color
    let isCopied: Bool
    /// SF Symbol of the entry's kind (text, link, file, image).
    var symbol = "text.alignleft"
    var isPinned = false
    var date: Date?
    var height: CGFloat?
    /// The entry's user labels, shown after the type as `#etiket`.
    var tags: [String] = []

    private var metaText: String {
        var parts = [row.value]
        if let source = row.detail, !source.isEmpty { parts.append(source) }
        if !tags.isEmpty { parts.append(tags.map { "#\($0)" }.joined(separator: " ")) }
        if let date { parts.append(ShelfDetailFormat.relative(date)) }
        return parts.joined(separator: " · ")
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 14, weight: .semibold))
                .foregroundStyle(accent.opacity(0.95))
                .frame(width: 34, height: 34)
                .background(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .fill(accent.opacity(0.14))
                )

            VStack(alignment: .leading, spacing: 3) {
                Text(row.title)
                    .detailFont(size: 13.5, weight: .semibold)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
                    .foregroundStyle(WidgetInk.fg(0.9))
                Text(metaText)
                    .detailFont(size: 11, weight: .semibold)
                    .lineLimit(1)
                    .truncationMode(.tail)
                    .foregroundStyle(WidgetInk.fg(0.44))
            }

            Spacer(minLength: 8)

            if isCopied {
                Text(verbatim: L10n.tr("Kopyalandı"))
                    .detailFont(size: 11, weight: .bold)
                    .foregroundStyle(.black.opacity(0.88))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Capsule().fill(accent.opacity(0.95)))
                    .transition(.opacity.combined(with: .scale(scale: 0.92)))
            } else {
                if isPinned {
                    Image(systemName: "pin.fill")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(accent.opacity(0.9))
                }
                Image(systemName: "doc.on.doc")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(WidgetInk.fg(0.55))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(WidgetInk.fg(isCopied ? 0.075 : 0.045))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .stroke(accent.opacity(isCopied ? 0.28 : 0), lineWidth: 1)
        )
    }
}

/// A vertical list whose visible window always holds a whole number of rows: the rows share the
/// height, so the last visible row is never cut off (scrolling reveals the rest).
struct ShelfSnappedList<Content: View>: View {
    let minimumRowHeight: CGFloat
    let spacing: CGFloat
    @ViewBuilder let content: (CGFloat) -> Content

    var body: some View {
        GeometryReader { proxy in
            let fit = max(1, Int(((proxy.size.height + spacing) / (minimumRowHeight + spacing)).rounded(.down)))
            let rowHeight = max(minimumRowHeight, (proxy.size.height - CGFloat(fit - 1) * spacing) / CGFloat(fit))
            ScrollView(.vertical, showsIndicators: true) {
                LazyVStack(spacing: spacing) { content(rowHeight) }
            }
            .appScrollStyle()
        }
    }
}

/// Dates and sizes shared by the Clipboard and Screenshots details.
enum ShelfDetailFormat {
    /// "PNG · 1,2 MB" for a file on disk (empty when it cannot be read).
    static func fileSummary(path: String) -> String {
        let url = URL(fileURLWithPath: path)
        var parts: [String] = []
        if !url.pathExtension.isEmpty { parts.append(url.pathExtension.uppercased()) }
        if let size = (try? FileManager.default.attributesOfItem(atPath: path))?[.size] as? Int64 {
            parts.append(ByteCountFormatter.string(fromByteCount: size, countStyle: .file))
        }
        return parts.joined(separator: " · ")
    }

    /// The language `L10n.tr` resolves to (the app language, else the system's first preference).
    static var locale: Locale {
        Locale(identifier: L10n.languageOverride ?? Locale.preferredLanguages.first ?? L10n.sourceLanguage)
    }

    /// "Bugün 10:14" / "Dün 17:40" / "23 Eki 16:05" in the app language.
    static func dayTime(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter.string(from: date)
    }

    /// "2 dk. önce" in the app language.
    static func relative(_ date: Date, now: Date = Date()) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = locale
        formatter.unitsStyle = .abbreviated
        return formatter.localizedString(for: date, relativeTo: now)
    }
}

extension View {
    /// Fades the bottom edge of a scrolling list so a half-visible last row reads as scrolling, not clipping.
    func shelfBottomFade(_ height: CGFloat = 22) -> some View {
        mask(
            VStack(spacing: 0) {
                Rectangle()
                LinearGradient(colors: [.black, .clear], startPoint: .top, endPoint: .bottom)
                    .frame(height: height)
            }
        )
    }
}

/// The old `islandCardBackground` (the search field's card) with the dashboard widget color.
struct HistoryCardBackground: View {
    let cornerRadius: CGFloat
    let accent: Color
    let intensity: Double
    @Environment(\.dashboardWidgetColor) private var widgetColor
    @Environment(\.widgetCardSurfaceStyle) private var surfaceStyle

    @ViewBuilder
    var body: some View {
        if surfaceStyle == .glass {
            // Liquid Glass: dolgusuz, sakin kart; yalnızca çok hafif iç ton ve ince çizgi.
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(WidgetInk.fg(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                        .strokeBorder(WidgetInk.fg(0.10), lineWidth: 0.5)
                )
        } else {
            classicBody
        }
    }

    private var classicBody: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.black.opacity(0.72))
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [widgetColor.opacity(0.82), widgetColor.opacity(0.42)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
            )
            .overlay(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .stroke(accent.opacity(0.13 + intensity), lineWidth: 0.5)
            )
    }
}
