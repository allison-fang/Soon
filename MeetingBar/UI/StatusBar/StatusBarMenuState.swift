//
//  StatusBarMenuState.swift
//  MeetingBar
//

import Defaults
import Foundation

enum StatusBarProviderStatus: Equatable {
    case initializing
    case connected(lastRefresh: Date?)
    case authRequired(message: String?)
    /// One of several accounts lost access; the others still show meetings.
    case accountAuthRequired(accountID: String, email: String?)
    case permissionRequired(message: String?)
    case stale(lastRefresh: Date?, message: String?)
    case refreshFailed(message: String?)
}

enum StatusBarEmptyStateReason: Equatable {
    case authRequired
    case permissionRequired
    case noCalendarsSelected
    case refreshFailed
    case noUpcomingMeetings
}

enum StatusBarProviderWarning: Equatable {
    case authRequired
    case accountAuthRequired(accountID: String, email: String?)
    case permissionRequired
    case stale
    case refreshFailed
}

/// Whether the shown day's events are known yet.
enum TimelineDayStatus: Equatable {
    case loading
    case loaded
    case failed
}

/// Value-typed snapshot of everything the status bar popover needs to render
/// without reading `Defaults` or reaching through singletons.
///
/// Built by `StatusBarMenuState.make(...)` and consumed by `StatusBarPopoverPresenter`.
/// Must not import AppKit or UserNotifications.
struct StatusBarMenuState: Equatable {
    // MARK: - Events

    /// Start of the day the timeline shows.
    var day: Date = Calendar.current.startOfDay(for: Date())
    /// The day, or its week in week view.
    var range: DateInterval = TimelineDay.today.interval(now: Date(), calendar: .current)
    var dayEvents: [MBEvent] = []
    var dayStatus: TimelineDayStatus = .loaded
    var nextEvent: MBEvent?

    // MARK: - Provider

    var activeProvider: EventStoreProvider = .macOSEventKit
    var providerHealth = ProviderHealth()
    var isRefreshing = false
    var providerStatus: StatusBarProviderStatus = .initializing
    var providerWarning: StatusBarProviderWarning?
    var emptyStateReason: StatusBarEmptyStateReason?
    var selectedCalendarIDs: [String] = []
    var availableUpdate: AvailableUpdate?
    var respondingEventIDs: Set<String> = []
    var eventResponseErrors: [String: EventResponseError] = [:]
    var recurrenceRules: [RecurrenceSeriesKey: RecurrenceRule] = [:]

    // MARK: - Settings snapshot

    /// Full settings snapshot. The presenter reads display/filter settings from
    /// here instead of touching `Defaults` directly.
    var settings: AppSettings = .empty

    // MARK: - Pre-computed display flags

    /// Whether any calendars are selected (drives the "no calendars" empty state).
    var hasSelectedCalendars: Bool = false

    /// Time-format display (military vs am/pm) used when formatting event times.
    var timeFormat: TimeFormat = .military

    // MARK: - Convenience accessors

    /// Settings groups exposed for shorter call sites.
    var events: EventDisplaySettings { settings.events }
    var statusBar: StatusBarSettings { settings.statusBar }
    var menu: MenuSettings { settings.menu }
    var meetings: MeetingSettings { settings.meetings }
}

// MARK: - Factory

@MainActor
extension StatusBarMenuState {
    static func make(
        from appState: AppState,
        settings: AppSettings = .current,
        now: Date = Date(),
        day: TimelineDay = .today
    ) -> StatusBarMenuState {
        makeSnapshot(
            appState: appState,
            settings: settings,
            now: now,
            day: day
        )
    }

    /// Builds a `StatusBarMenuState` snapshot from the current event list
    /// plus the current settings/Defaults boundary. The factory is the only
    /// place inside `StatusBarMenuState` that reads `Defaults` — the value
    /// type itself stays clean.
    static func make(from events: [MBEvent]) -> StatusBarMenuState {
        let settings = AppSettings.current
        var appState = AppState()
        appState.events = events
        appState.activeProvider = settings.calendar.eventStoreProvider
        appState.selectedCalendarIDs = settings.calendar.selectedCalendarIDs
        return makeSnapshot(
            appState: appState,
            settings: settings,
            now: Date(),
            day: .today
        )
    }

    private static func makeSnapshot(
        appState: AppState,
        settings: AppSettings,
        now: Date,
        day: TimelineDay
    ) -> StatusBarMenuState {
        let events = appState.events
        let activeProvider = appState.activeProvider
        let providerHealth = appState.providerHealth
        let selectedCalendarIDs = appState.selectedCalendarIDs
        let range = day.range(
            in: settings.menu.timelineMode,
            now: now,
            calendar: Calendar.current.startingWeeks(on: settings.menu.weekStart)
        )
        let (dayEvents, dayStatus) = eventsShown(in: range, appState: appState, settings: settings, now: now)

        let selectedCount = selectedCalendarIDs.count
        let nextEvent = events.nextEvent(settings: EventSelectionSettings(settings.events), now: now)
        let providerStatus = providerStatus(
            provider: activeProvider,
            health: providerHealth,
            answerReconnectEmail: answerReconnectEmail(appState)
        )

        return StatusBarMenuState(
            day: day.start(now: now, calendar: .current),
            range: range,
            dayEvents: dayEvents,
            dayStatus: dayStatus,
            nextEvent: nextEvent,
            activeProvider: activeProvider,
            providerHealth: providerHealth,
            isRefreshing: appState.isRefreshing,
            providerStatus: providerStatus,
            providerWarning: providerWarning(for: providerStatus),
            emptyStateReason: emptyStateReason(
                providerStatus: providerStatus,
                hasSelectedCalendars: selectedCount > 0,
                hasUpcomingMeeting: nextEvent != nil
            ),
            selectedCalendarIDs: selectedCalendarIDs,
            availableUpdate: appState.availableUpdate,
            respondingEventIDs: appState.respondingEventIDs,
            eventResponseErrors: appState.eventResponseErrors,
            recurrenceRules: appState.recurrenceRules.compactMapValues { $0 },
            settings: settings,
            hasSelectedCalendars: selectedCount > 0,
            timeFormat: Defaults[.timeFormat]
        )
    }

    /// Days in the refresh window show the refreshed events; any other day
    /// shows what the timeline fetched for it, and is loading until then. An
    /// event over several days is listed once.
    private static func eventsShown(
        in interval: DateInterval,
        appState: AppState,
        settings: AppSettings,
        now: Date
    ) -> ([MBEvent], TimelineDayStatus) {
        let calendar = Calendar.current
        let window = EventSelectionSettings(settings.events).period.refreshWindow(now: now, calendar: calendar)
        let timeline = appState.timelineEvents
        var events: [MBEvent] = []
        var isComplete = true
        var listed: Set<String> = []
        for day in interval.days(calendar: calendar) {
            let dayEvents: [MBEvent]
            if window.start <= day.start, day.start < window.end {
                dayEvents = appState.events.filter { day.shows(from: $0.startDate, to: $0.endDate) }
            } else if let cached = timeline.cache.day(starting: day.start, now: now) {
                dayEvents = cached.events
            } else {
                isComplete = false
                continue
            }
            events += dayEvents.filter { listed.insert($0.id).inserted }
        }
        let status: TimelineDayStatus = timeline.failedRange == interval ? .failed : isComplete ? .loaded : .loading
        return (events, status)
    }

    /// An account whose login can read events but not answer them. Its
    /// events are still current, so it waits for an answer to fail before
    /// asking: someone who never RSVPs from Soon need not reconnect.
    private static func answerReconnectEmail(_ appState: AppState) -> String? {
        appState.eventResponseErrors
            .filter { $0.value == .needsReconnect }
            .compactMap { id, _ in appState.events.first { $0.id == id }?.calendar.email }
            .min()
    }

    private static func providerStatus(
        provider: EventStoreProvider,
        health: ProviderHealth,
        answerReconnectEmail: String? = nil
    ) -> StatusBarProviderStatus {
        if provider == .macOSEventKit, health.calendarPermissionRequired {
            return .permissionRequired(message: health.lastErrorDescription)
        }
        if health.authRequired {
            return .authRequired(message: health.lastErrorDescription)
        }
        if let account = health.firstAccountNeedingReconnect {
            return .accountAuthRequired(accountID: account.id, email: account.email)
        }
        if let email = answerReconnectEmail {
            return .accountAuthRequired(accountID: GoogleAccountKey.make(email: email), email: email)
        }
        if health.isStale {
            return .stale(
                lastRefresh: health.lastSuccessfulRefresh,
                message: health.lastErrorDescription
            )
        }
        if let error = health.lastErrorDescription {
            return .refreshFailed(message: error)
        }
        if health.lastSuccessfulRefresh != nil {
            return .connected(lastRefresh: health.lastSuccessfulRefresh)
        }
        return .initializing
    }

    private static func emptyStateReason(
        providerStatus: StatusBarProviderStatus,
        hasSelectedCalendars: Bool,
        hasUpcomingMeeting: Bool
    ) -> StatusBarEmptyStateReason? {
        switch providerStatus {
        case .authRequired:
            return .authRequired
        case .permissionRequired:
            return .permissionRequired
        case .refreshFailed:
            return .refreshFailed
        case .initializing, .connected, .stale, .accountAuthRequired:
            break
        }

        if !hasSelectedCalendars {
            return .noCalendarsSelected
        }
        if !hasUpcomingMeeting {
            return .noUpcomingMeetings
        }
        return nil
    }

    private static func providerWarning(
        for providerStatus: StatusBarProviderStatus
    ) -> StatusBarProviderWarning? {
        switch providerStatus {
        case .authRequired:
            .authRequired
        case let .accountAuthRequired(accountID, email):
            .accountAuthRequired(accountID: accountID, email: email)
        case .permissionRequired:
            .permissionRequired
        case .stale:
            .stale
        case .refreshFailed:
            .refreshFailed
        case .initializing, .connected:
            nil
        }
    }
}
