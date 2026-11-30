import Foundation
import BuboDomain

// MARK: - External calendar changes

/// Something that happened to an upcoming calendar event OUTSIDE Bubo —
/// the organizer cancelled it, someone deleted it in the calendar, or
/// its time was changed. Bubo can't delete or retime calendar-owned
/// events itself, so any such difference between two consecutive
/// fetches is by definition an outside change the user should hear
/// about before they show up for a meeting that no longer exists.
enum ExternalCalendarChange: Equatable {
    /// The event is gone from the calendar.
    case removed(CalendarEvent)
    /// The event still exists but starts at a different time.
    case moved(CalendarEvent, newStart: Date)

    var event: CalendarEvent {
        switch self {
        case .removed(let event): return event
        case .moved(let event, _): return event
        }
    }
}

/// Pure diff of two consecutive event fetches. No EventKit, no clock —
/// everything it needs is passed in, so it is unit-tested directly.
enum ExternalCalendarChangeDetector {

    /// Above this many still-upcoming calendar events, a fetch that
    /// returns NONE of them is treated as an account or permission
    /// hiccup rather than a mass cancellation.
    static let wipeoutGuardCount = 3

    /// - Parameters:
    ///   - previous: the event set last shown to the user.
    ///   - current: the freshly fetched set.
    ///   - now: only events that have not started yet are reported — an
    ///     event that simply ended also leaves the fetch window.
    ///   - windowEnd: far edge of the current fetch window; events past
    ///     it are absent because of the window, not because of a delete.
    static func changes(
        previous: [CalendarEvent],
        current: [CalendarEvent],
        now: Date,
        windowEnd: Date
    ) -> [ExternalCalendarChange] {
        let currentIds = Set(current.map(\.id))
        let previousIds = Set(previous.map(\.id))

        let candidates = previous.filter { event in
            isCalendarOwned(event)
                && event.startDate > now
                && event.startDate < windowEnd
                && !currentIds.contains(event.id)
        }
        guard !candidates.isEmpty else { return [] }

        // Every calendar event vanished at once — far more likely an
        // account being re-added or access flickering than a real purge.
        let previousUpcoming = previous.filter { isCalendarOwned($0) && $0.startDate > now }
        if previousUpcoming.count >= wipeoutGuardCount,
           !current.contains(where: isCalendarOwned) {
            return []
        }

        // An event whose time changed gets a new occurrence id (the id
        // embeds the start time), so it looks like «one gone, one new»
        // sharing a base id. Pair each vanished event with a NEWLY
        // appeared one of the same base; the rest are true removals.
        var appearedByBase: [String: [CalendarEvent]] = [:]
        for event in current where isCalendarOwned(event) && !previousIds.contains(event.id) {
            appearedByBase[baseIdentifier(of: event.id), default: []].append(event)
        }

        return candidates.map { event in
            let base = baseIdentifier(of: event.id)
            if var matches = appearedByBase[base], !matches.isEmpty {
                let replacement = matches.removeFirst()
                appearedByBase[base] = matches
                return .moved(event, newStart: replacement.startDate)
            }
            return .removed(event)
        }
    }

    /// Calendar-owned events carry the `apple_` id prefix
    /// (`AppleCalendarService.fetchEvents`); local Bubo events don't.
    static func isCalendarOwned(_ event: CalendarEvent) -> Bool {
        event.id.hasPrefix("apple_")
    }

    /// `apple_<eventIdentifier>_<startTimestamp>` → the part before the
    /// trailing timestamp, shared by an event before and after a move.
    static func baseIdentifier(of id: String) -> String {
        guard let cut = id.lastIndex(of: "_") else { return id }
        return String(id[..<cut])
    }
}
