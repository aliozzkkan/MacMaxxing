import MacMaxxingCore
import AppKit
import Foundation

/// Command-palette hook: "+ yarın 15:00 toplantı" or "hatırlat …" becomes a row that saves on Enter.
@MainActor
final class QuickEntryPaletteProvider: PaletteQueryProvider {
    private let now: () -> Date
    private let calendar: () -> Calendar
    private let locale: () -> Locale
    private let save: @MainActor (QuickEntry) -> Void

    init(
        now: @escaping () -> Date = Date.init,
        calendar: @escaping () -> Calendar = { .current },
        locale: @escaping () -> Locale = { L10n.currentLocale },
        save: @escaping @MainActor (QuickEntry) -> Void = QuickEntryPaletteProvider.saveToSystem
    ) {
        self.now = now
        self.calendar = calendar
        self.locale = locale
        self.save = save
    }

    func results(for query: String) async -> [PaletteCommand] {
        command(for: query).map { [$0] } ?? []
    }

    func command(for query: String) -> PaletteCommand? {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let body: String
        if trimmed.hasPrefix("+") {
            body = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
        } else if QuickEntryParser.startsWithReminderCue(trimmed) {
            body = trimmed
        } else {
            return nil
        }
        let current = now(), cal = calendar(), loc = locale()
        guard !body.isEmpty, let entry = QuickEntryParser.parse(body, now: current, calendar: cal, locale: loc) else { return nil }
        let save = self.save
        return PaletteCommand(
            id: "quick-entry.add",
            title: "\(QuickEntryPresentation.kindTitle(entry.kind)): \(entry.title)",
            subtitle: QuickEntryPresentation.detailText(entry, now: current, calendar: cal, locale: loc),
            symbol: QuickEntryPresentation.symbol(entry.kind),
            action: { save(entry) }
        )
    }

    private static var sharedWriter: QuickEntryWriter?

    static func saveToSystem(_ entry: QuickEntry) {
        let writer = sharedWriter ?? QuickEntryWriter(store: EventKitQuickEntryStore())
        sharedWriter = writer
        Task { @MainActor in
            if case .failure = await writer.save(entry) { NSSound.beep() }
        }
    }
}

@MainActor
final class QuickEntryFeature: AppFeature {
    let id = "quick-entry"
    let title = L10n.tr("Hızlı ekle")
    let summary = L10n.tr("Takvime etkinlik veya Anımsatıcılar'a görev ekleyen tek satırlık alan")
    let symbol = "plus.circle"
    let category = FeatureCategory.productivity
    let defaultEnabled = true
    let paletteProvider: (any PaletteQueryProvider)? = QuickEntryPaletteProvider()

    func start(context: FeatureContext) {}
    func stop() {}
}
