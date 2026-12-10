//
//  DefaultsKeys.swift
//  MeetingBar
//
//  Created by Andrii Leitsius on 12.06.2020.
//  Copyright © 2020 Andrii Leitsius. All rights reserved.
//
@preconcurrency import Defaults
import Foundation

extension Defaults.Keys {
    // General
    static let appVersion = Key<String>("appVersion", default: "2.0.5")

    static let selectedCalendarIDs = Key<[String]>("selectedCalendarIDs", default: [])
    static let selectedCalendarIDsByProvider = Key<[String: [String]]>(
        "selectedCalendarIDsByProvider",
        default: [:]
    )
    static let selectedCalendarIDsByProviderMigrated = Key<Bool>(
        "selectedCalendarIDsByProviderMigrated",
        default: false
    )
    /// nil until the first Apple Calendar refresh records which accounts
    /// already existed.
    static let knownEventKitSourceIDs = Key<[String]?>("knownEventKitSourceIDs", default: nil)
    static let eventStoreProvider = Key<EventStoreProvider>(
        "eventStoreProvider", default: .macOSEventKit)

    static let onboardingCompleted = Key<Bool>("onboardingCompleted", default: false)

    static let showEventsForPeriod = Key<ShowEventsForPeriod>(
        "showEventsForPeriod", default: .today)
    // nil until NotificationRuleMigration has converted the legacy keys below.
    static let notificationRules = Key<[NotificationRule]?>("notificationRules", default: nil)

    // Legacy: read only by NotificationRuleMigration.
    static let joinEventNotification = Key<Bool>("joinEventNotification", default: true)
    static let joinEventNotificationTime = Key<TimeBeforeEvent>(
        "joinEventNotificationTime", default: .atStart)
    static let endOfEventNotification = Key<Bool>("endOfEventNotification", default: true)
    static let endOfEventNotificationTime = Key<TimeBeforeEventEnd>(
        "endOfEventNotificationTime", default: .atEnd)
    static let fullscreenNotification = Key<Bool>("fullscreenNotification", default: false)
    static let fullscreenNotificationTime = Key<TimeBeforeEvent>(
        "fullscreenNotificationTime", default: .atStart)
    static let fullscreenNotificationsForEventsWithoutMeetingLink = Key<Bool>(
        "fullscreenNotificationsForEventsWithoutMeetingLink",
        default: false
    )

    static let processedEventsForFullscreenNotification = Key<[ProcessedEvent]>(
        "processedEventsForFullscreenNotification", default: [])

    static let preferredLanguage = Key<AppLanguage>("preferredLanguage", default: .system)

    static let lastUpdateCheck = Key<Date?>("lastUpdateCheck", default: nil)

    // Status Bar Appearance
    static let eventTitleFormat = Key<EventTitleFormat>("eventTitleFormat", default: .show)
    static let eventTimeFormat = Key<EventTimeFormat>("eventTimeFormat", default: .show)

    static let eventTitleIconFormat = Key<EventTitleIconFormat>(
        "eventTitleIconFormat", default: .none)
    static let statusbarEventTitleLength = Key<Int>(
        "statusbarEventTitleLength", default: statusbarEventTitleLengthLimits.defaultValue)

    static let hideMeetingTitle = Key<Bool>("hideMeetingTitle", default: false)
    static let dismissedEvents = Key<[ProcessedEvent]>("dismissedEvents", default: [])

    static let ongoingEventVisibility = Key<OngoingEventVisibility>(
        "ongoingEventVisibility", default: .showTenMinBeforeNext)

    // Menu Appearance
    static let timelineZoom = Key<TimelineZoom?>("timelineZoom", default: nil)
    static let timelineMode = Key<TimelineMode>("timelineMode", default: .day)
    static let timelineAllDayExpanded = Key<Bool>("timelineAllDayExpanded", default: true)
    static let weekStart = Key<WeekStart>(
        "weekStart", default: Calendar.current.firstWeekday == 2 ? .monday : .sunday)
    static let showCardGuests = Key<Bool>("showCardGuests", default: true)
    static let showCardDescription = Key<Bool>("showCardDescription", default: true)
    static let showDetailsDateAndTime = Key<Bool>("showDetailsDateAndTime", default: true)
    static let showDetailsLocation = Key<Bool>("showDetailsLocation", default: true)
    static let showDetailsGuests = Key<Bool>("showDetailsGuests", default: true)
    static let showDetailsDescription = Key<Bool>("showDetailsDescription", default: true)

    static let declinedEventsAppereance = Key<DeclinedEventsAppereance>(
        "declinedEventsAppereance", default: .strikethrough)
    static let pastEventsAppereance = Key<PastEventsAppereance>(
        "pastEventsAppereance", default: .show_inactive)
    static let personalEventsAppereance = Key<PastEventsAppereance>(
        "personalEventsAppereance", default: .show_active)

    static let showEventMaxTimeUntilEventThreshold = Key<Int>(
        "showEventMaxTimeUntilEventThreshold", default: 60)
    static let showEventMaxTimeUntilEventEnabled = Key<Bool>(
        "showEventMaxTimeUntilEventEnabled", default: false)

    // appearance of pending events should be shown in the statusbar and menu
    static let showPendingEvents = Key<PendingEventsAppereance>(
        "showPendingEvents", default: PendingEventsAppereance.show)

    // appearance of tentative events
    static let showTentativeEvents = Key<TentativeEventsAppereance>(
        "showTentativeEvents", default: TentativeEventsAppereance.show)

    static let timeFormat = Key<TimeFormat>("timeFormat", default: .military)

    static let meetingLinksPerServiceMigrated = Key<Bool>(
        "meetingLinksPerServiceMigrated", default: false)

    // show all day events - by default true
    static let allDayEvents = Key<AlldayEventsAppereance>(
        "allDayEvents", default: AlldayEventsAppereance.show)

    // show all day events - by default show all, also events without any link
    static let nonAllDayEvents = Key<NonAlldayEventsAppereance>(
        "nonAllDayEvents", default: NonAlldayEventsAppereance.show)

    static let meetBrowser = Key<Browser>("meetBrowser", default: systemDefaultBrowser)
    static let zoomBrowser = Key<Browser>("zoomBrowser", default: systemDefaultBrowser)
    static let teamsBrowser = Key<Browser>("teamsBrowser", default: systemDefaultBrowser)
    static let jitsiBrowser = Key<Browser>("jitsiBrowser", default: systemDefaultBrowser)
    static let slackBrowser = Key<Browser>("slackBrowser", default: systemDefaultBrowser)
    static let riversideBrowser = Key<Browser>("riversideBrowser", default: systemDefaultBrowser)

    /// Unified per-provider browser preferences.
    /// Keyed by MeetingProvider.id (= MeetingServices.rawValue for built-in providers).
    /// Replaces the individual meetBrowser/zoomBrowser/… keys. See MeetingOpenPreferencesMigration.
    static let providerBrowsers = Key<[String: Browser]>("providerBrowsers", default: [:])

    /// Opt-in provider-specific app/web/PWA mode IDs.
    /// Unknown values are ignored and fall back to normal browser resolution.
    static let providerOpeningModes = Key<[String: String]>("providerOpeningModes", default: [:])

}

extension NotificationRule: Defaults.Serializable {}

extension Defaults {
    /// Automatic joining and AppleScript hooks were removed; drop their stored values.
    static func removeKeysOfRemovedFeatures() {
        for key in [
            "automaticEventJoin", "automaticEventJoinTime", "processedEventsForAutoJoin", "eventStartAlertStyle",
            "runAppleScriptWhenJoiningEvent", "joinEventScriptLocation", "joinEventScript",
            "runEventStartScript", "eventStartScriptLocation", "eventStartScriptTime", "eventStartScript",
            "processedEventsForRunScriptOnEventStart", "customRegexes", "filterEventRegexes",
            "checkForUpdates"
        ] {
            UserDefaults.standard.removeObject(forKey: key)
        }
    }
}
