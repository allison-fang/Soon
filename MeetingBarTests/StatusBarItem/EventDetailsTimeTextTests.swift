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
        format: TimeFormat = .am_pm
    ) -> EventDetailsTimeText {
        EventDetailsTimeText(
            start: start, end: end, isAllDay: allDay,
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
}
