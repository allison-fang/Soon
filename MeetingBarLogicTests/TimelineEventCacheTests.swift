//
//  TimelineEventCacheTests.swift
//  MeetingBar
//

import XCTest

@testable import MeetingBarLogic

final class TimelineEventCacheTests: XCTestCase {
    private struct Event: Equatable {
        var id: String
        var start: Date
        var hours = 1.0
        var answered = false

        var end: Date { start.addingTimeInterval(hours * 3600) }
    }

    private typealias Cache = TimelineEventCache<Event>

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour))!
    }

    private func days(_ first: Int, _ count: Int) -> DateInterval {
        DateInterval(start: date(first), end: date(first + count))
    }

    private func cache(storing events: [Event], in range: DateInterval, at now: Date) -> Cache {
        var cache = Cache()
        cache.store(events, in: range, calendar: calendar, now: now, startDate: \.start, endDate: \.end)
        return cache
    }

    // MARK: Store

    func testAWeekFetchFillsEachOfItsDaysEvenEmptyOnes() {
        let now = date(7, 9)
        let cache = cache(storing: [Event(id: "MON", start: date(7, 10)), Event(id: "WED", start: date(9, 14))],
                          in: days(6, 7), at: now)

        XCTAssertEqual(cache.days.count, 7)
        XCTAssertEqual(cache.day(starting: date(7), now: now)?.events.map(\.id), ["MON"])
        XCTAssertEqual(cache.day(starting: date(9), now: now)?.events.map(\.id), ["WED"])
        XCTAssertEqual(cache.day(starting: date(8), now: now)?.events, [])
    }

    func testAnEventIsKeptOnEveryDayItCovers() {
        let events = [
            Event(id: "BEFORE", start: date(4), hours: 72),
            Event(id: "OVERNIGHT", start: date(7, 23), hours: 2),
            Event(id: "TO MIDNIGHT", start: date(8, 22), hours: 2)
        ]
        let cache = cache(storing: events, in: days(6, 4), at: date(7))

        XCTAssertEqual(cache.days[date(6)]?.events.map(\.id), ["BEFORE"])
        XCTAssertEqual(cache.days[date(7)]?.events.map(\.id), ["OVERNIGHT"])
        XCTAssertEqual(cache.days[date(8)]?.events.map(\.id), ["OVERNIGHT", "TO MIDNIGHT"])
        XCTAssertEqual(cache.days[date(9)]?.events, [])
    }

    func testAnEventWithoutALengthShowsOnlyWhereItStarts() {
        let cache = cache(storing: [Event(id: "POINT", start: date(7), hours: 0)], in: days(6, 2), at: date(7))

        XCTAssertEqual(cache.days[date(6)]?.events, [])
        XCTAssertEqual(cache.days[date(7)]?.events.map(\.id), ["POINT"])
    }

    func testRefetchReplacesTheDayButKeepsWhenItWasShown() {
        let shown = date(7, 9)
        var cache = cache(storing: [Event(id: "OLD", start: date(10, 9))], in: days(10, 1), at: shown)
        cache.store([Event(id: "NEW", start: date(10, 9))], in: days(10, 1), calendar: calendar,
                    now: date(7, 10), startDate: \.start, endDate: \.end)

        XCTAssertEqual(cache.days[date(10)]?.events.map(\.id), ["NEW"])
        XCTAssertEqual(cache.days[date(10)]?.lastShown, shown)
        XCTAssertEqual(cache.days[date(10)]?.fetchedAt, date(7, 10))
    }

    // MARK: Freshness

    func testAMissingDayNeedsAFetch() {
        let cache = cache(storing: [], in: days(10, 3), at: date(7))

        XCTAssertFalse(cache.needsFetch(days(10, 3), skipping: nil, calendar: calendar, now: date(7)))
        XCTAssertTrue(cache.needsFetch(days(10, 4), skipping: nil, calendar: calendar, now: date(7)))
    }

    func testDaysInTheRefreshWindowNeverNeedAFetch() {
        let cache = cache(storing: [], in: days(8, 6), at: date(7))

        XCTAssertFalse(cache.needsFetch(days(7, 7), skipping: days(7, 1), calendar: calendar, now: date(7)))
    }

    func testADayIsReloadedWhenShownAMinuteAfterItsFetch() {
        let fetched = date(7, 9)
        let cache = cache(storing: [], in: days(10, 1), at: fetched)

        XCTAssertFalse(cache.needsFetch(days(10, 1), skipping: nil, calendar: calendar,
                                        now: fetched.addingTimeInterval(Cache.reloadAfter - 1)))
        XCTAssertTrue(cache.needsFetch(days(10, 1), skipping: nil, calendar: calendar,
                                       now: fetched.addingTimeInterval(Cache.reloadAfter)))
    }

    func testAStaleDayStillShowsButNeedsAFetch() {
        var cache = cache(storing: [Event(id: "A", start: date(10, 9))], in: days(10, 1), at: date(7))
        cache.markStale()

        XCTAssertEqual(cache.day(starting: date(10), now: date(7))?.events.map(\.id), ["A"])
        XCTAssertTrue(cache.needsFetch(days(10, 1), skipping: nil, calendar: calendar, now: date(7)))
    }

    func testADayIsGoneHalfAnHourAfterItsFetch() {
        let fetched = date(7, 9)
        let cache = cache(storing: [], in: days(10, 1), at: fetched)

        XCTAssertNotNil(cache.day(starting: date(10), now: fetched.addingTimeInterval(Cache.maxAge - 1)))
        XCTAssertNil(cache.day(starting: date(10), now: fetched.addingTimeInterval(Cache.maxAge)))
    }

    // MARK: Invalidation

    func testRemovingAllKeepsOnlyTheShownRangeAsStale() {
        var cache = cache(storing: [], in: days(1, 14), at: date(7))
        cache.removeAll(keeping: days(10, 1), calendar: calendar)

        XCTAssertEqual(Array(cache.days.keys), [date(10)])
        XCTAssertEqual(cache.days[date(10)]?.isStale, true)
    }

    func testAnswersReachEveryCachedDay() {
        var cache = cache(storing: [Event(id: "A", start: date(3, 9)), Event(id: "B", start: date(12, 9))],
                          in: days(1, 14), at: date(7))
        cache.updateEvents { event in
            var event = event
            event.answered = true
            return event
        }

        XCTAssertTrue(cache.allEvents.allSatisfy(\.answered))
        XCTAssertEqual(cache.allEvents.count, 2)
    }

    // MARK: Eviction

    func testEvictionDropsExpiredDaysButNotKeptOnes() {
        let fetched = date(7, 9)
        var cache = cache(storing: [], in: days(1, 14), at: fetched)
        cache.evict(now: fetched.addingTimeInterval(Cache.maxAge), keeping: [days(6, 7)], calendar: calendar)

        XCTAssertEqual(Set(cache.days.keys), Set(days(6, 7).dayStarts(calendar: calendar)))
    }

    func testEvictionDropsTheLeastRecentlyShownPastCapacity() {
        let now = date(7, 9)
        var cache = Cache()
        cache.store([], in: days(1, 2), calendar: calendar, now: now.addingTimeInterval(-60), startDate: \.start, endDate: \.end)
        cache.store([], in: days(3, Cache.capacity - 1), calendar: calendar, now: now, startDate: \.start, endDate: \.end)
        cache.markShown(days(1, 1), calendar: calendar, now: now)
        cache.evict(now: now, keeping: [], calendar: calendar)

        XCTAssertEqual(cache.days.count, Cache.capacity)
        XCTAssertNotNil(cache.days[date(1)])
        XCTAssertNil(cache.days[date(2)])
    }

    // MARK: Neighbors

    func testNeighborsOfADayAreTheDaysAround() {
        XCTAssertEqual(days(10, 1).neighbors(calendar: calendar), [days(9, 1), days(11, 1)])
    }

    func testNeighborsOfAWeekAreTheWeeksAround() {
        XCTAssertEqual(days(6, 7).neighbors(calendar: calendar), [days(-1, 7), days(13, 7)])
    }
}
