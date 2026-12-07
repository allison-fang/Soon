//
//  TimelineBrowsingTests.swift
//  MeetingBarTests
//

import Defaults
import XCTest

@testable import MeetingBar

@MainActor
final class TimelineBrowsingTests: BaseTestCase {
    private func range(_ harness: AppModelTestHarness, days: Int) -> DateInterval {
        TimelineDay.today.stepped(by: days, now: harness.fixedNow, calendar: .current)
            .interval(now: harness.fixedNow, calendar: .current)
    }

    private func event(_ id: String, in range: DateInterval) -> MBEvent {
        makeFakeEvent(id: id, start: range.start.addingTimeInterval(9 * 3600), end: range.start.addingTimeInterval(10 * 3600))
    }

    func testDayInsideTheRefreshWindowIsNotFetchedAgain() async {
        Defaults[.showEventsForPeriod] = .today_n_tomorrow
        let harness = AppModelTestHarness()

        harness.model.send(.timelineRangeShown(range(harness, days: 0)))
        harness.model.send(.timelineRangeShown(range(harness, days: 1)))
        await harness.flushAsyncActions()

        XCTAssertTrue(harness.fetchedRanges.isEmpty)
        XCTAssertNil(harness.model.state.browsed)
    }

    func testDayOutsideTheRefreshWindowIsFetchedWithoutTouchingTheRefreshedEvents() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        let today = event("TODAY", in: range(harness, days: 0))
        harness.model.send(.eventsLoaded([today]))
        let later = range(harness, days: 4)
        harness.fetchedEvents = [event("LATER", in: later)]

        harness.model.send(.timelineRangeShown(later))
        XCTAssertEqual(harness.model.state.browsed?.status, .loading)
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.fetchedRanges, [later])
        XCTAssertEqual(harness.model.state.browsed?.events.map(\.id), ["LATER"])
        XCTAssertEqual(harness.model.state.browsed?.status, .loaded)
        XCTAssertEqual(harness.model.state.events.map(\.id), ["TODAY"])
        XCTAssertEqual(harness.reconciledEventIDs.last, ["TODAY"])
    }

    func testFailedFetchIsReportedNotEmpty() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        harness.fetchError = URLError(.notConnectedToInternet)

        harness.model.send(.timelineRangeShown(range(harness, days: -1)))
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.model.state.browsed?.status, .failed)
    }

    func testOlderFetchCannotReplaceANewerDay() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness(asyncOperationDelayNanoseconds: 20_000_000)
        let first = range(harness, days: 3)
        let second = range(harness, days: 4)
        harness.fetchedEvents = [event("SECOND", in: second)]

        harness.model.send(.timelineRangeShown(first))
        harness.model.send(.timelineRangeShown(second))
        try? await Task.sleep(nanoseconds: 80_000_000)

        XCTAssertEqual(harness.model.state.browsed?.range, second)
        XCTAssertEqual(harness.model.state.browsed?.events.map(\.id), ["SECOND"])
    }

    func testRefreshReloadsTheShownDayOnlyWhileTheTimelineIsOpen() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        let later = range(harness, days: 2)
        harness.model.send(.timelineRangeShown(later))
        await harness.flushAsyncActions()

        harness.model.send(.eventsLoaded([]))
        await harness.flushAsyncActions()
        XCTAssertEqual(harness.fetchedRanges, [later, later])

        harness.model.send(.timelineRangeShown(nil))
        harness.model.send(.eventsLoaded([]))
        await harness.flushAsyncActions()
        XCTAssertEqual(harness.fetchedRanges, [later, later])
        XCTAssertEqual(harness.model.state.browsed?.range, later)
        XCTAssertEqual(harness.model.state.browsed?.isVisible, false)
    }

    func testReopeningOnTheSameDayKeepsItsEventsWhileReloading() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        let later = range(harness, days: 2)
        harness.fetchedEvents = [event("LATER", in: later)]
        harness.model.send(.timelineRangeShown(later))
        await harness.flushAsyncActions()
        harness.model.send(.timelineRangeShown(nil))

        harness.model.send(.timelineRangeShown(later))

        XCTAssertEqual(harness.model.state.browsed?.events.map(\.id), ["LATER"])
        XCTAssertEqual(harness.model.state.browsed?.isVisible, true)
    }

    func testBrowsedEventsCanBeJoinedAndAnswered() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        let later = range(harness, days: 3)
        var invite = makeFakeEvent(
            id: "INVITE",
            start: later.start.addingTimeInterval(9 * 3600),
            end: later.start.addingTimeInterval(10 * 3600),
            participationStatus: .pending,
            attendees: [MBEventAttendee(email: "me@example.com", status: .pending, isCurrentUser: true)]
        )
        invite.canRespond = true
        harness.fetchedEvents = [invite]
        harness.model.send(.timelineRangeShown(later))
        await harness.flushAsyncActions()

        harness.model.send(.joinMeeting(eventID: "INVITE"))
        harness.model.send(.respondToEvent(eventID: "INVITE", response: .accepted))
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.openedMeetingIDs, ["INVITE"])
        XCTAssertEqual(harness.eventResponses.map(\.id), ["INVITE"])
        XCTAssertEqual(harness.model.state.browsed?.events.first?.participationStatus, .accepted)
    }

    func testProviderChangeDropsTheBrowsedDay() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        harness.model.send(.timelineRangeShown(range(harness, days: 2)))
        await harness.flushAsyncActions()

        harness.model.send(.providerChanged(.googleCalendar))

        XCTAssertNil(harness.model.state.browsed)
    }
}
