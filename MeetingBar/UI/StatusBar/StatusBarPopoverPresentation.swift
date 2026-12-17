//
//  StatusBarPopoverPresentation.swift
//  MeetingBar
//

import AppKit
import Foundation

enum TimelineEventPhase: Equatable {
    case past
    case current
    case upcoming
}

struct TimelineGuest: Identifiable, Equatable {
    let id: String
    let name: String
    let email: String?
    let initial: String
    let status: MBEventAttendeeStatus
    let isOptional: Bool
    let isCurrentUser: Bool
}

struct TimelineEventPresentation: Identifiable, Equatable {
    let event: MBEvent
    let title: String
    let phase: TimelineEventPhase
    let response: TimelineEventResponse
    let isNext: Bool
    let isDismissed: Bool
    /// The readable part of the meeting URL, for the details panel.
    let linkPreview: String?
    /// The event's other meeting links, best first.
    var alternateLinks: [TimelineAlternateLink] = []
    var recurrenceRule: RecurrenceRule?
    let descriptionPreview: String?
    /// Attendees without meeting rooms, most committed first.
    let guests: [TimelineGuest]
    var isSendingResponse = false
    var responseError: EventResponseError?

    var id: String { event.id }
    var isCanceled: Bool { event.status == .canceled }
    /// An event without guests has no RSVP; providers report it as accepted.
    var showsResponse: Bool { isCanceled || !guests.isEmpty }
    /// The status chip opens a card of answers.
    var canRespond: Bool { event.canRespond && !isCanceled }
    /// A repeating event can be answered for all its events too.
    var canRespondToSeries: Bool { canRespond && event.recurrenceSeries != nil }
    var canJoin: Bool { event.meetingLink != nil }
}

struct TimelineAlternateLink: Identifiable, Equatable {
    let candidate: MeetingLinkCandidate
    let preview: String

    var id: URL { candidate.url }
}

struct TimelinePlacedEvent: Identifiable, Equatable {
    let event: TimelineEventPresentation
    let placement: TimelinePlacement
    /// An overnight event has a card on each day. The first one shown has the
    /// event's own id, so finding the event finds that card.
    let cardID: String

    var id: String { event.id }
}

struct TimelinePlacedAllDayBar: Identifiable, Equatable {
    let event: TimelineEventPresentation
    let placement: TimelineAllDayBar

    var id: String { event.id }
}

struct TimelineHourLabel: Identifiable, Equatable {
    let offset: Double
    let text: String

    var id: Double { offset }
}

struct TimelineNowIndicator: Equatable {
    let offset: Double
    let text: String
}

struct TimelineDayPresentation: Identifiable, Equatable {
    let id: Date
    let dateText: String
    /// Week view's column header: a short weekday over the day of the month.
    let weekdayText: String
    let dayNumberText: String
    let isToday: Bool
    let allDayEvents: [TimelineEventPresentation]
    let timedEvents: [TimelinePlacedEvent]
    /// The color of an all-day out-of-office event, which shades the whole day.
    let outOfOfficeColor: NSColor?
    let gridHeight: Double
    let hourLabels: [TimelineHourLabel]
    let now: TimelineNowIndicator?
    let emptyMessage: String?
}

enum StatusBarNoticeAction: Equatable {
    case reconnect
    case reconnectAccount(String)
    case grantPermission
    case refresh
    case openPreferences
}

struct StatusBarNotice: Equatable {
    let title: String
    let actionTitle: String
    let action: StatusBarNoticeAction
}

enum TimelineCalendarApp: Equatable {
    case googleCalendar
    case calendar
}

struct StatusBarPopoverPresentation: Equatable {
    var zoom: TimelineZoom = .close
    var mode: TimelineMode = .day
    var allDayExpanded = true
    /// The day's date, or the week's month and year.
    var title = ""
    /// Whether the range shown includes today, which disables Today.
    var includesToday = true
    var notice: StatusBarNotice?
    var days: [TimelineDayPresentation] = []
    /// The week's all-day events, each once; a day view lists its own.
    var allDayBars: [TimelinePlacedAllDayBar] = []
    var lastUpdatedText: String?
    var updateAvailableText: String?
    var calendarApp: TimelineCalendarApp = .calendar
    var cardVisibility = TimelineCardVisibility()
    var detailsVisibility = EventDetailsVisibility()

    var events: [TimelineEventPresentation] {
        days.flatMap { day in day.allDayEvents + day.timedEvents.map(\.event) }
    }

    /// Display order, used for arrow-key navigation: skips collapsed all-day events.
    var visibleEvents: [TimelineEventPresentation] {
        var seen: Set<String> = []
        let bars = visibleAllDayBars
        return days.enumerated().flatMap { index, day in
            let allDay = mode == .week
                ? bars.filter { $0.placement.columns.lowerBound == index }.map(\.event)
                : Array(day.allDayEvents.prefix(allDayRows(day).cardCount))
            return allDay + day.timedEvents.map(\.event)
        }
        .filter { seen.insert($0.id).inserted }
    }

    func allDayRows(_ day: TimelineDayPresentation) -> TimelineAllDayRows {
        TimelineAllDayRows(eventCount: day.allDayEvents.count, isExpanded: allDayExpanded)
    }

    var allDayBarRows: TimelineAllDayBarRows {
        TimelineAllDayBarRows(bars: allDayBars.map(\.placement), dayCount: days.count, isExpanded: allDayExpanded)
    }

    var visibleAllDayBars: [TimelinePlacedAllDayBar] {
        let hidden = allDayBarRows.hiddenIDs
        return allDayBars.filter { !hidden.contains($0.id) }
    }

    var canCollapseAllDay: Bool {
        let rows = mode == .week
            ? TimelineLayout.laneCount(allDayBars.map(\.placement))
            : days.map(\.allDayEvents.count).max() ?? 0
        return TimelineAllDayRows.canCollapse(eventCount: rows)
    }

    var timelineHeight: Double {
        days.reduce(0) { $0 + $1.gridHeight }
    }
}

@MainActor
struct StatusBarPopoverPresenter {
    private static let maxPreviewLength = 120

    let state: StatusBarMenuState
    let now: Date
    var calendar: Calendar = .current

    static func presentation(
        for state: StatusBarMenuState,
        now: Date
    ) -> StatusBarPopoverPresentation {
        StatusBarPopoverPresenter(state: state, now: now).make()
    }

    func make() -> StatusBarPopoverPresentation {
        let providerNotice = notice()
        var presentation = StatusBarPopoverPresentation(
            zoom: state.menu.resolvedTimelineZoom,
            mode: state.menu.timelineMode,
            allDayExpanded: state.menu.allDayExpanded,
            title: title,
            includesToday: state.range.start <= now && now < state.range.end,
            notice: providerNotice ?? staleDayNotice,
            lastUpdatedText: lastUpdatedText,
            updateAvailableText: state.availableUpdate.map { _ in
                "status_bar_popover_update_available".loco()
            },
            calendarApp: calendarApp,
            cardVisibility: state.menu.cardVisibility,
            detailsVisibility: state.menu.detailsVisibility
        )
        guard state.hasSelectedCalendars, !hidesEmptyDays(for: providerNotice) else {
            return presentation
        }

        switch state.menu.timelineMode {
        case .day:
            presentation.days.append(day(start: state.day, events: state.dayEvents))
        case .week:
            let days = state.range.days(calendar: calendar)
            presentation.days = days.map { interval in
                day(
                    start: interval.start,
                    events: state.dayEvents.filter { interval.shows(from: $0.startDate, to: $0.endDate) },
                    inWeek: true
                )
            }
            presentation.allDayBars = allDayBars(in: days)
        }
        return presentation
    }

    private var title: String {
        switch state.menu.timelineMode {
        case .day:
            return dayFormatter.string(from: state.day)
        case .week:
            let formatter = DateIntervalFormatter()
            formatter.locale = I18N.instance.locale
            formatter.dateTemplate = "MMMMy"
            let lastDay = calendar.date(byAdding: .day, value: -1, to: state.range.end) ?? state.range.start
            return formatter.string(from: state.range.start, to: max(lastDay, state.range.start))
        }
    }

    private var calendarApp: TimelineCalendarApp {
        state.activeProvider == .googleCalendar ? .googleCalendar : .calendar
    }

    // MARK: - Notices

    /// With a failure showing, an empty day means "unknown", not "free".
    private func hidesEmptyDays(for notice: StatusBarNotice?) -> Bool {
        notice != nil && state.dayEvents.isEmpty
    }

    /// A browsed day that failed to reload still shows what it had, marked as such.
    private var staleDayNotice: StatusBarNotice? {
        guard state.dayStatus == .failed, !state.dayEvents.isEmpty else { return nil }
        return StatusBarNotice(
            title: "status_bar_popover_day_load_failed".loco(),
            actionTitle: "general_refresh".loco(),
            action: .refresh
        )
    }

    func notice() -> StatusBarNotice? {
        if let warning = state.providerWarning {
            return notice(for: warning)
        }
        switch state.emptyStateReason {
        case .authRequired:
            return notice(for: .authRequired)
        case .permissionRequired:
            return notice(for: .permissionRequired)
        case .refreshFailed:
            return notice(for: .refreshFailed)
        case .noCalendarsSelected:
            return StatusBarNotice(
                title: "status_bar_control_no_calendars".loco(),
                actionTitle: "status_bar_control_select_calendars".loco(),
                action: .openPreferences
            )
        case .noUpcomingMeetings, nil:
            return nil
        }
    }

    private func notice(for warning: StatusBarProviderWarning) -> StatusBarNotice {
        switch warning {
        case .authRequired:
            StatusBarNotice(
                title: "status_bar_control_auth_required".loco(),
                actionTitle: "status_bar_control_reconnect".loco(),
                action: .reconnect
            )
        case let .accountAuthRequired(accountID, email):
            StatusBarNotice(
                title: "status_bar_control_account_auth_required".loco(
                    email ?? "google_calendar_account_fallback".loco()
                ),
                actionTitle: "preferences_status_reconnect".loco(),
                action: .reconnectAccount(accountID)
            )
        case .permissionRequired:
            StatusBarNotice(
                title: "status_bar_control_permission_required".loco(),
                actionTitle: "status_bar_control_grant_permission".loco(),
                action: .grantPermission
            )
        case .stale:
            StatusBarNotice(
                title: "status_bar_control_stale".loco(),
                actionTitle: "general_refresh".loco(),
                action: .refresh
            )
        case .refreshFailed:
            StatusBarNotice(
                title: "status_bar_control_refresh_failed".loco(),
                actionTitle: "general_refresh".loco(),
                action: .refresh
            )
        }
    }

    // MARK: - Days

    /// A week shows every day's grid, so its columns line up.
    private func day(start: Date, events: [MBEvent], inWeek: Bool = false) -> TimelineDayPresentation {
        let isToday = calendar.isDate(start, inSameDayAs: now)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start
        let interval = DateInterval(start: start, end: end)
        let visible = events
            .filter(shouldRender)
            .sorted { $0.startDate < $1.startDate }
        let timed = visible.filter { !$0.isAllDay }
        let layoutEvents = timed.map {
            TimelineLayoutEvent(id: $0.id, start: $0.startDate, end: $0.endDate)
        }

        // A day with nothing to show keeps its one-line message. Today shows
        // its grid even for only all-day events, so now still has a place.
        let showsGrid = inWeek || !timed.isEmpty || (isToday && !visible.isEmpty)
        let window = showsGrid ? TimelineWindow(day: interval, scale: scale) : nil
        let placed = window.map { window in
            TimelineLayout.placements(for: layoutEvents, in: window).compactMap { placement in
                timed.first { $0.id == placement.id }.map {
                    TimelinePlacedEvent(
                        event: event($0), placement: placement, cardID: cardID(for: $0, on: start)
                    )
                }
            }
        } ?? []

        return TimelineDayPresentation(
            id: start,
            dateText: dayFormatter.string(from: start),
            weekdayText: weekdayFormatter.string(from: start).uppercased(with: I18N.instance.locale),
            dayNumberText: dayNumberFormatter.string(from: start),
            isToday: isToday,
            allDayEvents: visible.filter(\.isAllDay).map(event),
            timedEvents: placed,
            outOfOfficeColor: visible.first { $0.isAllDay && $0.kind == .outOfOffice }?.displayColor,
            gridHeight: window?.height ?? 0,
            hourLabels: window.map(hourLabels) ?? [],
            now: window.flatMap(nowIndicator),
            emptyMessage: visible.isEmpty && !inWeek ? emptyMessage(start: start, isToday: isToday) : nil
        )
    }

    private func allDayBars(in days: [DateInterval]) -> [TimelinePlacedAllDayBar] {
        let events = state.dayEvents
            .filter { $0.isAllDay && shouldRender($0) }
            .sorted { $0.startDate < $1.startDate }
        let bars = TimelineLayout.allDayBars(
            for: events.map { TimelineLayoutEvent(id: $0.id, start: $0.startDate, end: $0.endDate) },
            in: days
        )
        return bars.compactMap { bar in
            events.first { $0.id == bar.id }.map { TimelinePlacedAllDayBar(event: event($0), placement: bar) }
        }
    }

    private func cardID(for event: MBEvent, on day: Date) -> String {
        guard event.startDate < day, day > state.range.start else { return event.id }
        return "\(event.id)@\(Int(day.timeIntervalSince1970))"
    }

    private var scale: TimelineScale {
        TimelineScale.standard.zoomed(to: state.menu.resolvedTimelineZoom)
    }

    /// Until its events arrive, a day is unknown rather than empty.
    private func emptyMessage(start: Date, isToday: Bool) -> String {
        switch state.dayStatus {
        case .loading:
            return "status_bar_popover_loading".loco()
        case .failed:
            return "status_bar_popover_day_load_failed".loco()
        case .loaded:
            break
        }
        if isToday {
            return state.emptyStateReason == .noUpcomingMeetings
                ? "🎉 \("status_bar_control_no_upcoming".loco())"
                : "status_bar_section_date_nothing".loco("status_bar_section_today".loco().lowercased())
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)),
           calendar.isDate(start, inSameDayAs: tomorrow) {
            return "status_bar_section_date_nothing".loco("status_bar_section_tomorrow".loco().lowercased())
        }
        return "status_bar_section_date_nothing".loco(dayFormatter.string(from: start))
    }

    private func hourLabels(in window: TimelineWindow) -> [TimelineHourLabel] {
        TimelineLayout.hourTicks(in: window, calendar: calendar).map {
            TimelineHourLabel(offset: window.offset(of: $0), text: hourFormatter.string(from: $0))
        }
    }

    private func nowIndicator(in window: TimelineWindow) -> TimelineNowIndicator? {
        guard window.contains(now) else { return nil }
        return TimelineNowIndicator(
            offset: window.offset(of: now),
            text: nowFormatter.string(from: now)
        )
    }

    private func shouldRender(_ event: MBEvent) -> Bool {
        if event.participationStatus == .declined || event.status == .canceled,
           state.events.declinedEventsAppearance == .hide {
            return false
        }
        if event.endDate < now, state.events.pastEventsAppearance == .hide {
            return false
        }
        if event.attendees.isEmpty, state.events.personalEventsAppearance == .hide {
            return false
        }
        return true
    }

    // MARK: - Events

    func event(_ event: MBEvent) -> TimelineEventPresentation {
        let phase = phase(of: event)
        let isNext = event.id == state.nextEvent?.id
        return TimelineEventPresentation(
            event: event,
            title: event.title.isEmpty ? "status_bar_no_title".loco() : event.title,
            phase: phase,
            response: response(to: event),
            isNext: isNext,
            isDismissed: state.events.dismissedEvents.contains { $0.id == event.id },
            linkPreview: event.meetingLink.map { linkPreview(for: $0) },
            alternateLinks: event.alternateMeetingLinkCandidates.map {
                TimelineAlternateLink(
                    candidate: $0,
                    preview: linkPreview(for: MeetingLink(service: $0.service, url: $0.url))
                )
            },
            recurrenceRule: event.recurrenceRule ?? event.recurrenceSeries.flatMap { state.recurrenceRules[$0] },
            descriptionPreview: descriptionPreview(for: event),
            guests: guests(of: event),
            isSendingResponse: state.respondingEventIDs.contains(event.id),
            responseError: state.eventResponseErrors[event.id]
        )
    }

    private func phase(of event: MBEvent) -> TimelineEventPhase {
        if event.endDate <= now { return .past }
        return event.startDate <= now ? .current : .upcoming
    }

    private func response(to event: MBEvent) -> TimelineEventResponse {
        if event.status == .canceled { return .declined }
        switch event.participationStatus {
        case .declined:
            return .declined
        case .pending:
            return .pending
        case .tentative:
            return .tentative
        default:
            return event.status == .tentative ? .tentative : .accepted
        }
    }

    private func linkLabel(for link: MeetingLink) -> String {
        link.service.flatMap(MeetingProvider.provider(for:))?.displayName
            ?? trimmedHost(of: link.url)
            ?? link.url.absoluteString
    }

    /// Host and short path only: query strings can carry meeting passwords.
    private func linkPreview(for link: MeetingLink) -> String {
        guard let host = trimmedHost(of: link.url) else { return linkLabel(for: link) }
        let path = link.url.path
        return path.count > 1 && path.count <= 24 ? host + path : host
    }

    private func trimmedHost(of url: URL) -> String? {
        url.host.map { $0.hasPrefix("www.") ? String($0.dropFirst(4)) : $0 }
    }

    private func descriptionPreview(for event: MBEvent) -> String? {
        guard let notes = event.notes else { return nil }
        let line = cleanUpNotes(notes)
            .components(separatedBy: .newlines)
            .lazy
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { !$0.isEmpty && !$0.contains("://") }
        return line.map { String($0.prefix(Self.maxPreviewLength)) }
    }

    private func guests(of event: MBEvent) -> [TimelineGuest] {
        event.attendees
            .filter { !isRoom($0) }
            .sorted { guestRank($0) < guestRank($1) }
            .map { attendee in
                let identity = attendee.email ?? attendee.name
                return TimelineGuest(
                    id: identity,
                    name: attendee.name,
                    email: attendee.email,
                    initial: Self.initial(for: attendee.name),
                    status: attendee.status,
                    isOptional: attendee.optional,
                    isCurrentUser: attendee.isCurrentUser
                )
            }
    }

    private func isRoom(_ attendee: MBEventAttendee) -> Bool {
        attendee.email?.hasSuffix("@resource.calendar.google.com") ?? false
    }

    private func guestRank(_ attendee: MBEventAttendee) -> Int {
        switch attendee.status {
        case .accepted: 0
        case .tentative: 1
        case .declined: 3
        default: 2
        }
    }

    static func initial(for name: String) -> String {
        name.first { $0.isLetter || $0.isNumber }.map { String($0).uppercased() } ?? "?"
    }

    // MARK: - Formatting

    private var timeFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = I18N.instance.locale
        formatter.dateFormat = state.timeFormat == .am_pm ? "h:mm a" : "HH:mm"
        return formatter
    }

    /// Always 12-hour: readable by people who use either clock, unlike 24-hour.
    private var lastUpdatedText: String? {
        if state.isRefreshing {
            return "status_bar_popover_updating".loco()
        }
        return state.providerHealth.lastSuccessfulRefresh.map {
            "status_bar_popover_updated".loco(lastUpdatedFormatter.string(from: $0))
        }
    }

    private var lastUpdatedFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = I18N.instance.locale
        formatter.dateFormat = "h:mm a"
        return formatter
    }

    /// Sits in the hour gutter, where the surrounding labels already give AM/PM.
    private var nowFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = I18N.instance.locale
        formatter.dateFormat = state.timeFormat == .am_pm ? "h:mm" : "HH:mm"
        return formatter
    }

    private var hourFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = I18N.instance.locale
        formatter.dateFormat = state.timeFormat == .am_pm ? "h a" : "HH:mm"
        return formatter
    }

    private var weekdayFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = I18N.instance.locale
        formatter.setLocalizedDateFormatFromTemplate("EEE")
        return formatter
    }

    private var dayNumberFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = I18N.instance.locale
        formatter.setLocalizedDateFormatFromTemplate("d")
        return formatter
    }

    private var dayFormatter: DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = I18N.instance.locale
        formatter.setLocalizedDateFormatFromTemplate("EEEMMMd")
        return formatter
    }
}
