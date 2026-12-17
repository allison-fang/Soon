//
//  AppModelTests.swift
//  MeetingBarTests
//

import XCTest

@testable import MeetingBar

@MainActor
final class AppModelTests: BaseTestCase {
    func testLaunchTriggersRefresh() async {
        let harness = AppModelTestHarness()

        harness.model.send(.launched)
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.refreshCallCount, 1)
    }

    func testSystemClockChangeRefreshesTimeDerivedStateAndNotifications() async {
        let harness = AppModelTestHarness()
        let event = makeFakeEvent(
            id: "clock-change",
            start: harness.fixedNow,
            end: harness.fixedNow.addingTimeInterval(1800)
        )
        harness.model.send(.eventsLoaded([event]))
        await harness.flushAsyncActions()

        harness.model.send(.systemClockChanged)
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.model.state.timeContextRevision, 1)
        XCTAssertEqual(harness.refreshCallCount, 1)
        XCTAssertEqual(harness.reconciledEventIDs, [
            [event.id],
            [event.id]
        ])
    }

    func testTimezoneChangeRefreshesTimeDerivedStateAndNotifications() async {
        let harness = AppModelTestHarness()
        let event = makeFakeEvent(
            id: "timezone-change",
            start: harness.fixedNow,
            end: harness.fixedNow.addingTimeInterval(1800)
        )
        harness.model.send(.eventsLoaded([event]))
        await harness.flushAsyncActions()

        harness.model.send(.timezoneChanged)
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.model.state.timeContextRevision, 1)
        XCTAssertEqual(harness.refreshCallCount, 1)
        XCTAssertEqual(harness.reconciledEventIDs.last, [event.id])
    }

    func testLifecycleObserverForwardsSystemClockChanges() async {
        let observer = LifecycleObserver()
        let callback = expectation(description: "system clock callback")
        observer.onSystemClockChanged = {
            callback.fulfill()
        }
        observer.start()
        defer { observer.stop() }

        NotificationCenter.default.post(name: .NSSystemClockDidChange, object: nil)

        await fulfillment(of: [callback], timeout: 1)
    }

    func testReconnectReconnectsOnlyTheAccountThatLostAccess() async {
        let harness = AppModelTestHarness()
        harness.model.send(.calendarsLoaded([], provider: .googleCalendar))
        harness.model.send(.providerHealthChanged(ProviderHealth(accounts: [
            ProviderAccountHealth(id: "me@example.com", email: "me@example.com", status: .connected),
            ProviderAccountHealth(id: "work@example.com", email: "work@example.com", status: .authRequired)
        ])))

        harness.model.send(.reconnectProvider)
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.reconnectedAccountIDs, ["work@example.com"])
        XCTAssertTrue(harness.providerChanges.isEmpty, "Other accounts must not be signed out")
    }

    func testReconnectWithNoGoogleAccountAddsOne() async {
        let harness = AppModelTestHarness()
        harness.model.send(.calendarsLoaded([], provider: .googleCalendar))

        harness.model.send(.reconnectProvider)
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.addedAccountCount, 1)
        XCTAssertTrue(harness.reconnectedAccountIDs.isEmpty)
    }

    func testAddingAnAccountShowsProgressThenAnyError() async {
        let harness = AppModelTestHarness()
        harness.accountAuthorizationResult = .failed("Google is unreachable")

        harness.model.send(.addCalendarAccount)
        XCTAssertTrue(harness.model.state.accountAuthorizationInProgress)
        await harness.flushAsyncActions()

        XCTAssertFalse(harness.model.state.accountAuthorizationInProgress)
        XCTAssertEqual(harness.model.state.accountActionError, "Google is unreachable")

        harness.accountAuthorizationResult = .success
        harness.model.send(.addCalendarAccount)
        XCTAssertNil(harness.model.state.accountActionError)
        await harness.flushAsyncActions()
        XCTAssertEqual(harness.addedAccountCount, 2)
    }

    func testNewerSignInSupersedesAnAbandonedOne() async {
        let harness = AppModelTestHarness(asyncOperationDelayNanoseconds: 50_000_000)

        harness.model.send(.addCalendarAccount)
        harness.model.send(.reconnectCalendarAccount("work@example.com"))
        try? await Task.sleep(nanoseconds: 150_000_000)
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.addedAccountCount, 0)
        XCTAssertEqual(harness.reconnectedAccountIDs, ["work@example.com"])
        XCTAssertFalse(harness.model.state.accountAuthorizationInProgress)
    }

    func testRemovingAnAccountDelegatesToTheEnvironment() async {
        let harness = AppModelTestHarness()

        harness.model.send(.removeCalendarAccount("work@example.com"))
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.removedAccountIDs, ["work@example.com"])
    }

    func testProviderChangeClearsStateAndDelegatesToEnvironment() async {
        let harness = AppModelTestHarness()
        let calendar = makeFakeCalendar(id: "cal")
        let event = makeFakeEvent(
            id: "event",
            start: harness.fixedNow,
            end: harness.fixedNow.addingTimeInterval(1800)
        )
        harness.model.send(.calendarsLoaded([calendar], provider: .macOSEventKit))
        harness.model.send(.eventsLoaded([event]))

        harness.model.send(.changeProvider(.googleCalendar, signOut: true))
        XCTAssertTrue(harness.model.state.providerChangeInProgress)
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.model.state.activeProvider, .googleCalendar)
        XCTAssertFalse(harness.model.state.providerChangeInProgress)
        XCTAssertTrue(harness.model.state.calendars.isEmpty)
        XCTAssertTrue(harness.model.state.events.isEmpty)
        XCTAssertEqual(harness.providerChanges.map(\.provider), [.googleCalendar])
        XCTAssertEqual(harness.providerChanges.map(\.signOut), [true])
    }

    func testSuccessfulProviderChangeUsesAlreadyFetchedCalendars() async {
        let harness = AppModelTestHarness()
        let googleCalendar = makeFakeCalendar(id: "google-calendar")
        harness.providerCalendarsAfterChange = [googleCalendar]

        let result = await harness.model.changeProvider(to: .googleCalendar)

        XCTAssertEqual(result, .success)
        XCTAssertEqual(harness.model.state.activeProvider, .googleCalendar)
        XCTAssertEqual(harness.model.state.calendars, [googleCalendar])
        XCTAssertFalse(harness.model.state.providerChangeInProgress)
    }

    func testFailedProviderChangePreservesCurrentState() async {
        let harness = AppModelTestHarness()
        harness.providerSelectionResult = .cancelled
        let calendar = makeFakeCalendar(id: "cal")
        let event = makeFakeEvent(
            id: "event",
            start: harness.fixedNow,
            end: harness.fixedNow.addingTimeInterval(1800)
        )
        harness.model.send(.calendarsLoaded([calendar], provider: .macOSEventKit))
        harness.model.send(.eventsLoaded([event]))

        harness.model.send(.changeProvider(.googleCalendar, signOut: false))
        XCTAssertTrue(harness.model.state.providerChangeInProgress)
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.model.state.activeProvider, .macOSEventKit)
        XCTAssertFalse(harness.model.state.providerChangeInProgress)
        XCTAssertEqual(harness.model.state.calendars, [calendar])
        XCTAssertEqual(harness.model.state.events, [event])
    }

    func testCancelledOnboardingPreservesCurrentState() async {
        let harness = AppModelTestHarness()
        harness.providerSelectionResult = .cancelled
        let calendar = makeFakeCalendar(id: "cal")
        harness.model.send(.calendarsLoaded([calendar], provider: .macOSEventKit))
        harness.publishSelectedCalendarIDs([calendar.id])

        let result = await harness.model.completeOnboarding(with: .googleCalendar)

        XCTAssertEqual(result, .failed("The selected calendar provider is not active"))
        XCTAssertEqual(harness.model.state.activeProvider, .macOSEventKit)
        XCTAssertEqual(harness.model.state.calendars, [calendar])
        XCTAssertTrue(harness.completedOnboardingProviders.isEmpty)
    }

    func testOnboardingCompletionRequiresSelectedCalendar() async {
        let harness = AppModelTestHarness()
        harness.model.send(.calendarsLoaded([], provider: .googleCalendar))

        let result = await harness.model.completeOnboarding(with: .googleCalendar)

        XCTAssertEqual(result, .failed("Select at least one calendar"))
        XCTAssertTrue(harness.completedOnboardingProviders.isEmpty)
    }

    func testOnboardingCompletionSucceedsAfterProviderAndCalendarSelection() async {
        let harness = AppModelTestHarness()
        harness.model.send(.calendarsLoaded([], provider: .googleCalendar))
        harness.publishSelectedCalendarIDs(["google-calendar"])
        await harness.flushAsyncActions()

        let result = await harness.model.completeOnboarding(with: .googleCalendar)

        XCTAssertEqual(result, .success)
        XCTAssertEqual(harness.completedOnboardingProviders, [.googleCalendar])
    }

    func testCancelledOnboardingProviderSelectionDoesNotComplete() async {
        let harness = AppModelTestHarness()
        harness.providerSelectionResult = .cancelled

        let result = await harness.model.changeProvider(to: .googleCalendar)

        XCTAssertEqual(result, .cancelled)
        XCTAssertEqual(harness.model.state.activeProvider, .macOSEventKit)
        XCTAssertTrue(harness.completedOnboardingProviders.isEmpty)
    }

    func testCalendarSelectionDelegatesToEnvironment() {
        let harness = AppModelTestHarness()

        harness.model.send(.selectCalendar(id: "cal", selected: true))
        harness.model.toggleCalendarSelection(id: "cal", selected: false)

        XCTAssertEqual(harness.calendarSelections.map(\.id), ["cal", "cal"])
        XCTAssertEqual(harness.calendarSelections.map(\.selected), [true, false])
    }

    func testSelectedCalendarChangesUpdateState() async {
        let harness = AppModelTestHarness()
        _ = harness.model

        harness.publishSelectedCalendarIDs(["calendar-a", "calendar-b"])
        await harness.flushAsyncActions()

        XCTAssertEqual(
            harness.model.state.selectedCalendarIDs,
            ["calendar-a", "calendar-b"]
        )
    }

    func testEventsLoadedUpdatesStateAndReconcilesNotifications() async {
        let harness = AppModelTestHarness()
        let event = makeFakeEvent(
            id: "event",
            start: harness.fixedNow,
            end: harness.fixedNow.addingTimeInterval(1800)
        )

        harness.model.send(.eventsLoaded([event]))
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.model.state.events.map(\.id), ["event"])
        XCTAssertEqual(harness.reconciledEventIDs, [["event"]])
    }

    func testProviderHealthUpdatesState() async {
        let harness = AppModelTestHarness()
        _ = harness.model
        let health = ProviderHealth(
            lastSuccessfulRefresh: harness.fixedNow,
            lastAttemptedRefresh: harness.fixedNow,
            lastErrorDescription: "Refresh failed",
            isStale: true,
            authRequired: true
        )

        harness.publishProviderHealth(health)
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.model.state.providerHealth, health)
    }

    func testRefreshIndicatorStaysUpForTheMinimumDuration() async throws {
        let harness = AppModelTestHarness()
        _ = harness.model

        harness.publishRefreshActivity(true)
        await harness.flushAsyncActions()
        XCTAssertTrue(harness.model.state.isRefreshing)

        harness.publishRefreshActivity(false)
        await harness.flushAsyncActions()
        XCTAssertTrue(harness.model.state.isRefreshing)

        try await Task.sleep(nanoseconds: UInt64((AppModel.minimumRefreshIndicatorDuration + 0.3) * 1e9))
        XCTAssertFalse(harness.model.state.isRefreshing)
    }

    func testRefreshStartingDuringTheHoldKeepsTheIndicatorUp() async throws {
        let harness = AppModelTestHarness()
        _ = harness.model

        harness.publishRefreshActivity(true)
        harness.publishRefreshActivity(false)
        harness.publishRefreshActivity(true)
        await harness.flushAsyncActions()

        try await Task.sleep(nanoseconds: UInt64((AppModel.minimumRefreshIndicatorDuration + 0.3) * 1e9))
        XCTAssertTrue(harness.model.state.isRefreshing)
    }

    func testNearestEventUsesInjectedClock() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let harness = AppModelTestHarness(now: now)
        let endedEvent = makeFakeEvent(
            id: "ended",
            start: now.addingTimeInterval(-3600),
            end: now.addingTimeInterval(-1800)
        )
        let nextEvent = makeFakeEvent(
            id: "next",
            start: now.addingTimeInterval(60),
            end: now.addingTimeInterval(1800)
        )

        harness.model.send(.eventsLoaded([endedEvent, nextEvent]))

        XCTAssertEqual(harness.model.nextEvent()?.id, "next")
    }

    func testJoinDismissAndSnoozeActionsUseEventsFromState() async {
        let harness = AppModelTestHarness()
        let event = makeFakeEvent(
            id: "event",
            start: harness.fixedNow,
            end: harness.fixedNow.addingTimeInterval(1800)
        )
        harness.model.send(.eventsLoaded([event]))

        harness.model.send(.joinMeeting(eventID: "event"))
        harness.model.send(.dismissMeeting(eventID: "event"))
        harness.model.send(.undismissMeeting(eventID: "event"))
        harness.model.send(.clearDismissedMeetings)
        harness.model.send(.snoozeMeeting(eventID: "event", action: .tenMinuteLater))
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.openedMeetingIDs, ["event"])
        XCTAssertEqual(harness.dismissedEventIDs, ["event"])
        XCTAssertEqual(harness.undismissedEventIDs, ["event"])
        XCTAssertEqual(harness.clearDismissedEventsCallCount, 1)
        XCTAssertEqual(harness.snoozedEvents.map(\.id), ["event"])
        XCTAssertEqual(harness.snoozedEvents.map(\.action.rawValue), [
            NotificationEventTimeAction.tenMinuteLater.rawValue
        ])
    }

    func testNotificationResponsesRouteThroughMeetingActions() async {
        let harness = AppModelTestHarness()
        let event = makeFakeEvent(
            id: "notification-event",
            start: harness.fixedNow,
            end: harness.fixedNow.addingTimeInterval(1800)
        )
        harness.model.send(.eventsLoaded([event]))

        harness.model.send(.notificationResponse(.join(eventID: event.id)))
        harness.model.send(.notificationResponse(.dismiss(eventID: event.id)))
        harness.model.send(.notificationResponse(
            .snooze(eventID: event.id, action: .fifteenMinuteLater)
        ))
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.openedMeetingIDs, [event.id])
        XCTAssertEqual(harness.dismissedEventIDs, [event.id])
        XCTAssertEqual(harness.snoozedEvents.map(\.id), [event.id])
        XCTAssertEqual(harness.snoozedEvents.map(\.action), [.fifteenMinuteLater])
    }

    func testNearestJoinAndDismissUseInjectedClock() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let harness = AppModelTestHarness(now: now)
        let event = makeFakeEvent(
            id: "next",
            start: now.addingTimeInterval(60),
            end: now.addingTimeInterval(1800)
        )
        harness.model.send(.eventsLoaded([event]))

        harness.model.send(.joinNearestMeeting)
        harness.model.send(.dismissNearestMeeting)

        XCTAssertEqual(harness.openedMeetingIDs, ["next"])
        XCTAssertEqual(harness.dismissedEventIDs, ["next"])
    }

    func testJoinNearestPrefersOngoingMeetingWhenNextIsMoreThanTenMinutesAway() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let harness = AppModelTestHarness(now: now)
        let ongoing = makeFakeEvent(
            id: "ongoing",
            start: now.addingTimeInterval(-300),
            end: now.addingTimeInterval(900),
            withLink: true
        )
        let future = makeFakeEvent(
            id: "future",
            start: now.addingTimeInterval(700),
            end: now.addingTimeInterval(1800),
            withLink: true
        )
        harness.model.send(.eventsLoaded([future, ongoing]))

        harness.model.send(.joinNearestMeeting)

        XCTAssertEqual(harness.openedMeetingIDs, ["ongoing"])
    }

    func testJoinNearestHandsOffToNextMeetingWithinTenMinutes() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        let harness = AppModelTestHarness(now: now)
        let ongoing = makeFakeEvent(
            id: "ongoing",
            start: now.addingTimeInterval(-300),
            end: now.addingTimeInterval(900),
            withLink: true
        )
        let future = makeFakeEvent(
            id: "future",
            start: now.addingTimeInterval(300),
            end: now.addingTimeInterval(1800),
            withLink: true
        )
        // Join must match the same upcoming meeting that the status bar
        // selects during the 10-minute running-to-next handoff.
        harness.model.send(.eventsLoaded([future, ongoing]))
        harness.model.send(.joinNearestMeeting)

        XCTAssertEqual(harness.openedMeetingIDs, ["future"])
    }

    func testToggleMeetingTitleVisibilityDelegatesToEnvironment() {
        let harness = AppModelTestHarness()

        harness.model.send(.toggleMeetingTitleVisibility)

        XCTAssertEqual(harness.toggleMeetingTitleVisibilityCallCount, 1)
    }

    func testOnboardingCompletionDelegatesProviderSelection() async {
        let harness = AppModelTestHarness()
        harness.model.send(.calendarsLoaded([], provider: .googleCalendar))
        harness.publishSelectedCalendarIDs(["google-calendar"])
        await harness.flushAsyncActions()

        harness.model.send(.onboardingCompleted(.googleCalendar))
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.model.state.activeProvider, .googleCalendar)
        XCTAssertEqual(harness.completedOnboardingProviders, [.googleCalendar])
    }

    func testOpenRouteDelegatesToAppBoundaries() {
        let harness = AppModelTestHarness()
        let oauthURL = URL(string: "com.googleusercontent.apps.123:/oauthredirect?code=abc")!

        harness.model.send(.openRoute(.preferences))
        harness.model.send(.openRoute(.oauthCallback(oauthURL)))
        harness.model.send(.openRoute(.unknown(URL(string: "soon://unknown")!)))

        XCTAssertEqual(harness.openPreferencesCallCount, 1)
        XCTAssertEqual(harness.resumedOAuthURLs, [oauthURL])
    }

    func testWillTerminateCancelsOwnedAsyncOperations() async {
        let harness = AppModelTestHarness(asyncOperationDelayNanoseconds: 1_000_000_000)
        let event = makeFakeEvent(
            id: "event",
            start: harness.fixedNow,
            end: harness.fixedNow.addingTimeInterval(1800)
        )
        harness.model.send(.calendarsLoaded([], provider: .googleCalendar))
        harness.publishSelectedCalendarIDs(["google-calendar"])
        await harness.flushAsyncActions()

        harness.model.send(.changeProvider(.googleCalendar, signOut: true))
        harness.model.send(.eventsLoaded([event]))
        harness.model.send(.snoozeMeeting(eventID: event.id, action: .tenMinuteLater))
        harness.model.send(.onboardingCompleted(.googleCalendar))
        let startDeadline = Date().addingTimeInterval(1)
        while harness.startedAsyncOperationCount < 5, Date() < startDeadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTAssertEqual(harness.startedAsyncOperationCount, 5)

        harness.model.send(.willTerminate)
        let cancellationDeadline = Date().addingTimeInterval(1)
        while harness.cancelledAsyncOperationCount < 5, Date() < cancellationDeadline {
            try? await Task.sleep(nanoseconds: 10_000_000)
        }

        XCTAssertEqual(harness.cancelledAsyncOperationCount, 5)
        XCTAssertTrue(harness.providerChanges.isEmpty)
        XCTAssertTrue(harness.reconciledEventIDs.isEmpty)
        XCTAssertTrue(harness.snoozedEvents.isEmpty)
        XCTAssertTrue(harness.completedOnboardingProviders.isEmpty)
    }

    // MARK: Repeat rules

    private func occurrence(_ id: String, series: String = "series") -> MBEvent {
        var event = makeFakeEvent(id: id, start: Date(), end: Date().addingTimeInterval(1800), calendarID: "cal")
        event.recurrenceSeries = RecurrenceSeriesKey(calendarID: "cal", seriesID: series)
        return event
    }

    func testSeriesRuleIsFetchedOnceForAllItsOccurrences() async {
        let harness = AppModelTestHarness()
        let weekly = RecurrenceRule(frequency: .weekly)
        harness.fetchedRecurrenceRule = weekly
        harness.model.send(.eventsLoaded([occurrence("a"), occurrence("b")]))

        harness.model.send(.loadRecurrenceRule(eventID: "a"))
        harness.model.send(.loadRecurrenceRule(eventID: "b"))
        await harness.flushAsyncActions()
        harness.model.send(.loadRecurrenceRule(eventID: "b"))
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.recurrenceFetches, [RecurrenceSeriesKey(calendarID: "cal", seriesID: "series")])
        XCTAssertEqual(
            harness.model.state.recurrenceRules[RecurrenceSeriesKey(calendarID: "cal", seriesID: "series")],
            .some(weekly)
        )
    }

    func testEventsWithTheirOwnRuleOrNoSeriesFetchNothing() async {
        let harness = AppModelTestHarness()
        var eventKit = makeFakeEvent(id: "ek", start: Date(), end: Date().addingTimeInterval(1800))
        eventKit.recurrenceRule = RecurrenceRule(frequency: .daily)
        let single = makeFakeEvent(id: "single", start: Date(), end: Date().addingTimeInterval(1800))
        harness.model.send(.eventsLoaded([eventKit, single]))

        harness.model.send(.loadRecurrenceRule(eventID: "ek"))
        harness.model.send(.loadRecurrenceRule(eventID: "single"))
        await harness.flushAsyncActions()

        XCTAssertTrue(harness.recurrenceFetches.isEmpty)
    }

    // MARK: Invitation answers

    private func invitation(_ harness: AppModelTestHarness, status: MBEventAttendeeStatus = .pending) -> MBEvent {
        var event = makeFakeEvent(
            id: "invite",
            start: harness.fixedNow.addingTimeInterval(3600),
            end: harness.fixedNow.addingTimeInterval(5400),
            participationStatus: status,
            attendees: [MBEventAttendee(email: "me@example.com", status: status, isCurrentUser: true)]
        )
        event.canRespond = true
        return event
    }

    func testAnswerShowsAtOnceAndIsSent() async {
        let harness = AppModelTestHarness()
        harness.model.send(.eventsLoaded([invitation(harness)]))

        harness.model.send(.respondToEvent(eventID: "invite", response: .accepted))

        XCTAssertEqual(harness.model.state.events.first?.participationStatus, .accepted)
        XCTAssertEqual(harness.model.state.events.first?.attendees.first?.status, .accepted)
        XCTAssertEqual(harness.model.state.respondingEventIDs, ["invite"])
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.eventResponses.map(\.id), ["invite"])
        XCTAssertEqual(harness.eventResponses.map(\.response), [.accepted])
        XCTAssertTrue(harness.model.state.respondingEventIDs.isEmpty)
        XCTAssertTrue(harness.model.state.eventResponseErrors.isEmpty)
        XCTAssertEqual(harness.model.state.events.first?.participationStatus, .accepted)
    }

    func testRefusedAnswerIsTakenBackWithItsReason() async {
        let harness = AppModelTestHarness()
        harness.eventResponseError = .needsReconnect
        harness.model.send(.eventsLoaded([invitation(harness, status: .tentative)]))

        harness.model.send(.respondToEvent(eventID: "invite", response: .declined))
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.model.state.events.first?.participationStatus, .tentative)
        XCTAssertEqual(harness.model.state.eventResponseErrors["invite"], .needsReconnect)
    }

    func testAReconnectClearsAnswerErrors() async {
        let harness = AppModelTestHarness()
        harness.eventResponseError = .needsReconnect
        harness.model.send(.eventsLoaded([invitation(harness)]))
        harness.model.send(.respondToEvent(eventID: "invite", response: .accepted))
        await harness.flushAsyncActions()

        harness.model.send(.reconnectCalendarAccount("me@example.com"))
        await harness.flushAsyncActions()

        XCTAssertTrue(harness.model.state.eventResponseErrors.isEmpty)
    }

    func testNoSecondAnswerWhileOneIsSent() async {
        let harness = AppModelTestHarness(asyncOperationDelayNanoseconds: 50_000_000)
        harness.model.send(.eventsLoaded([invitation(harness)]))

        harness.model.send(.respondToEvent(eventID: "invite", response: .accepted))
        harness.model.send(.respondToEvent(eventID: "invite", response: .declined))
        try? await Task.sleep(nanoseconds: 150_000_000)
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.eventResponses.map(\.response), [.accepted])
        XCTAssertEqual(harness.model.state.events.first?.participationStatus, .accepted)
    }

    private func weeklyOccurrences(_ harness: AppModelTestHarness) -> [MBEvent] {
        (0 ..< 3).map { week in
            var event = makeFakeEvent(
                id: "weekly_\(week)",
                start: harness.fixedNow.addingTimeInterval(3600 + Double(week) * 604_800),
                end: harness.fixedNow.addingTimeInterval(5400 + Double(week) * 604_800),
                participationStatus: .pending,
                attendees: [MBEventAttendee(email: "me@example.com", status: .pending, isCurrentUser: true)],
                calendarID: "me@example.com"
            )
            event.recurrenceSeries = RecurrenceSeriesKey(calendarID: "me@example.com", seriesID: "weekly")
            event.canRespond = true
            return event
        }
    }

    func testAnswerForAllEventsShowsOnEveryLoadedOccurrence() async {
        let harness = AppModelTestHarness()
        var otherCalendar = weeklyOccurrences(harness)[0]
        otherCalendar = makeFakeEvent(
            id: "weekly_0:team@example.com",
            start: otherCalendar.startDate,
            end: otherCalendar.endDate,
            participationStatus: .pending,
            calendarID: "team@example.com"
        )
        otherCalendar.recurrenceSeries = RecurrenceSeriesKey(calendarID: "team@example.com", seriesID: "weekly")
        harness.model.send(.eventsLoaded(weeklyOccurrences(harness) + [otherCalendar]))

        harness.model.send(.respondToEvent(eventID: "weekly_1", response: .accepted, scope: .allEvents))

        let status = { (id: String) in harness.model.state.events.first { $0.id == id }?.participationStatus }
        XCTAssertEqual(["weekly_0", "weekly_1", "weekly_2"].map(status), [.accepted, .accepted, .accepted])
        XCTAssertEqual(status("weekly_0:team@example.com"), .pending)
        XCTAssertEqual(harness.model.state.respondingEventIDs, ["weekly_0", "weekly_1", "weekly_2"])
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.eventResponses.map(\.id), ["weekly_1"])
        XCTAssertEqual(harness.eventResponses.map(\.scope), [.allEvents])
        XCTAssertTrue(harness.model.state.respondingEventIDs.isEmpty)
    }

    func testAnswerForThisEventLeavesTheOtherOccurrences() async {
        let harness = AppModelTestHarness()
        harness.model.send(.eventsLoaded(weeklyOccurrences(harness)))

        harness.model.send(.respondToEvent(eventID: "weekly_1", response: .declined))
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.model.state.events.map(\.participationStatus), [.pending, .declined, .pending])
        XCTAssertEqual(harness.eventResponses.map(\.scope), [.thisEvent])
    }

    func testRefusedAnswerForAllEventsIsTakenBackEverywhere() async {
        let harness = AppModelTestHarness()
        harness.eventResponseError = .failed
        harness.model.send(.eventsLoaded(weeklyOccurrences(harness)))

        harness.model.send(.respondToEvent(eventID: "weekly_0", response: .tentative, scope: .allEvents))
        await harness.flushAsyncActions()

        XCTAssertEqual(harness.model.state.events.map(\.participationStatus), [.pending, .pending, .pending])
        XCTAssertEqual(harness.model.state.eventResponseErrors["weekly_0"], .failed)
    }

    func testEventsThatCannotBeAnsweredOrAlreadyHaveTheAnswerSendNothing() async {
        let harness = AppModelTestHarness()
        var readOnly = invitation(harness)
        readOnly.canRespond = false
        readOnly.id = "read-only"
        harness.model.send(.eventsLoaded([readOnly, invitation(harness, status: .accepted)]))

        harness.model.send(.respondToEvent(eventID: "read-only", response: .accepted))
        harness.model.send(.respondToEvent(eventID: "invite", response: .accepted))
        await harness.flushAsyncActions()

        XCTAssertTrue(harness.eventResponses.isEmpty)
    }
}

final class GoogleCalendarURLTests: XCTestCase {
    private var state: AppState {
        var state = AppState()
        state.providerHealth.accounts = ["a@example.com", "b@example.com"].map {
            ProviderAccountHealth(id: $0, email: $0, status: .connected)
        }
        state.calendars = [
            makeFakeCalendar(id: "a", email: "a@example.com"),
            makeFakeCalendar(id: "b", email: "b@example.com")
        ]
        return state
    }

    func testOpensAsTheFirstAccountWithASelectedCalendar() {
        var state = state
        state.selectedCalendarIDs = ["b"]
        XCTAssertEqual(state.googleCalendarURL.absoluteString, "https://calendar.google.com/?authuser=b@example.com")

        state.selectedCalendarIDs = ["b", "a"]
        XCTAssertEqual(state.googleCalendarURL.absoluteString, "https://calendar.google.com/?authuser=a@example.com")
    }

    func testNamesNoAccountWhenNoneIsConnected() {
        XCTAssertEqual(AppState().googleCalendarURL, Links.googleCalendar)
    }
}
