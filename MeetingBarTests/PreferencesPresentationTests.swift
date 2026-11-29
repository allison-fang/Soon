//
//  PreferencesPresentationTests.swift
//  MeetingBarTests
//

import XCTest

@testable import MeetingBar

final class PreferencesPresentationTests: XCTestCase {
    func testCalendarSourcesListGoogleFirst() {
        XCTAssertEqual(
            CalendarSourcePresentation.all.map(\.provider),
            [.googleCalendar, .macOSEventKit]
        )
        XCTAssertEqual(
            CalendarSourcePresentation.make(for: .macOSEventKit).titleKey,
            "onboarding_apple_calendar_title"
        )
        XCTAssertEqual(
            CalendarSourcePresentation.make(for: .googleCalendar).titleKey,
            "onboarding_google_calendar_title"
        )
    }

    func testGoogleAccountRowsShowOnlyProblemsInNameOrder() {
        let rows = CalendarAccountRowPresentation.rows(for: [
            ProviderAccountHealth(id: "work@example.com", email: "work@example.com", status: .authRequired),
            ProviderAccountHealth(id: "me@example.com", email: "me@example.com", status: .connected),
            ProviderAccountHealth(id: "school@example.com", email: "school@example.com", status: .failed("Offline"))
        ])

        XCTAssertEqual(rows.map(\.id), ["me@example.com", "school@example.com", "work@example.com"])
        XCTAssertEqual(rows.map(\.notice), [
            nil,
            CalendarNotice(textKey: "preferences_calendars_refresh_failed", tone: .warning),
            CalendarNotice(
                textKey: "preferences_calendars_google_account_reconnect_required",
                tone: .error,
                action: .reconnect
            )
        ])
        XCTAssertEqual(rows.map(\.canReconnect), [false, false, true])
    }

    func testPreferencesTabsExposeCoreProductConceptsInOrder() {
        XCTAssertEqual(
            PreferencesTab.allCases,
            [
                .general,
                .calendars,
                .meetingOpening,
                .menuBar,
                .notifications,
                .advanced
            ]
        )
        XCTAssertEqual(
            PreferencesTab.allCases.map(\.titleKey),
            [
                "preferences_tab_general",
                "preferences_tab_calendars",
                "preferences_tab_meeting_opening",
                "preferences_tab_menu_bar",
                "preferences_tab_notifications",
                "preferences_tab_advanced"
            ]
        )
        XCTAssertEqual(
            PreferencesTab.allCases.map(\.systemImage),
            [
                "gearshape",
                "calendar",
                "arrow.up.right.square",
                "menubar.rectangle",
                "bell",
                "slider.horizontal.3"
            ]
        )
    }

    func testPreferencesDefaultSelectionIsGeneral() {
        XCTAssertEqual(PreferencesTab.defaultSelection, .general)
    }

    func testPreferencesSidebarListsTabsInProductOrder() {
        XCTAssertEqual(
            PreferencesTab.allCases,
            [.general, .calendars, .meetingOpening, .menuBar, .notifications, .advanced]
        )
    }

    func testStatusBarTimeOptionsIncludeHide() {
        XCTAssertEqual(
            PreferencesStatusBarTimeOption.allCases.map(\.format),
            [.show, .show_under_title, .hide]
        )
        XCTAssertEqual(
            PreferencesStatusBarTimeOption.allCases.map(\.titleKey),
            [
                "preferences_appearance_status_bar_time_show_value",
                "preferences_appearance_status_bar_time_show_under_title_value",
                "preferences_appearance_status_bar_time_hide_value"
            ]
        )
    }

    func testConnectedProviderPresentationUsesAppStateCounts() {
        let refreshedAt = Date(timeIntervalSince1970: 1_700_000_000)
        var state = AppState()
        state.activeProvider = .googleCalendar
        state.calendars = [
            makeFakeCalendar(id: "work"),
            makeFakeCalendar(id: "personal")
        ]
        state.selectedCalendarIDs = ["work"]
        state.providerHealth = ProviderHealth.success(attempted: refreshedAt)

        let presentation = PreferencesCalendarPresentation.make(from: state)

        XCTAssertEqual(presentation.connectionState, .connected)
        XCTAssertNil(presentation.notice, "Listed calendars already show it works")
        XCTAssertEqual(presentation.providerTitleKey, "onboarding_google_calendar_title")
        XCTAssertEqual(presentation.selectedCalendarCount, 1)
        XCTAssertEqual(presentation.availableCalendarCount, 2)
        XCTAssertEqual(presentation.nextStepHintKey, "calendars_screen_select_calendar_title")
    }

    func testGoogleAuthRequiredPresentationOffersReconnect() {
        var state = AppState()
        state.activeProvider = .googleCalendar
        state.calendars = [makeFakeCalendar(id: "cached")]
        state.providerHealth = ProviderHealth(
            lastErrorDescription: "Sign in again",
            isStale: true,
            authRequired: true
        )

        let presentation = PreferencesCalendarPresentation.make(from: state)

        XCTAssertEqual(presentation.connectionState, .authRequired)
        XCTAssertEqual(presentation.notice?.action, .reconnect)
        XCTAssertEqual(
            presentation.emptyStateTextKey,
            "onboarding_calendar_selection_reconnect"
        )
    }

    func testAllCalendarsSwitchIsOnOnlyWhenEveryCalendarIsSelected() {
        let section = CalendarListSection(
            source: "fry@planetexpress.com",
            calendars: [makeFakeCalendar(id: "a"), makeFakeCalendar(id: "b")]
        )

        XCTAssertFalse(section.allSelected(in: []))
        XCTAssertFalse(section.allSelected(in: ["a"]))
        XCTAssertTrue(section.allSelected(in: ["a", "b", "other"]))
        XCTAssertFalse(CalendarListSection(source: "empty", calendars: []).allSelected(in: ["a"]))
    }

    func testGoogleWithNoAccountAsksForOneInsteadOfWarning() {
        var state = AppState()
        state.activeProvider = .googleCalendar
        state.providerHealth = ProviderHealth(authRequired: true)

        let presentation = PreferencesCalendarPresentation.make(from: state)

        XCTAssertNil(presentation.notice)
        XCTAssertEqual(presentation.emptyStateTextKey, "preferences_calendars_google_no_account")
        XCTAssertEqual(presentation.nextStepHintKey, "onboarding_hint_add_google_account")
        XCTAssertTrue(presentation.hasNoGoogleAccount)
    }

    func testInitialEventKitFailureIsPresentedAsPermissionRequired() {
        var state = AppState()
        state.activeProvider = .macOSEventKit
        state.calendars = [makeFakeCalendar(id: "cached")]
        state.providerHealth = ProviderHealth(
            lastAttemptedRefresh: Date(timeIntervalSince1970: 1_700_000_000),
            lastErrorDescription: "Access denied",
            isStale: true,
            calendarPermissionRequired: true
        )

        let presentation = PreferencesCalendarPresentation.make(from: state)

        XCTAssertEqual(presentation.connectionState, .permissionRequired)
        XCTAssertEqual(presentation.notice, CalendarNotice(
            textKey: "onboarding_calendar_selection_permission",
            tone: .error,
            action: .openCalendarSettings
        ))
        XCTAssertEqual(presentation.nextStepHintKey, "onboarding_hint_allow_calendar_access")
    }

    func testEventKitPermissionFailureAfterSuccessfulRefreshIsExplicit() {
        var state = AppState()
        state.activeProvider = .macOSEventKit
        state.providerHealth = ProviderHealth(
            lastSuccessfulRefresh: Date(timeIntervalSince1970: 1_700_000_000),
            lastErrorDescription: "Calendar access denied",
            isStale: true,
            calendarPermissionRequired: true
        )

        let presentation = PreferencesCalendarPresentation.make(from: state)
        XCTAssertEqual(presentation.connectionState, .permissionRequired)
        XCTAssertEqual(presentation.notice?.action, .openCalendarSettings)
        XCTAssertEqual(presentation.emptyStateTextKey, "onboarding_calendar_selection_permission")
    }

    func testUnrelatedEventKitFailureDoesNotClaimMissingPermission() {
        var state = AppState()
        state.activeProvider = .macOSEventKit
        state.providerHealth = ProviderHealth(
            lastErrorDescription: "EventKit refresh failed",
            isStale: true
        )

        let presentation = PreferencesCalendarPresentation.make(from: state)
        XCTAssertEqual(presentation.connectionState, .stale)
        XCTAssertNil(presentation.notice?.action)
    }

    func testFailedRefreshWithCachedDataIsPresentedAsStale() {
        let refreshedAt = Date(timeIntervalSince1970: 1_700_000_000)
        var state = AppState()
        state.activeProvider = .googleCalendar
        state.providerHealth = ProviderHealth(
            lastSuccessfulRefresh: refreshedAt,
            lastAttemptedRefresh: refreshedAt.addingTimeInterval(60),
            lastErrorDescription: "Network unavailable",
            isStale: true
        )

        let presentation = PreferencesCalendarPresentation.make(from: state)

        XCTAssertEqual(presentation.connectionState, .stale)
        XCTAssertEqual(
            presentation.notice,
            CalendarNotice(textKey: "preferences_calendars_refresh_failed", tone: .warning)
        )
    }

    func testProviderPickerRequestsOnlyTransactionalProviderChanges() {
        XCTAssertFalse(
            ProviderPickerSelectionPolicy.shouldRequestChange(
                selectedProvider: .macOSEventKit,
                activeProvider: .macOSEventKit,
                providerChangeInProgress: false
            )
        )
        XCTAssertFalse(
            ProviderPickerSelectionPolicy.shouldRequestChange(
                selectedProvider: .googleCalendar,
                activeProvider: .macOSEventKit,
                providerChangeInProgress: true
            )
        )
        XCTAssertTrue(
            ProviderPickerSelectionPolicy.shouldRequestChange(
                selectedProvider: .googleCalendar,
                activeProvider: .macOSEventKit,
                providerChangeInProgress: false
            )
        )
    }

    func testProviderPickerRollsBackToActiveProviderAfterFailedChange() {
        XCTAssertEqual(
            ProviderPickerSelectionPolicy.synchronizedSelection(
                currentSelection: .googleCalendar,
                activeProvider: .macOSEventKit,
                providerChangeInProgress: true
            ),
            .googleCalendar
        )
        XCTAssertEqual(
            ProviderPickerSelectionPolicy.synchronizedSelection(
                currentSelection: .googleCalendar,
                activeProvider: .macOSEventKit,
                providerChangeInProgress: false
            ),
            .macOSEventKit
        )
    }

    func testBrowserPickerAlwaysIncludesStoredSelection() {
        let safari = Browser(
            name: "Safari",
            path: "/Applications/Safari.app"
        )
        let removedCustomBrowser = Browser(
            name: "Work Chrome",
            path: "/Applications/Google Chrome.app"
        )

        let options = BrowserPickerOptions.make(
            configured: [safari],
            selected: removedCustomBrowser
        )

        XCTAssertEqual(options.first, systemDefaultBrowser)
        XCTAssertTrue(options.contains(safari))
        XCTAssertTrue(options.contains(removedCustomBrowser))
    }

    func testBrowserPickerDoesNotDuplicateSystemOrConfiguredBrowser() {
        let safari = Browser(
            name: "Safari",
            path: "/Applications/Safari.app"
        )

        XCTAssertEqual(
            BrowserPickerOptions.make(
                configured: [systemDefaultBrowser, safari, safari],
                selected: safari
            ),
            [systemDefaultBrowser, safari]
        )
    }

    func testBrowserPickerShowsLegacyDefaultBrowserAsTheSystemOption() {
        let legacyDefault = Browser(name: "Default Browser", path: "", arguments: "", deletable: false)
        let safari = Browser(name: "Safari", path: "/Applications/Safari.app")

        XCTAssertEqual(
            BrowserPickerOptions.make(configured: [safari], selected: legacyDefault),
            [systemDefaultBrowser, safari]
        )
        XCTAssertEqual(legacyDefault.pickerValue, systemDefaultBrowser)
        XCTAssertEqual(safari.pickerValue, safari)
    }

    func testCalendarListSortsAccountsAndCalendarsByName() {
        func calendar(_ title: String, _ source: String) -> MBCalendar {
            MBCalendar(title: title, id: "\(source)/\(title)", source: source, email: nil, color: .blue)
        }
        let sections = CalendarListPresentation.sections(for: [
            calendar("Work 10", "work@example.com"),
            calendar("holidays", "personal@example.com"),
            calendar("Work 2", "work@example.com"),
            calendar("Birthdays", "personal@example.com"),
        ])

        XCTAssertEqual(sections.map(\.source), ["personal@example.com", "work@example.com"])
        XCTAssertEqual(sections[0].calendars.map(\.title), ["Birthdays", "holidays"])
        XCTAssertEqual(sections[1].calendars.map(\.title), ["Work 2", "Work 10"])
    }

    func testGoogleCalendarsAreGroupedUnderTheirAccountWithItsStatus() {
        func calendar(_ title: String, _ email: String) -> MBCalendar {
            MBCalendar(title: title, id: "\(email)/\(title)", source: email, email: email, color: .blue)
        }
        let sections = CalendarListPresentation.sections(
            for: [
                calendar("Work", "Work@example.com"),
                calendar("Family", "me@example.com"),
                calendar("Birthdays", "me@example.com")
            ],
            accounts: [
                ProviderAccountHealth(id: "work@example.com", email: "work@example.com", status: .authRequired),
                ProviderAccountHealth(id: "me@example.com", email: "me@example.com", status: .connected),
                ProviderAccountHealth(id: "new@example.com", email: "new@example.com", status: .connected)
            ]
        )

        XCTAssertEqual(sections.map(\.account?.id), ["me@example.com", "new@example.com", "work@example.com"])
        XCTAssertEqual(sections.map { $0.calendars.map(\.title) }, [["Birthdays", "Family"], [], ["Work"]])
        XCTAssertEqual(sections.last?.account?.canReconnect, true)
    }

    func testWithoutAccountsCalendarsAreGroupedBySourceAsBefore() {
        let calendars = [
            MBCalendar(title: "Home", id: "home", source: "iCloud", email: nil, color: .blue)
        ]

        XCTAssertEqual(
            CalendarListPresentation.sections(for: calendars, accounts: []),
            CalendarListPresentation.sections(for: calendars)
        )
    }

    func testOneFailingAccountLeavesItsProblemToItsOwnCard() {
        var state = AppState()
        state.activeProvider = .googleCalendar
        state.calendars = [
            MBCalendar(title: "Work", id: "work", source: "work@example.com", email: "work@example.com", color: .blue),
            MBCalendar(title: "Team", id: "team", source: "work@example.com", email: "work@example.com", color: .blue),
            MBCalendar(title: "Home", id: "home", source: "me@example.com", email: "me@example.com", color: .blue)
        ]
        state.selectedCalendarIDs = ["work", "home"]
        state.providerHealth = ProviderHealth(lastSuccessfulRefresh: Date()).applyingAccounts([
            ProviderAccountHealth(id: "work@example.com", email: "work@example.com", status: .failed("Offline")),
            ProviderAccountHealth(id: "me@example.com", email: "me@example.com", status: .connected)
        ])

        let presentation = PreferencesCalendarPresentation.make(from: state)

        XCTAssertEqual(presentation.connectionState, .accountsNeedAttention)
        XCTAssertNil(presentation.notice, "The failing account shows its own problem")
    }

    func testGoogleRefreshFailureIsShownOnTheAccountsNotTheSource() {
        var state = AppState()
        state.activeProvider = .googleCalendar
        state.calendars = [makeFakeCalendar(id: "cached")]
        state.providerHealth = ProviderHealth(
            lastErrorDescription: "Timed out",
            isStale: true,
            accounts: [
                ProviderAccountHealth(id: "a@example.com", email: "a@example.com", status: .connected),
                ProviderAccountHealth(id: "b@example.com", email: "b@example.com", status: .connected)
            ]
        )

        let presentation = PreferencesCalendarPresentation.make(from: state)

        XCTAssertNil(presentation.notice, "Each account's Refresh carries the warning")
    }

    func testRefreshThatFailedAsAWholeWarnsOnEveryAccount() {
        let accounts = [
            ProviderAccountHealth(id: "a@example.com", email: "a@example.com", status: .connected),
            ProviderAccountHealth(id: "b@example.com", email: "b@example.com", status: .connected)
        ]
        let warning = CalendarNotice(textKey: "preferences_calendars_refresh_failed", tone: .warning)

        let failed = CalendarListPresentation.sections(for: [], accounts: accounts, isStale: true)
        XCTAssertEqual(failed.map(\.account?.notice), [warning, warning])

        // Stale because one account failed: only that account warns.
        var mixed = accounts
        mixed[0].status = .failed("Offline")
        let oneFailed = CalendarListPresentation.sections(for: [], accounts: mixed, isStale: true)
        XCTAssertEqual(oneFailed.map(\.account?.notice), [warning, nil])
    }

    func testAccountThatMustSignInAgainOffersReconnectInsteadOfRefresh() {
        let rows = CalendarAccountRowPresentation.rows(for: [
            ProviderAccountHealth(id: "a@example.com", email: "a@example.com", status: .authRequired),
            ProviderAccountHealth(id: "b@example.com", email: "b@example.com", status: .failed("Offline")),
            ProviderAccountHealth(id: "c@example.com", email: "c@example.com", status: .connected)
        ])

        XCTAssertEqual(rows.map(\.canRefresh), [false, true, true])
        XCTAssertEqual(rows.map(\.canReconnect), [true, false, false])
    }

    func testEveryAccountFailingLeavesProblemsToTheAccounts() {
        var state = AppState()
        state.activeProvider = .googleCalendar
        state.providerHealth = ProviderHealth(
            lastErrorDescription: "Google Calendar is temporarily unreachable",
            isStale: true,
            accounts: [ProviderAccountHealth(id: "me@example.com", email: "me@example.com", status: .failed("Offline"))]
        )

        let presentation = PreferencesCalendarPresentation.make(from: state)

        XCTAssertEqual(presentation.connectionState, .accountsNeedAttention)
        XCTAssertNil(presentation.notice, "The account shows its own problem")
    }

    func testRegexDraftDoesNotMutateOriginalListBeforeSave() {
        let regexes = ["meet\\.google\\.com", "zoom\\.us"]

        let draft = RegexEditDraft.editing(regexes[0])

        XCTAssertEqual(draft.originalValue, regexes[0])
        XCTAssertEqual(draft.value, regexes[0])
        XCTAssertEqual(regexes, ["meet\\.google\\.com", "zoom\\.us"])
    }

    func testSavingRegexDraftReplacesOriginalInPlace() {
        var draft = RegexEditDraft.editing("meet\\.google\\.com")
        draft.value = "teams\\.microsoft\\.com"

        XCTAssertEqual(
            RegexListEditingPolicy.saving(
                draft,
                in: ["meet\\.google\\.com", "zoom\\.us"]
            ),
            .saved(["teams\\.microsoft\\.com", "zoom\\.us"])
        )
    }

    func testSavingRegexDraftPreventsDuplicates() {
        var draft = RegexEditDraft.editing("meet\\.google\\.com")
        draft.value = "zoom\\.us"

        XCTAssertEqual(
            RegexListEditingPolicy.saving(
                draft,
                in: ["meet\\.google\\.com", "zoom\\.us"]
            ),
            .duplicate
        )
    }

    func testSavingNewRegexAppendsWithoutChangingExistingValues() {
        var draft = RegexEditDraft.adding()
        draft.value = "teams\\.microsoft\\.com"

        XCTAssertEqual(
            RegexListEditingPolicy.saving(draft, in: ["zoom\\.us"]),
            .saved(["zoom\\.us", "teams\\.microsoft\\.com"])
        )
    }

    func testMeetingProviderBrowserSelectionPersistsAndClearsOverrides() {
        let chrome = Browser(
            name: "Google Chrome",
            path: "/Applications/Google Chrome.app"
        )
        let providerID = "Google Meet"

        XCTAssertEqual(
            MeetingProviderBrowserSelection.selectedBrowser(
                providerID: providerID,
                providerBrowsers: [:]
            ),
            systemDefaultBrowser
        )

        let configured = MeetingProviderBrowserSelection.updating(
            providerID: providerID,
            browser: chrome,
            providerBrowsers: [:]
        )
        XCTAssertEqual(configured[providerID], chrome)

        let reset = MeetingProviderBrowserSelection.updating(
            providerID: providerID,
            browser: systemDefaultBrowser,
            providerBrowsers: configured
        )
        XCTAssertNil(reset[providerID])
    }

    func testMeetingProviderOpeningSelectionRestoresLegacySentinel() {
        let provider = MeetingProvider.provider(for: .zoom)!

        XCTAssertEqual(
            MeetingProviderOpeningSelectionPolicy.selected(
                provider: provider,
                providerBrowsers: [provider.id: zoomAppBrowser],
                providerOpeningModes: [:]
            ),
            .mode(.zoomApp)
        )
    }

    func testMeetingProviderOpeningSelectionPersistsModeAndBrowserFallback() {
        let provider = MeetingProvider.provider(for: .zoom)!
        let chrome = Browser(
            name: "Google Chrome",
            path: "/Applications/Google Chrome.app"
        )

        let updated = MeetingProviderOpeningSelectionPolicy.updating(
            provider: provider,
            selection: .mode(.zoomWebApp),
            providerBrowsers: [provider.id: chrome],
            providerOpeningModes: [:]
        )

        XCTAssertEqual(updated.providerBrowsers[provider.id], chrome)
        XCTAssertEqual(
            updated.providerOpeningModes[provider.id],
            MeetingOpeningMode.zoomWebApp.rawValue
        )
        XCTAssertEqual(
            MeetingProviderOpeningSelectionPolicy.selected(
                provider: provider,
                providerBrowsers: updated.providerBrowsers,
                providerOpeningModes: updated.providerOpeningModes
            ),
            .mode(.zoomWebApp)
        )
    }

    func testMeetingProviderOpeningSelectionReplacesLegacySentinelWithMode() {
        let provider = MeetingProvider.provider(for: .meet)!

        let updated = MeetingProviderOpeningSelectionPolicy.updating(
            provider: provider,
            selection: .mode(.googleMeetPWA),
            providerBrowsers: [provider.id: meetInOneBrowser],
            providerOpeningModes: [:]
        )

        XCTAssertNil(updated.providerBrowsers[provider.id])
        XCTAssertEqual(
            updated.providerOpeningModes[provider.id],
            MeetingOpeningMode.googleMeetPWA.rawValue
        )
    }

    func testMeetingProviderOpeningSelectionBrowserClearsMode() {
        let provider = MeetingProvider.provider(for: .facebook_workspace)!
        let safari = Browser(
            name: "Safari",
            path: "/Applications/Safari.app"
        )

        let updated = MeetingProviderOpeningSelectionPolicy.updating(
            provider: provider,
            selection: .browser(safari),
            providerBrowsers: [:],
            providerOpeningModes: [
                provider.id: MeetingOpeningMode.workplaceApp.rawValue
            ]
        )

        XCTAssertEqual(updated.providerBrowsers[provider.id], safari)
        XCTAssertNil(updated.providerOpeningModes[provider.id])
    }

    func testMeetingProviderOpeningSelectionDefaultBrowserIsSaved() {
        let provider = MeetingProvider.provider(for: .zoom)!

        let updated = MeetingProviderOpeningSelectionPolicy.updating(
            provider: provider,
            selection: .browser(systemDefaultBrowser),
            providerBrowsers: [provider.id: zoomAppBrowser],
            providerOpeningModes: [
                provider.id: MeetingOpeningMode.zoomWebApp.rawValue
            ]
        )

        XCTAssertEqual(updated.providerBrowsers[provider.id], systemDefaultBrowser)
        XCTAssertNil(updated.providerOpeningModes[provider.id])
        XCTAssertEqual(
            MeetingProviderOpeningSelectionPolicy.selected(
                provider: provider,
                providerBrowsers: updated.providerBrowsers,
                providerOpeningModes: updated.providerOpeningModes,
                installedApps: [.zoomApp]
            ),
            .browser(systemDefaultBrowser)
        )
    }

    func testFixedServicesAreMeetZoomTeamsAndSlack() {
        XCTAssertEqual(
            MeetingProvider.fixedInPreferences.map(\.id),
            [MeetingServices.meet, .zoom, .teams, .slack].map(\.rawValue)
        )
        let addable = MeetingProvider.addableInPreferences.map(\.id)
        XCTAssertTrue(addable.contains(MeetingServices.jitsi.rawValue))
        XCTAssertTrue(addable.contains(MeetingServices.webex.rawValue))
        XCTAssertFalse(addable.contains(MeetingServices.zoom.rawValue))
        XCTAssertFalse(addable.contains(MeetingServices.zoom_native.rawValue))
        XCTAssertFalse(addable.contains(MeetingServices.facetime.rawValue))
    }

    func testAddingRuleStartsOnInstalledAppThenRemovingClearsIt() {
        let jitsi = MeetingProvider.provider(for: .jitsi)!
        let withApp = MeetingProviderOpeningSelectionPolicy.addingRule(
            provider: jitsi, installedApps: [.jitsiApp], providerBrowsers: [:], providerOpeningModes: [:]
        )
        XCTAssertEqual(withApp.providerOpeningModes[jitsi.id], MeetingOpeningMode.jitsiApp.rawValue)

        let withoutApp = MeetingProviderOpeningSelectionPolicy.addingRule(
            provider: jitsi, installedApps: [], providerBrowsers: [:], providerOpeningModes: [:]
        )
        XCTAssertEqual(withoutApp.providerBrowsers[jitsi.id], systemDefaultBrowser)
        XCTAssertTrue(MeetingProviderOpeningSelectionPolicy.hasRule(
            provider: jitsi,
            providerBrowsers: withoutApp.providerBrowsers,
            providerOpeningModes: withoutApp.providerOpeningModes
        ))

        let removed = MeetingProviderOpeningSelectionPolicy.removingRule(
            provider: jitsi,
            providerBrowsers: withApp.providerBrowsers,
            providerOpeningModes: withApp.providerOpeningModes
        )
        XCTAssertFalse(MeetingProviderOpeningSelectionPolicy.hasRule(
            provider: jitsi,
            providerBrowsers: removed.providerBrowsers,
            providerOpeningModes: removed.providerOpeningModes
        ))
    }

    func testMeetingProviderOpeningSelectionDefaultsToInstalledApp() {
        let provider = MeetingProvider.provider(for: .zoom)!

        XCTAssertEqual(
            MeetingProviderOpeningSelectionPolicy.selected(
                provider: provider,
                providerBrowsers: [:],
                providerOpeningModes: [:],
                installedApps: [.zoomApp]
            ),
            .mode(.zoomApp)
        )
        XCTAssertEqual(
            MeetingProviderOpeningSelectionPolicy.selected(
                provider: provider,
                providerBrowsers: [:],
                providerOpeningModes: [:],
                installedApps: []
            ),
            .browser(systemDefaultBrowser)
        )
    }

    func testMeetingProviderOpeningSelectionIgnoresUnknownStoredMode() {
        let provider = MeetingProvider.provider(for: .zoom)!
        let chrome = Browser(
            name: "Google Chrome",
            path: "/Applications/Google Chrome.app"
        )

        XCTAssertEqual(
            MeetingProviderOpeningSelectionPolicy.selected(
                provider: provider,
                providerBrowsers: [provider.id: chrome],
                providerOpeningModes: [provider.id: "removed-mode"]
            ),
            .browser(chrome)
        )
    }
}

@MainActor
final class MissingCalendarPreferencesRecoveryTests: XCTestCase {
    func testMissingSavedCalendarVisibleEvenWhenFreshInventoryIsEmpty() {
        let health = ProviderHealth.failure(
            previous: ProviderHealth(),
            attempted: Date(),
            error: CalendarSyncError.eventFetchFailed(
                EventKitCalendarSelectionError.selectedCalendarsUnavailable
            )
        )
        XCTAssertEqual(
            unavailableSelectedCalendarIDs(
                selectedIDs: ["removed-calendar"],
                calendars: [],
                provider: .macOSEventKit,
                health: health
            ),
            ["removed-calendar"]
        )
    }

    func testPartiallyMissingSelectionOffersOnlyRemovedCalendar() {
        let health = ProviderHealth.failure(
            previous: ProviderHealth(),
            attempted: Date(),
            error: CalendarSyncError.eventFetchFailed(
                EventKitCalendarSelectionError.selectedCalendarsUnavailable
            )
        )
        XCTAssertEqual(
            unavailableSelectedCalendarIDs(
                selectedIDs: ["available", "lost"],
                calendars: [makeFakeCalendar(id: "available")],
                provider: .macOSEventKit,
                health: health
            ),
            ["lost"]
        )
    }

    func testHealthyOrGoogleCalendarsNeverShowMissingSelectionRecovery() {
        let health = ProviderHealth.success(attempted: Date())
        XCTAssertTrue(unavailableSelectedCalendarIDs(
            selectedIDs: ["old"],
            calendars: [],
            provider: .macOSEventKit,
            health: health
        ).isEmpty)
        let stale = ProviderHealth.failure(
            previous: health,
            attempted: Date(),
            error: CalendarSyncError.eventFetchFailed(
                EventKitCalendarSelectionError.selectedCalendarsUnavailable
            )
        )
        XCTAssertTrue(unavailableSelectedCalendarIDs(
            selectedIDs: ["old"],
            calendars: [],
            provider: .googleCalendar,
            health: stale
        ).isEmpty)
    }
}
