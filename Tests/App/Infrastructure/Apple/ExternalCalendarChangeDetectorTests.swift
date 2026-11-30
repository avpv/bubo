import XCTest
@testable import Bubo
@testable import BuboDomain

// MARK: - ExternalCalendarChangeDetector Tests
//
// The detector is a pure diff of two consecutive fetches: which
// upcoming calendar-owned events were removed or retimed outside Bubo.

final class ExternalCalendarChangeDetectorTests: XCTestCase {

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private var windowEnd: Date { now.addingTimeInterval(14 * 86_400) }

    /// Calendar-owned event with the production id shape
    /// `apple_<identifier>_<startTimestamp>`.
    private func calendarEvent(_ identifier: String, startsIn seconds: TimeInterval) -> CalendarEvent {
        let start = now.addingTimeInterval(seconds)
        return CalendarEvent(
            id: "apple_\(identifier)_\(start.timeIntervalSince1970)",
            title: identifier,
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            location: nil,
            description: nil,
            calendarName: nil,
            eventType: .standard
        )
    }

    private func localEvent(_ id: String, startsIn seconds: TimeInterval) -> CalendarEvent {
        let start = now.addingTimeInterval(seconds)
        return CalendarEvent(
            id: id,
            title: id,
            startDate: start,
            endDate: start.addingTimeInterval(3600),
            location: nil,
            description: nil,
            calendarName: nil,
            eventType: .standard
        )
    }

    private func detect(_ previous: [CalendarEvent], _ current: [CalendarEvent]) -> [ExternalCalendarChange] {
        ExternalCalendarChangeDetector.changes(
            previous: previous, current: current, now: now, windowEnd: windowEnd
        )
    }

    func testVanishedUpcomingEventIsReportedAsRemoved() {
        let standup = calendarEvent("standup", startsIn: 3600)
        let review = calendarEvent("review", startsIn: 7200)
        XCTAssertEqual(detect([standup, review], [review]), [.removed(standup)])
    }

    func testUnchangedSetReportsNothing() {
        let standup = calendarEvent("standup", startsIn: 3600)
        XCTAssertTrue(detect([standup], [standup]).isEmpty)
    }

    func testEventThatAlreadyStartedIsNotARemoval() {
        // It left the fetch window because time passed, not because
        // someone deleted it.
        let running = calendarEvent("running", startsIn: -600)
        let later = calendarEvent("later", startsIn: 7200)
        XCTAssertTrue(detect([running, later], [later]).isEmpty)
    }

    func testLocalEventsAreNeverReported() {
        // Bubo's own events are deleted by the user, with their own toast.
        let local = localEvent("local-1", startsIn: 3600)
        let cal = calendarEvent("cal", startsIn: 7200)
        XCTAssertTrue(detect([local, cal], [cal]).isEmpty)
    }

    func testRetimedEventIsReportedAsMovedNotRemoved() {
        let before = calendarEvent("sync", startsIn: 3600)
        let after = calendarEvent("sync", startsIn: 10_800)
        let other = calendarEvent("other", startsIn: 20_000)
        XCTAssertEqual(
            detect([before, other], [after, other]),
            [.moved(before, newStart: after.startDate)]
        )
    }

    func testRemovedOccurrenceOfARecurringSeriesIsARemoval() {
        // Sibling occurrences share the base id but were already there —
        // they must not be mistaken for the «new time» of the gone one.
        let monday = calendarEvent("weekly", startsIn: 86_400)
        let nextMonday = calendarEvent("weekly", startsIn: 8 * 86_400)
        XCTAssertEqual(detect([monday, nextMonday], [nextMonday]), [.removed(monday)])
    }

    func testTotalWipeoutIsTreatedAsAGlitch() {
        // Three or more upcoming events and a fetch with no calendar
        // events at all: an account or permission hiccup, not a purge.
        let events = (1...3).map { calendarEvent("e\($0)", startsIn: Double($0) * 3600) }
        XCTAssertTrue(detect(events, []).isEmpty)
        XCTAssertTrue(detect(events, [localEvent("local", startsIn: 3600)]).isEmpty)
    }

    func testEventBeyondTheWindowIsNotReported() {
        let far = calendarEvent("far", startsIn: 30 * 86_400)
        let near = calendarEvent("near", startsIn: 3600)
        XCTAssertTrue(detect([far, near], [near]).isEmpty)
    }

    func testBaseIdentifierDropsTheTimestampSuffix() {
        XCTAssertEqual(
            ExternalCalendarChangeDetector.baseIdentifier(of: "apple_ABC:123_1800003600.0"),
            "apple_ABC:123"
        )
    }
}
