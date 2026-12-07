//
//  MBEventDeduplicationTests.swift
//  MeetingBar
//

import XCTest

@testable import MeetingBar

final class MBEventDeduplicationTests: BaseTestCase {
    private let start = Date()
    private var end: Date { start.addingTimeInterval(1800) }

    /// Google gives the organizer's and the guest's copies the same id.
    private func organizerCopy() -> MBEvent {
        makeFakeEvent(
            id: "shared-meeting",
            start: start,
            end: end,
            calendarID: "organizer@example.com",
            organizer: MBEventOrganizer(email: "organizer@example.com", name: "Organizer", isCurrentUser: true)
        )
    }

    private func guestCopy() -> MBEvent {
        makeFakeEvent(
            id: "shared-meeting",
            start: start,
            end: end,
            participationStatus: .pending,
            calendarID: "guest@example.com",
            organizer: MBEventOrganizer(email: "organizer@example.com", name: "Organizer")
        )
    }

    func testKeepsEachCalendarsCopyOfSharedMeeting() {
        for events in [[organizerCopy(), guestCopy()], [guestCopy(), organizerCopy()]] {
            let result = events.deduplicatedPerCalendar()

            XCTAssertEqual(result.count, 2)
            let organizer = result.first { $0.calendar.id == "organizer@example.com" }
            let guest = result.first { $0.calendar.id == "guest@example.com" }
            XCTAssertEqual(organizer?.id, "shared-meeting")
            XCTAssertEqual(guest?.id, "shared-meeting:guest@example.com")
            XCTAssertEqual(guest?.participationStatus, .pending)
            XCTAssertEqual(guest?.meetingIdentifier, "shared-meeting")
        }
    }

    func testAnswerToRenamedCopyUsesGooglesEventID() throws {
        let events = [organizerCopy(), guestCopy()].deduplicatedPerCalendar()
        let guest = try XCTUnwrap(events.first { $0.calendar.id == "guest@example.com" })

        let request = try GCEventStore.responseRequest(
            for: guest,
            attendeeEmail: "guest@example.com",
            response: .accepted
        )

        XCTAssertEqual(request.url?.path, "/calendar/v3/calendars/guest@example.com/events/shared-meeting")
    }

    func testAnswerForAllEventsGoesToTheSeries() throws {
        var occurrence = guestCopy()
        occurrence.recurrenceSeries = RecurrenceSeriesKey(calendarID: occurrence.calendar.id, seriesID: "weekly-sync")

        let thisEvent = try GCEventStore.responseRequest(
            for: occurrence, attendeeEmail: "guest@example.com", response: .accepted, scope: .thisEvent
        )
        let allEvents = try GCEventStore.responseRequest(
            for: occurrence, attendeeEmail: "guest@example.com", response: .accepted, scope: .allEvents
        )

        XCTAssertEqual(thisEvent.url?.path, "/calendar/v3/calendars/guest@example.com/events/shared-meeting")
        XCTAssertEqual(allEvents.url?.path, "/calendar/v3/calendars/guest@example.com/events/weekly-sync")
        XCTAssertEqual(allEvents.httpBody, thisEvent.httpBody)
    }

    func testAnswerForAllEventsOfASingleEventIsRefused() {
        XCTAssertThrowsError(try GCEventStore.responseRequest(
            for: guestCopy(), attendeeEmail: "guest@example.com", response: .accepted, scope: .allEvents
        ))
    }

    func testDeduplicationIsStableWhenRepeated() {
        let once = [organizerCopy(), guestCopy()].deduplicatedPerCalendar()
        let twice = once.deduplicatedPerCalendar()

        XCTAssertEqual(Set(twice.map(\.id)), Set(once.map(\.id)))
    }

    func testCollapsesRepeatFetchThroughSameCalendar() {
        let result = [guestCopy(), guestCopy()].deduplicatedPerCalendar()

        XCTAssertEqual(result.map(\.id), ["shared-meeting"])
    }

    func testOneCopyPerMeetingPrefersOrganizerCopy() {
        let events = [guestCopy(), organizerCopy()].deduplicatedPerCalendar()

        let result = events.oneCopyPerMeeting()

        XCTAssertEqual(result.map(\.calendar.id), ["organizer@example.com"])
    }

    func testOneCopyPerMeetingKeepsSeparateMeetings() {
        let other = makeFakeEvent(id: "other-meeting", start: start, end: end)

        let result = [guestCopy(), other].oneCopyPerMeeting()

        XCTAssertEqual(Set(result.map(\.id)), ["shared-meeting", "other-meeting"])
    }
}
