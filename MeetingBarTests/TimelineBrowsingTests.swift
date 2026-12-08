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

    private func thisWeek(_ harness: AppModelTestHarness) -> DateInterval {
        TimelineDay.today.range(in: .week, now: harness.fixedNow, calendar: .current)
    }

    private func event(_ id: String, in range: DateInterval) -> MBEvent {
        makeFakeEvent(id: id, start: range.start.addingTimeInterval(9 * 3600), end: range.start.addingTimeInterval(10 * 3600))
    }

    private func cachedIDs(_ harness: AppModelTestHarness, on range: DateInterval) -> [String]? {
        harness.model.state.timelineEvents.cache.day(starting: range.start, now: harness.fixedNow)?.events.map(\.id)
    }

    /// Lets a fetch and the prefetches queued behind it finish.
    private func settle() async {
        for _ in 0..<20 { await Task.yield() }
    }

    // MARK: Fetching

    func testDayInsideTheRefreshWindowIsNotFetchedAgain() async {
        Defaults[.showEventsForPeriod] = .today_n_tomorrow
        let harness = AppModelTestHarness()
        let today = range(harness, days: 0)
        let tomorrow = range(harness, days: 1)

        harness.model.send(.timelineRangeShown(today))
        harness.model.send(.timelineRangeShown(tomorrow))
        await settle()

        XCTAssertFalse(harness.fetchedRanges.contains(today))
        XCTAssertFalse(harness.fetchedRanges.contains(tomorrow))
    }

    func testDayOutsideTheRefreshWindowIsFetchedWithoutTouchingTheRefreshedEvents() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        let today = event("TODAY", in: range(harness, days: 0))
        harness.model.send(.eventsLoaded([today]))
        await settle()
        let later = range(harness, days: 10)
        harness.fetchedEvents = [event("LATER", in: later)]

        harness.model.send(.timelineRangeShown(later))
        await settle()

        XCTAssertEqual(harness.fetchedRanges.first(where: { $0 == later }), later)
        XCTAssertEqual(cachedIDs(harness, on: later), ["LATER"])
        XCTAssertEqual(harness.model.state.events.map(\.id), ["TODAY"])
        XCTAssertEqual(harness.reconciledEventIDs.last, ["TODAY"])
    }

    func testFailedFetchIsReportedNotEmpty() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        harness.fetchError = URLError(.notConnectedToInternet)
        let yesterday = range(harness, days: -1)

        harness.model.send(.timelineRangeShown(yesterday))
        await settle()

        XCTAssertEqual(harness.model.state.timelineEvents.failedRange, yesterday)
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

        XCTAssertEqual(harness.model.state.timelineEvents.shown, second)
        XCTAssertEqual(cachedIDs(harness, on: second), ["SECOND"])
        XCTAssertNil(harness.model.state.timelineEvents.failedRange)
    }

    // MARK: Cache

    func testGoingBackToARecentDayShowsItWithoutAFetch() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        let later = range(harness, days: 10)
        harness.fetchedEvents = [event("LATER", in: later)]
        harness.model.send(.timelineRangeShown(later))
        await settle()
        harness.model.send(.timelineRangeShown(range(harness, days: 20)))
        await settle()

        harness.model.send(.timelineRangeShown(later))
        await settle()

        XCTAssertEqual(harness.fetchedRanges.filter { $0 == later }.count, 1)
        XCTAssertEqual(cachedIDs(harness, on: later), ["LATER"])
    }

    func testAFetchedWeekServesItsDays() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        let nextWeek = DateInterval(start: thisWeek(harness).end, duration: 7 * 86400)
        harness.model.send(.timelineRangeShown(nextWeek))
        await settle()
        let fetches = harness.fetchedRanges.count

        let day = DateInterval(start: nextWeek.start, end: Calendar.current.date(byAdding: .day, value: 1, to: nextWeek.start)!)
        harness.model.send(.timelineRangeShown(day))
        await settle()

        XCTAssertFalse(harness.fetchedRanges.dropFirst(fetches).contains(day))
    }

    func testTheNeighborsOfAShownRangeArePrefetched() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        let later = range(harness, days: 10)

        harness.model.send(.timelineRangeShown(later))
        await settle()

        XCTAssertEqual(harness.fetchedRanges, [later, range(harness, days: 9), range(harness, days: 11)])
    }

    func testRefreshKeepsThisWeekWarmEvenWithTheTimelineClosed() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()

        harness.model.send(.eventsLoaded([]))
        await settle()

        XCTAssertEqual(harness.fetchedRanges, [thisWeek(harness)])
    }

    func testRefreshReloadsTheShownRangeButNotHiddenOnes() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        let later = range(harness, days: 10)
        let hidden = range(harness, days: 20)
        harness.model.send(.timelineRangeShown(hidden))
        await settle()
        harness.model.send(.timelineRangeShown(later))
        await settle()
        let fetches = harness.fetchedRanges.count

        harness.model.send(.eventsLoaded([]))
        await settle()

        let refetched = harness.fetchedRanges.dropFirst(fetches)
        XCTAssertTrue(refetched.contains(later))
        XCTAssertFalse(refetched.contains(hidden))
        XCTAssertEqual(harness.model.state.timelineEvents.cache.days[hidden.start]?.isStale, true)
    }

    func testClosingTheTimelineKeepsItsDays() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        let later = range(harness, days: 10)
        harness.fetchedEvents = [event("LATER", in: later)]
        harness.model.send(.timelineRangeShown(later))
        await settle()

        harness.model.send(.timelineRangeShown(nil))

        XCTAssertNil(harness.model.state.timelineEvents.shown)
        XCTAssertEqual(cachedIDs(harness, on: later), ["LATER"])
    }

    // MARK: Invalidation

    func testCalendarSelectionChangeDropsAllButTheShownRange() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        let later = range(harness, days: 10)
        harness.fetchedEvents = [event("LATER", in: later)]
        harness.model.send(.timelineRangeShown(later))
        await settle()

        harness.model.send(.selectedCalendarsChanged(["other"]))

        XCTAssertEqual(Array(harness.model.state.timelineEvents.cache.days.keys), [later.start])
        XCTAssertEqual(harness.model.state.timelineEvents.cache.days[later.start]?.isStale, true)
    }

    func testAFetchStartedBeforeASelectionChangeIsDropped() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness(asyncOperationDelayNanoseconds: 20_000_000)
        let later = range(harness, days: 10)
        harness.fetchedEvents = [event("OLD", in: later)]
        harness.model.send(.timelineRangeShown(later))

        harness.model.send(.selectedCalendarsChanged(["other"]))
        try? await Task.sleep(nanoseconds: 60_000_000)

        XCTAssertNil(cachedIDs(harness, on: later))
    }

    func testNewCalendarsDropCachedDays() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        harness.model.send(.timelineRangeShown(range(harness, days: 10)))
        await settle()
        harness.model.send(.timelineRangeShown(nil))

        harness.model.send(.calendarsLoaded([makeFakeCalendar(id: "new")], provider: .googleCalendar))

        XCTAssertTrue(harness.model.state.timelineEvents.cache.days.isEmpty)
    }

    func testProviderChangeDropsEveryCachedDay() async {
        Defaults[.showEventsForPeriod] = .today
        let harness = AppModelTestHarness()
        harness.model.send(.timelineRangeShown(range(harness, days: 2)))
        await settle()

        harness.model.send(.providerChanged(.googleCalendar))

        XCTAssertTrue(harness.model.state.timelineEvents.cache.days.isEmpty)
    }

    // MARK: Actions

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
        await settle()

        harness.model.send(.joinMeeting(eventID: "INVITE"))
        harness.model.send(.respondToEvent(eventID: "INVITE", response: .accepted))
        await settle()

        XCTAssertEqual(harness.openedMeetingIDs, ["INVITE"])
        XCTAssertEqual(harness.eventResponses.map(\.id), ["INVITE"])
        XCTAssertEqual(harness.model.state.timelineEvents.cache.day(starting: later.start, now: harness.fixedNow)?
            .events.first?.participationStatus, .accepted)
    }
}
