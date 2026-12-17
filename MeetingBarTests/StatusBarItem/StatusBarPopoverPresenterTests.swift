//
//  StatusBarPopoverPresenterTests.swift
//  MeetingBar
//

import Defaults
import XCTest

@testable import MeetingBar

@MainActor
final class StatusBarPopoverPresenterTests: BaseTestCase {
    private let now = Calendar.current.date(
        bySettingHour: 12, minute: 0, second: 0, of: Date()
    )!

    private var calendar: MBCalendar {
        MBCalendar(title: "Work", id: "work", source: nil, email: nil, color: .systemBlue)
    }

    private func meeting(
        id: String = "E",
        startingIn start: TimeInterval = 600,
        duration: TimeInterval = 1800,
        status: MBEventStatus = .confirmed,
        response: MBEventAttendeeStatus? = .accepted,
        guests: [MBEventAttendee] = [],
        location: String? = nil,
        notes: String? = nil,
        isAllDay: Bool = false,
        kind: MBEventKind = .regular
    ) -> MBEvent {
        var attendees = guests
        if let response {
            attendees.insert(
                MBEventAttendee(email: "me@acme.co", status: response, isCurrentUser: true),
                at: 0
            )
        }
        let startDate = now.addingTimeInterval(start)
        return MBEvent(
            id: id,
            lastModifiedDate: nil,
            title: "Event \(id)",
            status: status,
            notes: notes,
            location: location,
            url: nil,
            organizer: nil,
            attendees: attendees,
            startDate: startDate,
            endDate: startDate.addingTimeInterval(duration),
            isAllDay: isAllDay,
            recurrent: false,
            calendar: calendar,
            kind: kind
        )
    }

    private func state(
        _ events: [MBEvent],
        health: ProviderHealth = ProviderHealth(),
        selectedCalendars: [String] = ["work"],
        settings: AppSettings = .current,
        day: TimelineDay = .today,
        timelineEvents: TimelineEvents = TimelineEvents()
    ) -> StatusBarMenuState {
        var appState = AppState()
        appState.events = events
        appState.selectedCalendarIDs = selectedCalendars
        appState.providerHealth = health
        appState.timelineEvents = timelineEvents
        return StatusBarMenuState.make(from: appState, settings: settings, now: now, day: day)
    }

    private func presentation(
        _ events: [MBEvent],
        health: ProviderHealth = ProviderHealth(),
        selectedCalendars: [String] = ["work"],
        settings: AppSettings = .current,
        day: TimelineDay = .today,
        timelineEvents: TimelineEvents = TimelineEvents()
    ) -> StatusBarPopoverPresentation {
        StatusBarPopoverPresenter.presentation(
            for: state(
                events,
                health: health,
                selectedCalendars: selectedCalendars,
                settings: settings,
                day: day,
                timelineEvents: timelineEvents
            ),
            now: now
        )
    }

    private func dayInterval(_ day: TimelineDay) -> DateInterval {
        day.interval(now: now, calendar: .current)
    }

    private func cached(_ events: [MBEvent], in range: DateInterval) -> TimelineEvents {
        var timeline = TimelineEvents()
        timeline.cache.store(
            events, in: range, calendar: .current, now: now, startDate: \.startDate, endDate: \.endDate
        )
        return timeline
    }

    private func presented(_ event: MBEvent) throws -> TimelineEventPresentation {
        try XCTUnwrap(presentation([event]).events.first)
    }

    // MARK: Timeline

    func testAllDayEventsSitAboveTheGrid() throws {
        let allDay = meeting(id: "ALL", startingIn: -3600 * 12, duration: 86_400, isAllDay: true)
        let day = try XCTUnwrap(presentation([allDay, meeting(id: "TIMED")]).days.first)

        XCTAssertEqual(day.allDayEvents.map(\.id), ["ALL"])
        XCTAssertEqual(day.timedEvents.map(\.id), ["TIMED"])
    }

    func testCollapsedAllDayEventsHideFromArrowKeysAndShortenTheHeader() throws {
        let allDay = (1...4).map {
            meeting(id: "ALL\($0)", startingIn: -3600 * 12, duration: 86_400, isAllDay: true)
        }
        var settings = AppSettings.current
        settings.menu.allDayExpanded = true
        let expanded = presentation(allDay + [meeting(id: "TIMED")], settings: settings)
        settings.menu.allDayExpanded = false
        let collapsed = presentation(allDay + [meeting(id: "TIMED")], settings: settings)
        let metrics = TimelineMetrics()

        XCTAssertFalse(collapsed.allDayExpanded)
        XCTAssertTrue(collapsed.canCollapseAllDay)
        XCTAssertEqual(collapsed.visibleEvents.map(\.id), ["ALL1", "TIMED"])
        XCTAssertEqual(expanded.visibleEvents.map(\.id), ["ALL1", "ALL2", "ALL3", "ALL4", "TIMED"])
        let day = try XCTUnwrap(collapsed.days.first)
        XCTAssertEqual(
            metrics.dayHeaderHeight(day, in: expanded) - metrics.dayHeaderHeight(day, in: collapsed),
            metrics.allDayRowHeight * 2
        )
    }

    func testAllDayOutOfOfficeShadesItsDay() throws {
        let away = meeting(id: "OOO", startingIn: -3600 * 12, duration: 86_400, isAllDay: true, kind: .outOfOffice)
        let day = try XCTUnwrap(presentation([away, meeting(id: "TIMED")]).days.first)

        XCTAssertEqual(day.outOfOfficeColor, calendar.color)
    }

    func testTimedOutOfOfficeAndOtherAllDayEventsLeaveTheDayUnshaded() throws {
        let allDay = meeting(id: "ALL", startingIn: -3600 * 12, duration: 86_400, isAllDay: true)
        let away = meeting(id: "OOO", kind: .outOfOffice)
        let day = try XCTUnwrap(presentation([allDay, away]).days.first)

        XCTAssertNil(day.outOfOfficeColor)
    }

    func testNowIndicatorSitsInsideTheGrid() throws {
        let day = try XCTUnwrap(presentation([meeting()]).days.first)
        let indicator = try XCTUnwrap(day.now)

        XCTAssertGreaterThanOrEqual(indicator.offset, 0)
        XCTAssertLessThanOrEqual(indicator.offset, day.gridHeight)
    }

    private func hoursToday() throws -> Double {
        try XCTUnwrap(Calendar.current.dateInterval(of: .day, for: now)).duration / 3600
    }

    func testOneEventStillShowsTheWholeDay() throws {
        let result = presentation([meeting()])
        let day = try XCTUnwrap(result.days.first)

        XCTAssertEqual(day.gridHeight, try hoursToday() * result.zoom.hourHeight)
        XCTAssertEqual(day.hourLabels.first?.offset, 0)
        XCTAssertEqual(day.hourLabels.last?.offset, day.gridHeight)
    }

    func testZoomSetsTheHoursOnScreen() throws {
        var settings = AppSettings.current
        settings.menu.timelineZoom = .fullDay
        let fullDay = presentation([meeting()], settings: settings)
        settings.menu.timelineZoom = .medium
        let medium = presentation([meeting()], settings: settings)

        XCTAssertEqual(fullDay.zoom, .fullDay)
        XCTAssertEqual(try XCTUnwrap(fullDay.days.first).gridHeight, try hoursToday() * 20)
        XCTAssertEqual(try XCTUnwrap(medium.days.first).gridHeight, try hoursToday() * 56)
    }

    func testWithoutAZoomTheTimelineIsClose() throws {
        var settings = AppSettings.current
        settings.menu.timelineZoom = nil
        let unzoomed = presentation([meeting()], settings: settings)

        XCTAssertEqual(unzoomed.zoom, .close)
        XCTAssertEqual(try XCTUnwrap(unzoomed.days.first).gridHeight, try hoursToday() * TimelineZoom.close.hourHeight)
    }

    func testZoomKeepsTheOneLineMinimum() throws {
        var settings = AppSettings.current
        settings.menu.timelineZoom = .fullDay
        let day = try XCTUnwrap(presentation([meeting(duration: 900)], settings: settings).days.first)

        XCTAssertEqual(day.timedEvents.first?.placement.height, TimelineScale.standard.minimumEventHeight)
    }

    func testZoomIsUnsetUntilSomeoneZooms() {
        XCTAssertNil(Defaults[.timelineZoom])
        XCTAssertNil(AppSettings.empty.menu.timelineZoom)
    }

    func testSavedZoomReachesTheSettingsSnapshot() {
        Defaults[.timelineZoom] = .wide

        XCTAssertEqual(AppSettings.current.menu.timelineZoom, .wide)
        XCTAssertEqual(presentation([meeting()]).zoom, .wide)
    }

    func testDetailsAndCardsShowEverythingByDefault() {
        let presented = presentation([meeting()])

        XCTAssertEqual(presented.cardVisibility, TimelineCardVisibility())
        XCTAssertEqual(presented.detailsVisibility, EventDetailsVisibility())
        XCTAssertTrue(presented.detailsVisibility.dateAndTime)
        XCTAssertTrue(presented.cardVisibility.description)
    }

    func testHiddenMetadataReachesThePresentation() {
        Defaults[.showCardGuests] = false
        Defaults[.showDetailsDateAndTime] = false
        Defaults[.showDetailsDescription] = false

        let presented = presentation([meeting()])

        XCTAssertEqual(presented.cardVisibility, TimelineCardVisibility(guests: false, description: true))
        XCTAssertEqual(
            presented.detailsVisibility,
            EventDetailsVisibility(dateAndTime: false, location: true, guests: true, description: false)
        )
    }

    func testEmptyDayExplainsItself() throws {
        let day = try XCTUnwrap(presentation([]).days.first)

        XCTAssertTrue(day.timedEvents.isEmpty)
        XCTAssertEqual(day.emptyMessage, "🎉 \("status_bar_control_no_upcoming".loco())")
    }

    func testFullyEmptyTodayShowsOnlyItsMessage() throws {
        let day = try XCTUnwrap(presentation([]).days.first)

        XCTAssertEqual(day.gridHeight, 0)
        XCTAssertNil(day.now)
        XCTAssertNotNil(day.emptyMessage)
    }

    func testTodayWithEveryEventHiddenShowsOnlyItsMessage() throws {
        var settings = AppSettings.current
        settings.events.pastEventsAppearance = .hide
        let day = try XCTUnwrap(presentation([meeting(startingIn: -7200)], settings: settings).days.first)

        XCTAssertEqual(day.gridHeight, 0)
        XCTAssertNotNil(day.emptyMessage)
    }

    func testTodayWithOnlyAllDayEventsStillShowsTheDayAndNow() throws {
        let allDay = meeting(id: "ALL", startingIn: -3600 * 12, duration: 86_400, isAllDay: true)
        let result = presentation([allDay])
        let day = try XCTUnwrap(result.days.first)

        XCTAssertEqual(day.gridHeight, try hoursToday() * result.zoom.hourHeight)
        XCTAssertNotNil(day.now)
        XCTAssertNil(day.emptyMessage)
    }

    func testTomorrowWithoutTimedEventsKeepsItsMessageInsteadOfAGrid() throws {
        var settings = AppSettings.current
        settings.events.showEventsForPeriod = .today_n_tomorrow
        let tomorrow = try XCTUnwrap(presentation([meeting()], settings: settings, day: .today.stepped(
            by: 1, now: now, calendar: .current
        )).days.first)

        XCTAssertEqual(tomorrow.gridHeight, 0)
        XCTAssertEqual(
            tomorrow.emptyMessage,
            "status_bar_section_date_nothing".loco("status_bar_section_tomorrow".loco().lowercased())
        )
    }

    func testTomorrowWithEventsShowsItsWholeDay() throws {
        var settings = AppSettings.current
        settings.events.showEventsForPeriod = .today_n_tomorrow
        let next = TimelineDay.today.stepped(by: 1, now: now, calendar: .current)
        let result = presentation([meeting(id: "TMRW", startingIn: 86_400)], settings: settings, day: next)
        let tomorrow = try XCTUnwrap(result.days.first)
        let hours = dayInterval(next).duration / 3600

        XCTAssertEqual(tomorrow.gridHeight, hours * result.zoom.hourHeight)
        XCTAssertNil(tomorrow.now)
        XCTAssertFalse(tomorrow.isToday)
    }

    func testTimelineShowsOneDayWhateverThePeriod() {
        var settings = AppSettings.current
        settings.events.showEventsForPeriod = .today_n_tomorrow
        let days = presentation([meeting(), meeting(id: "TMRW", startingIn: 86_400)], settings: settings).days

        XCTAssertEqual(days.count, 1)
        XCTAssertEqual(days.first?.timedEvents.map(\.id), ["E"])
        XCTAssertEqual(days.first?.isToday, true)
    }

    func testHeaderShowsTheShortDate() throws {
        let day = try XCTUnwrap(presentation([meeting()]).days.first)
        let formatter = DateFormatter()
        formatter.locale = I18N.instance.locale
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")

        XCTAssertEqual(day.dateText, formatter.string(from: now))
    }

    // MARK: Week

    private var weekSettings: AppSettings {
        var settings = AppSettings.current
        settings.menu.timelineMode = .week
        return settings
    }

    private func weekRange(_ day: TimelineDay = .today, startingOn start: WeekStart? = nil) -> DateInterval {
        let calendar = Calendar.current.startingWeeks(on: start ?? weekSettings.menu.weekStart)
        return day.range(in: .week, now: now, calendar: calendar)
    }

    func testWeekStartsOnTheChosenDay() throws {
        for start in WeekStart.allCases {
            var settings = weekSettings
            settings.menu.weekStart = start
            let first = try XCTUnwrap(presentation([], settings: settings).days.first)

            XCTAssertEqual(Calendar.current.component(.weekday, from: first.id), start.firstWeekday)
            XCTAssertEqual(first.id, weekRange(startingOn: start).start)
        }
    }

    func testWeekShowsEveryDayOnOneGrid() throws {
        let cached = cached([meeting(id: "TMRW", startingIn: 86_400)], in: weekRange())
        let result = presentation([meeting(id: "TODAY")], settings: weekSettings, timelineEvents: cached)

        XCTAssertEqual(result.mode, .week)
        XCTAssertEqual(result.days.map(\.id), weekRange().dayStarts(calendar: .current))
        XCTAssertEqual(Set(result.days.map(\.gridHeight)).count, 1)
        XCTAssertTrue(result.days.allSatisfy { $0.emptyMessage == nil })
        XCTAssertEqual(result.days.filter(\.isToday).count, 1)
        let today = try XCTUnwrap(result.days.first(where: \.isToday))
        XCTAssertEqual(today.timedEvents.map(\.id), ["TODAY"])
        XCTAssertNotNil(today.now)
        XCTAssertTrue(result.days.filter { !$0.isToday }.allSatisfy { $0.now == nil })
    }

    func testWeekTitleNamesItsMonthAndDisablesTodayOnlyThisWeek() {
        let thisWeek = presentation([], settings: weekSettings)
        let formatter = DateIntervalFormatter()
        formatter.locale = I18N.instance.locale
        formatter.dateTemplate = "MMMMy"
        let range = weekRange()
        let lastDay = range.end.addingTimeInterval(-3600)

        XCTAssertEqual(thisWeek.title, formatter.string(from: range.start, to: lastDay))
        XCTAssertTrue(thisWeek.includesToday)

        let nextWeek = presentation([], settings: weekSettings, day: .today.stepped(by: 7, now: now, calendar: .current))
        XCTAssertFalse(nextWeek.includesToday)
    }

    func testWeekShowsTodayWhileItsOtherDaysLoad() throws {
        let result = presentation([meeting(id: "TODAY")], settings: weekSettings)

        XCTAssertEqual(result.days.count, 7)
        XCTAssertEqual(try XCTUnwrap(result.days.first(where: \.isToday)).timedEvents.map(\.id), ["TODAY"])
        XCTAssertTrue(result.days.filter { !$0.isToday }.allSatisfy(\.timedEvents.isEmpty))
    }

    // MARK: Events over several days

    private func allDay(_ id: String, from first: Int, days: Int) -> MBEvent {
        let noon = Calendar.current.date(byAdding: .day, value: first, to: now)!
        let start = Calendar.current.startOfDay(for: noon)
        let end = Calendar.current.date(byAdding: .day, value: days, to: start)!
        return meeting(
            id: id,
            startingIn: start.timeIntervalSince(now),
            duration: end.timeIntervalSince(start),
            isAllDay: true
        )
    }

    private func overnight(_ id: String, endingOnDay day: Int) -> MBEvent {
        let end = Calendar.current.date(byAdding: .day, value: day, to: now)!.addingTimeInterval(-11 * 3600)
        return meeting(id: id, startingIn: end.timeIntervalSince(now) - 7200, duration: 7200)
    }

    func testTodayShowsAnAllDayEventThatBeganEarlier() throws {
        let day = try XCTUnwrap(presentation([allDay("TRIP", from: -2, days: 4)]).days.first)

        XCTAssertEqual(day.allDayEvents.map(\.id), ["TRIP"])
    }

    func testAnAllDayEventDoesNotSpillOntoTheDayAfterItEnds() throws {
        let day = try XCTUnwrap(presentation([allDay("TRIP", from: -2, days: 2)]).days.first)

        XCTAssertTrue(day.allDayEvents.isEmpty)
    }

    func testABrowsedDayShowsAnAllDayEventThatBeganEarlier() throws {
        let later = TimelineDay.today.stepped(by: 5, now: now, calendar: .current)
        let timeline = cached([allDay("TRIP", from: 3, days: 4)], in: dayInterval(later))

        let day = try XCTUnwrap(presentation([], day: later, timelineEvents: timeline).days.first)
        XCTAssertEqual(day.allDayEvents.map(\.id), ["TRIP"])
    }

    func testAWeekShowsAnAllDayEventOnEachOfItsDays() throws {
        let nextWeek = TimelineDay.today.stepped(by: 7, now: now, calendar: .current)
        let range = weekRange(nextWeek)
        let first = try XCTUnwrap(Calendar.current.dateComponents([.day], from: dayInterval(.today).start, to: range.start).day)
        let timeline = cached(
            [allDay("BEFORE", from: first - 3, days: 5), allDay("MID", from: first + 1, days: 3)], in: range
        )

        let days = presentation([], settings: weekSettings, day: nextWeek, timelineEvents: timeline).days
        XCTAssertEqual(
            days.map { Set($0.allDayEvents.map(\.id)) },
            [["BEFORE"], ["BEFORE", "MID"], ["MID"], ["MID"], [], [], []]
        )
    }

    func testArrowKeysReachEachEventOfAWeekOnceAndSkipHiddenBars() throws {
        let nextWeek = TimelineDay.today.stepped(by: 7, now: now, calendar: .current)
        let range = weekRange(nextWeek)
        let first = try XCTUnwrap(Calendar.current.dateComponents([.day], from: dayInterval(.today).start, to: range.start).day)
        let timeline = cached([
            allDay("LONG", from: first, days: 4), allDay("MID", from: first + 1, days: 2),
            allDay("SHORT", from: first + 1, days: 1), overnight("LATE", endingOnDay: first + 2)
        ], in: range)
        var settings = weekSettings

        settings.menu.allDayExpanded = true
        let expanded = presentation([], settings: settings, day: nextWeek, timelineEvents: timeline)
        XCTAssertEqual(expanded.visibleEvents.map(\.id), ["LONG", "MID", "SHORT", "LATE"])
        settings.menu.allDayExpanded = false
        let collapsed = presentation([], settings: settings, day: nextWeek, timelineEvents: timeline)
        XCTAssertEqual(collapsed.visibleEvents.map(\.id), ["LONG", "LATE"])
        XCTAssertEqual(collapsed.allDayBarRows.moreCounts, [0, 2, 1, 0, 0, 0, 0])
    }

    func testAnOvernightEventShowsItsPartOfEachDay() throws {
        let nextWeek = TimelineDay.today.stepped(by: 7, now: now, calendar: .current)
        let range = weekRange(nextWeek)
        let first = try XCTUnwrap(Calendar.current.dateComponents([.day], from: dayInterval(.today).start, to: range.start).day)
        let timeline = cached([overnight("LATE", endingOnDay: first + 2)], in: range)

        let days = presentation([], settings: weekSettings, day: nextWeek, timelineEvents: timeline).days
        XCTAssertEqual(days.map { $0.timedEvents.map(\.event.id) }, [[], ["LATE"], ["LATE"], [], [], [], []])
        XCTAssertEqual(days[1].timedEvents.map(\.cardID), ["LATE"])
        XCTAssertNotEqual(days[2].timedEvents.map(\.cardID), ["LATE"])
        let hour = TimelineScale.standard.hourHeight
        let evening = try XCTUnwrap(days[1].timedEvents.first?.placement)
        XCTAssertEqual([evening.top, evening.height], [23 * hour, hour])
        let morning = try XCTUnwrap(days[2].timedEvents.first?.placement)
        XCTAssertEqual([morning.top, morning.height], [0, hour])
    }

    // MARK: Browsing

    func testDayOutsideTheRefreshWindowShowsItsFetchedEvents() throws {
        let later = TimelineDay.today.stepped(by: 3, now: now, calendar: .current)
        let event = meeting(id: "LATER", startingIn: 3 * 86_400)
        let result = presentation([meeting()], day: later, timelineEvents: cached([event], in: dayInterval(later)))
        let day = try XCTUnwrap(result.days.first)

        XCTAssertEqual(day.timedEvents.map(\.id), ["LATER"])
        XCTAssertFalse(day.isToday)
        XCTAssertNil(result.notice)
    }

    func testCachedEmptyDayIsNotLoadingAgain() throws {
        let later = TimelineDay.today.stepped(by: -2, now: now, calendar: .current)
        let day = try XCTUnwrap(presentation([], day: later, timelineEvents: cached([], in: dayInterval(later))).days.first)

        XCTAssertNotNil(day.emptyMessage)
        XCTAssertNotEqual(day.emptyMessage, "status_bar_popover_loading".loco())
    }

    func testDayWithoutAFetchYetIsLoading() throws {
        let later = TimelineDay.today.stepped(by: 5, now: now, calendar: .current)
        let day = try XCTUnwrap(presentation([], day: later).days.first)

        XCTAssertEqual(day.emptyMessage, "status_bar_popover_loading".loco())
    }

    func testDayThatFailedToLoadSaysSo() throws {
        let later = TimelineDay.today.stepped(by: 5, now: now, calendar: .current)
        let result = presentation([], day: later, timelineEvents: TimelineEvents(failedRange: dayInterval(later)))

        XCTAssertEqual(try XCTUnwrap(result.days.first).emptyMessage, "status_bar_popover_day_load_failed".loco())
        XCTAssertNil(result.notice)
    }

    func testDayThatFailedToReloadKeepsItsEventsAndWarns() throws {
        let later = TimelineDay.today.stepped(by: 5, now: now, calendar: .current)
        var timeline = cached([meeting(id: "LATER", startingIn: 5 * 86_400)], in: dayInterval(later))
        timeline.failedRange = dayInterval(later)
        let result = presentation([], day: later, timelineEvents: timeline)

        XCTAssertEqual(try XCTUnwrap(result.days.first).timedEvents.map(\.id), ["LATER"])
        XCTAssertEqual(result.notice?.title, "status_bar_popover_day_load_failed".loco())
        XCTAssertEqual(result.notice?.action, .refresh)
    }

    func testFetchForAnotherDayIsIgnored() throws {
        let later = TimelineDay.today.stepped(by: 5, now: now, calendar: .current)
        let other = cached([meeting(id: "OTHER", startingIn: 4 * 86_400)],
                           in: dayInterval(.today.stepped(by: 4, now: now, calendar: .current)))
        let day = try XCTUnwrap(presentation([], day: later, timelineEvents: other).days.first)

        XCTAssertTrue(day.timedEvents.isEmpty)
        XCTAssertEqual(day.emptyMessage, "status_bar_popover_loading".loco())
    }

    func testHideSettingsStillRemoveEvents() {
        var settings = AppSettings.current
        settings.events.declinedEventsAppearance = .hide
        settings.events.pastEventsAppearance = .hide
        settings.events.personalEventsAppearance = .hide

        let events = presentation(
            [
                meeting(id: "DECLINED", response: .declined),
                meeting(id: "PAST", startingIn: -7200),
                meeting(id: "PERSONAL", response: nil),
                meeting(id: "KEPT")
            ],
            settings: settings
        ).events

        XCTAssertEqual(events.map(\.id), ["KEPT"])
    }

    // MARK: Response and phase

    func testResponsesMapToGoogleCalendarCues() throws {
        XCTAssertEqual(try presented(meeting(response: .accepted)).response, .accepted)
        XCTAssertEqual(try presented(meeting(response: nil)).response, .accepted)
        XCTAssertEqual(try presented(meeting(response: .pending)).response, .pending)
        XCTAssertEqual(try presented(meeting(response: .tentative)).response, .tentative)
        XCTAssertEqual(try presented(meeting(response: .declined)).response, .declined)
    }

    func testResponseShowsOnlyForEventsWithGuestsOrCanceled() throws {
        XCTAssertTrue(try presented(meeting(response: .accepted)).showsResponse)
        XCTAssertFalse(try presented(meeting(response: nil)).showsResponse)
        XCTAssertTrue(try presented(meeting(status: .canceled, response: nil)).showsResponse)
    }

    func testSpokenLabelUsesRSVPWordsAndSkipsResponseWithoutGuests() throws {
        let invited = try presented(meeting(response: .tentative))
        let personal = try presented(meeting(response: nil))

        XCTAssertTrue(TimelineEventAccessibility.label(for: invited).hasSuffix(", Maybe"))
        XCTAssertFalse(TimelineEventAccessibility.label(for: personal).contains("Going"))
    }

    func testChipAndGuestBadgesShareResponseStyles() throws {
        XCTAssertEqual(TimelineResponseStyle.of(try presented(meeting(response: .accepted))), .going)
        XCTAssertEqual(TimelineResponseStyle.of(try presented(meeting(response: .pending))), .awaitingReply)
        XCTAssertEqual(TimelineResponseStyle.of(try presented(meeting(status: .canceled))), .canceled)
        XCTAssertEqual(TimelineResponseStyle.of(.declined), .notGoing)
        XCTAssertNil(TimelineResponseStyle.of(.pending))
    }

    func testCanceledEventsLookDeclinedWhateverTheResponse() throws {
        let event = try presented(meeting(status: .canceled, response: .accepted))

        XCTAssertEqual(event.response, .declined)
        XCTAssertTrue(event.isCanceled)
    }

    func testCanceledMeetingsWithALinkCanStillBeJoined() throws {
        let event = try presented(meeting(
            status: .canceled,
            location: "https://zoom.us/j/5551112222"
        ))

        XCTAssertTrue(event.canJoin)
        XCTAssertNotNil(event.linkPreview)
    }

    func testDeclinedMeetingsCanStillBeJoined() throws {
        let event = try presented(meeting(
            response: .declined,
            location: "https://zoom.us/j/5551112222"
        ))

        XCTAssertTrue(event.canJoin)
    }

    func testDeclinedAndCanceledEventsStayVisible() {
        let events = presentation([
            meeting(id: "DECLINED", response: .declined),
            meeting(id: "CANCELED", status: .canceled)
        ]).events

        XCTAssertEqual(Set(events.map(\.id)), ["DECLINED", "CANCELED"])
    }

    func testPhaseFollowsTheClock() throws {
        XCTAssertEqual(try presented(meeting(startingIn: -7200)).phase, .past)
        XCTAssertEqual(try presented(meeting(startingIn: -600)).phase, .current)
        XCTAssertEqual(try presented(meeting(startingIn: 600)).phase, .upcoming)
    }

    func testNextEventMatchesTheStatusBarSelection() {
        let events = presentation([
            meeting(id: "FIRST", startingIn: 600),
            meeting(id: "SECOND", startingIn: 7200)
        ]).events

        XCTAssertEqual(events.filter(\.isNext).map(\.id), ["FIRST"])
    }

    func testDismissedEventStaysOnTheTimelineButIsNotNext() throws {
        var settings = AppSettings.current
        let event = meeting(id: "SKIP")
        settings.events.dismissedEvents = [
            ProcessedEvent(id: event.id, lastModifiedDate: nil, eventEndDate: event.endDate)
        ]

        let presented = try XCTUnwrap(presentation([event], settings: settings).events.first)

        XCTAssertTrue(presented.isDismissed)
        XCTAssertFalse(presented.isNext)
    }

    func testAnswerableInvitationsOfferButtonsInsteadOfTheStatus() throws {
        var invite = meeting(response: .pending)
        invite.canRespond = true
        var canceled = meeting(id: "C", status: .canceled, response: .pending)
        canceled.canRespond = true

        XCTAssertTrue(try presented(invite).canRespond)
        XCTAssertFalse(try presented(canceled).canRespond, "A canceled event keeps its status")
        XCTAssertFalse(try presented(meeting(id: "R")).canRespond)
    }

    func testAnswerNeedingReconnectWarnsAboutItsAccount() throws {
        var invite = MBEvent(
            id: "E",
            lastModifiedDate: nil,
            title: "Invite",
            status: .confirmed,
            notes: nil,
            location: nil,
            url: nil,
            organizer: nil,
            attendees: [MBEventAttendee(email: "me@acme.co", status: .pending, isCurrentUser: true)],
            startDate: now.addingTimeInterval(600),
            endDate: now.addingTimeInterval(2400),
            isAllDay: false,
            recurrent: false,
            calendar: MBCalendar(title: "Me", id: "me@acme.co", source: nil, email: "Me@acme.co", color: .systemBlue)
        )
        invite.canRespond = true
        var appState = AppState()
        appState.events = [invite]
        appState.selectedCalendarIDs = ["me@acme.co"]
        appState.respondingEventIDs = ["E"]
        appState.eventResponseErrors = ["E": .needsReconnect]

        let state = StatusBarMenuState.make(from: appState, settings: .current, now: now)
        let presented = try XCTUnwrap(StatusBarPopoverPresenter.presentation(for: state, now: now).events.first)

        XCTAssertTrue(presented.isSendingResponse)
        XCTAssertEqual(presented.responseError, .needsReconnect)
        XCTAssertEqual(state.providerWarning, .accountAuthRequired(accountID: "me@acme.co", email: "Me@acme.co"))
    }

    // MARK: Card content

    func testLinkPreviewDropsTheQueryWithItsPassword() throws {
        let event = try presented(meeting(location: "https://zoom.us/j/5551112222?pwd=secret"))

        XCTAssertEqual(event.linkPreview, "zoom.us/j/5551112222")
    }

    func testLinkPreviewShowsOnlyTheHostForLongPaths() throws {
        let event = try presented(meeting(
            location: "https://teams.microsoft.com/l/meetup-join/19%3ameeting_abc/0"
        ))

        XCTAssertEqual(event.linkPreview, "teams.microsoft.com")
    }

    func testOtherLinksArePresentedWithTheirOwnPreviews() throws {
        let event = try presented(meeting(
            location: "https://meet.google.com/abc-defg-hij",
            notes: "Backup: https://zoom.us/j/5551112222?pwd=secret"
        ))

        XCTAssertEqual(event.linkPreview, "meet.google.com/abc-defg-hij")
        XCTAssertEqual(event.alternateLinks.map(\.preview), ["zoom.us/j/5551112222"])
        XCTAssertEqual(event.alternateLinks.first?.candidate.service, .zoom)
    }

    func testEventWithoutLinkCannotJoin() throws {
        let event = try presented(meeting())

        XCTAssertNil(event.linkPreview)
        XCTAssertFalse(event.canJoin)
    }

    func testDescriptionPreviewIsTheFirstReadableLine() throws {
        let event = try presented(meeting(
            notes: "\n  https://acme.co/doc\nAgenda: pricing review\nSecond line"
        ))

        XCTAssertEqual(event.descriptionPreview, "Agenda: pricing review")
    }

    func testGuestsLeaveOutRoomsAndListAcceptedFirst() throws {
        let event = try presented(meeting(guests: [
            MBEventAttendee(email: "no@acme.co", name: "Nora", status: .declined),
            MBEventAttendee(email: "room@resource.calendar.google.com", name: "Room", status: .accepted),
            MBEventAttendee(email: "yes@acme.co", name: "Yuki", status: .accepted)
        ]))

        XCTAssertEqual(event.guests.filter { !$0.isCurrentUser }.map(\.name), ["Yuki", "Nora"])
    }

    func testGuestInitialUsesTheFirstLetter() {
        XCTAssertEqual(StatusBarPopoverPresenter.initial(for: "priya natarajan"), "P")
        XCTAssertEqual(StatusBarPopoverPresenter.initial(for: "(Ana) Ruiz"), "A")
        XCTAssertEqual(StatusBarPopoverPresenter.initial(for: "…"), "?")
    }

    // MARK: Failure states

    func testHealthyProviderHasNoNotice() {
        XCTAssertNil(presentation([meeting()], health: ProviderHealth(lastSuccessfulRefresh: now)).notice)
    }

    func testAuthFailureOffersReconnectAlongsideKnownEvents() throws {
        var health = ProviderHealth(lastSuccessfulRefresh: now)
        health.authRequired = true

        let popover = presentation([meeting()], health: health)

        XCTAssertEqual(popover.notice?.action, .reconnect)
        XCTAssertEqual(popover.events.count, 1)
    }

    func testOneAccountLosingAccessOffersToReconnectItAlongsideOtherMeetings() {
        let health = ProviderHealth(lastSuccessfulRefresh: now).applyingAccounts([
            ProviderAccountHealth(id: "work@example.com", email: "work@example.com", status: .authRequired)
        ])

        let popover = presentation([meeting()], health: health)

        XCTAssertEqual(popover.notice?.action, .reconnectAccount("work@example.com"))
        XCTAssertEqual(popover.notice?.title, "work@example.com needs to be reconnected")
        XCTAssertEqual(popover.events.count, 1)
    }

    func testPermissionLossOffersSettings() {
        var health = ProviderHealth()
        health.calendarPermissionRequired = true

        XCTAssertEqual(presentation([], health: health).notice?.action, .grantPermission)
    }

    func testStaleDataWarnsWithoutHidingTheNextMeeting() throws {
        var health = ProviderHealth(lastSuccessfulRefresh: now)
        health.isStale = true

        let popover = presentation([meeting()], health: health)

        XCTAssertEqual(popover.notice?.title, "status_bar_control_stale".loco())
        XCTAssertEqual(popover.notice?.action, .refresh)
        XCTAssertEqual(popover.events.filter(\.isNext).count, 1)
    }

    func testNoCalendarsSelectedPointsToPreferencesInsteadOfAnEmptyDay() {
        let popover = presentation([], selectedCalendars: [])

        XCTAssertEqual(popover.notice?.action, .openPreferences)
        XCTAssertTrue(popover.days.isEmpty)
    }

    func testFailureWithoutEventsNeverClaimsTheDayIsEmpty() {
        var health = ProviderHealth()
        health.calendarPermissionRequired = true
        XCTAssertTrue(presentation([], health: health).days.isEmpty)

        var failed = ProviderHealth()
        failed.lastErrorDescription = "Network"
        XCTAssertTrue(presentation([], health: failed).days.isEmpty)
    }

    func testEmptyCalendarIsNotReportedAsAFailure() {
        XCTAssertNil(presentation([], health: ProviderHealth(lastSuccessfulRefresh: now)).notice)
    }

    // MARK: Footer

    func testLastUpdatedComesFromTheLastSuccessfulRefresh() {
        XCTAssertNil(presentation([]).lastUpdatedText)
        XCTAssertNotNil(presentation([], health: ProviderHealth(lastSuccessfulRefresh: now)).lastUpdatedText)
    }

    func testRefreshInProgressReplacesTheLastUpdatedTime() {
        var appState = AppState()
        appState.selectedCalendarIDs = ["work"]
        appState.isRefreshing = true
        for health in [ProviderHealth(), ProviderHealth(lastSuccessfulRefresh: now)] {
            appState.providerHealth = health
            let presentation = StatusBarPopoverPresenter.presentation(
                for: StatusBarMenuState.make(from: appState, settings: .current, now: now),
                now: now
            )
            XCTAssertEqual(presentation.lastUpdatedText, "status_bar_popover_updating".loco())
        }
    }

    func testLastUpdatedUsesTwelveHourClockEvenWithTwentyFourHourSetting() throws {
        Defaults[.timeFormat] = .military
        let refresh = try XCTUnwrap(Calendar.current.date(bySettingHour: 23, minute: 7, second: 0, of: now))
        let text = try XCTUnwrap(presentation([], health: ProviderHealth(lastSuccessfulRefresh: refresh)).lastUpdatedText)
        XCTAssertTrue(text.contains("11:07"), text)
        XCTAssertFalse(text.contains("23:07"), text)
    }

    func testAvailableUpdateShowsInFooterWithoutReplacingWarnings() {
        var appState = AppState()
        appState.selectedCalendarIDs = ["work"]
        var failed = ProviderHealth()
        failed.lastErrorDescription = "Network"
        appState.providerHealth = failed
        XCTAssertNil(
            StatusBarPopoverPresenter.presentation(
                for: StatusBarMenuState.make(from: appState, now: now), now: now
            ).updateAvailableText
        )

        appState.availableUpdate = AvailableUpdate(
            version: "1.3.0",
            releaseURL: URL(string: "https://github.com/allison-fang/Soon/releases/tag/v1.3.0")!
        )
        let updated = StatusBarPopoverPresenter.presentation(
            for: StatusBarMenuState.make(from: appState, now: now), now: now
        )
        XCTAssertEqual(updated.updateAvailableText, "status_bar_popover_update_available".loco())
        XCTAssertNotNil(updated.notice)
    }

    func testCalendarAppFollowsTheSource() {
        func app(_ provider: EventStoreProvider) -> TimelineCalendarApp {
            var state = state([])
            state.activeProvider = provider
            return StatusBarPopoverPresenter.presentation(for: state, now: now).calendarApp
        }
        XCTAssertEqual(app(.googleCalendar), .googleCalendar)
        XCTAssertEqual(app(.macOSEventKit), .calendar)
    }
}
