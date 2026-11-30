import EventKit
import Foundation
import os
import BuboDomain

private let appleCalendarLogger = Logger(subsystem: "com.avpv.Bubo", category: "AppleCalendar")

/// Provides access to calendars configured in the native macOS Calendar.app
/// via EventKit. This includes iCloud, Exchange, Google, CalDAV, and any other
/// accounts the user has set up in System Settings → Internet Accounts.
///
/// Uses a shared EKEventStore instance and listens for external changes
/// (e.g. user edits in Calendar.app).
class AppleCalendarService {
    /// Shared event store — creating multiple instances is expensive and discouraged by Apple.
    static let shared = AppleCalendarService()

    /// Exposed for AppleRemindersService — single store for the entire app.
    static var sharedStore: EKEventStore { shared.store }

    private var store = EKEventStore()

    /// Posted when the underlying EKEventStore detects changes (events added/modified/deleted
    /// in Calendar.app or via iCloud sync). Observers should re-fetch events.
    static let calendarDataChanged = Notification.Name("AppleCalendarDataChanged")

    /// Posted when the user resolves the Calendar permission prompt (grant
    /// or deny) via the in-app Connect button. Mirrors
    /// `AppleRemindersService.authorizationDidChange` so the menu bar
    /// permission banner can drop the moment access is granted.
    static let authorizationDidChange = Notification.Name("AppleCalendarAuthorizationDidChange")

    private var storeChangedObserver: Any?

    /// Store used only to send remote-refresh requests (see
    /// `triggerRemoteRefresh`). Kept alive between calls so releasing
    /// it can't abort a refresh that is still in flight, and replaced
    /// once it is older than `refreshStoreLifetime` so the request
    /// never rides a connection old enough to have gone stale.
    private var refreshStore: EKEventStore?
    private var refreshStoreCreatedAt = Date.distantPast
    private static let refreshStoreLifetime: TimeInterval = 120

    /// Freshness of the change-push channel: the later of «shared store
    /// (re)created» and «last `EKEventStoreChanged` received». The sync
    /// coordinator's self-heal reads it to tell a quiet calendar from a
    /// dead `calendard` connection.
    private(set) var lastPushActivityAt = Date()

    private init() {
        subscribeToStoreChanges()
    }

    /// Forward `EKEventStoreChanged` from the CURRENT shared store to our
    /// own notification on the main queue. Re-run after every rebuild —
    /// the observer is bound to one store instance.
    private func subscribeToStoreChanges() {
        if let observer = storeChangedObserver {
            NotificationCenter.default.removeObserver(observer)
        }
        storeChangedObserver = NotificationCenter.default.addObserver(
            forName: .EKEventStoreChanged,
            object: store,
            queue: .main
        ) { [weak self] _ in
            self?.lastPushActivityAt = Date()
            NotificationCenter.default.post(name: Self.calendarDataChanged, object: nil)
        }
    }

    /// A throwaway store for one read. The shared store is long-lived
    /// (it carries the change pushes and the writes), and a long-lived
    /// `EKEventStore` whose connection to `calendard` silently died —
    /// sleep/wake is the usual killer — keeps answering from the
    /// snapshot it had at that moment: events deleted on the server stay
    /// on the timeline for days, and `EKEvent.refresh()` confirms them
    /// from the same frozen snapshot. A new store connects afresh and
    /// reads the database as it is now. One XPC handshake per sync; the
    /// `EKEvent`s it returns are mapped to value types before it goes
    /// away.
    private func freshReadStore() -> EKEventStore {
        EKEventStore()
    }

    deinit {
        if let observer = storeChangedObserver {
            NotificationCenter.default.removeObserver(observer)
        }
    }

    /// Current authorization status for calendar access.
    static var authorizationStatus: EKAuthorizationStatus {
        EKEventStore.authorizationStatus(for: .event)
    }

    static var hasAccess: Bool {
        authorizationStatus == .fullAccess
    }

    /// Request access to the user's calendars. Returns true if access was granted.
    func requestAccess() async -> Bool {
        do {
            let granted = try await store.requestFullAccessToEvents()
            // Carry the grant result — the static authorizationStatus
            // can lag the continuation, so listeners that only consult
            // it get a stale `.notDetermined` right after a successful
            // grant. See AppleRemindersService.requestAccess for the
            // same pattern.
            NotificationCenter.default.post(
                name: Self.authorizationDidChange,
                object: nil,
                userInfo: ["granted": granted]
            )
            return granted
        } catch {
            appleCalendarLogger.error("Failed to request full access: \(error)")
            NotificationCenter.default.post(name: Self.authorizationDidChange, object: nil)
            return false
        }
    }

    /// List all calendars available in the system Calendar.app, grouped by source/account.
    func listCalendars() -> [CalendarInfo] {
        freshReadStore().calendars(for: .event).map { cal in
            CalendarInfo(
                id: cal.calendarIdentifier,
                title: cal.title,
                accountName: cal.source.title,
                sourceId: cal.source.sourceIdentifier,
                color: cal.cgColor
            )
        }
        .sorted { a, b in
            if a.accountName != b.accountName { return a.accountName < b.accountName }
            return a.title < b.title
        }
    }

    /// Titles of the accounts whose calendars live on a calendar server
    /// Bubo can sign in to directly (CalDAV-type sources: Yandex,
    /// iCloud, Fastmail, self-hosted and the like). Local, subscribed,
    /// birthday and Exchange sources are left out.
    func serverAccountNames() -> [String] {
        let names = freshReadStore().sources
            .filter { $0.sourceType == .calDAV }
            .map(\.title)
        return Array(Set(names)).sorted()
    }

    /// List calendars grouped by account name.
    func listCalendarsByAccount() -> [(account: String, calendars: [CalendarInfo])] {
        let all = listCalendars()
        let grouped = Dictionary(grouping: all) { $0.accountName }
        return grouped
            .sorted { $0.key < $1.key }
            .map { (account: $0.key, calendars: $0.value) }
    }

    /// Ask EventKit to pull the latest data from remote calendar sources
    /// (iCloud, Google, Exchange, CalDAV). This is asynchronous — the actual
    /// data arrives later via an `EKEventStoreChanged` notification.
    ///
    /// Deliberately does NOT call `store.reset()`: `reset()` rolls back
    /// unsaved changes and invalidates every `EKEvent` / `EKReminder`
    /// the store has ever handed out (including the ones
    /// `AppleRemindersService` is holding — it shares this store), and
    /// it can abort an in-flight sync request to `calendard`. It is not
    /// a cache flush; `events(matching:)` already reads the daemon's
    /// current database state.
    ///
    /// The request goes out over its OWN recently opened connection,
    /// not the shared store's. A long-lived store whose link to
    /// `calendard` has silently died swallows the call: macOS is never
    /// asked to check the server, so server-side changes (a meeting
    /// cancelled in Google / Exchange / CalDAV) reach the local
    /// database only when the user happens to open Calendar — and Bubo
    /// shows events that no longer exist until then. Same reasoning as
    /// `freshReadStore`, applied to the one call that makes macOS go
    /// and look.
    func triggerRemoteRefresh() {
        let now = Date()
        if refreshStore == nil || now.timeIntervalSince(refreshStoreCreatedAt) > Self.refreshStoreLifetime {
            refreshStore = EKEventStore()
            refreshStoreCreatedAt = now
        }
        refreshStore?.refreshSourcesIfNecessary()
    }

    /// Rebuild the EventKit store to pick up a TCC state change. A store
    /// created before the user granted access caches the pre-grant
    /// authorization and keeps returning empty results, so the Settings
    /// connect flows call this once after a grant.
    ///
    /// Must NOT be called on the periodic sync path: replacing the store
    /// tears down the IPC connection to `calendard` that delivers
    /// `EKEventStoreChanged` pushes, aborts any remote refresh that is
    /// still in flight, and swaps the shared store out from under
    /// `AppleRemindersService`. Rebuilding on every sync is precisely
    /// what made external edits (new / deleted events) stop reaching
    /// the app.
    func rebuildStore() {
        store = EKEventStore()
        lastPushActivityAt = Date()
        subscribeToStoreChanges()
    }

    /// Replace a shared store whose push connection is dead (or presumed
    /// dead after sleep). Reads are already correct — they use a fresh
    /// store — so this only restores live `EKEventStoreChanged` delivery
    /// and gives writes a working connection. The single entry point for
    /// coordinator-initiated rebuilds, so the «never on the periodic
    /// sync path» rule above stays auditable.
    func rebuildForSelfHeal(reason: String) {
        appleCalendarLogger.warning("store_rebuilt reason=\(reason)")
        rebuildStore()
    }

    /// Fetch events from selected Apple calendars within a date range.
    func fetchEvents(from: Date, to: Date, onlyCalendarIds: [String] = []) -> [CalendarEvent] {
        // Every read goes through a fresh store — see `freshReadStore`.
        let readStore = freshReadStore()
        let calendars: [EKCalendar]?
        if onlyCalendarIds.isEmpty {
            calendars = nil
        } else {
            let matched = readStore.calendars(for: .event).filter {
                onlyCalendarIds.contains($0.calendarIdentifier)
            }
            if matched.isEmpty {
                // Every saved id is gone — calendar identifiers change
                // when an account is removed and re-added. Filtering by
                // dead ids would silently show nothing from Apple
                // Calendar forever; fall back to all calendars.
                appleCalendarLogger.warning("selected_calendars_missing saved=\(onlyCalendarIds.count) falling_back=all")
                calendars = nil
            } else {
                calendars = matched
            }
        }

        let predicate = readStore.predicateForEvents(withStart: from, end: to, calendars: calendars)
        let ekEvents = readStore.events(matching: predicate)

        return ekEvents.compactMap { ek in
            guard !ek.isAllDay else { return nil }
            // Skip cancelled/deleted events — remote calendars (Google,
            // Exchange, iCloud) may keep them around with a .canceled status
            // for a while before fully removing them from the database.
            guard ek.status != .canceled else { return nil }

            // Skip invitations the user declined. Calendar.app hides
            // them by default («Show Declined Events» is off), but
            // EventKit keeps returning them — so a meeting declined
            // months ago, recurring ones especially, stayed in Bubo's
            // timeline and kept firing reminders while being invisible
            // in the calendar itself.
            if let me = ek.attendees?.first(where: { $0.isCurrentUser }),
               me.participantStatus == .declined {
                return nil
            }

            // Explicitly force EventKit to confirm the event still exists in the
            // local database. This catches "ghost" deleted events that EventKit's
            // index still returns when Apple Calendar is closed, even after a sync.
            guard ek.refresh() else { return nil }

            let baseId = "apple_\(ek.eventIdentifier ?? UUID().uuidString)"
            let uniqueId = "\(baseId)_\(ek.startDate.timeIntervalSince1970)"

            return CalendarEvent(
                id: uniqueId,
                title: ek.title ?? "Untitled",
                startDate: ek.startDate,
                endDate: ek.endDate,
                location: ek.location,
                description: ek.notes,
                calendarName: ek.calendar.title,
                seriesId: ek.hasRecurrenceRules ? baseId : nil,
                eventType: .standard,
                colorTag: nil
            )
        }
    }

    /// The facts `CalDAVVerificationService` needs to check each external
    /// occurrence against a CalDAV server: Bubo's occurrence / series ids
    /// (identical scheme to `fetchEvents`, so verifier output can be used
    /// as filter keys), the calendar + account titles for matching, and
    /// the iCalendar UID EventKit keeps in
    /// `calendarItemExternalIdentifier`. Same all-day / canceled /
    /// declined / refresh filters as `fetchEvents` — the verifier should
    /// only reason about events Bubo can actually display.
    func externalEventSyncKeys(from: Date, to: Date) -> [ExternalEventSyncKey] {
        let readStore = freshReadStore()
        let predicate = readStore.predicateForEvents(withStart: from, end: to, calendars: nil)
        return readStore.events(matching: predicate).compactMap { ek in
            guard !ek.isAllDay, ek.status != .canceled else { return nil }
            if let me = ek.attendees?.first(where: { $0.isCurrentUser }),
               me.participantStatus == .declined {
                return nil
            }
            guard ek.refresh() else { return nil }
            let baseId = "apple_\(ek.eventIdentifier ?? UUID().uuidString)"
            return ExternalEventSyncKey(
                occurrenceId: "\(baseId)_\(ek.startDate.timeIntervalSince1970)",
                seriesKey: ek.hasRecurrenceRules ? baseId : nil,
                calendarTitle: ek.calendar.title,
                accountName: ek.calendar.source.title,
                uid: ek.calendarItemExternalIdentifier,
                // Created or edited in the last 15 minutes: may not be
                // on the server yet, so its absence there proves nothing.
                recentlyModified: (ek.lastModifiedDate ?? ek.creationDate)
                    .map { Date().timeIntervalSince($0) < 15 * 60 } ?? false
            )
        }
    }

    /// Create a new event in Apple Calendar.
    /// - Parameters:
    ///   - event: The event data to create.
    ///   - calendarId: The calendar identifier to add the event to. Uses the default calendar if nil.
    func createEvent(_ event: CalendarEvent, calendarId: String? = nil) throws {
        let ekEvent = EKEvent(eventStore: store)
        ekEvent.title = event.title
        ekEvent.startDate = event.startDate
        ekEvent.endDate = event.endDate
        ekEvent.location = event.location
        ekEvent.notes = event.description
        if let calendarId,
           let calendar = store.calendars(for: .event).first(where: { $0.calendarIdentifier == calendarId }) {
            ekEvent.calendar = calendar
        } else {
            ekEvent.calendar = store.defaultCalendarForNewEvents
        }
        try store.save(ekEvent, span: .thisEvent)
    }

    /// The identifier of the default calendar for new events, if available.
    var defaultCalendarId: String? {
        store.defaultCalendarForNewEvents?.calendarIdentifier
    }

    /// Shift the start and end times of an Apple Calendar event by a given number of minutes.
    func shiftEventTime(id: String, byMinutes minutes: Int) throws {
        var actualId = id.replacingOccurrences(of: "apple_", with: "")
        if let lastUnderscore = actualId.lastIndex(of: "_") {
            // Strip the timestamp we added to make it unique per occurrence
            actualId = String(actualId[..<lastUnderscore])
        }
        
        guard let ekEvent = store.event(withIdentifier: actualId) else {
            throw NSError(domain: "AppleCalendarService", code: 404, userInfo: [NSLocalizedDescriptionKey: "Event not found."])
        }
        let interval = TimeInterval(minutes * 60)
        ekEvent.startDate = ekEvent.startDate.addingTimeInterval(interval)
        ekEvent.endDate = ekEvent.endDate.addingTimeInterval(interval)
        try store.save(ekEvent, span: .thisEvent)
    }

    // MARK: - Types

    struct CalendarInfo: Identifiable {
        let id: String
        let title: String
        let accountName: String
        let sourceId: String
        let color: CGColor?

        var displayName: String {
            title
        }
    }
}
