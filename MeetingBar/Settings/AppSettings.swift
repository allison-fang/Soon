//
//  AppSettings.swift
//  MeetingBar
//
//  Value-type snapshot of all user-configurable settings.
//  `AppSettings.current` and feature-specific adapters read `Defaults` at
//  workflow boundaries. Feature decisions consume their snapshots by value.
//

import Combine
import Defaults
import Foundation

/// Changes that affect notification plans or whether a current/next meeting remains visible.
enum NotificationSettingsChange {
    case plan
    case dismissals
    case selection
    case language(AppLanguage)
}

// MARK: - Sub-structs

struct CalendarSettings: Equatable {
    var selectedCalendarIDs: [String]
    var eventStoreProvider: EventStoreProvider
}

struct EventDisplaySettings: Equatable {
    var showEventsForPeriod: ShowEventsForPeriod
    var allDayEvents: AlldayEventsAppereance
    var nonAllDayEvents: NonAlldayEventsAppereance
    var declinedEventsAppearance: DeclinedEventsAppereance
    var pastEventsAppearance: PastEventsAppereance
    var personalEventsAppearance: PastEventsAppereance
    var showPendingEvents: PendingEventsAppereance
    var showTentativeEvents: TentativeEventsAppereance
    var filterEventRegexes: [String]
    var dismissedEvents: [ProcessedEvent]
    var ongoingEventVisibility: OngoingEventVisibility
    var showEventMaxTimeUntilEventEnabled: Bool
    var showEventMaxTimeUntilEventThreshold: Int
}

struct StatusBarSettings: Equatable {
    var eventTitleFormat: EventTitleFormat
    var eventTimeFormat: EventTimeFormat
    var eventTitleIconFormat: EventTitleIconFormat
    var statusbarEventTitleLength: Int
    var hideMeetingTitle: Bool
}

struct MenuSettings: Equatable {
    var timelineZoom: TimelineZoom?

    var resolvedTimelineZoom: TimelineZoom {
        timelineZoom ?? .close
    }
}

struct NotificationSettings: Equatable {
    var joinEventNotification: Bool
    var joinEventNotificationTime: TimeBeforeEvent
    var endOfEventNotification: Bool
    var endOfEventNotificationTime: TimeBeforeEventEnd
    var fullscreenNotification: Bool
    var fullscreenNotificationTime: TimeBeforeEvent
    var fullscreenNotificationsForEventsWithoutMeetingLink: Bool
}

struct MeetingSettings: Equatable {
    var browsers: [Browser]
    var defaultBrowser: Browser
    /// Unified per-provider browser preferences (keyed by provider ID).
    /// Replaces the individual meetBrowser/zoomBrowser/… fields.
    var providerBrowsers: [String: Browser]
    var providerOpeningModes: [String: String]
}

struct AdvancedSettings: Equatable {
    var automaticEventJoin: Bool
    var automaticEventJoinTime: TimeBeforeEvent
    var runJoinEventScript: Bool
    var joinEventScriptLocation: URL?
    var joinEventScript: String
    var runEventStartScript: Bool
    var eventStartScriptLocation: URL?
    var eventStartScriptTime: TimeBeforeEvent
    var eventStartScript: String
    var customRegexes: [String]
}

// MARK: - Root

struct AppSettings: Equatable {
    var calendar: CalendarSettings
    var events: EventDisplaySettings
    var statusBar: StatusBarSettings
    var menu: MenuSettings
    var notifications: NotificationSettings
    var meetings: MeetingSettings
    var advanced: AdvancedSettings
}

extension AppSettings {
    /// Observed by AppModel, independently of whether a status bar controller exists.
    static var notificationChanges: AnyPublisher<NotificationSettingsChange, Never> {
        let plan = Defaults.publisher(
            keys: .joinEventNotification, .joinEventNotificationTime,
            .endOfEventNotification, .endOfEventNotificationTime,
            .fullscreenNotification, .fullscreenNotificationTime,
            .fullscreenNotificationsForEventsWithoutMeetingLink,
            .automaticEventJoin, .automaticEventJoinTime,
            .runEventStartScript, .eventStartScriptTime, .eventStartScriptLocation,
            .eventTitleFormat,
            options: []
        ).map { _ in NotificationSettingsChange.plan }
        let dismissals = Defaults.publisher(.dismissedEvents, options: [])
            .map { _ in NotificationSettingsChange.dismissals }
        let selection = Defaults.publisher(
            keys: .personalEventsAppereance, .ongoingEventVisibility,
            options: []
        ).map { _ in NotificationSettingsChange.selection }
        let language = Defaults.publisher(.preferredLanguage, options: [.initial])
            .map { NotificationSettingsChange.language($0.newValue) }
        return Publishers.Merge4(plan, dismissals, selection, language).eraseToAnyPublisher()
    }
}

enum StatusBarTitleFormatMigration {
    @MainActor
    static func migrateDefaultsIfNeeded() {
        guard Defaults[.hideMeetingTitle] else { return }

        if Defaults[.eventTitleFormat] == .show {
            Defaults[.eventTitleFormat] = .generic
        }
        Defaults[.hideMeetingTitle] = false
    }
}

/// Event and status bar settings are now on/off switches. Choices the
/// switches can't express (dimmed, underlined, all-day only with a link,
/// the dot title) map to on, or to off for the dot title.
enum EventAppearanceMigration {
    @MainActor
    static func migrateDefaultsIfNeeded() {
        if Defaults[.declinedEventsAppereance] == .show_inactive {
            Defaults[.declinedEventsAppereance] = .strikethrough
        }
        if Defaults[.pastEventsAppereance] == .show_active {
            Defaults[.pastEventsAppereance] = .show_inactive
        }
        if Defaults[.personalEventsAppereance] == .show_inactive {
            Defaults[.personalEventsAppereance] = .show_active
        }
        if Defaults[.allDayEvents] == .show_with_meeting_link_only {
            Defaults[.allDayEvents] = .show
        }
        if Defaults[.nonAllDayEvents] == .show_inactive_without_meeting_link {
            Defaults[.nonAllDayEvents] = .show
        }
        if Defaults[.showPendingEvents] != .hide {
            Defaults[.showPendingEvents] = .show
        }
        if Defaults[.showTentativeEvents] != .hide {
            Defaults[.showTentativeEvents] = .show
        }
        if Defaults[.eventTitleFormat] == .dot {
            Defaults[.eventTitleFormat] = .none
        }
    }
}

/// Preferences shows one event-start alert with a type and a single timing.
/// It writes through to the separate system and fullscreen keys the
/// notification scheduler reads.
enum EventStartAlertPreferences {
    @MainActor
    static func apply(enabled: Bool, style: EventStartAlertStyle, time: TimeBeforeEvent) {
        Defaults[.eventStartAlertStyle] = style
        Defaults[.joinEventNotification] = enabled && style != .fullscreen
        Defaults[.fullscreenNotification] = enabled && style != .system
        Defaults[.joinEventNotificationTime] = time
        Defaults[.fullscreenNotificationTime] = time
    }

    @MainActor
    static func migrateDefaultsIfNeeded() {
        guard Defaults[.eventStartAlertStyle] == nil else { return }
        let system = Defaults[.joinEventNotification]
        let fullscreen = Defaults[.fullscreenNotification]
        let style: EventStartAlertStyle = system && fullscreen ? .both : (fullscreen ? .fullscreen : .system)
        let time = system ? Defaults[.joinEventNotificationTime] : Defaults[.fullscreenNotificationTime]
        apply(enabled: system || fullscreen, style: style, time: time)
    }
}

// MARK: - Defaults factory

extension AppSettings {
    /// App-wide snapshot; feature-specific adapters also read `Defaults` at boundaries.
    /// Other code should receive `AppSettings` (or sub-structs) by value.
    @MainActor
    static var current: AppSettings {
        let eventTitleFormat = Defaults[.eventTitleFormat]

        return AppSettings(
            calendar: CalendarSettings(
                selectedCalendarIDs: Defaults[.selectedCalendarIDs],
                eventStoreProvider: Defaults[.eventStoreProvider]
            ),
            events: EventDisplaySettings(
                showEventsForPeriod: Defaults[.showEventsForPeriod],
                allDayEvents: Defaults[.allDayEvents],
                nonAllDayEvents: Defaults[.nonAllDayEvents],
                declinedEventsAppearance: Defaults[.declinedEventsAppereance],
                pastEventsAppearance: Defaults[.pastEventsAppereance],
                personalEventsAppearance: Defaults[.personalEventsAppereance],
                showPendingEvents: Defaults[.showPendingEvents],
                showTentativeEvents: Defaults[.showTentativeEvents],
                filterEventRegexes: Defaults[.filterEventRegexes],
                dismissedEvents: Defaults[.dismissedEvents],
                ongoingEventVisibility: Defaults[.ongoingEventVisibility],
                showEventMaxTimeUntilEventEnabled: Defaults[.showEventMaxTimeUntilEventEnabled],
                showEventMaxTimeUntilEventThreshold: Defaults[.showEventMaxTimeUntilEventThreshold]
            ),
            statusBar: StatusBarSettings(
                eventTitleFormat: eventTitleFormat,
                eventTimeFormat: Defaults[.eventTimeFormat],
                eventTitleIconFormat: Defaults[.eventTitleIconFormat],
                statusbarEventTitleLength: Defaults[.statusbarEventTitleLength],
                hideMeetingTitle: eventTitleFormat == .generic
            ),
            menu: MenuSettings(timelineZoom: Defaults[.timelineZoom]),
            notifications: NotificationSettings(
                joinEventNotification: Defaults[.joinEventNotification],
                joinEventNotificationTime: Defaults[.joinEventNotificationTime],
                endOfEventNotification: Defaults[.endOfEventNotification],
                endOfEventNotificationTime: Defaults[.endOfEventNotificationTime],
                fullscreenNotification: Defaults[.fullscreenNotification],
                fullscreenNotificationTime: Defaults[.fullscreenNotificationTime],
                fullscreenNotificationsForEventsWithoutMeetingLink:
                    Defaults[.fullscreenNotificationsForEventsWithoutMeetingLink]
            ),
            meetings: MeetingSettings(
                browsers: Defaults[.browsers],
                defaultBrowser: Defaults[.defaultBrowser],
                providerBrowsers: Defaults[.providerBrowsers],
                providerOpeningModes: Defaults[.providerOpeningModes]
            ),
            advanced: AdvancedSettings(
                automaticEventJoin: Defaults[.automaticEventJoin],
                automaticEventJoinTime: Defaults[.automaticEventJoinTime],
                runJoinEventScript: Defaults[.runJoinEventScript],
                joinEventScriptLocation: Defaults[.joinEventScriptLocation],
                joinEventScript: Defaults[.joinEventScript],
                runEventStartScript: Defaults[.runEventStartScript],
                eventStartScriptLocation: Defaults[.eventStartScriptLocation],
                eventStartScriptTime: Defaults[.eventStartScriptTime],
                eventStartScript: Defaults[.eventStartScript],
                customRegexes: Defaults[.customRegexes]
            )
        )
    }

    /// Zero-state `AppSettings` whose values mirror the hard-coded defaults in
    /// `Extensions/DefaultsKeys.swift`. Used by tests and value renderers that
    /// need clean-install behavior without reading `Defaults`.
    static var empty: AppSettings {
        AppSettings(
            calendar: CalendarSettings(
                selectedCalendarIDs: [], eventStoreProvider: .macOSEventKit),
            events: EventDisplaySettings(
                showEventsForPeriod: .today,
                allDayEvents: .show,
                nonAllDayEvents: .show,
                declinedEventsAppearance: .strikethrough,
                pastEventsAppearance: .show_inactive,
                personalEventsAppearance: .show_active,
                showPendingEvents: .show,
                showTentativeEvents: .show,
                filterEventRegexes: [],
                dismissedEvents: [],
                ongoingEventVisibility: .showTenMinBeforeNext,
                showEventMaxTimeUntilEventEnabled: false,
                showEventMaxTimeUntilEventThreshold: 60
            ),
            statusBar: StatusBarSettings(
                eventTitleFormat: .show,
                eventTimeFormat: .show,
                eventTitleIconFormat: .none,
                statusbarEventTitleLength: statusbarEventTitleLengthLimits.defaultValue,
                hideMeetingTitle: false
            ),
            menu: MenuSettings(timelineZoom: nil),
            notifications: NotificationSettings(
                joinEventNotification: true,
                joinEventNotificationTime: .atStart,
                endOfEventNotification: true,
                endOfEventNotificationTime: .atEnd,
                fullscreenNotification: false,
                fullscreenNotificationTime: .atStart,
                fullscreenNotificationsForEventsWithoutMeetingLink: false
            ),
            meetings: MeetingSettings(
                browsers: [],
                defaultBrowser: systemDefaultBrowser,
                providerBrowsers: [:],
                providerOpeningModes: [:]
            ),
            advanced: AdvancedSettings(
                automaticEventJoin: false,
                automaticEventJoinTime: .atStart,
                runJoinEventScript: false,
                joinEventScriptLocation: nil,
                joinEventScript: "preferences_advanced_apple_script_placeholder".loco(),
                runEventStartScript: false,
                eventStartScriptLocation: nil,
                eventStartScriptTime: .atStart,
                eventStartScript: eventStartScriptPlaceholder,
                customRegexes: []
            )
        )
    }
}

// MARK: - Defaults write boundary

extension AppSettings {
    @MainActor
    static func setEventStoreProvider(_ provider: EventStoreProvider) {
        migrateSelectedCalendarsByProviderIfNeeded()
        Defaults[.eventStoreProvider] = provider
        Defaults[.selectedCalendarIDs] = selectedCalendarIDs(for: provider)
    }

    @MainActor
    static func clearSelectedCalendars() {
        migrateSelectedCalendarsByProviderIfNeeded()
        var selections = Defaults[.selectedCalendarIDsByProvider]
        selections[Defaults[.eventStoreProvider].rawValue] = []
        Defaults[.selectedCalendarIDsByProvider] = selections
        Defaults[.selectedCalendarIDs] = []
    }

    @MainActor
    static func toggleMeetingTitleVisibility() {
        Defaults[.eventTitleFormat] = Defaults[.eventTitleFormat] == .show ? .generic : .show
        Defaults[.hideMeetingTitle] = false
    }

    @MainActor
    static func setCalendarSelection(id: String, selected: Bool) {
        migrateSelectedCalendarsByProviderIfNeeded()
        let providerKey = Defaults[.eventStoreProvider].rawValue
        var selections = Defaults[.selectedCalendarIDsByProvider]
        var selectedIDs = selections[providerKey] ?? []

        if selected {
            if !selectedIDs.contains(id) {
                selectedIDs.append(id)
            }
        } else {
            selectedIDs.removeAll { $0 == id }
        }

        selections[providerKey] = selectedIDs
        Defaults[.selectedCalendarIDsByProvider] = selections
        Defaults[.selectedCalendarIDs] = selectedIDs
    }

    /// Unticks calendars that are no longer available, such as those of a
    /// removed account, in one write.
    @MainActor
    static func deselectCalendars(_ ids: Set<String>) {
        guard !ids.isEmpty else { return }
        migrateSelectedCalendarsByProviderIfNeeded()
        let providerKey = Defaults[.eventStoreProvider].rawValue
        var selections = Defaults[.selectedCalendarIDsByProvider]
        let remaining = (selections[providerKey] ?? []).filter { !ids.contains($0) }
        selections[providerKey] = remaining
        Defaults[.selectedCalendarIDsByProvider] = selections
        Defaults[.selectedCalendarIDs] = remaining
    }

    @MainActor
    static func selectedCalendarIDs(for provider: EventStoreProvider) -> [String] {
        migrateSelectedCalendarsByProviderIfNeeded()
        return Defaults[.selectedCalendarIDsByProvider][provider.rawValue] ?? []
    }

    @MainActor
    static func migrateSelectedCalendarsByProviderIfNeeded() {
        guard !Defaults[.selectedCalendarIDsByProviderMigrated] else { return }

        let providerKey = Defaults[.eventStoreProvider].rawValue
        var selections = Defaults[.selectedCalendarIDsByProvider]
        if selections[providerKey] == nil {
            selections[providerKey] = Defaults[.selectedCalendarIDs]
        }

        Defaults[.selectedCalendarIDsByProvider] = selections
        Defaults[.selectedCalendarIDsByProviderMigrated] = true
    }

    /// Fresh installs start on Google Calendar without signing in, so setup
    /// leads with "Add Google account". A provider stored by an earlier
    /// launch or an unfinished setup is kept.
    @MainActor
    static func preselectFirstRunProviderIfNeeded() {
        // Defaults registers each key's default, so only the persistent
        // domain tells whether a provider was ever stored.
        let key = Defaults.Keys.eventStoreProvider
        let stored = Bundle.main.bundleIdentifier
            .flatMap { key.suite.persistentDomain(forName: $0) }?[key.name]
        guard !Defaults[.onboardingCompleted], stored == nil else { return }
        setEventStoreProvider(.googleCalendar)
    }

    @MainActor
    static func completeOnboarding() {
        Defaults[.onboardingCompleted] = true
    }

    @MainActor
    static func dismissEvent(_ event: MBEvent) {
        dismissEvent(
            ProcessedEvent(
                id: event.id,
                lastModifiedDate: event.lastModifiedDate,
                eventEndDate: event.endDate
            )
        )
    }

    @MainActor
    static func dismissEvent(_ event: ProcessedEvent) {
        Defaults[.dismissedEvents].append(event)
    }

    @MainActor
    static func undismissEvent(id: String) {
        Defaults[.dismissedEvents].removeAll { $0.id == id }
    }

    @MainActor
    static func clearDismissedEvents() {
        Defaults[.dismissedEvents] = []
    }

    @MainActor
    static func replaceDismissedEvents(_ events: [ProcessedEvent]) {
        Defaults[.dismissedEvents] = events
    }

    @MainActor
    static func refreshDismissedEvents(using currentEvents: [MBEvent]) {
        let dismissedEvents: [ProcessedEvent] = Defaults[.dismissedEvents].compactMap { dismissedEvent in
            guard
                let event = currentEvents.first(where: { $0.id == dismissedEvent.id }),
                event.endDate.timeIntervalSinceNow > 0
            else {
                return nil
            }

            // Preserve the lastModifiedDate captured at dismissal time. Refreshing
            // only prunes ended events and refreshes the end date; it must not
            // strip the modified-date metadata, otherwise a dismissed event could
            // never be re-surfaced when the underlying event changes.
            return ProcessedEvent(
                id: dismissedEvent.id,
                lastModifiedDate: dismissedEvent.lastModifiedDate,
                eventEndDate: event.endDate
            )
        }

        replaceDismissedEvents(dismissedEvents)
    }
}
