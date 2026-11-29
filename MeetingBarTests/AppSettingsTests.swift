//
//  AppSettingsTests.swift
//  MeetingBarTests
//
//  Verifies that AppSettings.current correctly maps Defaults keys to
//  AppSettings fields. Each test writes a non-default value to a key and
//  asserts the snapshot reflects it.
//

import Defaults
import XCTest

@testable import MeetingBar

@MainActor
final class AppSettingsTests: BaseTestCase {
    func testEmptyMatchesCleanInstallDefaults() {
        XCTAssertEqual(AppSettings.empty, AppSettings.current)
    }

    // MARK: - CalendarSettings

    func testCalendarSettings_selectedCalendarIDs() {
        Defaults[.selectedCalendarIDs] = ["cal-1", "cal-2"]
        XCTAssertEqual(
            AppSettings.current.calendar.selectedCalendarIDs, ["cal-1", "cal-2"])
    }

    func testCalendarSettings_eventStoreProvider() {
        Defaults[.eventStoreProvider] = .googleCalendar
        XCTAssertEqual(AppSettings.current.calendar.eventStoreProvider, .googleCalendar)
    }

    func testCalendarWriteHelpersUpdateProviderAndSelection() {
        AppSettings.setEventStoreProvider(.googleCalendar)
        AppSettings.setCalendarSelection(id: "cal-1", selected: true)
        AppSettings.setCalendarSelection(id: "cal-1", selected: true)
        AppSettings.setCalendarSelection(id: "cal-2", selected: true)
        AppSettings.setCalendarSelection(id: "cal-1", selected: false)

        XCTAssertEqual(Defaults[.eventStoreProvider], .googleCalendar)
        XCTAssertEqual(Defaults[.selectedCalendarIDs], ["cal-2"])

        AppSettings.clearSelectedCalendars()

        XCTAssertTrue(Defaults[.selectedCalendarIDs].isEmpty)
    }

    func testSelectingSharedGoogleCalendarPreservesProviderScopedSelections() {
        Defaults[.eventStoreProvider] = .googleCalendar
        Defaults[.selectedCalendarIDs] = ["primary"]
        Defaults[.selectedCalendarIDsByProvider] = [
            EventStoreProvider.googleCalendar.rawValue: ["primary"],
            EventStoreProvider.macOSEventKit.rawValue: ["eventkit-calendar"]
        ]
        Defaults[.selectedCalendarIDsByProviderMigrated] = true

        AppSettings.setCalendarSelection(id: "shared-public", selected: true)

        XCTAssertEqual(
            AppSettings.selectedCalendarIDs(for: .googleCalendar),
            ["primary", "shared-public"]
        )
        XCTAssertEqual(Defaults[.selectedCalendarIDs], ["primary", "shared-public"])
        XCTAssertEqual(
            AppSettings.selectedCalendarIDs(for: .macOSEventKit),
            ["eventkit-calendar"]
        )
    }

    func testLegacyCalendarSelectionMigratesToActiveProvider() {
        Defaults[.eventStoreProvider] = .macOSEventKit
        Defaults[.selectedCalendarIDs] = ["legacy-calendar"]

        AppSettings.migrateSelectedCalendarsByProviderIfNeeded()

        XCTAssertEqual(
            AppSettings.selectedCalendarIDs(for: .macOSEventKit),
            ["legacy-calendar"]
        )
        XCTAssertTrue(Defaults[.selectedCalendarIDsByProviderMigrated])
    }

    func testProviderCalendarMigrationIsIdempotentAndPreservesExistingSelections() {
        Defaults[.eventStoreProvider] = .macOSEventKit
        Defaults[.selectedCalendarIDs] = ["legacy-eventkit"]
        Defaults[.selectedCalendarIDsByProvider] = [
            EventStoreProvider.googleCalendar.rawValue: ["google-shared"]
        ]
        Defaults[.selectedCalendarIDsByProviderMigrated] = false

        AppSettings.migrateSelectedCalendarsByProviderIfNeeded()
        let first = Defaults[.selectedCalendarIDsByProvider]
        AppSettings.migrateSelectedCalendarsByProviderIfNeeded()

        XCTAssertEqual(Defaults[.selectedCalendarIDsByProvider], first)
        XCTAssertEqual(first[EventStoreProvider.macOSEventKit.rawValue], ["legacy-eventkit"])
        XCTAssertEqual(first[EventStoreProvider.googleCalendar.rawValue], ["google-shared"])
        XCTAssertTrue(Defaults[.selectedCalendarIDsByProviderMigrated])
    }

    func testProviderCalendarMigrationDoesNotOverwriteExistingActiveProviderSelection() {
        Defaults[.eventStoreProvider] = .googleCalendar
        Defaults[.selectedCalendarIDs] = ["obsolete"]
        Defaults[.selectedCalendarIDsByProvider] = [
            EventStoreProvider.googleCalendar.rawValue: ["selected-google"]
        ]
        Defaults[.selectedCalendarIDsByProviderMigrated] = false

        AppSettings.migrateSelectedCalendarsByProviderIfNeeded()

        XCTAssertEqual(
            AppSettings.selectedCalendarIDs(for: .googleCalendar),
            ["selected-google"]
        )
    }

    func testFreshInstallPreselectsGoogleCalendar() {
        AppSettings.preselectFirstRunProviderIfNeeded()

        XCTAssertEqual(Defaults[.eventStoreProvider], .googleCalendar)
    }

    func testFirstRunPreselectionKeepsAStoredProvider() {
        Defaults[.eventStoreProvider] = .macOSEventKit

        AppSettings.preselectFirstRunProviderIfNeeded()

        XCTAssertEqual(Defaults[.eventStoreProvider], .macOSEventKit)
    }

    func testFirstRunPreselectionSkipsCompletedSetup() {
        Defaults[.onboardingCompleted] = true

        AppSettings.preselectFirstRunProviderIfNeeded()

        XCTAssertEqual(Defaults[.eventStoreProvider], .macOSEventKit)
    }

    func testCompleteOnboardingWriteHelper() {
        AppSettings.completeOnboarding()

        XCTAssertTrue(Defaults[.onboardingCompleted])
    }

    // MARK: - StatusBarSettings

    func testStatusBarSettings_genericTitleHidesMeetingTitle() {
        Defaults[.eventTitleFormat] = .generic
        XCTAssertTrue(AppSettings.current.statusBar.hideMeetingTitle)
    }

    func testStatusBarSettings_titleLength_defaultIsShort() {
        XCTAssertEqual(AppSettings.current.statusBar.statusbarEventTitleLength, 10)
    }

    func testStatusBarSettings_hideMeetingTitle_default() {
        XCTAssertFalse(AppSettings.current.statusBar.hideMeetingTitle)
    }

    func testProviderOpeningModesDefaultEmptyAndMapFromDefaults() {
        XCTAssertTrue(AppSettings.current.meetings.providerOpeningModes.isEmpty)

        Defaults[.providerOpeningModes] = [
            MeetingServices.zoom.rawValue: MeetingOpeningMode.zoomWebApp.rawValue
        ]

        XCTAssertEqual(
            AppSettings.current.meetings.providerOpeningModes,
            [MeetingServices.zoom.rawValue: MeetingOpeningMode.zoomWebApp.rawValue]
        )
    }

    func testToggleMeetingTitleVisibilityWriteHelper() {
        AppSettings.toggleMeetingTitleVisibility()
        XCTAssertEqual(Defaults[.eventTitleFormat], .generic)
        XCTAssertTrue(AppSettings.current.statusBar.hideMeetingTitle)
        XCTAssertFalse(Defaults[.hideMeetingTitle])

        AppSettings.toggleMeetingTitleVisibility()
        XCTAssertEqual(Defaults[.eventTitleFormat], .show)
        XCTAssertFalse(AppSettings.current.statusBar.hideMeetingTitle)
        XCTAssertFalse(Defaults[.hideMeetingTitle])
    }

    func testToggleMeetingTitleVisibilityRestoresEventTitleFromExplicitHiddenTitle() {
        Defaults[.eventTitleFormat] = .none

        AppSettings.toggleMeetingTitleVisibility()

        XCTAssertEqual(Defaults[.eventTitleFormat], .show)
        XCTAssertFalse(AppSettings.current.statusBar.hideMeetingTitle)
        XCTAssertFalse(Defaults[.hideMeetingTitle])
    }

    func testStatusBarSettings_eventTitleFormat() {
        Defaults[.eventTitleFormat] = .generic
        XCTAssertEqual(AppSettings.current.statusBar.eventTitleFormat, .generic)
    }

    func testLegacyHiddenMeetingTitleMigratesToGenericTitleFormat() {
        Defaults[.hideMeetingTitle] = true
        Defaults[.eventTitleFormat] = .show

        StatusBarTitleFormatMigration.migrateDefaultsIfNeeded()

        XCTAssertEqual(Defaults[.eventTitleFormat], .generic)
        XCTAssertFalse(Defaults[.hideMeetingTitle])
    }

    func testLegacyHiddenMeetingTitleMigrationPreservesExplicitNonTitleFormatsAndClearsLegacyKey() {
        Defaults[.hideMeetingTitle] = true
        Defaults[.eventTitleFormat] = .none

        StatusBarTitleFormatMigration.migrateDefaultsIfNeeded()

        XCTAssertEqual(Defaults[.eventTitleFormat], .none)
        XCTAssertFalse(Defaults[.hideMeetingTitle])
    }

    func testEventAppearanceMigrationMapsDroppedOptionsToShow() {
        Defaults[.declinedEventsAppereance] = .show_inactive
        Defaults[.pastEventsAppereance] = .show_active
        Defaults[.personalEventsAppereance] = .show_inactive
        Defaults[.allDayEvents] = .show_with_meeting_link_only
        Defaults[.nonAllDayEvents] = .show_inactive_without_meeting_link
        Defaults[.showPendingEvents] = .show_underlined
        Defaults[.showTentativeEvents] = .show_inactive

        EventAppearanceMigration.migrateDefaultsIfNeeded()

        XCTAssertEqual(Defaults[.declinedEventsAppereance], .strikethrough)
        XCTAssertEqual(Defaults[.pastEventsAppereance], .show_inactive)
        XCTAssertEqual(Defaults[.personalEventsAppereance], .show_active)
        XCTAssertEqual(Defaults[.allDayEvents], .show)
        XCTAssertEqual(Defaults[.nonAllDayEvents], .show)
        XCTAssertEqual(Defaults[.showPendingEvents], .show)
        XCTAssertEqual(Defaults[.showTentativeEvents], .show)
    }

    func testEventAppearanceMigrationKeepsHide() {
        Defaults[.declinedEventsAppereance] = .hide
        Defaults[.pastEventsAppereance] = .hide
        Defaults[.personalEventsAppereance] = .hide
        Defaults[.allDayEvents] = .hide
        Defaults[.nonAllDayEvents] = .hide_without_meeting_link
        Defaults[.showPendingEvents] = .hide
        Defaults[.showTentativeEvents] = .hide

        EventAppearanceMigration.migrateDefaultsIfNeeded()

        XCTAssertEqual(Defaults[.declinedEventsAppereance], .hide)
        XCTAssertEqual(Defaults[.pastEventsAppereance], .hide)
        XCTAssertEqual(Defaults[.personalEventsAppereance], .hide)
        XCTAssertEqual(Defaults[.allDayEvents], .hide)
        XCTAssertEqual(Defaults[.nonAllDayEvents], .hide_without_meeting_link)
        XCTAssertEqual(Defaults[.showPendingEvents], .hide)
        XCTAssertEqual(Defaults[.showTentativeEvents], .hide)
    }

    func testEventAppearanceMigrationTurnsDotTitleOff() {
        Defaults[.eventTitleFormat] = .dot

        EventAppearanceMigration.migrateDefaultsIfNeeded()

        XCTAssertEqual(Defaults[.eventTitleFormat], .none)
    }

    func testNotificationRuleMigrationTurnsBothStartAlertsIntoTwoEntries() {
        Defaults[.notificationRules] = nil
        Defaults[.joinEventNotification] = true
        Defaults[.joinEventNotificationTime] = .minuteBefore
        Defaults[.fullscreenNotification] = true
        Defaults[.fullscreenNotificationTime] = .fiveMinuteBefore
        Defaults[.endOfEventNotification] = true
        Defaults[.endOfEventNotificationTime] = .threeMinuteBefore

        NotificationRuleMigration.migrateDefaultsIfNeeded()

        XCTAssertEqual(ruleSummaries(), [
            "eventStart|60|system",
            "eventStart|300|fullscreen",
            "eventEnd|180|system"
        ])
    }

    func testNotificationRuleMigrationKeepsFullscreenOnly() {
        Defaults[.notificationRules] = nil
        Defaults[.joinEventNotification] = false
        Defaults[.fullscreenNotification] = true
        Defaults[.fullscreenNotificationTime] = .threeMinuteBefore
        Defaults[.endOfEventNotification] = false

        NotificationRuleMigration.migrateDefaultsIfNeeded()

        XCTAssertEqual(ruleSummaries(), ["eventStart|180|fullscreen"])
        XCTAssertEqual(Defaults[.notificationRules]?.first?.scope, .withMeetingLink)
    }

    func testNotificationRuleMigrationKeepsFullscreenForEventsWithoutLinks() {
        Defaults[.notificationRules] = nil
        Defaults[.joinEventNotification] = false
        Defaults[.fullscreenNotification] = true
        Defaults[.fullscreenNotificationsForEventsWithoutMeetingLink] = true
        Defaults[.endOfEventNotification] = false

        NotificationRuleMigration.migrateDefaultsIfNeeded()

        XCTAssertEqual(Defaults[.notificationRules]?.map(\.scope), [.allEvents])
    }

    func testNotificationRuleWithMissingOrOldScopeAppliesToAllEvents() throws {
        let oldJSON = #"{"id":"1549C8AB-B56C-4A52-AC53-68FCE3E5D60B","presentation":"system","timing":5,"trigger":"eventStart","scope":"withGuests"}"#
        XCTAssertEqual(
            try JSONDecoder().decode(NotificationRule.self, from: Data(oldJSON.utf8)).scope, .allEvents)

        let json = #"{"id":"1549C8AB-B56C-4A52-AC53-68FCE3E5D60B","presentation":"system","timing":5,"trigger":"eventStart"}"#
        let rule = try JSONDecoder().decode(NotificationRule.self, from: Data(json.utf8))

        XCTAssertEqual(rule.scope, .allEvents)
    }

    func testNotificationRuleMigrationKeepsEverythingOffAsAnEmptyList() {
        Defaults[.notificationRules] = nil
        Defaults[.joinEventNotification] = false
        Defaults[.endOfEventNotification] = false

        NotificationRuleMigration.migrateDefaultsIfNeeded()

        XCTAssertEqual(Defaults[.notificationRules], [])
    }

    func testNotificationRuleMigrationOnFreshInstallMatchesDefaults() {
        Defaults[.notificationRules] = nil

        NotificationRuleMigration.migrateDefaultsIfNeeded()

        XCTAssertEqual(ruleSummaries(), ["eventStart|5|system", "eventEnd|5|system"])
    }

    func testNotificationRuleMigrationRunsOnceAndDropsAutoJoin() {
        UserDefaults.standard.set(true, forKey: "automaticEventJoin")
        Defaults[.notificationRules] = nil
        NotificationRuleMigration.migrateDefaultsIfNeeded()
        Defaults[.notificationRules] = []
        Defaults[.joinEventNotification] = true

        NotificationRuleMigration.migrateDefaultsIfNeeded()

        XCTAssertEqual(Defaults[.notificationRules], [])
        XCTAssertNil(UserDefaults.standard.object(forKey: "automaticEventJoin"))
    }

    // MARK: - NotificationSettings

    func testNotificationSettings_rulesDefaultBeforeMigration() {
        Defaults[.notificationRules] = nil
        XCTAssertEqual(AppSettings.current.notifications.rules, NotificationRule.defaults)
    }

    func testNotificationSettings_rules() {
        let rules = [NotificationRule(trigger: .eventEnd, timing: .oneMinuteBefore, presentation: .fullscreen)]
        Defaults[.notificationRules] = rules
        XCTAssertEqual(AppSettings.current.notifications.rules, rules)
    }

    private func ruleSummaries() -> [String] {
        (Defaults[.notificationRules] ?? []).map {
            "\($0.trigger.rawValue)|\($0.timing.rawValue)|\($0.presentation.rawValue)"
        }
    }

    // MARK: - EventDisplaySettings

    func testEventDisplaySettings_filterEventRegexes() {
        Defaults[.filterEventRegexes] = ["standup", "lunch"]
        XCTAssertEqual(
            AppSettings.current.events.filterEventRegexes, ["standup", "lunch"])
    }

    func testEventDisplaySettings_showEventsForPeriod() {
        Defaults[.showEventsForPeriod] = .today
        XCTAssertEqual(AppSettings.current.events.showEventsForPeriod, .today)
    }

    func testDismissalWriteHelpers() {
        let now = Date()
        let event = makeFakeEvent(
            id: "event",
            start: now.addingTimeInterval(60),
            end: now.addingTimeInterval(1800),
            lastModifiedDate: now
        )

        AppSettings.dismissEvent(event)

        XCTAssertEqual(Defaults[.dismissedEvents].map(\.id), ["event"])
        XCTAssertEqual(Defaults[.dismissedEvents].first?.lastModifiedDate, now)

        AppSettings.undismissEvent(id: "event")
        XCTAssertTrue(Defaults[.dismissedEvents].isEmpty)

        AppSettings.dismissEvent(event)
        AppSettings.clearDismissedEvents()
        XCTAssertTrue(Defaults[.dismissedEvents].isEmpty)
    }

    func testRefreshDismissedEventsDropsMissingOrExpiredDismissals() {
        let now = Date()
        let futureEvent = makeFakeEvent(
            id: "future",
            start: now.addingTimeInterval(60),
            end: now.addingTimeInterval(1800)
        )
        let expiredEvent = makeFakeEvent(
            id: "expired",
            start: now.addingTimeInterval(-3600),
            end: now.addingTimeInterval(-60)
        )
        AppSettings.replaceDismissedEvents([
            ProcessedEvent(id: "future", eventEndDate: now.addingTimeInterval(60)),
            ProcessedEvent(id: "missing", eventEndDate: now.addingTimeInterval(60)),
            ProcessedEvent(id: "expired", eventEndDate: now.addingTimeInterval(60))
        ])

        AppSettings.refreshDismissedEvents(using: [futureEvent, expiredEvent])

        XCTAssertEqual(Defaults[.dismissedEvents].map(\.id), ["future"])
        XCTAssertEqual(Defaults[.dismissedEvents].first?.eventEndDate, futureEvent.endDate)
    }

    func testRefreshDismissedEventsPreservesOriginalLastModifiedDate() {
        let now = Date()
        let dismissedAt = now.addingTimeInterval(-1000) // modified date captured at dismissal
        let changedAt = now.addingTimeInterval(-10) // the event was changed afterwards

        // Current event carries a newer lastModifiedDate than the stored dismissal.
        let currentEvent = makeFakeEvent(
            id: "evt",
            start: now.addingTimeInterval(60),
            end: now.addingTimeInterval(1800),
            lastModifiedDate: changedAt
        )
        AppSettings.replaceDismissedEvents([
            ProcessedEvent(
                id: "evt", lastModifiedDate: dismissedAt, eventEndDate: now.addingTimeInterval(600))
        ])

        AppSettings.refreshDismissedEvents(using: [currentEvent])

        let refreshed = Defaults[.dismissedEvents].first
        XCTAssertEqual(refreshed?.id, "evt")
        // Original dismissal modified-date is preserved, not overwritten by the
        // current (changed) event's modified-date.
        XCTAssertEqual(refreshed?.lastModifiedDate, dismissedAt)
        // End date is refreshed from the current event.
        XCTAssertEqual(refreshed?.eventEndDate, currentEvent.endDate)
    }

    // MARK: - AdvancedSettings

    func testAdvancedSettings_runJoinEventScript() {
        Defaults[.runJoinEventScript] = true
        XCTAssertTrue(AppSettings.current.advanced.runJoinEventScript)
    }

    // MARK: - currentForScheduler integration

    func testCurrentForScheduler_hideMeetingTitle_propagates() {
        Defaults[.eventTitleFormat] = .generic
        let settings = NotificationPlanningSettings.currentForScheduler
        XCTAssertTrue(settings.hideMeetingTitle)
    }

    func testCurrentForScheduler_hideMeetingTitle_default_isFalse() {
        let settings = NotificationPlanningSettings.currentForScheduler
        XCTAssertFalse(settings.hideMeetingTitle)
    }
}
