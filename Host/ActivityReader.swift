import EventKit
import Foundation

@MainActor
final class ActivityReader {
    private var sources: Set<CallSource> = []
    private var query = ActivityQuery()

    func status(_ source: CallSource) -> EKAuthorizationStatus {
        switch source {
        case .calendar: return EKEventStore.authorizationStatus(for: .event)
        case .reminder: return EKEventStore.authorizationStatus(for: .reminder)
        default: return .restricted
        }
    }

    // Only an explicit opt-in can trigger a permission prompt. Refresh never does.
    func request(_ source: CallSource) async throws -> Bool {
        switch status(source) {
        case .fullAccess: return true
        case .notDetermined, .writeOnly:
            let store = EKEventStore()
            switch source {
            case .calendar: return try await store.requestFullAccessToEvents()
            case .reminder: return try await store.requestFullAccessToReminders()
            default: return false
            }
        default: return false
        }
    }

    func read(calendar: Bool, reminders: Bool, now: Date) async
        -> (contexts: [CallContext], failed: Set<CallSource>) {
        var requested: Set<CallSource> = []
        if calendar { requested.insert(.calendar) }
        if reminders { requested.insert(.reminder) }
        let allowed = requested.filter { status($0) == .fullAccess }
        // Retain a store for change notifications, but release its cache on opt-out.
        if sources != allowed {
            sources = allowed
            query = ActivityQuery()
        }
        let current = query
        let results = await current.fetch(allowed, now: now)
        var contexts: [CallContext] = []
        var failed = requested
        for (source, items) in results {
            guard !Task.isCancelled, current === query, status(source) == .fullAccess else { continue }
            contexts.append(contentsOf: items)
            failed.remove(source)
        }
        return (contexts, failed)
    }
}

// EventKit's event search is synchronous. Keep it off the main actor and pass
// only bounded value snapshots back to the app. No calendar item is modified.
private actor ActivityQuery {
    private lazy var store = EKEventStore()

    func fetch(_ sources: Set<CallSource>, now: Date) async -> [CallSource: [CallContext]] {
        var results: [CallSource: [CallContext]] = [:]
        let horizon = now.addingTimeInterval(7 * 86400)
        if sources.contains(.calendar), !Task.isCancelled,
           EKEventStore.authorizationStatus(for: .event) == .fullAccess {
            let since = now.addingTimeInterval(-4 * 3600)
            let predicate = store.predicateForEvents(withStart: since, end: horizon, calendars: nil)
            let events = store.events(matching: predicate).filter { event in
                guard let start = event.startDate, let end = event.endDate,
                      start <= horizon, end > since, event.status != .canceled else { return false }
                return event.attendees?.contains { $0.isCurrentUser && $0.participantStatus == .declined } != true
            }
            results[.calendar] = events.sorted { $0.startDate < $1.startDate }.prefix(192).map {
                Self.snapshot($0, source: .calendar, date: $0.startDate, end: $0.endDate, timed: !$0.isAllDay)
            }
        }
        if sources.contains(.reminder), !Task.isCancelled,
           EKEventStore.authorizationStatus(for: .reminder) == .fullAccess {
            // EventKit needs both bounds nil to include undated incomplete reminders.
            // Filter metadata first, before reading any titles, locations or notes.
            let predicate = store.predicateForIncompleteReminders(withDueDateStarting: nil, ending: nil, calendars: nil)
            results[.reminder] = await withCheckedContinuation { continuation in
                _ = store.fetchReminders(matching: predicate) { @Sendable items in
                    continuation.resume(returning: items.map { Self.pending($0, now: now, horizon: horizon) })
                }
            }
        }
        return results
    }

    private static func pending(_ items: [EKReminder], now: Date, horizon: Date) -> [CallContext] {
        var dated: [(item: EKReminder, date: Date, end: Date?)] = []
        var undated: [(item: EKReminder, changed: Date)] = []
        let since = now.addingTimeInterval(-86400)
        let recent = now.addingTimeInterval(-7 * 86400)
        var calendar = Calendar(identifier: .gregorian)
        for item in items where !item.isCompleted {
            if let parts = item.dueDateComponents ?? item.startDateComponents {
                // A reminder with no time zone floats with the device.
                calendar.timeZone = parts.timeZone ?? .current
                guard let date = calendar.date(from: parts), date >= since, date <= horizon else { continue }
                let end = parts.hour == nil ? calendar.date(byAdding: .day, value: 1, to: date) : nil
                dated.append((item, date, end))
            } else if let changed = item.lastModifiedDate ?? item.creationDate, changed >= recent {
                undated.append((item, changed))
            }
        }
        let due = dated.sorted { $0.date < $1.date }.prefix(128).map {
            snapshot($0.item, source: .reminder, date: $0.date, end: $0.end, timed: $0.end == nil)
        }
        let recentItems = undated.sorted { $0.changed > $1.changed }.prefix(32).map {
            snapshot($0.item, source: .reminder, date: nil, end: nil, timed: false)
        }
        return due + recentItems
    }

    private static func snapshot(_ item: EKCalendarItem, source: CallSource, date: Date?, end: Date?, timed: Bool) -> CallContext {
        func excerpt(_ text: String?, limit: Int) -> String {
            String(decoding: (text ?? "").utf8.prefix(limit), as: UTF8.self)
        }
        let url = item.url
        let telephone = url?.scheme?.lowercased() == "tel" ? url?.absoluteString.removingPercentEncoding : nil
        let details = [excerpt(item.location, limit: 384), excerpt(telephone, limit: 96),
                       excerpt(item.notes, limit: 3000)].joined(separator: "\n")
        return CallContext(source: source, title: excerpt(item.title, limit: 256), details: details,
                           date: date, end: end, timed: timed)
    }
}
