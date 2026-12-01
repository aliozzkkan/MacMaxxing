import Foundation
import MacMaxxingCore

/// Pure mapping from a capability's typed host-side value to the plain values the restored detail
/// views draw. They mirror what the old readers (`SystemCalendarReader`, `SystemReminderReader`,
/// `NextMeetingSnapshotBuilder`, `GitHubWidgetSnapshotParser`) put into the widget rows.
enum OfficialDetailModels {
    // MARK: Calendar

    /// Today's timed events, at most three, each with its start as "HH:mm" (old `SystemCalendarReader`).
    static func calendarEvents(
        _ records: [CalendarEventRecord], now: Date, calendar: Calendar = .current
    ) -> [CalendarDetailView.Event] {
        let start = calendar.startOfDay(for: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? now
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm"
        return records
            .filter { !$0.isAllDay && $0.start < end && $0.end > start }
            .sorted { $0.start < $1.start }
            .prefix(3)
            .map { CalendarDetailView.Event(id: $0.id, title: $0.title, timeText: formatter.string(from: $0.start)) }
    }

    static func calendarState(
        status: CalendarAccessStatus?, events: [CalendarDetailView.Event]
    ) -> PackageDetailAvailability {
        switch status {
        case .needsAccess, .denied: return .needsPermission
        case .ok: return events.isEmpty ? .empty : .available
        case nil: return .empty
        }
    }

    // MARK: Reminders

    /// Open reminders due by the end of today, at most three, with "Tarihsiz" for undated ones.
    static func reminderItems(_ records: [ReminderRecord], now: Date) -> [RemindersDetailView.Item] {
        records.prefix(3).map { record in
            let due = RemindersCapability.dueText(record.dueDate, now: now) ?? ""
            return RemindersDetailView.Item(id: record.id, title: record.title, dueText: due.isEmpty ? L10n.tr("Tarihsiz") : due)
        }
    }

    static func reminderState(
        status: RemindersCapability.Snapshot.Status?, items: [RemindersDetailView.Item]
    ) -> PackageDetailAvailability {
        switch status {
        case .needsAccess, .denied: return .needsPermission
        case .ok: return items.isEmpty ? .empty : .available
        case .unavailable, nil: return .empty
        }
    }

    // MARK: Next meeting

    struct NextMeeting {
        let state: PackageDetailAvailability
        let primaryText: String
        let secondaryText: String?
        let rows: [NextMeetingDetailView.Row]
        /// The meeting the join button opens, when its link is available now.
        let joinableID: String?
    }

    static func nextMeeting(
        status: CalendarAccessStatus?,
        events: [CalendarEventRecord],
        now: Date,
        lookAheadHours: Int = 24,
        maximumRows: Int = 5,
        joinAvailableBeforeMinutes: Int = 5,
        showEnded: Bool = false,
        oneClickJoin: Bool = true
    ) -> NextMeeting {
        if status == .needsAccess || status == .denied {
            return NextMeeting(
                state: .unavailable,
                primaryText: L10n.tr("Takvim izni gerekiyor"),
                secondaryText: L10n.tr("Toplantıları görmek için takvim erişimi verin"),
                rows: [], joinableID: nil
            )
        }
        let horizon = now.addingTimeInterval(Double(min(max(lookAheadHours, 1), 168)) * 3_600)
        let candidates = events
            .filter { !$0.isAllDay && (showEnded || $0.end > now) && $0.start <= horizon }
            .sorted { $0.start < $1.start }
        guard let candidate = candidates.first else {
            return NextMeeting(
                state: .empty,
                primaryText: L10n.tr("Toplantı yok"),
                secondaryText: L10n.tr("Bugün için çevrim içi toplantı bulunamadı"),
                rows: [], joinableID: nil
            )
        }
        let seconds = Int(candidate.start.timeIntervalSince(now))
        let timing: String
        if seconds <= 0 { timing = L10n.tr("Şimdi devam ediyor") }
        else if seconds < 3_600 { timing = L10n.tr("\(max(1, seconds / 60)) dk sonra") }
        else { timing = L10n.tr("\(seconds / 3_600) sa \((seconds % 3_600) / 60) dk sonra") }
        let rows = candidates.prefix(min(max(maximumRows, 1), 12)).map { event -> NextMeetingDetailView.Row in
            let eventSeconds = Int(event.start.timeIntervalSince(now))
            let value: String
            if eventSeconds <= 0 && event.end > now { value = L10n.tr("Şimdi") }
            else if eventSeconds < 3_600 { value = L10n.tr("\(max(1, eventSeconds / 60)) dk") }
            else { value = L10n.tr("\(eventSeconds / 3_600) sa \((eventSeconds % 3_600) / 60) dk") }
            return NextMeetingDetailView.Row(id: event.id, title: event.title, value: value, detail: event.meetingURL?.host)
        }
        let joinable = oneClickJoin && candidate.meetingURL != nil
            && now >= candidate.start.addingTimeInterval(-Double(min(max(joinAvailableBeforeMinutes, 0), 60)) * 60)
        return NextMeeting(
            state: .available,
            primaryText: timing,
            secondaryText: candidate.title,
            rows: rows,
            joinableID: joinable ? candidate.id : nil
        )
    }

    // MARK: GitHub

    struct GitHubCenter {
        let state: PackageDetailAvailability
        let primaryText: String
        let secondaryText: String?
        let rows: [GitHubCenterDetailView.Row]
        /// The first failing CI notification, which the red button opens.
        let failingNotificationID: String?
    }

    static func githubCenter(_ snapshot: GitHubNotificationsCapability.Snapshot?) -> GitHubCenter {
        func message(_ state: PackageDetailAvailability, _ primary: String, _ secondary: String? = nil) -> GitHubCenter {
            GitHubCenter(state: state, primaryText: primary, secondaryText: secondary, rows: [], failingNotificationID: nil)
        }
        guard let snapshot else { return message(.empty, L10n.tr("Yükleniyor")) }
        switch snapshot.status {
        case "ghMissing": return message(.unavailable, L10n.tr("GitHub CLI bulunamadı"), L10n.tr("Homebrew ile gh kurulabilir"))
        case "signedOut": return message(.unavailable, L10n.tr("GitHub oturumu kapalı"))
        case "ok": break
        default: return message(.unavailable, L10n.tr("GitHub bildirimleri okunamadı"), L10n.tr("GitHub bildirimleri şu anda alınamıyor"))
        }
        let keys = ["review", "mention", "ci", "other"]
        let rows = keys.map { key in
            GitHubCenterDetailView.Row(
                id: key,
                title: GitHubNotificationsCapability.groupLabel(key),
                value: "\(snapshot.count(ofGroup: key))"
            )
        }
        let failing = snapshot.notifications.first { GitHubNotificationsCapability.group(of: $0.reason).key == "ci" }
        let failures = snapshot.count(ofGroup: "ci")
        let reviews = snapshot.count(ofGroup: "review")
        let mentions = snapshot.count(ofGroup: "mention")
        return GitHubCenter(
            state: .available,
            primaryText: failures > 0 ? L10n.tr("\(count: failures) kontrol başarısız") : L10n.tr("GitHub sakin"),
            secondaryText: L10n.tr("\(count: reviews) inceleme · \(count: mentions) bildirim"),
            rows: rows,
            failingNotificationID: failures > 0 ? failing?.id : nil
        )
    }
}
