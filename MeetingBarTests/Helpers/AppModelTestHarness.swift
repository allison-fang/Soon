//
//  AppModelTestHarness.swift
//  MeetingBarTests
//

import Combine
import Foundation

@testable import MeetingBar

@MainActor
final class AppModelTestHarness {
    let eventsSubject = PassthroughSubject<[MBEvent], Never>()
    let calendarsSubject = PassthroughSubject<([MBCalendar], EventStoreProvider), Never>()
    let providerHealthSubject = PassthroughSubject<ProviderHealth, Never>()
    let refreshActivitySubject = PassthroughSubject<Bool, Never>()
    let selectedCalendarIDsSubject = CurrentValueSubject<[String], Never>([])

    private(set) var refreshCallCount = 0
    private(set) var reconciledEventIDs: [[String]] = []
    private(set) var providerChanges: [(provider: EventStoreProvider, signOut: Bool)] = []
    private(set) var calendarSelections: [(id: String, selected: Bool)] = []
    private(set) var addedAccountCount = 0
    private(set) var reconnectedAccountIDs: [String] = []
    private(set) var removedAccountIDs: [String] = []
    var accountAuthorizationResult: ProviderSelectionResult = .success
    private(set) var openedMeetingIDs: [String] = []
    private(set) var dismissedEventIDs: [String] = []
    private(set) var undismissedEventIDs: [String] = []
    private(set) var clearDismissedEventsCallCount = 0
    private(set) var toggleMeetingTitleVisibilityCallCount = 0
    private(set) var snoozedEvents: [(id: String, action: NotificationEventTimeAction)] = []
    private(set) var eventResponses: [(id: String, response: MBEventResponse, scope: MBEventResponseScope)] = []
    var eventResponseError: EventResponseError?
    private(set) var recurrenceFetches: [RecurrenceSeriesKey] = []
    var fetchedRecurrenceRule: RecurrenceRule?
    private(set) var fetchedRanges: [DateInterval] = []
    var fetchedEvents: [MBEvent] = []
    var fetchError: Error?
    private(set) var completedOnboardingProviders: [EventStoreProvider] = []
    private(set) var openPreferencesCallCount = 0
    private(set) var resumedOAuthURLs: [URL] = []
    private(set) var startedAsyncOperationCount = 0
    private(set) var cancelledAsyncOperationCount = 0
    var providerSelectionResult: ProviderSelectionResult = .success
    var providerCalendarsAfterChange: [MBCalendar] = []
    private var calendarSnapshot: ([MBCalendar], EventStoreProvider) = ([], .macOSEventKit)

    let fixedNow: Date
    let clock: AppClock
    var selectionSettings: EventSelectionSettings?
    var joinNotificationsEnabled = false
    private(set) var deliveredClearCount = 0
    let notificationSettingsSubject = PassthroughSubject<NotificationSettingsChange, Never>()
    private let asyncOperationDelayNanoseconds: UInt64

    private lazy var environment = AppEnvironment(
        eventsPublisher: eventsSubject.eraseToAnyPublisher(),
        calendarsPublisher: calendarsSubject.eraseToAnyPublisher(),
        providerHealthPublisher: providerHealthSubject.eraseToAnyPublisher(),
        refreshActivityPublisher: refreshActivitySubject.eraseToAnyPublisher(),
        selectedCalendarIDsPublisher: selectedCalendarIDsSubject.eraseToAnyPublisher(),
        triggerRefresh: { [weak self] in
            self?.refreshCallCount += 1
        },
        reconcileNotifications: { [weak self] events in
            guard let self else { return }
            guard await self.waitForAsyncOperationDelay() else { return }
            self.reconciledEventIDs.append(events.map(\.id))
        },
        changeProvider: { [weak self] provider, signOut in
            guard let self else { return .failed("Harness unavailable") }
            guard await self.waitForAsyncOperationDelay() else { return .cancelled }
            self.providerChanges.append((provider, signOut))
            if self.providerSelectionResult == .success {
                self.calendarSnapshot = (self.providerCalendarsAfterChange, provider)
            }
            return self.providerSelectionResult
        },
        addCalendarAccount: { [weak self] in
            guard let self else { return .failed("Harness unavailable") }
            guard await self.waitForAsyncOperationDelay() else { return .cancelled }
            self.addedAccountCount += 1
            return self.accountAuthorizationResult
        },
        reconnectCalendarAccount: { [weak self] id in
            guard let self else { return .failed("Harness unavailable") }
            guard await self.waitForAsyncOperationDelay() else { return .cancelled }
            self.reconnectedAccountIDs.append(id)
            return self.accountAuthorizationResult
        },
        removeCalendarAccount: { [weak self] id in
            self?.removedAccountIDs.append(id)
        },
        currentCalendarSnapshot: { [weak self] in
            self?.calendarSnapshot ?? ([], .macOSEventKit)
        },
        toggleCalendarSelection: { [weak self] id, selected in
            self?.calendarSelections.append((id, selected))
        },
        openMeeting: { [weak self] event in
            self?.openedMeetingIDs.append(event.id)
        },
        dismissEvent: { [weak self] event in
            self?.dismissedEventIDs.append(event.id)
        },
        undismissEvent: { [weak self] eventID in
            self?.undismissedEventIDs.append(eventID)
        },
        clearDismissedEvents: { [weak self] in
            self?.clearDismissedEventsCallCount += 1
        },
        toggleMeetingTitleVisibility: { [weak self] in
            self?.toggleMeetingTitleVisibilityCallCount += 1
        },
        snoozeEvent: { [weak self] event, action in
            guard let self else { return }
            guard await self.waitForAsyncOperationDelay() else { return }
            self.snoozedEvents.append((event.id, action))
        },
        completeOnboarding: { [weak self] provider in
            guard let self else { return .failed("Harness unavailable") }
            guard await self.waitForAsyncOperationDelay() else { return .cancelled }
            self.completedOnboardingProviders.append(provider)
            return self.providerSelectionResult
        },
        openPreferences: { [weak self] in
            self?.openPreferencesCallCount += 1
        },
        resumeOAuthFlow: { [weak self] url in
            self?.resumedOAuthURLs.append(url)
        },
        clock: clock,
        eventSelectionSettings: { [weak self] in self?.selectionSettings ?? .current },
        notificationSettingsPublisher: notificationSettingsSubject.eraseToAnyPublisher(),
        applyLanguage: { _ in true },
        joinNotificationsEnabled: { [weak self] in self?.joinNotificationsEnabled ?? false },
        clearDeliveredNotifications: { [weak self] in self?.deliveredClearCount += 1 },
        respondToEvent: { [weak self] event, response, scope in
            guard let self else { return }
            guard await self.waitForAsyncOperationDelay() else { throw CancellationError() }
            self.eventResponses.append((event.id, response, scope))
            if let error = self.eventResponseError { throw error }
        },
        fetchRecurrenceRule: { [weak self] event in
            guard let self, let series = event.recurrenceSeries else { return nil }
            self.recurrenceFetches.append(series)
            return self.fetchedRecurrenceRule
        },
        fetchEvents: { [weak self] range in
            guard let self else { return [] }
            self.fetchedRanges.append(range)
            guard await self.waitForAsyncOperationDelay() else { throw CancellationError() }
            if let error = self.fetchError { throw error }
            return self.fetchedEvents
        }
    )

    lazy var model = AppModel(environment: environment)

    init(
        now: Date = Date(timeIntervalSince1970: 1_700_000_000),
        asyncOperationDelayNanoseconds: UInt64 = 0,
        clock: AppClock? = nil
    ) {
        fixedNow = now
        self.clock = clock ?? .fixed(now)
        self.asyncOperationDelayNanoseconds = asyncOperationDelayNanoseconds
    }

    func publishCalendars(_ calendars: [MBCalendar],
                          provider: EventStoreProvider = .macOSEventKit) {
        calendarsSubject.send((calendars, provider))
    }

    func publishEvents(_ events: [MBEvent]) {
        eventsSubject.send(events)
    }

    func publishProviderHealth(_ health: ProviderHealth) {
        providerHealthSubject.send(health)
    }

    func publishRefreshActivity(_ isRefreshing: Bool) {
        refreshActivitySubject.send(isRefreshing)
    }

    func publishSelectedCalendarIDs(_ ids: [String]) {
        selectedCalendarIDsSubject.send(ids)
    }

    func flushAsyncActions() async {
        await Task.yield()
        await Task.yield()
    }

    private func waitForAsyncOperationDelay() async -> Bool {
        startedAsyncOperationCount += 1
        guard asyncOperationDelayNanoseconds > 0 else { return true }
        do {
            try await Task.sleep(nanoseconds: asyncOperationDelayNanoseconds)
            return true
        } catch {
            cancelledAsyncOperationCount += 1
            return false
        }
    }
}
