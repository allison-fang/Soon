@testable import MeetingBarLogic
import XCTest

final class RecurrenceRuleTests: XCTestCase {
    func testParsesGoogleShapes() {
        XCTAssertEqual(RecurrenceRule.parse(rrule: "FREQ=DAILY"), RecurrenceRule(frequency: .daily))
        XCTAssertEqual(
            RecurrenceRule.parse(rrule: "FREQ=DAILY;INTERVAL=2"),
            RecurrenceRule(frequency: .daily, interval: 2)
        )
        XCTAssertEqual(
            RecurrenceRule.parse(rrule: "FREQ=WEEKLY;BYDAY=MO"),
            RecurrenceRule(frequency: .weekly, pattern: .weekdays([2]))
        )
        XCTAssertEqual(
            RecurrenceRule.parse(rrule: "FREQ=WEEKLY;WKST=SU;INTERVAL=2;BYDAY=MO,WE"),
            RecurrenceRule(frequency: .weekly, interval: 2, pattern: .weekdays([2, 4]))
        )
        XCTAssertEqual(
            RecurrenceRule.parse(rrule: "FREQ=MONTHLY;BYMONTHDAY=7"),
            RecurrenceRule(frequency: .monthly, pattern: .monthDay(7))
        )
        XCTAssertEqual(
            RecurrenceRule.parse(rrule: "FREQ=MONTHLY;BYDAY=1MO"),
            RecurrenceRule(frequency: .monthly, pattern: .nthWeekday(position: 1, weekday: 2))
        )
        XCTAssertEqual(
            RecurrenceRule.parse(rrule: "FREQ=MONTHLY;BYDAY=-1FR"),
            RecurrenceRule(frequency: .monthly, pattern: .nthWeekday(position: -1, weekday: 6))
        )
        XCTAssertEqual(RecurrenceRule.parse(rrule: "FREQ=YEARLY"), RecurrenceRule(frequency: .yearly))
    }

    func testParsesEnds() {
        XCTAssertEqual(
            RecurrenceRule.parse(rrule: "FREQ=DAILY;COUNT=10"),
            RecurrenceRule(frequency: .daily, end: .count(10))
        )
        XCTAssertEqual(
            RecurrenceRule.parse(rrule: "FREQ=WEEKLY;UNTIL=20270301T075959Z"),
            RecurrenceRule(frequency: .weekly, end: .until(Date(timeIntervalSince1970: 1_803_887_999)))
        )
        XCTAssertNotNil(RecurrenceRule.parse(rrule: "FREQ=DAILY;UNTIL=20270301"))
    }

    func testRejectsRulesItCannotWord() {
        XCTAssertNil(RecurrenceRule.parse(rrule: "FREQ=HOURLY"))
        XCTAssertNil(RecurrenceRule.parse(rrule: "FREQ=MONTHLY;BYDAY=MO,TU"))
        XCTAssertNil(RecurrenceRule.parse(rrule: "FREQ=MONTHLY;BYSETPOS=-1;BYDAY=MO,TU,WE,TH,FR"))
        XCTAssertNil(RecurrenceRule.parse(rrule: "FREQ=MONTHLY;BYMONTHDAY=-1"))
        XCTAssertNil(RecurrenceRule.parse(rrule: "FREQ=YEARLY;BYMONTH=3;BYDAY=2SU"))
        XCTAssertNil(RecurrenceRule.parse(rrule: "FREQ=DAILY;COUNT=3;UNTIL=20270301"))
        XCTAssertNil(RecurrenceRule.parse(rrule: "FREQ=WEEKLY;BYDAY=XX"))
        XCTAssertNil(RecurrenceRule.parse(rrule: "FREQ=DAILY;INTERVAL=0"))
    }

    func testGoogleRecurrenceNeedsExactlyOneRule() {
        XCTAssertEqual(
            RecurrenceRule.parse(googleRecurrence: ["EXDATE;TZID=America/Vancouver:20261214T100000", "RRULE:FREQ=WEEKLY;BYDAY=MO"]),
            RecurrenceRule(frequency: .weekly, pattern: .weekdays([2]))
        )
        XCTAssertNil(RecurrenceRule.parse(googleRecurrence: ["RRULE:FREQ=DAILY", "RRULE:FREQ=WEEKLY"]))
        XCTAssertNil(RecurrenceRule.parse(googleRecurrence: []))
    }
}
