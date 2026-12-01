import AppKit
import MacMaxxingCore
import MacMaxxingWidgetRuntime
import SwiftUI

// Live wrappers for the restored AI usage, calendar, reminders, next meeting and GitHub details.
// Each one polls its capability's typed host-side accessor and sends user clicks to the
// capability's `invoke` (a host-side call, so the click itself satisfies `userActionMethods`).

// MARK: - AI Usage

struct AIUsageLiveDetail: View {
    let context: OfficialDetailContext
    @State private var snapshot: OfficialWidgetSnapshot?

    private var groups: [AIUsageProviderGroup] {
        snapshot.map(AIUsageProviderGroup.groups(from:)) ?? []
    }

    private var availability: PackageDetailAvailability {
        guard let snapshot else { return .empty }
        return snapshot.rows.isEmpty ? .unavailable : .available
    }

    var body: some View {
        AIUsageCenterDetailView(
            groups: groups,
            statusText: availability.detailStatusTitle,
            accent: availability.detailAccent,
            providerSelection: AIUsageProviderSelection(settings: context.settings, size: context.size) { providers in
                context.updateSetting(AIUsageWidgetPreferences.packageSettingKey, .array(providers.map { .string($0.rawValue) }))
            },
            onClose: context.onClose
        )
        .detailChrome(availability)
        // The first card opens expanded, so the view starts over when the first data arrives.
        .id(snapshot == nil)
        .task {
            guard let capability = context.sources.aiUsage else { return }
            while !Task.isCancelled {
                snapshot = await capability.latestSnapshot()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }
}

// MARK: - Calendar

struct CalendarLiveDetail: View {
    let context: OfficialDetailContext
    @State private var status: CalendarAccessStatus?
    @State private var events: [CalendarDetailView.Event] = []
    @State private var now = Date()

    var body: some View {
        CalendarDetailView(
            title: context.title,
            symbol: context.symbol,
            state: OfficialDetailModels.calendarState(status: status, events: events),
            rows: events,
            now: now,
            onRequestPermission: { requestAccess() },
            onClose: context.onClose
        )
        .detailChrome(OfficialDetailModels.calendarState(status: status, events: events))
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func refresh() async {
        guard let capability = context.sources.calendar else { return }
        let current = Date()
        let snapshot = await capability.latestSnapshot(hours: 24, includeEnded: true)
        now = current
        status = snapshot.status
        events = OfficialDetailModels.calendarEvents(snapshot.events, now: current)
    }

    /// A user click on the permission button.
    private func requestAccess() {
        guard let capability = context.sources.calendar else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: "requestAccess", arguments: .object([:]))
            await refresh()
        }
    }
}

// MARK: - Reminders

struct RemindersLiveDetail: View {
    let context: OfficialDetailContext
    @State private var status: RemindersCapability.Snapshot.Status?
    @State private var items: [RemindersDetailView.Item] = []

    var body: some View {
        RemindersDetailView(
            title: context.title,
            symbol: context.symbol,
            state: OfficialDetailModels.reminderState(status: status, items: items),
            items: items,
            onRequestPermission: { requestAccess() },
            onClose: context.onClose
        )
        .detailChrome(OfficialDetailModels.reminderState(status: status, items: items))
        .task {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    private func refresh() async {
        guard let capability = context.sources.reminders else { return }
        let snapshot = await capability.latestSnapshot()
        status = snapshot.status
        items = OfficialDetailModels.reminderItems(snapshot.items, now: snapshot.now)
    }

    /// A user click on the permission button.
    private func requestAccess() {
        guard let capability = context.sources.reminders else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: "requestAccess", arguments: .object([:]))
            await refresh()
        }
    }
}

// MARK: - Next Meeting

struct NextMeetingLiveDetail: View {
    let context: OfficialDetailContext
    @State private var model = OfficialDetailModels.nextMeeting(status: nil, events: [], now: Date())

    var body: some View {
        NextMeetingDetailView(
            title: context.title,
            symbol: context.symbol,
            state: model.state,
            primaryText: model.primaryText,
            secondaryText: model.secondaryText,
            rows: model.rows,
            onJoin: model.joinableID.map { id in { join(id) } },
            onClose: context.onClose
        )
        .detailChrome(model.state)
        .task(id: settings) {
            while !Task.isCancelled {
                await refresh()
                try? await Task.sleep(for: .seconds(5))
            }
        }
    }

    /// The instance's resolved package settings, as the tile's script reads them.
    private var settings: NextMeetingDetailSettings { NextMeetingDetailSettings(context.settings) }

    private func refresh() async {
        guard let capability = context.sources.calendar else { return }
        let now = Date()
        let settings = settings
        let snapshot = await capability.latestSnapshot(hours: settings.lookAheadHours, includeEnded: settings.showEnded)
        model = OfficialDetailModels.nextMeeting(
            status: snapshot.status,
            events: snapshot.events,
            now: now,
            lookAheadHours: settings.lookAheadHours,
            maximumRows: settings.maximumRows,
            joinAvailableBeforeMinutes: settings.joinEarlyMinutes,
            showEnded: settings.showEnded,
            oneClickJoin: settings.oneClickJoin
        )
    }

    /// A user click on the join button.
    private func join(_ id: String) {
        guard let capability = context.sources.calendar else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: "join", arguments: .object(["id": .string(id)]))
        }
    }
}

// MARK: - GitHub Center

struct GitHubCenterLiveDetail: View {
    let context: OfficialDetailContext
    @State private var model = OfficialDetailModels.githubCenter(nil)

    var body: some View {
        GitHubCenterDetailView(
            title: context.title,
            symbol: context.symbol,
            state: model.state,
            primaryText: model.primaryText,
            secondaryText: model.secondaryText,
            rows: model.rows,
            onOpenFailingRun: model.failingNotificationID.map { id in { openNotification(id) } },
            onClose: context.onClose
        )
        .detailChrome(model.state)
        .task {
            guard let capability = context.sources.github else { return }
            while !Task.isCancelled {
                model = OfficialDetailModels.githubCenter(await capability.latestSnapshot())
                try? await Task.sleep(for: .seconds(30))
            }
        }
    }

    /// A user click on the failing-check button.
    private func openNotification(_ id: String) {
        guard let capability = context.sources.github else { return }
        Task { @MainActor in
            _ = try? await capability.invoke(method: "open", arguments: .object(["id": .string(id)]))
        }
    }
}

/// The Next Meeting package settings the detail honours, read from the instance's resolved settings
/// with the manifest defaults as fallback (same keys and defaults as the tile's script).
struct NextMeetingDetailSettings: Hashable {
    var lookAheadHours = 24
    var showEnded = false
    var maximumRows = 5
    var joinEarlyMinutes = 5
    var oneClickJoin = true

    init(_ settings: [String: JSONValue]) {
        func int(_ key: String) -> Int? {
            if case .number(let value)? = settings[key], value.isFinite { return Int(value) }
            return nil
        }
        if let value = int("lookAheadHours") { lookAheadHours = value }
        if case .bool(let value)? = settings["showEnded"] { showEnded = value }
        if let value = int("maximumRows") { maximumRows = value }
        if let value = int("joinEarlyMinutes") { joinEarlyMinutes = value }
        if case .bool(let value)? = settings["oneClickJoin"] { oneClickJoin = value }
    }
}
