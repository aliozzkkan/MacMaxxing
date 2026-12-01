@preconcurrency import EventKit
import Foundation

/// EventKit-backed store. A fresh `EKEventStore` is created per call so a just-granted permission is honoured.
@MainActor
final class EventKitQuickEntryStore: QuickEntryStoring {
    private static func entityType(_ kind: QuickEntryKind) -> EKEntityType {
        kind == .event ? .event : .reminder
    }

    func access(for kind: QuickEntryKind) -> QuickEntryAccess {
        switch EKEventStore.authorizationStatus(for: Self.entityType(kind)) {
        case .fullAccess: return .granted
        case .notDetermined, .writeOnly: return .needsRequest
        default: return .denied
        }
    }

    func requestAccess(for kind: QuickEntryKind) async -> Bool {
        let permission: PermissionKind = kind == .event ? .calendar : .reminders
        return (try? await PermissionCenter.perform(.request, for: permission)) ?? false
    }

    func containerNames(for kind: QuickEntryKind) -> [String] {
        EKEventStore().calendars(for: Self.entityType(kind))
            .filter(\.allowsContentModifications)
            .map(\.title)
    }

    func save(_ entry: QuickEntry, containerName: String?) throws {
        let store = EKEventStore()
        let calendars = store.calendars(for: Self.entityType(entry.kind)).filter(\.allowsContentModifications)
        let calendar: EKCalendar?
        if let containerName {
            calendar = calendars.first { $0.title == containerName }
            guard calendar != nil else { throw QuickEntryError.containerNotFound(name: containerName, kind: entry.kind) }
        } else {
            calendar = entry.kind == .event ? store.defaultCalendarForNewEvents : store.defaultCalendarForNewReminders()
        }
        guard let calendar else { throw QuickEntryError.noDefaultContainer(entry.kind) }

        switch entry.kind {
        case .event:
            guard let start = entry.start else { throw QuickEntryError.saveFailed("start") }
            let event = EKEvent(eventStore: store)
            event.title = entry.title
            event.calendar = calendar
            event.isAllDay = entry.isAllDay
            event.startDate = start
            // All-day events end on their last day, not at the start of the following one.
            event.endDate = entry.isAllDay
                ? (entry.end ?? start).addingTimeInterval(-1)
                : (entry.end ?? start.addingTimeInterval(3600))
            if let location = entry.location { event.location = location }
            do { try store.save(event, span: .thisEvent, commit: true) } catch {
                throw QuickEntryError.saveFailed(error.localizedDescription)
            }
        case .reminder:
            let reminder = EKReminder(eventStore: store)
            reminder.title = entry.title
            reminder.calendar = calendar
            if let location = entry.location { reminder.notes = location }
            if let start = entry.start {
                let units: Set<Calendar.Component> = entry.isAllDay
                    ? [.year, .month, .day] : [.year, .month, .day, .hour, .minute]
                reminder.dueDateComponents = Calendar.current.dateComponents(units, from: start)
                if !entry.isAllDay { reminder.addAlarm(EKAlarm(absoluteDate: start)) }
            }
            do { try store.save(reminder, commit: true) } catch {
                throw QuickEntryError.saveFailed(error.localizedDescription)
            }
        }
    }
}
