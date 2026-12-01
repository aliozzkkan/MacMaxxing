import Foundation
import XCTest
@testable import MacMaxxingApp

@MainActor
private final class FakeQuickEntryStore: QuickEntryStoring {
    var eventAccess: QuickEntryAccess = .granted
    var reminderAccess: QuickEntryAccess = .granted
    var requestResult = true
    var requested: [QuickEntryKind] = []
    var calendars = ["Ev", "İş"]
    var lists = ["Hatırlatıcılar", "Alışveriş"]
    var saved: [(QuickEntry, String?)] = []
    var failure: Error?

    func access(for kind: QuickEntryKind) -> QuickEntryAccess { kind == .event ? eventAccess : reminderAccess }

    func requestAccess(for kind: QuickEntryKind) async -> Bool {
        requested.append(kind)
        return requestResult
    }

    func containerNames(for kind: QuickEntryKind) -> [String] { kind == .event ? calendars : lists }

    func save(_ entry: QuickEntry, containerName: String?) throws {
        if let failure { throw failure }
        saved.append((entry, containerName))
    }
}

@MainActor
final class QuickEntryWriterTests: LocalizedTestCase {
    private func entry(_ kind: QuickEntryKind, list: String? = nil) -> QuickEntry {
        QuickEntry(kind: kind, title: "Başlık", start: Date(timeIntervalSince1970: 1_800_000_000), end: nil,
                   isAllDay: false, listName: list, location: nil)
    }

    func testEventGoesToDefaultCalendarAndReminderToDefaultList() async throws {
        let store = FakeQuickEntryStore()
        let writer = QuickEntryWriter(store: store, center: NotificationCenter())
        let event = await writer.save(entry(.event))
        let reminder = await writer.save(entry(.reminder))
        XCTAssertEqual(try event.get(), QuickEntrySaved(kind: .event, title: "Başlık"))
        XCTAssertEqual(try reminder.get().confirmation, "Anımsatıcı eklendi")
        XCTAssertEqual(try event.get().confirmation, "Takvime eklendi")
        XCTAssertEqual(store.saved.map(\.0.kind), [.event, .reminder])
        XCTAssertEqual(store.saved.map(\.1), [nil, nil])
    }

    func testNamedListIsResolvedIgnoringCaseAndDiacritics() async throws {
        let store = FakeQuickEntryStore()
        let writer = QuickEntryWriter(store: store, center: NotificationCenter())
        _ = await writer.save(entry(.reminder, list: "alisveris"))
        _ = await writer.save(entry(.event, list: "is"))
        _ = await writer.save(entry(.reminder, list: "alış"))
        XCTAssertEqual(store.saved.map(\.1), ["Alışveriş", "İş", "Alışveriş"])
    }

    func testMissingNamedListGivesUserFacingError() async {
        let store = FakeQuickEntryStore()
        let writer = QuickEntryWriter(store: store, center: NotificationCenter())
        let list = await writer.save(entry(.reminder, list: "Okul"))
        let calendar = await writer.save(entry(.event, list: "Okul"))
        XCTAssertEqual(list, .failure(.containerNotFound(name: "Okul", kind: .reminder)))
        XCTAssertEqual(list.failureMessage, "Liste bulunamadı: Okul")
        XCTAssertEqual(calendar.failureMessage, "Takvim bulunamadı: Okul")
        XCTAssertTrue(store.saved.isEmpty)
    }

    func testPermissionDeniedAndRequestFlow() async {
        let store = FakeQuickEntryStore()
        store.eventAccess = .denied
        let writer = QuickEntryWriter(store: store, center: NotificationCenter())
        let denied = await writer.save(entry(.event))
        XCTAssertEqual(denied.failureMessage, "Takvim izni yok")

        store.reminderAccess = .needsRequest
        store.requestResult = false
        let refused = await writer.save(entry(.reminder))
        XCTAssertEqual(refused.failureMessage, "Anımsatıcı izni yok")
        XCTAssertEqual(store.requested, [.reminder])
        XCTAssertTrue(store.saved.isEmpty)

        store.requestResult = true
        let granted = await writer.save(entry(.reminder))
        XCTAssertNotNil(try? granted.get())
        XCTAssertEqual(store.saved.count, 1)
    }

    func testStoreFailureIsReportedAndNothingIsPosted() async {
        let store = FakeQuickEntryStore()
        store.failure = QuickEntryError.noDefaultContainer(.event)
        let center = NotificationCenter()
        var posts = 0
        let token = center.addObserver(forName: .quickEntryDidSave, object: nil, queue: nil) { _ in posts += 1 }
        defer { center.removeObserver(token) }
        let writer = QuickEntryWriter(store: store, center: center)
        let result = await writer.save(entry(.event))
        XCTAssertEqual(result.failureMessage, "Varsayılan takvim yok")
        XCTAssertEqual(posts, 0)

        store.failure = nil
        _ = await writer.save(entry(.event))
        XCTAssertEqual(posts, 1)
    }

    func testModelSubmitSavesClearsAndReportsFeedback() async throws {
        let store = FakeQuickEntryStore()
        let writer = QuickEntryWriter(store: store, center: NotificationCenter())
        let model = QuickAddModel(writer: writer)
        var refreshed = 0
        model.onSaved = { refreshed += 1 }
        model.expand()
        model.text = "yarın 15:00 toplantı"
        model.submit()
        try await waitUntil { model.feedback != nil }
        XCTAssertEqual(model.feedback, .saved("Takvime eklendi"))
        XCTAssertEqual(model.text, "")
        XCTAssertFalse(model.isExpanded)
        XCTAssertEqual(refreshed, 1)

        store.reminderAccess = .denied
        model.expand()
        model.text = "süt al"
        model.submit()
        try await waitUntil { model.feedback == .failed("Anımsatıcı izni yok") }
        XCTAssertEqual(model.text, "süt al")

        model.escape()
        XCTAssertEqual(model.text, "")
        XCTAssertTrue(model.isExpanded)
        model.escape()
        XCTAssertFalse(model.isExpanded)
    }

    func testModelRejectsTextWithoutTitle() {
        let model = QuickAddModel(writer: QuickEntryWriter(store: FakeQuickEntryStore(), center: NotificationCenter()))
        model.text = "yarın 15:00"
        model.submit()
        XCTAssertEqual(model.feedback, .failed("Başlık yazın"))
    }

    private func waitUntil(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<200 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        XCTAssertTrue(condition())
    }
}

private extension Result where Success == QuickEntrySaved, Failure == QuickEntryError {
    var failureMessage: String? {
        if case .failure(let error) = self { return error.message }
        return nil
    }
}

@MainActor
final class QuickEntryPaletteProviderTests: LocalizedTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Istanbul")!
        calendar.firstWeekday = 2
        return calendar
    }

    private func provider(save: @escaping @MainActor (QuickEntry) -> Void = { _ in }) -> QuickEntryPaletteProvider {
        let now = calendar.date(from: DateComponents(year: 2026, month: 11, day: 5, hour: 10))!
        return QuickEntryPaletteProvider(now: { now }, calendar: { self.calendar }, locale: { Locale(identifier: "tr_TR") }, save: save)
    }

    func testPlusPrefixCreatesEventRow() {
        let command = provider().command(for: "+ yarın 15:00 toplantı")
        XCTAssertEqual(command?.title, "Takvime ekle: toplantı")
        XCTAssertEqual(command?.symbol, "calendar.badge.plus")
        XCTAssertTrue(command?.subtitle.contains("Yarın") ?? false)
    }

    func testReminderCueCreatesReminderRow() {
        XCTAssertEqual(provider().command(for: "hatırlat süt al")?.title, "Anımsatıcı ekle: süt al")
        XCTAssertEqual(provider().command(for: "+süt al")?.title, "Anımsatıcı ekle: süt al")
        XCTAssertEqual(provider().command(for: "remind me to call Ali tomorrow")?.title, "Anımsatıcı ekle: call Ali")
    }

    func testOrdinaryQueriesAreIgnored() async {
        let p = provider()
        XCTAssertNil(p.command(for: "yarın 15:00 toplantı"))
        XCTAssertNil(p.command(for: "ayarlar"))
        XCTAssertNil(p.command(for: "+"))
        XCTAssertNil(p.command(for: "+ 15:00"))
        let results = await p.results(for: "safari")
        XCTAssertTrue(results.isEmpty)
    }

    func testActionSavesTheParsedEntry() {
        var saved: [QuickEntry] = []
        provider { saved.append($0) }.command(for: "+ yarın 15:00 toplantı #iş")?.action()
        XCTAssertEqual(saved.count, 1)
        XCTAssertEqual(saved.first?.title, "toplantı")
        XCTAssertEqual(saved.first?.listName, "iş")
    }

    func testFeatureIsRegisteredAndEnabledByDefault() {
        let features = FeatureRegistry.makeAll().filter { $0.id == "quick-entry" }
        XCTAssertEqual(features.count, 1)
        XCTAssertEqual(features.first?.category, .productivity)
        XCTAssertEqual(features.first?.defaultEnabled, true)
        XCTAssertNotNil(features.first?.paletteProvider)
    }
}
