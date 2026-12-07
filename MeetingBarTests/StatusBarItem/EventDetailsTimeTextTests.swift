//
//  EventDetailsTimeTextTests.swift
//  MeetingBarTests
//

import XCTest

@testable import MeetingBar

final class EventDetailsTimeTextTests: BaseTestCase {
    private let locale = Locale(identifier: "en_US")
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Vancouver")!
        return calendar
    }

    override func setUp() {
        super.setUp()
        let savedLocale = I18N.instance.locale
        addTeardownBlock { I18N.instance.locale = savedLocale }
        I18N.instance.locale = locale
    }

    /// Monday, December 7, 2026.
    private func date(_ day: Int = 7, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func text(
        _ start: Date,
        _ end: Date,
        allDay: Bool = false,
        rule: RecurrenceRule? = nil,
        format: TimeFormat = .am_pm
    ) -> EventDetailsTimeText {
        EventDetailsTimeText(
            start: start, end: end, isAllDay: allDay, recurrence: rule,
            timeFormat: format, locale: locale, calendar: calendar
        )
    }

    func testSameDayPutsTheTimeOnTheDateLine() {
        let result = text(date(7, 10), date(7, 10, 30))
        XCTAssertEqual(result.primary, "Mon, Dec 7 · 10:00 AM – 10:30 AM")
        XCTAssertEqual(result.hint, "30 minutes")
    }

    func testTwentyFourHourTimeAndMixedDuration() {
        let result = text(date(7, 14), date(7, 15, 30), format: .military)
        XCTAssertEqual(result.primary, "Mon, Dec 7 · 14:00 – 15:30")
        XCTAssertEqual(result.hint, "1h 30m")
        XCTAssertEqual(text(date(7, 14), date(7, 16)).hint, "2 hours")
    }

    func testOvernightNamesBothDays() {
        let result = text(date(7, 22), date(8, 1))
        XCTAssertEqual(result.primary, "Mon, Dec 7, 10:00 PM – Tue, Dec 8, 1:00 AM")
    }

    func testAllDayHasNoDuration() {
        XCTAssertEqual(text(date(7), date(8), allDay: true).primary, "Mon, Dec 7 · All day")
        XCTAssertNil(text(date(7), date(8), allDay: true).hint)
        XCTAssertEqual(text(date(7), date(10), allDay: true).primary, "Mon, Dec 7 – Wed, Dec 9 · All day")
    }

    func testRepeatRuleFollowsTheDuration() {
        let weekly = RecurrenceRule(frequency: .weekly)
        XCTAssertEqual(text(date(7, 10), date(7, 10, 30), rule: weekly).hint, "30 minutes, weekly on Monday")
        XCTAssertEqual(text(date(7), date(8), allDay: true, rule: weekly).hint, "Weekly on Monday")
    }

    func testRepeatWording() {
        func words(_ rule: RecurrenceRule) -> String {
            rule.text(startDate: date(7, 10), calendar: calendar, locale: locale)
        }
        XCTAssertEqual(words(RecurrenceRule(frequency: .daily)), "daily")
        XCTAssertEqual(words(RecurrenceRule(frequency: .daily, interval: 2)), "every 2 days")
        XCTAssertEqual(words(RecurrenceRule(frequency: .weekly, pattern: .weekdays([2, 3, 4, 5, 6]))), "every weekday")
        XCTAssertEqual(
            words(RecurrenceRule(frequency: .weekly, interval: 2, pattern: .weekdays([4, 2]))),
            "every 2 weeks on Monday and Wednesday"
        )
        XCTAssertEqual(words(RecurrenceRule(frequency: .monthly)), "monthly on day 7")
        XCTAssertEqual(
            words(RecurrenceRule(frequency: .monthly, pattern: .nthWeekday(position: 1, weekday: 2))),
            "monthly on the first Monday"
        )
        XCTAssertEqual(
            words(RecurrenceRule(frequency: .monthly, pattern: .nthWeekday(position: -1, weekday: 6))),
            "monthly on the last Friday"
        )
        XCTAssertEqual(words(RecurrenceRule(frequency: .yearly)), "annually on December 7")
        XCTAssertEqual(words(RecurrenceRule(frequency: .daily, end: .count(10))), "daily, 10 times")
        XCTAssertEqual(
            words(RecurrenceRule(frequency: .weekly, end: .until(date(28, 12)))),
            "weekly on Monday, until Dec 28, 2026"
        )
    }
}
