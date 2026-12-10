//
//  CalendarSync.swift
//  MeetingBar
//
//  Created by Andrii Leitsius on 12.05.2025.
//  Copyright © 2025 Andrii Leitsius. All rights reserved.
//
import Cocoa
import Combine
import Defaults
import Foundation
import UserNotifications

public enum CalendarSyncError: LocalizedError {
    case eventStoreNotAvailable
    case calendarAccessFailed(Error)
    case eventFetchFailed(Error)
    case refreshTimedOut(TimeInterval)

    public var errorDescription: String? {
        switch self {
        case .eventStoreNotAvailable:
            return "Event store is not available"
        case let .calendarAccessFailed(error), let .eventFetchFailed(error):
            return error.localizedDescription
        case let .refreshTimedOut(seconds):
            return "Calendar refresh did not finish within \(Int(seconds)) seconds"
        }
    }
}

public enum ProviderSelectionResult: Equatable, Sendable {
    case success
    case cancelled
    case authRequired(String)
    case failed(String)
}

@MainActor
public class CalendarSync: ObservableObject {
    @Published public private(set) var calendars: [MBCalendar] = []
    @Published public private(set) var events: [MBEvent] = []
    @Published public private(set) var providerHealth = ProviderHealth()
    @Published public private(set) var isRefreshing = false

    var repository: CalendarRepository
    private let refreshInterval: TimeInterval
    private var cancellables = Set<AnyCancellable>()
    /// Held separately from `cancellables` so we can cancel the previous
    /// repository-store subscription when switching providers, instead of
    /// stacking up additional sinks on every switch.
    private var storeChangeCancellable: AnyCancellable?
    private var storeChangeRefreshTask: Task<Void, Never>?
    private var refreshCycleTask: Task<Void, Never>?
    private var providerGeneration = 0
    private var providerSwitchGeneration = 0
    /// A queued fetch can start before the previous result reaches the sink.
    private var refreshesInFlight = 0 {
        didSet { isRefreshing = refreshesInFlight > 0 }
    }
    /// Accounts added since their calendars were last listed. Each starts
    /// with every calendar on.
    private var newAccountIDs = Set<String>()
    let refreshSubject = PassthroughSubject<Void, Never>()

    /// Upper bound on a single refresh cycle.
    ///
    /// `flatMap(maxPublishers: .max(1))` below serializes fetches, which means
    /// a cycle that never finishes stops *every* later trigger — the periodic
    /// timer, settings changes and the Refresh button alike — for as long as
    /// the app runs. Bounding the cycle keeps that serialization safe: the
    /// pipeline always gets its value back, the failure is reported as stale
    /// data, and the next trigger starts a clean attempt.
    private var refreshTimeout: TimeInterval = 120

    // MARK: - Initialization

    public init(refreshInterval: TimeInterval = 180) async {
        self.refreshInterval = refreshInterval
        AppSettings.migrateSelectedCalendarsByProviderIfNeeded()
        repository = CalendarRepository(providerName: Defaults[.eventStoreProvider])
        providerHealth = ProviderHealth(accounts: repository.accounts)
        await configureProvider(Defaults[.eventStoreProvider])
        setupPublishers()
        refreshSubject.send() // initial load
    }

    public func changeEventStoreProvider(
        _ newProvider: EventStoreProvider,
        withSignOut: Bool = false
    ) async -> ProviderSelectionResult {
        providerSwitchGeneration += 1
        let switchGeneration = providerSwitchGeneration
        do {
            let newCalendars = try await repository.switchProvider(
                to: newProvider,
                signOutCurrent: withSignOut
            )
            guard switchGeneration == providerSwitchGeneration else { return .cancelled }
            refreshCycleTask?.cancel()
            refreshCycleTask = nil
            AppSettings.setEventStoreProvider(newProvider)
            selectCalendarsOfFirstGoogleSignIn(newCalendars)
            providerGeneration += 1
            calendars = newCalendars
            events = []
            providerHealth = ProviderHealth(accounts: repository.accounts)
            subscribeToRepositoryStoreChanges()
            refreshSubject.send()
            return .success
        } catch {
            // A superseded switch is not a provider failure and must not
            // replace the currently selected provider's health state.
            guard switchGeneration == providerSwitchGeneration else { return .cancelled }
            if error is CancellationError { return .cancelled }
            let attempted = Date()
            let errorDescription = String(describing: error)
            MeetingBarLogger.calendar.error(
                "Provider switch sign-in failed: \(errorDescription, privacy: .private)"
            )
            providerHealth = ProviderHealth.failure(
                previous: providerHealth,
                attempted: attempted,
                error: error
            ).applyingAccounts(repository.accounts)
            return providerSelectionResult(for: error)
        }
    }

    // MARK: - Accounts

    /// Connects another account to the active provider (Google).
    public func addAccount() async -> ProviderSelectionResult {
        let existingIDs = Set(repository.accounts.map(\.id))
        return await authorizeAccount { [weak self, repository] in
            try await repository.addAccount()
            let added = repository.accounts.map(\.id).filter { !existingIDs.contains($0) }
            self?.newAccountIDs.formUnion(added)
        }
    }

    /// Signs one account in again without touching the others.
    public func reconnectAccount(_ id: String) async -> ProviderSelectionResult {
        await authorizeAccount { [repository] in try await repository.reconnectAccount(id) }
    }

    /// Disconnects one account. Its meetings leave the menu bar at once; the
    /// other accounts keep working.
    public func removeAccount(_ id: String) async {
        newAccountIDs.remove(id)
        guard let removal = repository.removeAccount(id) else { return }
        AppSettings.deselectCalendars(removal.orphanedCalendarIDs)
        calendars.removeAll { removal.calendarIDs.contains($0.id) }
        events.removeAll { removal.calendarIDs.contains($0.calendar.id) }
        restartRefreshAfterAccountChange()
        await removal.revokeAccess()
    }

    private func authorizeAccount(
        _ authorize: @MainActor () async throws -> Void
    ) async -> ProviderSelectionResult {
        // A provider switch while the browser is open supersedes this attempt.
        let switchGeneration = providerSwitchGeneration
        do {
            try await authorize()
            guard switchGeneration == providerSwitchGeneration else { return .cancelled }
            restartRefreshAfterAccountChange()
            return .success
        } catch {
            guard switchGeneration == providerSwitchGeneration else { return .cancelled }
            if error is CancellationError { return .cancelled }
            let errorDescription = String(describing: error)
            MeetingBarLogger.calendar.error(
                "Account authorization failed: \(errorDescription, privacy: .private)"
            )
            return providerSelectionResult(for: error)
        }
    }

    /// A refresh already running was started for the old set of accounts.
    /// Publishing it would bring back a removed account's meetings or hide a
    /// new account's calendars, so it is discarded and a new one started.
    private func restartRefreshAfterAccountChange() {
        refreshCycleTask?.cancel()
        refreshCycleTask = nil
        providerGeneration += 1
        providerHealth.accounts = repository.accounts
        refreshSubject.send()
    }

    private func providerSelectionResult(for error: Error) -> ProviderSelectionResult {
        if let authError = error as? AuthError {
            switch authError {
            case .cancelled:
                return .cancelled
            case .notSignedIn:
                return .authRequired(error.localizedDescription)
            case .refreshFailed, .temporarilyUnavailable:
                return .failed(error.localizedDescription)
            }
        }
        if case .unauthorized = error as? GoogleCalendarError {
            return .authRequired(error.localizedDescription)
        }
        return .failed(error.localizedDescription)
    }

    private func configureProvider(_ providerName: EventStoreProvider) async {
        subscribeToRepositoryStoreChanges()
    }

    private func subscribeToRepositoryStoreChanges() {
        // Cancel any previous subscription before re-attaching to the (new)
        // repository. Without this, switching providers would stack sinks
        // and trigger N refreshes per store change.
        storeChangeCancellable?.cancel()
        storeChangeCancellable = repository.storeChanged
            .sink { [weak self] in
                guard let self else { return }
                self.storeChangeRefreshTask?.cancel()
                self.storeChangeRefreshTask = Task { [weak self] in
                    do {
                        try await self?.refreshSources()
                    } catch {
                        let errorDescription = String(describing: error)
                        MeetingBarLogger.calendar.error(
                            "Calendar reload after store change failed: \(errorDescription, privacy: .private)"
                        )
                    }
                }
            }
    }

    public func stop() {
        providerSwitchGeneration += 1
        storeChangeRefreshTask?.cancel()
        storeChangeRefreshTask = nil
        refreshCycleTask?.cancel()
        refreshCycleTask = nil
        storeChangeCancellable?.cancel()
        storeChangeCancellable = nil
        cancellables.removeAll()
        refreshesInFlight = 0
        repository.stop()
    }

    /// Sends the user's answer, then shows it until a refresh confirms it.
    /// Throws `EventResponseError`.
    public func respond(
        to event: MBEvent,
        with response: MBEventResponse,
        scope: MBEventResponseScope
    ) async throws {
        guard let store = repository.activeProvider as? EventResponding else {
            throw EventResponseError.failed
        }
        let generation = providerGeneration
        try await store.respond(to: event, with: response, scope: scope)
        guard generation == providerGeneration else { return }
        events = events.map { candidate in
            candidate.isAnswered(by: event, scope: scope) ? candidate.responding(response) : candidate
        }
        // A refresh already in flight may carry the old answer; the queued one
        // that follows it replaces that.
        refreshSubject.send()
    }

    public func recurrenceRule(for event: MBEvent) async throws -> RecurrenceRule? {
        guard let store = repository.activeProvider as? RecurrenceFetching else { return nil }
        return try await store.recurrenceRule(for: event)
    }

    public func refreshSources() async throws {
        await repository.refreshSources()
        refreshSubject.send()
    }

    /// Runs `operation` under `refreshTimeout`, cancelling it on expiry.
    ///
    /// Providers are expected to bound their own network work; this is the
    /// backstop that lets the serialized refresh pipeline assume a cycle
    /// terminates. Note the bound only covers work that *responds* to
    /// cancellation: a task group awaits its remaining children before
    /// unwinding, so an operation that ignores cancellation still holds this
    /// call open. That is sufficient here because every provider path bottoms
    /// out in a cancellation-aware `URLSession` call under an explicit request
    /// timeout — it is not a guard against an arbitrary non-cancellable hang.
    private func withRefreshTimeout<T: Sendable>(
        _ operation: @escaping @Sendable @MainActor () async throws -> T
    ) async throws -> T {
        let timeout = refreshTimeout
        return try await withThrowingTaskGroup(of: T.self) { group in
            group.addTask { try await operation() }
            group.addTask {
                try await Task.sleep(nanoseconds: UInt64(timeout * Double(NSEC_PER_SEC)))
                throw CalendarSyncError.refreshTimedOut(timeout)
            }
            defer { group.cancelAll() }
            guard let result = try await group.next() else {
                throw CalendarSyncError.refreshTimedOut(timeout)
            }
            return result
        }
    }

    /// Events of the selected calendars in a range the timeline browses to.
    /// Unlike a refresh, the result is not published: notifications and the
    /// next meeting stay with the refresh window.
    public func fetchEvents(in range: DateInterval) async throws -> [MBEvent] {
        let calendars = calendars
        let generation = providerGeneration
        let rawEvents = try await withRefreshTimeout { [repository] in
            try await repository.fetchSelectedEvents(fromAllCalendars: calendars, from: range.start, to: range.end)
        }
        guard generation == providerGeneration else { throw CancellationError() }
        return rawEvents.deduplicatedPerCalendar().filtered().sorted { $0.startDate < $1.startDate }
    }

    /// Fetches events for the selected calendars within the specified date range
    private func fetchEvents(fromCalendars: [MBCalendar]) async throws -> [MBEvent] {
        let rawEvents: [MBEvent]
        do {
            rawEvents = try await repository.fetchCurrentPeriodEvents(fromAllCalendars: fromCalendars)
        } catch {
            throw CalendarSyncError.eventFetchFailed(error)
        }

        let deduplicatedEvents = rawEvents.deduplicatedPerCalendar()

        if !AppSettings.current.events.dismissedEvents.isEmpty {
            AppSettings.refreshDismissedEvents(using: deduplicatedEvents)
        }
        return deduplicatedEvents.filtered().sorted { $0.startDate < $1.startDate }
    }

    private func setupPublishers() {
        // A) Defaults changes as an “empty” trigger
        let defaultsPub = Defaults.publisher(keys:
            .selectedCalendarIDs,
            .showEventsForPeriod,
            .declinedEventsAppereance,
            .showPendingEvents,
            .showTentativeEvents,
            .allDayEvents,
            .nonAllDayEvents, options: []).map { _ in () }.eraseToAnyPublisher()

        // B) Periodic timer trigger
        let timerPub: AnyPublisher<Void, Never>
        if refreshInterval > 0 {
            timerPub = Timer
                .publish(every: refreshInterval, on: .main, in: .common)
                .autoconnect()
                .map { _ in () }
                .eraseToAnyPublisher()
        } else {
            timerPub = Empty().eraseToAnyPublisher()
        }

        // C) Manual trigger
        let manualPub = refreshSubject.eraseToAnyPublisher()

        // D) Merge all triggers; throttle drops bursts.
        // Throttle (not debounce) so the first trigger in a window passes through
        // immediately — manual refresh feels instant — while subsequent rapid
        // triggers (e.g. several Defaults changes in one preferences update) are
        // collapsed into a single fetch. debounce would also delay a fast periodic
        // timer indefinitely if its interval is shorter than the debounce window.
        let trigger = Publishers.Merge3(defaultsPub, timerPub, manualPub)
            .throttle(for: .milliseconds(200), scheduler: RunLoop.main, latest: false)

        // E) When any fires, fetch calendars & events.
        // flatMap(maxPublishers: .max(1)) serializes fetches so at most one runs
        // at a time; if another trigger arrives during a fetch, it queues exactly once.
        trigger
            .flatMap(maxPublishers: .max(1)) { [weak self] _ -> AnyPublisher<RefreshResult, Never> in
                guard let self = self else {
                    return Just(
                        RefreshResult(
                            calendars: [],
                            events: [],
                            health: ProviderHealth(),
                            providerGeneration: -1
                        )
                    ).eraseToAnyPublisher()
                }
                // Capture current state on the main thread before entering the async Task.
                // On failure we republish these so the UI keeps showing last known data.
                let preservedCalendars = self.calendars
                let preservedEvents = self.events
                let previousHealth = self.providerHealth
                let providerGeneration = self.providerGeneration
                self.refreshesInFlight += 1
                return Deferred {
                    Future<RefreshResult, Never> { promise in
                        self.refreshCycleTask = Task { [weak self] in
                            let attempted = Date()
                            // Every exit path below must fulfil `promise`,
                            // including this one: an unfulfilled Future stalls
                            // the serialized pipeline permanently.
                            guard let self else {
                                promise(.success(RefreshResult(
                                    calendars: preservedCalendars,
                                    events: preservedEvents,
                                    health: previousHealth,
                                    providerGeneration: providerGeneration
                                )))
                                return
                            }
                            var fetchedCalendars: [MBCalendar]?
                            do {
                                let cals = try await self.withRefreshTimeout {
                                    try await self.repository.fetchAllCalendars()
                                }
                                try Task.checkCancellation()
                                fetchedCalendars = cals
                                let evts = try await self.withRefreshTimeout {
                                    try await self.fetchEvents(fromCalendars: cals)
                                }
                                let health = ProviderHealth.success(attempted: attempted)
                                    .applyingAccounts(self.repository.accounts)
                                promise(.success(RefreshResult(
                                    calendars: cals,
                                    events: evts,
                                    health: health,
                                    providerGeneration: providerGeneration
                                )))
                            } catch {
                                let errorDescription = String(describing: error)
                                MeetingBarLogger.calendar.error(
                                    "Event refresh failed: \(errorDescription, privacy: .private)"
                                )
                                let health = ProviderHealth.failure(
                                    previous: previousHealth,
                                    attempted: attempted,
                                    error: error
                                ).applyingAccounts(self.repository.accounts)
                                // Keep the last good meetings on a missing
                                // EventKit selection, but expose the latest
                                // calendar inventory so Preferences can remove
                                // the unavailable saved IDs. Other failures
                                // retain the previous full snapshot.
                                let visibleCalendars: [MBCalendar]
                                if case .eventFetchFailed(let cause) = error as? CalendarSyncError,
                                   cause is EventKitCalendarSelectionError,
                                   let fetchedCalendars {
                                    visibleCalendars = fetchedCalendars
                                } else {
                                    visibleCalendars = preservedCalendars
                                }
                                promise(.success(RefreshResult(
                                    calendars: visibleCalendars,
                                    events: preservedEvents,
                                    health: health,
                                    providerGeneration: providerGeneration
                                )))
                            }
                        }
                    }
                }
                .eraseToAnyPublisher()
            }
            .receive(on: RunLoop.main)
            .sink { [weak self] result in
                guard let self else { return }
                self.refreshesInFlight = max(0, self.refreshesInFlight - 1)
                guard result.providerGeneration == self.providerGeneration else { return }
                self.calendars = result.calendars
                self.events = result.events
                self.providerHealth = result.health
                self.selectCalendarsOfNewAccounts(result.calendars)
                if !result.health.isStale {
                    self.selectCalendarsOfNewEventKitSources(result.calendars)
                }
            }
            .store(in: &cancellables)
    }

    /// Selecting a calendar triggers another refresh, which fetches its meetings.
    private func selectCalendarsOfNewAccounts(_ calendars: [MBCalendar]) {
        guard !newAccountIDs.isEmpty else { return }
        for account in repository.accounts where newAccountIDs.contains(account.id) {
            guard let email = account.email else { continue }
            let key = GoogleAccountKey.make(email: email)
            let owned = calendars.filter { $0.email.map(GoogleAccountKey.make(email:)) == key }
            guard !owned.isEmpty else { continue }
            for calendar in owned {
                AppSettings.setCalendarSelection(id: calendar.id, selected: true)
            }
            newAccountIDs.remove(account.id)
        }
    }

    /// Saved IDs that match none of the calendars, such as those of a
    /// signed-out account, are not a choice to keep.
    private func selectCalendarsOfFirstGoogleSignIn(_ calendars: [MBCalendar]) {
        guard repository.activeProviderName == .googleCalendar else { return }
        let selectedIDs = Set(AppSettings.selectedCalendarIDs(for: .googleCalendar))
        guard !calendars.contains(where: { selectedIDs.contains($0.id) }) else { return }
        AppSettings.selectCalendars(calendars.map(\.id))
    }

    private func selectCalendarsOfNewEventKitSources(_ calendars: [MBCalendar]) {
        guard repository.activeProviderName == .macOSEventKit else { return }
        guard let selection = EventKitSourceSelectionPolicy.resolve(
            calendars: calendars.map { EventKitCalendarSource(calendarID: $0.id, sourceID: $0.sourceID) },
            knownSourceIDs: Defaults[.knownEventKitSourceIDs].map(Set.init),
            selectedIDs: Set(AppSettings.selectedCalendarIDs(for: .macOSEventKit))
        ) else { return }
        Defaults[.knownEventKitSourceIDs] = selection.knownSourceIDs.sorted()
        AppSettings.selectCalendars(selection.calendarIDsToSelect)
    }

    /// Result of a single refresh cycle. On failure, `calendars` and `events`
    /// are the preserved last-known-good values so the UI keeps showing them.
    private struct RefreshResult {
        let calendars: [MBCalendar]
        let events: [MBEvent]
        let health: ProviderHealth
        let providerGeneration: Int
    }

    #if DEBUG
        /// Test-only initializer: inject your own store and skip
        /// the async system-store configuration.
        public init(provider: EventStore,
                    refreshInterval: TimeInterval = 0,
                    refreshTimeout: TimeInterval = 120) {
            self.refreshInterval = refreshInterval
            self.refreshTimeout = refreshTimeout
            self.repository = CalendarRepository(store: provider)
            setupPublishers()
            refreshSubject.send()
        }

        /// Test-only initializer: inject a repository that can switch between
        /// deterministic fake providers.
        public init(repository: CalendarRepository,
                    refreshInterval: TimeInterval = 0,
                    refreshTimeout: TimeInterval = 120) {
            self.refreshInterval = refreshInterval
            self.refreshTimeout = refreshTimeout
            self.repository = repository
            subscribeToRepositoryStoreChanges()
            setupPublishers()
            refreshSubject.send()
        }
    #endif
}
