//
//  TimelineLayoutTests.swift
//  MeetingBar
//

import XCTest

@testable import MeetingBarLogic

final class TimelineLayoutTests: XCTestCase {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }

    private var day: DateInterval {
        let start = calendar.date(from: DateComponents(year: 2026, month: 11, day: 6))!
        return DateInterval(start: start, duration: 86_400)
    }

    private func at(_ hour: Int, _ minute: Int = 0) -> Date {
        day.start.addingTimeInterval(Double(hour) * 3600 + Double(minute) * 60)
    }

    private func event(_ id: String, _ start: Date, _ end: Date) -> TimelineLayoutEvent {
        TimelineLayoutEvent(id: id, start: start, end: end)
    }

    // MARK: Window

    func testWindowCoversTheWholeDay() {
        let window = TimelineWindow(day: day, scale: .standard)

        XCTAssertEqual(window.start, at(0))
        XCTAssertEqual(window.end, at(24))
        XCTAssertEqual(window.height, 24 * TimelineScale.standard.hourHeight)
    }

    func testEventsCrossingMidnightAreClippedToTheDay() {
        let window = TimelineWindow(day: day, scale: .standard)

        let placements = TimelineLayout.placements(
            for: [event("late", at(23), at(25)), event("early", at(-1), at(1))],
            in: window
        )

        XCTAssertEqual(placements.first { $0.id == "early" }?.top, 0)
        XCTAssertEqual(
            placements.first { $0.id == "late" }.map { $0.top + $0.height },
            window.height
        )
    }

    func testShortDayFromDaylightSavingKeepsItsRealLength() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let noon = try XCTUnwrap(newYork.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 12)))
        let springForward = try XCTUnwrap(newYork.dateInterval(of: .day, for: noon))

        let window = TimelineWindow(day: springForward, scale: .standard)

        XCTAssertEqual(window.height, 23 * TimelineScale.standard.hourHeight)
        XCTAssertEqual(TimelineLayout.hourTicks(in: window, calendar: newYork).count, 24)
    }

    // MARK: Zoom

    func testZoomLevelsShowFewerHoursAsTheyGoIn() {
        let heights = TimelineZoom.allCases.map(\.hourHeight)

        XCTAssertEqual(heights, heights.sorted())
        XCTAssertEqual(Set(heights).count, heights.count)
    }

    func testFullDayZoomFitsTheShortestPopoverTimeline() {
        // The popover's timeline is at most 540 pt, with 10 pt insets.
        XCTAssertLessThanOrEqual(TimelineZoom.fullDay.hourHeight * 24, 540 - 20)
    }

    func testZoomStepsStopAtEitherEnd() {
        XCTAssertNil(TimelineZoom.fullDay.zoomedOut)
        XCTAssertNil(TimelineZoom.closest.zoomedIn)
        XCTAssertEqual(TimelineZoom.fullDay.zoomedIn, .wide)
        XCTAssertEqual(TimelineZoom.medium.zoomedOut, .wide)
    }

    func testEveryLevelIsReachableByStepping() {
        var level: TimelineZoom? = .fullDay
        var visited: [TimelineZoom] = []
        while let current = level {
            visited.append(current)
            level = current.zoomedIn
        }

        XCTAssertEqual(visited, TimelineZoom.allCases)
    }

    func testZoomKeepsTheOneLineMinimum() {
        for zoom in TimelineZoom.allCases {
            XCTAssertEqual(TimelineScale.standard.zoomed(to: zoom).hourHeight, zoom.hourHeight)
            XCTAssertEqual(
                TimelineScale.standard.zoomed(to: zoom).minimumEventHeight,
                TimelineScale.standard.minimumEventHeight
            )
        }
    }

    func testStandardScaleMatchesTheDefaultZoom() {
        XCTAssertEqual(TimelineScale.standard.hourHeight, TimelineZoom.close.hourHeight)
    }

    func testShortEventStaysOneLineTallAtFullDayZoom() {
        let window = TimelineWindow(day: day, scale: TimelineScale.standard.zoomed(to: .fullDay))

        let placements = TimelineLayout.placements(for: [event("a", at(9), at(9, 30))], in: window)

        XCTAssertEqual(placements[0].height, TimelineScale.standard.minimumEventHeight)
    }

    func testQuarterHourShowsItsRealLengthFromMediumZoom() {
        for zoom in [TimelineZoom.medium, .close, .closest] {
            let window = TimelineWindow(day: day, scale: TimelineScale.standard.zoomed(to: zoom))

            let placements = TimelineLayout.placements(
                for: [event("a", at(9), at(9, 15)), event("b", at(9, 15), at(9, 30))],
                in: window
            )

            XCTAssertEqual(placements.map(\.height), [zoom.hourHeight / 4, zoom.hourHeight / 4], "\(zoom)")
            XCTAssertEqual(placements.map(\.columnCount), [1, 1], "\(zoom)")
        }
    }

    // MARK: Card content

    private func card(
        width: Double = 300,
        height: Double = 100,
        hasGuests: Bool = true,
        hasDescription: Bool = true
    ) -> TimelineCardContent {
        TimelineCardContent(
            width: width,
            height: height,
            oneRowHeight: 16,
            twoRowHeight: 39,
            threeRowHeight: 56,
            hasGuests: hasGuests,
            hasDescription: hasDescription
        )
    }

    func testRoomyCardShowsGuestsAndNotes() {
        let content = card()

        XCTAssertEqual(content.rows, 3)
        XCTAssertTrue(content.showsAvatars)
        XCTAssertTrue(content.showsDescription)
    }

    func testTwoRowCardKeepsGuestsOverNotes() {
        let content = card(height: 45)

        XCTAssertEqual(content.rows, 2)
        XCTAssertTrue(content.showsAvatars)
        XCTAssertFalse(content.showsDescription)
    }

    func testNotesMoveUpWhenThereAreNoGuests() {
        let content = card(height: 45, hasGuests: false)

        XCTAssertEqual(content.rows, 2)
        XCTAssertTrue(content.showsDescription)
    }

    func testOneLineCardShowsOnlyTheTitle() {
        let content = card(height: 22)

        XCTAssertEqual(content.rows, 1)
        XCTAssertFalse(content.showsAvatars)
        XCTAssertFalse(content.showsDescription)
    }

    func testNarrowCardsDropAvatarsAndGiveTheirRowToNotes() {
        let narrow = card(width: 80, height: 45)

        XCTAssertFalse(narrow.showsAvatars)
        XCTAssertTrue(narrow.showsDescription)
    }

    func testCardsWithoutGuestsOrNotesShowOnlyTheTitle() {
        XCTAssertEqual(card(hasGuests: false, hasDescription: false).rows, 1)
    }

    func testOnlyCardsShorterThanOneRowAreCompact() {
        let compact = card(height: 12)

        XCTAssertTrue(compact.isCompact)
        XCTAssertTrue(compact.centersTitle)
        XCTAssertEqual(compact.rows, 1)
        XCTAssertFalse(card(height: 16).isCompact)
    }

    func testOnlyCardsTooShortForTwoRowsCenterTheTitle() {
        XCTAssertTrue(card(height: 22).centersTitle)
        XCTAssertFalse(card(height: 45).centersTitle)
        XCTAssertFalse(card(hasGuests: false, hasDescription: false).centersTitle)
    }

    func testOffsetScalesWithHourHeight() {
        let window = TimelineWindow(start: at(9), end: at(11))

        XCTAssertEqual(window.offset(of: at(9, 30)), TimelineScale.standard.hourHeight / 2)
        XCTAssertEqual(window.height, TimelineScale.standard.hourHeight * 2)
    }

    func testHourTicksIncludeBothEnds() {
        let ticks = TimelineLayout.hourTicks(
            in: TimelineWindow(start: at(9), end: at(11)),
            calendar: calendar
        )

        XCTAssertEqual(ticks, [at(9), at(10), at(11)])
    }

    func testHourTicksSkipTheSpringForwardGap() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        let start = try XCTUnwrap(
            newYork.date(from: DateComponents(year: 2026, month: 3, day: 8, hour: 1))
        )

        let ticks = TimelineLayout.hourTicks(
            in: TimelineWindow(start: start, end: start.addingTimeInterval(2 * 3600)),
            calendar: newYork
        )

        XCTAssertEqual(ticks.map { newYork.component(.hour, from: $0) }, [1, 3, 4])
    }

    // MARK: Placement

    func testSeparateEventsTakeTheFullWidth() {
        let window = TimelineWindow(start: at(9), end: at(12))

        let placements = TimelineLayout.placements(
            for: [event("a", at(9), at(10)), event("b", at(10), at(11))],
            in: window
        )

        XCTAssertEqual(placements.map(\.columnCount), [1, 1])
        XCTAssertEqual(placements.map(\.column), [0, 0])
    }

    func testOverlappingEventsSitSideBySide() {
        let window = TimelineWindow(start: at(9), end: at(12))

        let placements = TimelineLayout.placements(
            for: [event("a", at(9), at(10)), event("b", at(9, 30), at(10, 30))],
            in: window
        )

        XCTAssertEqual(placements.map(\.id), ["a", "b"])
        XCTAssertEqual(placements.map(\.column), [0, 1])
        XCTAssertEqual(placements.map(\.columnCount), [2, 2])
    }

    func testChainedOverlapsShareOneColumnCount() {
        let window = TimelineWindow(start: at(9), end: at(13))

        let placements = TimelineLayout.placements(
            for: [
                event("a", at(9), at(10)),
                event("b", at(9, 30), at(10, 30)),
                event("c", at(10, 15), at(11))
            ],
            in: window
        )

        XCTAssertEqual(placements.map(\.columnCount), [2, 2, 2])
        XCTAssertEqual(placements.map(\.column), [0, 1, 0])
    }

    func testOverlapEndsTheClusterAtItsLastEvent() {
        let window = TimelineWindow(start: at(9), end: at(13))

        let placements = TimelineLayout.placements(
            for: [
                event("a", at(9), at(10)),
                event("b", at(9), at(10)),
                event("later", at(11), at(12))
            ],
            in: window
        )

        XCTAssertEqual(placements.last?.columnCount, 1)
    }

    func testShortEventGetsMinimumHeightAndAvoidsTheNextEvent() {
        let window = TimelineWindow(start: at(9), end: at(11))

        let placements = TimelineLayout.placements(
            for: [event("short", at(9), at(9, 5)), event("next", at(9, 8), at(10))],
            in: window
        )

        XCTAssertEqual(placements[0].height, TimelineScale.standard.minimumEventHeight)
        XCTAssertEqual(placements.map(\.columnCount), [2, 2])
    }

    func testEventsOutsideTheWindowAreDropped() {
        let window = TimelineWindow(start: at(9), end: at(10))

        let placements = TimelineLayout.placements(
            for: [event("before", at(7), at(8)), event("after", at(11), at(12))],
            in: window
        )

        XCTAssertTrue(placements.isEmpty)
    }

    // MARK: Panel placement

    private let screen = CGRect(x: 0, y: 0, width: 1440, height: 875)

    func testPopoverCentersUnderItsButton() {
        let frame = StatusBarPopoverPlacement.popoverFrame(
            size: CGSize(width: 372, height: 600),
            button: CGRect(x: 700, y: 875, width: 40, height: 25),
            visible: screen
        )

        XCTAssertEqual(frame.midX, 720)
        XCTAssertEqual(frame.maxY, 875 - StatusBarPopoverPlacement.buttonGap)
    }

    func testPopoverStaysOnScreenNearTheRightEdge() {
        let frame = StatusBarPopoverPlacement.popoverFrame(
            size: CGSize(width: 372, height: 600),
            button: CGRect(x: 1400, y: 875, width: 40, height: 25),
            visible: screen
        )

        XCTAssertEqual(frame.maxX, screen.maxX - StatusBarPopoverPlacement.screenMargin)
    }

    func testStatusItemClickThatClosedThePopoverLeavesItClosed() {
        XCTAssertTrue(StatusBarPopoverPlacement.closedDuringClick(clickTime: 100, closeTime: 100))
        XCTAssertTrue(StatusBarPopoverPlacement.closedDuringClick(clickTime: 100, closeTime: 100.011))
        XCTAssertTrue(StatusBarPopoverPlacement.closedDuringClick(clickTime: 100, closeTime: 101.5))
    }

    func testStatusItemClickAfterThePopoverClosedOpensIt() {
        XCTAssertFalse(StatusBarPopoverPlacement.closedDuringClick(clickTime: 100.2, closeTime: 100.199))
        XCTAssertFalse(StatusBarPopoverPlacement.closedDuringClick(clickTime: 100.05, closeTime: 100))
    }

    func testPressOnOrJustAroundTheStatusItemCounts() {
        let button = CGRect(x: 1160, y: 1090, width: 34, height: 24)
        XCTAssertTrue(StatusBarPopoverPlacement.isOnStatusItem(CGPoint(x: 1177, y: 1101), button: button))
        XCTAssertTrue(StatusBarPopoverPlacement.isOnStatusItem(CGPoint(x: 1150, y: 1116), button: button))
        XCTAssertFalse(StatusBarPopoverPlacement.isOnStatusItem(CGPoint(x: 1120, y: 1101), button: button))
        XCTAssertFalse(StatusBarPopoverPlacement.isOnStatusItem(CGPoint(x: 1177, y: 900), button: button))
    }

    func testActionShortlyAfterAnItemPressCloseBelongsToThatPress() {
        // macOS 27 delivers the item's action about 40 ms after the close.
        XCTAssertTrue(StatusBarPopoverPlacement.isActionForItemPress(actionTime: 100.04, closeTime: 100))
        XCTAssertFalse(StatusBarPopoverPlacement.isActionForItemPress(actionTime: 101.5, closeTime: 100))
        XCTAssertFalse(StatusBarPopoverPlacement.isActionForItemPress(actionTime: 99.9, closeTime: 100))
    }

    func testDetailsOpenLeftOfThePopover() {
        let popover = CGRect(x: 900, y: 200, width: 372, height: 600)

        let frame = StatusBarPopoverPlacement.detailsFrame(
            size: CGSize(width: 320, height: 300),
            anchor: CGRect(x: 950, y: 500, width: 300, height: 40),
            popover: popover,
            visible: screen
        )

        XCTAssertEqual(frame.maxX, popover.minX - StatusBarPopoverPlacement.detailsGap)
        XCTAssertEqual(frame.maxY, 540)
    }

    func testDetailsFlipRightWhenThereIsNoRoomOnTheLeft() {
        let popover = CGRect(x: 100, y: 200, width: 372, height: 600)

        let frame = StatusBarPopoverPlacement.detailsFrame(
            size: CGSize(width: 320, height: 300),
            anchor: CGRect(x: 150, y: 500, width: 300, height: 40),
            popover: popover,
            visible: screen
        )

        XCTAssertEqual(frame.minX, popover.maxX + StatusBarPopoverPlacement.detailsGap)
    }

    func testDetailsStayAboveTheBottomOfTheScreen() {
        let frame = StatusBarPopoverPlacement.detailsFrame(
            size: CGSize(width: 320, height: 500),
            anchor: CGRect(x: 950, y: 60, width: 300, height: 40),
            popover: CGRect(x: 900, y: 8, width: 372, height: 600),
            visible: screen
        )

        XCTAssertEqual(frame.minY, screen.minY + StatusBarPopoverPlacement.screenMargin)
    }

    // MARK: All-day rows

    func testCollapsedAllDayShowsUpToTwoEventsThenCountsTheRest() {
        XCTAssertEqual(TimelineAllDayRows(eventCount: 0, isExpanded: false).rows, 0)
        let one = TimelineAllDayRows(eventCount: 1, isExpanded: false)
        XCTAssertEqual([one.cardCount, one.moreCount, one.rows], [1, 0, 1])
        let two = TimelineAllDayRows(eventCount: 2, isExpanded: false)
        XCTAssertEqual([two.cardCount, two.moreCount, two.rows], [2, 0, 2])
        let three = TimelineAllDayRows(eventCount: 3, isExpanded: false)
        XCTAssertEqual([three.cardCount, three.moreCount, three.rows], [1, 2, 2])
        XCTAssertFalse(three.scrolls)
    }

    func testExpandedAllDayShowsEveryEventAndScrollsPastFiveRows() {
        let five = TimelineAllDayRows(eventCount: 5, isExpanded: true)
        XCTAssertEqual([five.cardCount, five.moreCount, five.rows], [5, 0, 5])
        XCTAssertFalse(five.scrolls)
        let eight = TimelineAllDayRows(eventCount: 8, isExpanded: true)
        XCTAssertEqual([eight.cardCount, eight.moreCount, eight.rows], [8, 0, 5])
        XCTAssertTrue(eight.scrolls)
    }

    func testOnlyDaysThatWouldHideEventsCanCollapse() {
        XCTAssertFalse(TimelineAllDayRows.canCollapse(eventCount: 2))
        XCTAssertTrue(TimelineAllDayRows.canCollapse(eventCount: 3))
    }

    // MARK: All-day bars

    /// Events as (id, first day, length in days) in a week from `day`.
    private func bars(_ events: [(String, Int, Int)]) -> [TimelineAllDayBar] {
        func date(_ offset: Int) -> Date { calendar.date(byAdding: .day, value: offset, to: day.start)! }
        return TimelineLayout.allDayBars(
            for: events.map { event($0.0, date($0.1), date($0.1 + $0.2)) },
            in: DateInterval(start: date(0), end: date(7)).days(calendar: calendar)
        )
    }

    func testABarCoversItsDaysClippedToTheWeek() {
        let bars = bars([("BEFORE", -2, 4), ("AFTER", 5, 9), ("GONE", -3, 3)])

        XCTAssertEqual(bars, [
            TimelineAllDayBar(id: "BEFORE", columns: 0 ..< 2, lane: 0),
            TimelineAllDayBar(id: "AFTER", columns: 5 ..< 7, lane: 0)
        ])
    }

    func testOverlappingBarsStackLongestFirstAndReuseFreeLanes() {
        let bars = bars([("ONE", 1, 1), ("LONG", 1, 3), ("NEXT", 2, 1), ("LATER", 4, 1)])

        XCTAssertEqual(bars.map(\.id), ["LONG", "ONE", "NEXT", "LATER"])
        XCTAssertEqual(bars.map(\.lane), [0, 1, 1, 0])
    }

    func testCollapsedBarsHideOnEveryDayWhenOneDayOverflows() {
        let bars = bars([("TOP", 0, 5), ("WIDE", 1, 3), ("EXTRA", 3, 1), ("FREE", 4, 1)])
        let rows = TimelineAllDayBarRows(bars: bars, dayCount: 7, isExpanded: false)

        XCTAssertEqual(rows.hiddenIDs, ["WIDE", "EXTRA"])
        XCTAssertEqual(rows.moreCounts, [0, 1, 1, 2, 0, 0, 0])
        XCTAssertEqual(rows.rows, 2)
        XCTAssertFalse(rows.scrolls)
    }

    func testCollapsedBarsInTwoLanesAllShow() {
        let rows = TimelineAllDayBarRows(bars: bars([("A", 0, 3), ("B", 1, 3)]), dayCount: 7, isExpanded: false)

        XCTAssertEqual(rows.hiddenIDs, [])
        XCTAssertEqual(rows.moreCounts, Array(repeating: 0, count: 7))
        XCTAssertEqual(rows.rows, 2)
    }

    func testExpandedBarsScrollPastFiveLanes() {
        let rows = TimelineAllDayBarRows(
            bars: bars((0 ..< 7).map { ("E\($0)", 2, 1) }), dayCount: 7, isExpanded: true
        )

        XCTAssertEqual([rows.rows, rows.contentRows], [5, 7])
        XCTAssertTrue(rows.scrolls)
        XCTAssertEqual(rows.hiddenIDs, [])
    }
}
