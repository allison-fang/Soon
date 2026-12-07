//
//  TimelineNavigationTests.swift
//  MeetingBar
//

import XCTest

@testable import MeetingBarLogic

final class TimelineNavigationTests: XCTestCase {
    private func calendar(_ zone: String = "UTC") -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: zone)!
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, in calendar: Calendar) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour))!
    }

    // MARK: Stepping

    func testSteppingFromTodayLeavesToday() {
        let calendar = calendar()
        let now = date(2026, 12, 7, 11, in: calendar)

        XCTAssertEqual(TimelineDay.today.stepped(by: 1, now: now, calendar: calendar), .date(date(2026, 12, 8, in: calendar)))
        XCTAssertEqual(TimelineDay.today.stepped(by: -1, now: now, calendar: calendar), .date(date(2026, 12, 6, in: calendar)))
    }

    func testSteppingBackToTheCurrentDayFollowsTheClockAgain() {
        let calendar = calendar()
        let now = date(2026, 12, 7, 11, in: calendar)
        let tomorrow = TimelineDay.today.stepped(by: 1, now: now, calendar: calendar)

        XCTAssertEqual(tomorrow.stepped(by: -1, now: now, calendar: calendar), .today)
    }

    func testSteppingCrossesMonthAndYearEnds() {
        let calendar = calendar()
        let now = date(2026, 12, 7, 11, in: calendar)

        let lastOfYear = TimelineDay.date(date(2026, 12, 31, in: calendar))
        XCTAssertEqual(lastOfYear.stepped(by: 1, now: now, calendar: calendar), .date(date(2027, 1, 1, in: calendar)))

        let firstOfMarch = TimelineDay.date(date(2028, 3, 1, in: calendar))
        XCTAssertEqual(firstOfMarch.stepped(by: -1, now: now, calendar: calendar), .date(date(2028, 2, 29, in: calendar)))
    }

    func testSteppingAcrossDaylightSavingLandsOnMidnight() {
        let calendar = calendar("America/Toronto")
        let now = date(2026, 12, 7, 11, in: calendar)
        let beforeSpringForward = TimelineDay.date(date(2027, 3, 13, in: calendar))

        let next = beforeSpringForward.stepped(by: 1, now: now, calendar: calendar)
        let nextStart = next.start(now: now, calendar: calendar)

        XCTAssertEqual(nextStart, date(2027, 3, 14, in: calendar))
        XCTAssertEqual(next.interval(now: now, calendar: calendar).duration, 23 * 3600)
    }

    // MARK: Remembered day

    func testTodayFollowsTheClockPastMidnight() {
        let calendar = calendar()
        let evening = date(2026, 12, 7, 23, in: calendar)
        let morning = date(2026, 12, 8, 8, in: calendar)

        XCTAssertEqual(TimelineDay.today.start(now: evening, calendar: calendar), date(2026, 12, 7, in: calendar))
        XCTAssertEqual(TimelineDay.today.start(now: morning, calendar: calendar), date(2026, 12, 8, in: calendar))
    }

    func testAnotherDayStaysPutAsTheClockMoves() {
        let calendar = calendar()
        let friday = TimelineDay.date(date(2026, 12, 11, in: calendar))

        XCTAssertEqual(friday.start(now: date(2026, 12, 7, 9, in: calendar), calendar: calendar), date(2026, 12, 11, in: calendar))
        XCTAssertEqual(friday.start(now: date(2026, 12, 9, 9, in: calendar), calendar: calendar), date(2026, 12, 11, in: calendar))
    }

    func testShowingADateKeepsOnlyItsDay() {
        let calendar = calendar()
        let now = date(2026, 12, 7, 11, in: calendar)

        XCTAssertEqual(TimelineDay.showing(date(2026, 12, 7, 18, in: calendar), now: now, calendar: calendar), .today)
        XCTAssertEqual(
            TimelineDay.showing(date(2026, 12, 9, 18, in: calendar), now: now, calendar: calendar),
            .date(date(2026, 12, 9, in: calendar))
        )
    }

    // MARK: Refresh window

    func testRefreshWindowCoversTodayOrTodayAndTomorrow() {
        let calendar = calendar()
        let now = date(2026, 12, 7, 11, in: calendar)
        let tomorrow = TimelineDay.today.stepped(by: 1, now: now, calendar: calendar).interval(now: now, calendar: calendar)
        let today = TimelineDay.today.interval(now: now, calendar: calendar)

        let todayOnly = EventSelectionPeriod.today.refreshWindow(now: now, calendar: calendar)
        XCTAssertTrue(todayOnly.encloses(today))
        XCTAssertFalse(todayOnly.encloses(tomorrow))

        let both = EventSelectionPeriod.todayAndTomorrow.refreshWindow(now: now, calendar: calendar)
        XCTAssertTrue(both.encloses(tomorrow))
        XCTAssertFalse(both.encloses(TimelineDay.today.stepped(by: -1, now: now, calendar: calendar)
            .interval(now: now, calendar: calendar)))
    }

    // MARK: Week

    func testWeekStartsOnTheCalendarsFirstWeekday() {
        var calendar = calendar()
        let now = date(2026, 12, 9, 11, in: calendar)

        calendar.firstWeekday = 1
        let sundayWeek = TimelineDay.today.range(in: .week, now: now, calendar: calendar)
        XCTAssertEqual(sundayWeek.start, date(2026, 12, 6, in: calendar))
        XCTAssertEqual(sundayWeek.end, date(2026, 12, 13, in: calendar))

        calendar.firstWeekday = 2
        let mondayWeek = TimelineDay.today.range(in: .week, now: now, calendar: calendar)
        XCTAssertEqual(mondayWeek.start, date(2026, 12, 7, in: calendar))
    }

    func testWeekCrossesTheYearEnd() {
        var calendar = calendar()
        calendar.firstWeekday = 1
        let now = date(2026, 12, 7, 11, in: calendar)
        let week = TimelineDay.date(date(2026, 12, 31, in: calendar)).range(in: .week, now: now, calendar: calendar)

        XCTAssertEqual(week.dayStarts(calendar: calendar), (27 ... 31).map { date(2026, 12, $0, in: calendar) }
            + [date(2027, 1, 1, in: calendar), date(2027, 1, 2, in: calendar)])
    }

    func testWeekAcrossDaylightSavingHasSevenMidnights() {
        var calendar = calendar("America/Toronto")
        calendar.firstWeekday = 1
        let now = date(2026, 12, 7, 11, in: calendar)
        let week = TimelineDay.date(date(2027, 3, 16, in: calendar)).range(in: .week, now: now, calendar: calendar)

        XCTAssertEqual(week.dayStarts(calendar: calendar), (14 ... 20).map { date(2027, 3, $0, in: calendar) })
        XCTAssertEqual(week.duration, 7 * 86400 - 3600)
    }

    func testSteppingAWeekKeepsTheWeekday() {
        let calendar = calendar()
        let now = date(2026, 12, 7, 11, in: calendar)
        let nextWeek = TimelineDay.today.stepped(by: TimelineMode.week.stepDays, now: now, calendar: calendar)

        XCTAssertEqual(nextWeek, .date(date(2026, 12, 14, in: calendar)))
        XCTAssertEqual(nextWeek.stepped(by: -TimelineMode.week.stepDays, now: now, calendar: calendar), .today)
    }
}
