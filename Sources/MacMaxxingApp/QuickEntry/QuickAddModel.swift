import MacMaxxingCore
import Foundation
import SwiftUI

/// State of the island calendar's quick-add field.
@MainActor
final class QuickAddModel: ObservableObject {
    enum Feedback: Equatable {
        case saved(String)
        case failed(String)
    }

    @Published var isExpanded = false
    @Published var text = "" {
        didSet { if text != oldValue, feedback != nil { feedback = nil } }
    }
    @Published private(set) var feedback: Feedback?
    @Published private(set) var isSaving = false

    /// Called after a successful save so the host can refresh the calendar and reminders.
    var onSaved: (() -> Void)?

    private var writer: QuickEntryWriter?
    private var feedbackTask: Task<Void, Never>?

    init(writer: QuickEntryWriter? = nil) {
        self.writer = writer
    }

    func entry(now: Date = Date(), calendar: Calendar = .current, locale: Locale = L10n.currentLocale) -> QuickEntry? {
        QuickEntryParser.parse(text, now: now, calendar: calendar, locale: locale)
    }

    func expand() { isExpanded = true }

    func collapse() {
        isExpanded = false
        text = ""
    }

    /// Esc: first clears the text, then closes the field.
    func escape() {
        if text.isEmpty && feedback == nil { collapse() } else { text = ""; feedback = nil }
    }

    /// Test and preview hook.
    func setFeedback(_ value: Feedback?) { feedback = value }

    func submit(now: Date = Date(), calendar: Calendar = .current, locale: Locale = L10n.currentLocale) {
        guard !isSaving else { return }
        guard let entry = entry(now: now, calendar: calendar, locale: locale) else {
            if !text.trimmingCharacters(in: .whitespaces).isEmpty { feedback = .failed(L10n.tr("Başlık yazın")) }
            return
        }
        isSaving = true
        let writer = self.writer ?? QuickEntryWriter(store: EventKitQuickEntryStore())
        self.writer = writer
        Task { [weak self] in
            let result = await writer.save(entry)
            guard let self else { return }
            self.isSaving = false
            switch result {
            case .success(let saved):
                self.text = ""
                self.isExpanded = false
                self.feedback = .saved(saved.confirmation)
                self.onSaved?()
                self.scheduleFeedbackReset()
            case .failure(let error):
                self.feedback = .failed(error.message)
            }
        }
    }

    private func scheduleFeedbackReset() {
        feedbackTask?.cancel()
        feedbackTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2.4))
            guard !Task.isCancelled, let self, case .saved = self.feedback else { return }
            self.feedback = nil
        }
    }
}
