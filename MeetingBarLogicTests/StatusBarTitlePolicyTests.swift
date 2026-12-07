//
//  StatusBarTitlePolicyTests.swift
//  MeetingBarLogicTests
//

import XCTest

@testable import MeetingBarLogic

final class StatusBarTitlePolicyTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func settings(
        titleFormat: StatusBarEventTitleFormat = .show,
        titleLength: Int = 55
    ) -> StatusBarTitleSettings {
        StatusBarTitleSettings(
            titleFormat: titleFormat,
            titleLength: titleLength,
            labels: StatusBarTitleLabels(
                genericMeetingTitle: "Meeting",
                noTitle: "No title",
                activeEventTimeFormat: "now (%@ left)",
                upcomingEventTimeFormat: "in %@",
                daysFormat: "%dd",
                hoursFormat: "%dh",
                minutesFormat: "%dm"
            )
        )
    }

    private func calendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }

    private func text(
        title: String? = "Weekly sync",
        startOffset: TimeInterval = 600,
        endOffset: TimeInterval = 2400,
        settings: StatusBarTitleSettings? = nil
    ) -> StatusBarTitleText {
        StatusBarTitlePolicy.text(
            eventTitle: title,
            startDate: now.addingTimeInterval(startOffset),
            endDate: now.addingTimeInterval(endOffset),
            settings: settings ?? self.settings(),
            now: now,
            calendar: calendar()
        )
    }

    func testShowTitleShortensAndReplacesNewlines() {
        let result = text(
            title: "  Very long\nmeeting title  ",
            settings: settings(titleLength: 11)
        )

        XCTAssertEqual(result.title, "Very long m…")
    }

    func testGenericTitleFormatUsesGenericLabel() {
        let result = text(settings: settings(titleFormat: .generic))

        XCTAssertEqual(result.title, "Meeting")
    }

    func testNilTitleUsesNoTitleLabel() {
        let result = text(title: nil)

        XCTAssertEqual(result.title, "No title")
    }

    func testDotTitleFormatUsesBullet() {
        let result = text(settings: settings(titleFormat: .dot))

        XCTAssertEqual(result.title, "•")
    }

    func testNoneTitleFormatUsesEmptyTitle() {
        let result = text(settings: settings(titleFormat: .none))

        XCTAssertEqual(result.title, "")
    }

    func testRTLTitleIsPreserved() {
        let result = text(title: "פגישת צוות")

        XCTAssertEqual(result.title, "פגישת צוות")
    }

    func testFutureEventUsesUpcomingTimeText() {
        let result = text(startOffset: 600, endOffset: 2400)

        XCTAssertFalse(result.isActiveEvent)
        XCTAssertTrue(result.time.hasPrefix("in "))
    }

    func testActiveEventUsesActiveTimeText() {
        let result = text(startOffset: -300, endOffset: 900)

        XCTAssertTrue(result.isActiveEvent)
        XCTAssertTrue(result.time.hasPrefix("now ("))
        XCTAssertTrue(result.time.hasSuffix(" left)"))
    }

    func testUpcomingTimeTextUsesShortUnits() {
        let cases: [(TimeInterval, String)] = [
            (30, "in 1m"),
            (270, "in 5m"),
            (3570, "in 1h"),
            (3870, "in 1h 5m"),
            (86370, "in 1d"),
            (86970, "in 1d 10m"),
            (94170, "in 1d 2h 10m")
        ]
        for (offset, expected) in cases {
            XCTAssertEqual(text(startOffset: offset, endOffset: offset + 1800).time, expected, "offset \(offset)")
        }
    }

    func testActiveTimeTextUsesShortUnits() {
        XCTAssertEqual(text(startOffset: -300, endOffset: 1470).time, "now (25m left)")
        XCTAssertEqual(text(startOffset: -300, endOffset: 30).time, "now (1m left)")
    }

    func testTimeLeftUsesLocalizedUnitFormats() {
        let labels = StatusBarTitleLabels(
            genericMeetingTitle: "",
            noTitle: "",
            activeEventTimeFormat: "%@",
            upcomingEventTimeFormat: "%@",
            daysFormat: "%dj",
            hoursFormat: "%dh",
            minutesFormat: "%dmin"
        )
        let result = StatusBarTitlePolicy.formattedTimeLeft(
            from: now,
            to: now.addingTimeInterval(94200),
            calendar: calendar(),
            labels: labels
        )

        XCTAssertEqual(result, "1j 2h 10min")
    }

    func testShortenTitleWithZeroLimitReturnsEllipsis() {
        let result = StatusBarTitlePolicy.shortenTitle("Weekly sync", limit: 0, noTitle: "No title")

        XCTAssertEqual(result, "…")
    }

    func testShortenTitleCutsMidWordAtExactLimit() {
        let result = StatusBarTitlePolicy.shortenTitle("Design review sync", limit: 10, noTitle: "No title")

        XCTAssertEqual(result, "Design rev…")
    }

    func testShortenTitleLeavesTitleAtLimitUntouched() {
        let result = StatusBarTitlePolicy.shortenTitle("Standup", limit: 7, noTitle: "No title")

        XCTAssertEqual(result, "Standup")
    }

    func testShortenTitleTrimsSpaceAtCut() {
        let result = StatusBarTitlePolicy.shortenTitle("Weekly sync", limit: 7, noTitle: "No title")

        XCTAssertEqual(result, "Weekly…")
    }

    func testShortenTitleCountsEmojiAndCombinedCharactersAsOne() {
        let family = "👨‍👩‍👧"
        let accented = "e\u{301}"

        XCTAssertEqual(
            StatusBarTitlePolicy.shortenTitle("🎉\(family)Party", limit: 3, noTitle: "No title"),
            "🎉\(family)P…"
        )
        XCTAssertEqual(
            StatusBarTitlePolicy.shortenTitle("Caf\(accented) chat", limit: 4, noTitle: "No title"),
            "Caf\(accented)…"
        )
    }
}
