//
//  AppModel.swift
//  MeetingBar
//
//  Owns `AppState`, dispatches `AppAction`s, and routes side effects through
//  `AppEnvironment`. `AppState`, `AppAction`, and `AppEnvironment` live here
//  too because they exist solely to serve this type.
//

import Combine
import Defaults
import Foundation

// MARK: - Clock

/// One place for workflow code to ask "what time is it?"
///
/// The app still formats dates directly in views where that is presentation
/// work. AppModel decisions use this clock so tests can make time-sensitive
/// behavior deterministic.
struct AppClock {
    var now: @Sendable () -> Date

    static let live = AppClock(now: { Date() })

    static func fixed(_ date: Date) -> AppClock {
        AppClock(now: { date })
    }
}

// MARK: - State

/// Observable calendar and lifecycle state of the application.
///
/// `AppState` is value-typed and derived from lower-level sources of truth
/// (`CalendarSync`, system state). Settings are sampled at workflow boundaries
/// and passed explicitly to decisions; they are not cached in this value.
struct AppState: Equatable {
    // MARK: Calendar

    var calendars: [MBCalendar] = []
    var events: [MBEvent] = []
    var selectedCalendarIDs: [String] = []
    var activeProvider: EventStoreProvider = .macOSEventKit
    var providerChangeInProgress = false
    var providerHealth = ProviderHealth()
    var isRefreshing = false
    /// An account add or reconnect is waiting for the user to finish signing in.
    var accountAuthorizationInProgress = false
    /// Why the latest account add or reconnect failed, until the next attempt.
    var accountActionError: String?
    /// Events whose invitation answer is being sent.
    var respondingEventIDs: Set<String> = []
    /// Why an event's latest invitation answer failed, until the next attempt.
    var eventResponseErrors: [String: EventResponseError] = [:]
    /// Repeat rules of Google series, fetched when an occurrence's details open.
    /// A series is asked for once a launch; a failed or unwordable answer stays `nil`.
    var recurrenceRules: [RecurrenceSeriesKey: RecurrenceRule?] = [:]
    /// Days the timeline fetched outside the refresh window.
    var timelineEvents = TimelineEvents()

    // MARK: System

    /// `true` while the screen is locked or the display is off.
    var screenIsLocked: Bool = false

    /// Incremented when wall-clock interpretation changes so time-derived UI
    /// re-renders even when the calendar data itself has not changed.
    var timeContextRevision = 0

    /// Invalidates UI after a dismissal or language change without duplicating settings in state.
    var presentationRevision = 0

    // MARK: Updates

    var availableUpdate: AvailableUpdate?

    // MARK: Derived

    /// Next upcoming event that has not been dismissed and is not all-day.
    func nextEvent(settings: EventSelectionSettings, now: Date, linkRequired: Bool = false) -> MBEvent? {
        events.nextEvent(settings: settings, linkRequired: linkRequired, now: now)
    }

    /// Google Calendar's home page, under one of the connected accounts.
    var googleCalendarURL: URL {
        let selected = Set(selectedCalendarIDs)
        return GoogleAccountLink.url(
            Links.googleCalendar,
            openingAs: GoogleCalendarHomePolicy.account(
                connected: providerHealth.accounts.compactMap(\.email),
                showing: calendars.filter { selected.contains($0.id) }.compactMap(\.email)
            )
        )
    }
}

/// Events fetched for days the timeline shows outside the refresh window.
/// They never reach notifications or the next meeting.
struct TimelineEvents: Equatable {
    var cache = TimelineEventCache<MBEvent>()
    /// The range the timeline shows; `nil` while it is closed.
    var shown: DateInterval?
    /// The latest fetch of this range failed.
    var failedRange: DateInterval?
}

// MARK: - Routing

enum AppRoute: Equatable {
    case preferences
    case oauthCallback(URL)
    case unknown(URL)
}

// MARK: - Action

/// All events that change application state.
///
/// Dispatched to `AppModel.send(_:)`; never carries
/// AppKit/UserNotifications/EventKit types so the model stays testable
/// without a running host app.
enum AppAction {
    // Lifecycle
    case launched
    case willTerminate

    // System events
    case screenLocked
    case screenUnlocked
    case didWake
    case systemClockChanged
    case timezoneChanged
    case dayChanged
    case networkBecameReachable
    case minuteElapsed

    // Calendar
    case calendarStoreChanged
    case refreshCalendars
    case calendarsLoaded([MBCalendar], provider: EventStoreProvider)
    case eventsLoaded([MBEvent])
    case selectedCalendarsChanged([String])
    case providerHealthChanged(ProviderHealth)
    case refreshActivityChanged(Bool)
    case calendarRefreshFailed(Error)
    case providerChanged(EventStoreProvider)
    case selectCalendar(id: String, selected: Bool)
    /// The timeline shows this range; `nil` once it closes.
    case timelineRangeShown(DateInterval?)

    // Settings
    case settingsChanged
    case toggleMeetingTitleVisibility
    case notificationSettingsChanged(NotificationSettingsChange)

    // Provider
    /// Switch the active calendar provider.  `signOut = true` drops the current OAuth session first.
    case changeProvider(EventStoreProvider, signOut: Bool)
    /// Reconnect whatever the active provider needs: for Google, the account
    /// that lost access (or a first account when none is connected).
    case reconnectProvider

    // Accounts (Google)
    case addCalendarAccount
    case reconnectCalendarAccount(String)
    case removeCalendarAccount(String)

    // Notification responses
    case notificationResponse(NotificationResponseAction)
    case joinMeeting(eventID: String)
    case joinNearestMeeting
    case dismissMeeting(eventID: String)
    case dismissNearestMeeting
    case undismissMeeting(eventID: String)
    case respondToEvent(eventID: String, response: MBEventResponse, scope: MBEventResponseScope = .thisEvent)
    case loadRecurrenceRule(eventID: String)
    case clearDismissedMeetings
    case snoozeMeeting(eventID: String, action: NotificationEventTimeAction)

    // Onboarding / external routes
    case onboardingCompleted(EventStoreProvider)
    case openRoute(AppRoute)

    // Notification reconcile
    case reconcileNotifications

    // Updates
    case availableUpdateChanged(AvailableUpdate?)
}

// MARK: - Environment

/// Injectable side-effect wiring used by `AppModel`.
///
/// Production code injects the real app components; tests inject fakes.
/// `AppEnvironment` must not import AppKit, EventKit, UserNotifications, or
/// AppAuth so that `AppModel` remains hostless-testable.
struct AppEnvironment {
    /// Live stream of the current event list from the active provider.
    var eventsPublisher: AnyPublisher<[MBEvent], Never>

    /// Live stream of calendars paired with the active provider name.
    var calendarsPublisher: AnyPublisher<([MBCalendar], EventStoreProvider), Never>

    /// Live connection and refresh health for the active provider.
    var providerHealthPublisher: AnyPublisher<ProviderHealth, Never>

    /// Whether the active provider is fetching right now.
    var refreshActivityPublisher: AnyPublisher<Bool, Never>

    /// Live selected-calendar IDs for the active provider.
    var selectedCalendarIDsPublisher: AnyPublisher<[String], Never>

    /// Trigger a fresh calendar + event fetch from the active provider.
    /// Results flow back through `eventsPublisher` / `calendarsPublisher`.
    var triggerRefresh: @MainActor () -> Void

    /// Reconcile system notification requests with the current event plan.
    var reconcileNotifications: @MainActor ([MBEvent]) async -> Void

    /// Switch the active calendar provider. `signOut = true` drops the current session first.
    var changeProvider: @MainActor (EventStoreProvider, Bool) async -> ProviderSelectionResult

    /// Connect another account to the active provider.
    var addCalendarAccount: @MainActor () async -> ProviderSelectionResult

    /// Sign one account in again.
    var reconnectCalendarAccount: @MainActor (String) async -> ProviderSelectionResult

    /// Disconnect one account and drop its calendars.
    var removeCalendarAccount: @MainActor (String) async -> Void

    /// Synchronous snapshot after provider changes. CalendarSync updates its
    /// calendars before returning success, while its publisher is delivered to
    /// AppModel on the next main-queue cycle.
    var currentCalendarSnapshot: @MainActor () -> ([MBCalendar], EventStoreProvider)

    /// Add or remove a calendar from the user's selection. CalendarSync
    /// observes the underlying setting and re-fetches automatically.
    var toggleCalendarSelection: @MainActor (String, Bool) -> Void

    /// Open the meeting for an event. Later PRs move every entry point onto
    /// this route; for now it lets AppModel own the action vocabulary.
    var openMeeting: @MainActor (MBEvent) -> Void

    /// Dismiss an event from next-meeting workflows.
    var dismissEvent: @MainActor (MBEvent) -> Void

    /// Remove one event dismissal.
    var undismissEvent: @MainActor (String) -> Void

    /// Remove all event dismissals.
    var clearDismissedEvents: @MainActor () -> Void

    /// Toggle whether meeting names are hidden in status bar/menu surfaces.
    var toggleMeetingTitleVisibility: @MainActor () -> Void

    /// Snooze an event notification.
    var snoozeEvent: @MainActor (MBEvent, NotificationEventTimeAction) async -> Void

    /// Finish onboarding by persisting completion and selecting the provider.
    var completeOnboarding: @MainActor (EventStoreProvider) async -> ProviderSelectionResult

    /// Open Preferences from an app URL route.
    var openPreferences: @MainActor () -> Void

    /// Resume an OAuth callback from an app URL route.
    var resumeOAuthFlow: @MainActor (URL) -> Void

    /// Current wall-clock time for workflow decisions.
    var clock: AppClock

    /// Sample current selection settings when an action runs, not when the model is created.
    var eventSelectionSettings: @MainActor () -> EventSelectionSettings
    var notificationSettingsPublisher: AnyPublisher<NotificationSettingsChange, Never>
    var applyLanguage: @MainActor (AppLanguage) -> Bool
    var joinNotificationsEnabled: @MainActor () -> Bool
    var clearDeliveredNotifications: @MainActor () -> Void
    /// Send the user's answer to an invitation. Throws `EventResponseError`.
    var respondToEvent: @MainActor (MBEvent, MBEventResponse, MBEventResponseScope) async throws -> Void = { _, _, _ in
        throw EventResponseError.failed
    }
    var fetchRecurrenceRule: @MainActor (MBEvent) async throws -> RecurrenceRule? = { _ in nil }
    /// Fetch the selected calendars' events in a range without publishing them.
    var fetchEvents: @MainActor (DateInterval) async throws -> [MBEvent] = { _ in [] }
    /// The calendar the timeline lays weeks out in.
    var timelineCalendar: @MainActor () -> Calendar = { .current }

    @MainActor
    static func live(
        calendarSync: CalendarSync,
        notificationScheduler: NotificationScheduler,
        snoozeService: SnoozeService,
        openPreferences: @escaping @MainActor () -> Void = {},
        resumeOAuthFlow: @escaping @MainActor (URL) -> Void = { _ in }
    ) -> AppEnvironment {
        AppEnvironment(
            eventsPublisher: calendarSync.$events.eraseToAnyPublisher(),
            calendarsPublisher: calendarSync.$calendars
                .map { calendars in
                    (calendars, calendarSync.repository.activeProviderName)
                }
                .eraseToAnyPublisher(),
            providerHealthPublisher: calendarSync.$providerHealth.eraseToAnyPublisher(),
            refreshActivityPublisher: calendarSync.$isRefreshing.eraseToAnyPublisher(),
            selectedCalendarIDsPublisher: Defaults.publisher(
                .selectedCalendarIDs,
                options: [.initial]
            )
            .map(\.newValue)
            .eraseToAnyPublisher(),
            triggerRefresh: {
                calendarSync.refreshSubject.send()
            },
            reconcileNotifications: { events in
                await notificationScheduler.reconcile(
                    events: events,
                    settings: .currentForScheduler
                )
            },
            changeProvider: { newProvider, signOut in
                await calendarSync.changeEventStoreProvider(newProvider, withSignOut: signOut)
            },
            addCalendarAccount: {
                await calendarSync.addAccount()
            },
            reconnectCalendarAccount: { id in
                await calendarSync.reconnectAccount(id)
            },
            removeCalendarAccount: { id in
                await calendarSync.removeAccount(id)
            },
            currentCalendarSnapshot: {
                (calendarSync.calendars, calendarSync.repository.activeProviderName)
            },
            toggleCalendarSelection: { id, selected in
                AppSettings.setCalendarSelection(id: id, selected: selected)
            },
            openMeeting: { event in
                MeetingOpener.open(event: event)
            },
            dismissEvent: { event in
                AppSettings.dismissEvent(event)
            },
            undismissEvent: { eventID in
                AppSettings.undismissEvent(id: eventID)
            },
            clearDismissedEvents: {
                AppSettings.clearDismissedEvents()
            },
            toggleMeetingTitleVisibility: {
                AppSettings.toggleMeetingTitleVisibility()
            },
            snoozeEvent: { event, action in
                await snoozeService.snooze(event: event, action: action)
            },
            completeOnboarding: { provider in
                guard calendarSync.repository.activeProviderName == provider else {
                    return .failed("The selected calendar provider is not active")
                }
                guard !AppSettings.selectedCalendarIDs(for: provider).isEmpty else {
                    return .failed("Select at least one calendar")
                }
                AppSettings.completeOnboarding()
                return .success
            },
            openPreferences: openPreferences,
            resumeOAuthFlow: resumeOAuthFlow,
            clock: .live,
            eventSelectionSettings: { .current },
            notificationSettingsPublisher: AppSettings.notificationChanges,
            applyLanguage: { I18N.instance.changeLanguage(to: $0) },
            joinNotificationsEnabled: {
                AppSettings.current.notifications.rules.contains { $0.presentation == .system }
            },
            clearDeliveredNotifications: { notificationScheduler.clearDeliveredNotifications() },
            respondToEvent: { event, response, scope in
                try await calendarSync.respond(to: event, with: response, scope: scope)
            },
            fetchRecurrenceRule: { event in
                try await calendarSync.recurrenceRule(for: event)
            },
            fetchEvents: { range in
                try await calendarSync.fetchEvents(in: range)
            },
            timelineCalendar: {
                Calendar.current.startingWeeks(on: Defaults[.weekStart])
            }
        )
    }
}

// MARK: - Model

/// Central application model.
///
/// `AppModel` must not import AppKit, EventKit, UserNotifications, or AppAuth.
/// All side effects are performed through `AppEnvironment`.
@MainActor
final class AppModel: ObservableObject {
    /// Keeps "Updating…" readable instead of flickering on fast refreshes.
    static let minimumRefreshIndicatorDuration: TimeInterval = 0.6

    @Published private(set) var state: AppState = AppState()

    private let environment: AppEnvironment
    private var refreshTask: Task<Void, Never>?
    private var refreshIndicatorStart: Date?
    private var refreshIndicatorTask: Task<Void, Never>?
    private var providerChangeTask: Task<Void, Never>?
    private var providerChangeGeneration = 0
    private var accountAuthorizationTask: Task<Void, Never>?
    private var accountAuthorizationGeneration = 0
    private var accountRemovalTasks: [String: Task<Void, Never>] = [:]
    private var onboardingTask: Task<Void, Never>?
    private var notificationReconcileTask: Task<Void, Never>?
    private var snoozeTasks: [String: Task<Void, Never>] = [:]
    private var eventResponseTasks: [String: Task<Void, Never>] = [:]
    private var browseTask: Task<Void, Never>?
    private var prefetchTask: Task<Void, Never>?
    private var warmTask: Task<Void, Never>?
    /// Bumped when cached days may hold events of calendars no longer shown.
    private var timelineGeneration = 0
    private var cancellables = Set<AnyCancellable>()

    init(environment: AppEnvironment) {
        self.environment = environment

        // `@Published` delivers the current value immediately on subscription,
        // so AppModel is up-to-date even if CalendarSync already fetched.
        environment.eventsPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] events in
                self?.send(.eventsLoaded(events))
            }
            .store(in: &cancellables)

        environment.calendarsPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] (calendars, provider) in
                self?.send(.calendarsLoaded(calendars, provider: provider))
            }
            .store(in: &cancellables)

        environment.providerHealthPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] health in
                self?.send(.providerHealthChanged(health))
            }
            .store(in: &cancellables)

        environment.refreshActivityPublisher
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] isRefreshing in
                self?.send(.refreshActivityChanged(isRefreshing))
            }
            .store(in: &cancellables)

        environment.selectedCalendarIDsPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] selectedCalendarIDs in
                self?.send(.selectedCalendarsChanged(selectedCalendarIDs))
            }
            .store(in: &cancellables)

        environment.notificationSettingsPublisher
            .receive(on: DispatchQueue.main)
            .sink { [weak self] change in
                self?.send(.notificationSettingsChanged(change))
            }
            .store(in: &cancellables)

        // Observe on the same queue as presentation, after the state mutation completes.
        // Read the latest state when delivered so queued intermediate snapshots cannot
        // clear notifications after newer events have already arrived.
        $state
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.clearObsoleteDeliveredNotifications() }
            .store(in: &cancellables)
    }

    // MARK: Action dispatch

    func send(_ action: AppAction) {
        switch action {
        case .launched, .willTerminate, .screenLocked, .screenUnlocked,
             .didWake, .systemClockChanged, .timezoneChanged, .dayChanged,
             .networkBecameReachable, .minuteElapsed:
            handleLifecycleAction(action)
        case .calendarStoreChanged, .refreshCalendars, .calendarsLoaded,
             .eventsLoaded, .selectedCalendarsChanged, .providerHealthChanged,
             .refreshActivityChanged, .calendarRefreshFailed, .providerChanged,
             .selectCalendar, .changeProvider, .settingsChanged,
             .toggleMeetingTitleVisibility, .timelineRangeShown:
            handleCalendarAction(action)
        case .reconnectProvider, .addCalendarAccount, .reconnectCalendarAccount,
             .removeCalendarAccount:
            handleAccountAction(action)
        case .notificationResponse, .joinMeeting, .joinNearestMeeting, .dismissMeeting,
             .dismissNearestMeeting, .undismissMeeting, .clearDismissedMeetings,
             .snoozeMeeting, .respondToEvent, .loadRecurrenceRule:
            handleMeetingAction(action)
        case .onboardingCompleted, .openRoute:
            handleExternalAction(action)
        case .reconcileNotifications:
            reconcileNotificationsFromState()
        case .availableUpdateChanged(let update):
            state.availableUpdate = update
        case .notificationSettingsChanged(let change):
            switch change {
            case .plan:
                clearObsoleteDeliveredNotifications()
            case .dismissals:
                state.presentationRevision += 1
            case .selection:
                state.presentationRevision += 1
                return
            case .language(let language):
                guard environment.applyLanguage(language) else { return }
                state.presentationRevision += 1
            }
            reconcileNotificationsFromState()
        }
    }

    // MARK: Convenience methods for system triggers

    /// Self-documenting wrappers around `send(_:)` for the most common
    /// system-event paths. Callers don't need to import `AppAction` to
    /// route a wake/lock/timezone change through the model.
    func handleLaunch() { send(.launched) }
    func handleWillTerminate() { send(.willTerminate) }
    func handleScreenLock() { send(.screenLocked) }
    func handleScreenUnlock() { send(.screenUnlocked) }
    func handleWake() { send(.didWake) }
    func handleSystemClockChange() { send(.systemClockChanged) }
    func handleTimezoneChange() { send(.timezoneChanged) }
    func handleDayChange() { send(.dayChanged) }
    func handleNetworkBecameReachable() { send(.networkBecameReachable) }
    func handleMinuteTick() { send(.minuteElapsed) }
    func handleCalendarStoreChange() { send(.calendarStoreChanged) }
    func requestRefresh() { send(.refreshCalendars) }
    func reconcileNotifications() { send(.reconcileNotifications) }

    /// Add or remove a calendar from the user's selection. Routes through
    /// `AppEnvironment` so the model stays free of `Defaults` writes.
    func toggleCalendarSelection(id: String, selected: Bool) {
        send(.selectCalendar(id: id, selected: selected))
    }

    func nextEvent(linkRequired: Bool = false) -> MBEvent? {
        state.nextEvent(
            settings: environment.eventSelectionSettings(),
            now: environment.clock.now(),
            linkRequired: linkRequired
        )
    }

    /// Onboarding is an async workflow because provider authorization can
    /// prompt the user. Provider setup happens before this method; completion
    /// only succeeds for the active provider with at least one selected calendar.
    func completeOnboarding(with provider: EventStoreProvider) async -> ProviderSelectionResult {
        guard state.activeProvider == provider else {
            return .failed("The selected calendar provider is not active")
        }
        guard !state.selectedCalendarIDs.isEmpty else {
            return .failed("Select at least one calendar")
        }
        return await environment.completeOnboarding(provider)
    }

    /// Performs the transactional provider flow and returns its explicit result
    /// so onboarding can decide whether it is safe to advance.
    func changeProvider(
        to provider: EventStoreProvider,
        signOut: Bool = false
    ) async -> ProviderSelectionResult {
        let generation = beginProviderChange()
        return await performProviderChange(
            to: provider,
            signOut: signOut,
            generation: generation
        )
    }

    // MARK: Private

    private func event(withID id: String) -> MBEvent? {
        state.events.first { $0.id == id } ?? state.timelineEvents.cache.allEvents.first { $0.id == id }
    }

    /// Shows the answer at once and takes it back if the provider refuses it.
    /// One answer per event at a time, so a rollback can never undo a newer one.
    /// An answer for all events shows on every occurrence already loaded.
    private func respond(toEventID id: String, with response: MBEventResponse, scope: MBEventResponseScope) {
        guard let target = event(withID: id), target.canRespond else { return }
        let refreshedIDs = Set(state.events.map(\.id))
        let browsed = state.timelineEvents.cache.allEvents.filter { !refreshedIDs.contains($0.id) }
        let originals = (state.events + browsed).filter { $0.isAnswered(by: target, scope: scope) }
        let ids = Set(originals.map(\.id))
        guard state.respondingEventIDs.isDisjoint(with: ids),
              originals.contains(where: { $0.participationStatus != response.attendeeStatus })
        else { return }
        let answered = originals.map { $0.responding(response) }
        state.respondingEventIDs.formUnion(ids)
        state.eventResponseErrors[id] = nil
        replaceEvents(answered)
        eventResponseTasks[id] = Task { [weak self] in
            guard let self else { return }
            defer {
                state.respondingEventIDs.subtract(ids)
                eventResponseTasks[id] = nil
            }
            do {
                try await environment.respondToEvent(target, response, scope)
            } catch {
                state.eventResponseErrors[id] = error as? EventResponseError ?? .failed
                replaceEvents(zip(originals, answered).compactMap { original, answered in
                    event(withID: original.id) == answered ? original : nil
                })
            }
        }
    }

    private func loadRecurrenceRule(eventID: String) {
        guard let event = event(withID: eventID),
              event.recurrenceRule == nil,
              let series = event.recurrenceSeries,
              state.recurrenceRules.index(forKey: series) == nil
        else { return }
        state.recurrenceRules[series] = .some(nil)
        Task { [weak self] in
            guard let self else { return }
            do {
                state.recurrenceRules[series] = try await environment.fetchRecurrenceRule(event)
            } catch {
                MeetingBarLogger.calendar.error(
                    "Repeat rule fetch failed: \(String(describing: error), privacy: .private)"
                )
            }
        }
    }

    private func replaceEvents(_ events: [MBEvent]) {
        guard !events.isEmpty else { return }
        let replacements = Dictionary(events.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        state.timelineEvents.cache.updateEvents { replacements[$0.id] ?? $0 }
        for event in events {
            guard let index = state.events.firstIndex(where: { $0.id == event.id }) else { continue }
            state.events[index] = event
        }
        send(.reconcileNotifications)
    }

    // MARK: Timeline events

    /// Days inside the refresh window come from the refresh. Any other day
    /// shows from the cache at once and is fetched when missing or due.
    private func showTimelineRange(_ range: DateInterval?) {
        state.timelineEvents.shown = range
        guard let range else {
            browseTask?.cancel()
            prefetchTask?.cancel()
            return
        }
        state.timelineEvents.cache.markShown(range, calendar: environment.timelineCalendar(), now: environment.clock.now())
        if state.timelineEvents.failedRange != range { state.timelineEvents.failedRange = nil }
        if needsFetch(range) {
            loadTimelineEvents(in: range)
        } else {
            browseTask?.cancel()
            prefetchNeighbors(of: range)
        }
    }

    /// A refresh may change any day: the shown range and this week reload
    /// now, other cached days when next shown.
    private func reloadTimelineEvents() {
        state.timelineEvents.cache.markStale()
        if let shown = state.timelineEvents.shown, needsFetch(shown) {
            loadTimelineEvents(in: shown)
        }
        let week = thisWeek
        guard week != state.timelineEvents.shown, needsFetch(week) else { return }
        warmTask?.cancel()
        warmTask = Task { [weak self] in
            try? await self?.fetchTimelineEvents(in: week)
        }
    }

    /// The calendars or what they show changed. Only the shown range stays, to reload.
    private func resetTimelineEvents(keepingShown: Bool = true) {
        timelineGeneration += 1
        browseTask?.cancel()
        prefetchTask?.cancel()
        warmTask?.cancel()
        state.timelineEvents.failedRange = nil
        state.timelineEvents.cache.removeAll(
            keeping: keepingShown ? state.timelineEvents.shown : nil,
            calendar: environment.timelineCalendar()
        )
    }

    private func loadTimelineEvents(in range: DateInterval) {
        browseTask?.cancel()
        prefetchTask?.cancel()
        browseTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await fetchTimelineEvents(in: range)
                if state.timelineEvents.failedRange == range { state.timelineEvents.failedRange = nil }
                prefetchNeighbors(of: range)
            } catch {
                guard !Task.isCancelled, !(error is CancellationError),
                      state.timelineEvents.shown == range else { return }
                state.timelineEvents.failedRange = range
            }
        }
    }

    /// The ranges ‹ and › reach next, one at a time behind the shown one.
    private func prefetchNeighbors(of range: DateInterval) {
        prefetchTask?.cancel()
        let neighbors = range.neighbors(calendar: environment.timelineCalendar()).filter(needsFetch)
        guard !neighbors.isEmpty else { return }
        prefetchTask = Task { [weak self] in
            for neighbor in neighbors {
                guard !Task.isCancelled else { return }
                try? await self?.fetchTimelineEvents(in: neighbor)
            }
        }
    }

    private func fetchTimelineEvents(in range: DateInterval) async throws {
        let generation = timelineGeneration
        let events = try await environment.fetchEvents(range)
        guard !Task.isCancelled, generation == timelineGeneration else { throw CancellationError() }
        let calendar = environment.timelineCalendar()
        let now = environment.clock.now()
        state.timelineEvents.cache.store(
            events, in: range, calendar: calendar, now: now, startDate: \.startDate, endDate: \.endDate
        )
        state.timelineEvents.cache.evict(
            now: now,
            keeping: [state.timelineEvents.shown, thisWeek].compactMap { $0 },
            calendar: calendar
        )
    }

    private func needsFetch(_ range: DateInterval) -> Bool {
        let calendar = environment.timelineCalendar()
        let now = environment.clock.now()
        let window = environment.eventSelectionSettings().period.refreshWindow(now: now, calendar: calendar)
        return state.timelineEvents.cache.needsFetch(range, skipping: window, calendar: calendar, now: now)
    }

    private var thisWeek: DateInterval {
        TimelineDay.today.range(in: .week, now: environment.clock.now(), calendar: environment.timelineCalendar())
    }

    private func handleLifecycleAction(_ action: AppAction) {
        switch action {
        case .launched:
            scheduleRefresh()
        case .willTerminate:
            cancelPendingOperations()
        case .minuteElapsed:
            state.timeContextRevision += 1
        case .screenLocked:
            state.screenIsLocked = true
        case .screenUnlocked:
            state.screenIsLocked = false
            scheduleRefresh()
        case .systemClockChanged, .timezoneChanged:
            state.timeContextRevision += 1
            resetTimelineEvents(keepingShown: false)
            reconcileNotificationsFromState()
            scheduleRefresh()
        case .didWake, .dayChanged, .networkBecameReachable:
            scheduleRefresh()
        default:
            break
        }
    }

    private func handleCalendarAction(_ action: AppAction) {
        switch action {
        case .calendarStoreChanged, .refreshCalendars, .settingsChanged:
            scheduleRefresh()
        case .toggleMeetingTitleVisibility:
            environment.toggleMeetingTitleVisibility()
        case .calendarsLoaded(let calendars, let provider):
            if Set(calendars.map(\.id)) != Set(state.calendars.map(\.id)) { resetTimelineEvents() }
            state.calendars = calendars
            state.activeProvider = provider
        case .eventsLoaded(let events):
            state.events = events
            send(.reconcileNotifications)
            reloadTimelineEvents()
        case .selectedCalendarsChanged(let selectedCalendarIDs):
            if Set(selectedCalendarIDs) != Set(state.selectedCalendarIDs) { resetTimelineEvents() }
            state.selectedCalendarIDs = selectedCalendarIDs
        case .providerHealthChanged(let health):
            state.providerHealth = health
        case .refreshActivityChanged(let isRefreshing):
            updateRefreshIndicator(isRefreshing: isRefreshing)
        case .calendarRefreshFailed:
            break
        case .providerChanged(let provider):
            resetProviderState(to: provider)
            scheduleRefresh()
        case .selectCalendar(let id, let selected):
            environment.toggleCalendarSelection(id, selected)
        case .timelineRangeShown(let range):
            showTimelineRange(range)
        case .changeProvider(let provider, let signOut):
            providerChangeTask?.cancel()
            let generation = beginProviderChange()
            providerChangeTask = Task { [weak self] in
                guard let self else { return }
                _ = await self.performProviderChange(
                    to: provider,
                    signOut: signOut,
                    generation: generation
                )
            }
        default:
            break
        }
    }

    private func handleAccountAction(_ action: AppAction) {
        switch action {
        case .reconnectProvider:
            guard state.activeProvider == .googleCalendar else {
                send(.changeProvider(state.activeProvider, signOut: true))
                return
            }
            let accounts = state.providerHealth.accounts
            if let account = state.providerHealth.firstAccountNeedingReconnect ?? accounts.first {
                send(.reconnectCalendarAccount(account.id))
            } else {
                send(.addCalendarAccount)
            }
        case .addCalendarAccount:
            authorizeAccount { await $0.addCalendarAccount() }
        case .reconnectCalendarAccount(let id):
            authorizeAccount { await $0.reconnectCalendarAccount(id) }
        case .removeCalendarAccount(let id):
            guard accountRemovalTasks[id] == nil else { return }
            accountRemovalTasks[id] = Task { [weak self] in
                await self?.environment.removeCalendarAccount(id)
                self?.accountRemovalTasks[id] = nil
            }
        default:
            break
        }
    }

    /// One sign-in at a time: a newer add or reconnect supersedes an older one
    /// whose browser tab may have been abandoned.
    private func authorizeAccount(
        _ operation: @escaping @MainActor (AppEnvironment) async -> ProviderSelectionResult
    ) {
        accountAuthorizationTask?.cancel()
        accountAuthorizationGeneration += 1
        let generation = accountAuthorizationGeneration
        state.accountAuthorizationInProgress = true
        state.accountActionError = nil
        accountAuthorizationTask = Task { [weak self] in
            guard let self else { return }
            let result = await operation(environment)
            guard generation == accountAuthorizationGeneration else { return }
            state.accountAuthorizationInProgress = false
            switch result {
            case .authRequired(let message), .failed(let message):
                state.accountActionError = message
            case .success:
                // A reconnect may have granted what a failed answer lacked.
                state.eventResponseErrors = [:]
            case .cancelled:
                break
            }
        }
    }

    private func handleMeetingAction(_ action: AppAction) {
        switch action {
        case .notificationResponse(let response):
            switch response {
            case .join(let eventID):
                send(.joinMeeting(eventID: eventID))
            case .dismiss(let eventID):
                send(.dismissMeeting(eventID: eventID))
            case .snooze(let eventID, let action):
                send(.snoozeMeeting(eventID: eventID, action: action))
            }
        case .joinMeeting(let eventID):
            performWithEvent(id: eventID) { event in
                environment.openMeeting(event)
            }
        case .joinNearestMeeting:
            if let event = nextEvent() {
                environment.openMeeting(event)
            }
        case .dismissMeeting(let eventID):
            performWithEvent(id: eventID) { event in
                environment.dismissEvent(event)
            }
        case .dismissNearestMeeting:
            if let event = nextEvent() {
                environment.dismissEvent(event)
            }
        case .undismissMeeting(let eventID):
            environment.undismissEvent(eventID)
        case .clearDismissedMeetings:
            environment.clearDismissedEvents()
        case .snoozeMeeting(let eventID, let action):
            scheduleSnooze(eventID: eventID, action: action)
        case .respondToEvent(let eventID, let response, let scope):
            respond(toEventID: eventID, with: response, scope: scope)
        case .loadRecurrenceRule(let eventID):
            loadRecurrenceRule(eventID: eventID)
        default:
            break
        }
    }

    private func handleExternalAction(_ action: AppAction) {
        switch action {
        case .onboardingCompleted(let provider):
            onboardingTask?.cancel()
            onboardingTask = Task { [weak self] in
                guard let self else { return }
                _ = await completeOnboarding(with: provider)
            }
        case .openRoute(let route):
            handleRoute(route)
        default:
            break
        }
    }

    private func handleRoute(_ route: AppRoute) {
        switch route {
        case .preferences:
            environment.openPreferences()
        case .oauthCallback(let url):
            environment.resumeOAuthFlow(url)
        case .unknown:
            break
        }
    }

    private func performWithEvent(id: String, perform: (MBEvent) -> Void) {
        guard let event = event(withID: id) else { return }
        perform(event)
    }

    private func reconcileNotificationsFromState() {
        let events = state.events
        notificationReconcileTask?.cancel()
        notificationReconcileTask = Task { [weak self] in
            guard !Task.isCancelled, let self else { return }
            await environment.reconcileNotifications(events)
        }
    }

    private func clearObsoleteDeliveredNotifications() {
        // Preserve the former .noUpcoming presentation rule: idle (no selected
        // calendars) and an event beyond the title threshold must not clear.
        guard environment.joinNotificationsEnabled(),
              !state.selectedCalendarIDs.isEmpty,
              // Until a refresh succeeds, no events means not loaded yet.
              state.providerHealth.lastSuccessfulRefresh != nil,
              nextEvent() == nil,
              !NotificationPlanner.keepsDelivered(
                  events: state.events.map(NotificationPlanningEvent.init(event:)),
                  dismissedEventIDs: Set(environment.eventSelectionSettings().dismissedEvents.map(\.id)),
                  now: environment.clock.now()
              ) else { return }
        environment.clearDeliveredNotifications()
    }

    private func resetProviderState(to provider: EventStoreProvider) {
        resetTimelineEvents(keepingShown: false)
        state.activeProvider = provider
        state.calendars = []
        state.events = []
        state.eventResponseErrors = [:]
    }

    private func beginProviderChange() -> Int {
        providerChangeGeneration += 1
        state.providerChangeInProgress = true
        return providerChangeGeneration
    }

    private func performProviderChange(
        to provider: EventStoreProvider,
        signOut: Bool,
        generation: Int
    ) async -> ProviderSelectionResult {
        let result = await environment.changeProvider(provider, signOut)
        guard generation == providerChangeGeneration else { return .cancelled }

        if result == .success {
            let (calendars, snapshotProvider) = environment.currentCalendarSnapshot()
            state.activeProvider = provider
            state.calendars = snapshotProvider == provider ? calendars : []
            state.events = []
            resetTimelineEvents(keepingShown: false)
        }
        state.providerChangeInProgress = false
        return result
    }

    private func scheduleRefresh() {
        refreshTask?.cancel()
        refreshTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            environment.triggerRefresh()
        }
    }

    private func updateRefreshIndicator(isRefreshing: Bool) {
        refreshIndicatorTask?.cancel()
        refreshIndicatorTask = nil
        if isRefreshing {
            if !state.isRefreshing { refreshIndicatorStart = environment.clock.now() }
            state.isRefreshing = true
            return
        }
        guard state.isRefreshing else { return }
        let shown = refreshIndicatorStart.map { environment.clock.now().timeIntervalSince($0) } ?? 0
        let remaining = Self.minimumRefreshIndicatorDuration - shown
        guard remaining > 0 else {
            state.isRefreshing = false
            return
        }
        refreshIndicatorTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: UInt64(remaining * Double(NSEC_PER_SEC)))
            guard let self, !Task.isCancelled else { return }
            state.isRefreshing = false
        }
    }

    private func scheduleSnooze(
        eventID: String,
        action: NotificationEventTimeAction
    ) {
        guard let event = event(withID: eventID) else { return }
        snoozeTasks[eventID]?.cancel()
        snoozeTasks[eventID] = Task { [weak self] in
            guard let self else { return }
            await environment.snoozeEvent(event, action)
        }
    }

    private func cancelPendingOperations() {
        refreshTask?.cancel()
        refreshTask = nil
        browseTask?.cancel()
        browseTask = nil
        prefetchTask?.cancel()
        prefetchTask = nil
        warmTask?.cancel()
        warmTask = nil
        refreshIndicatorTask?.cancel()
        refreshIndicatorTask = nil
        providerChangeTask?.cancel()
        providerChangeTask = nil
        providerChangeGeneration += 1
        state.providerChangeInProgress = false
        accountAuthorizationTask?.cancel()
        accountAuthorizationTask = nil
        accountAuthorizationGeneration += 1
        state.accountAuthorizationInProgress = false
        accountRemovalTasks.values.forEach { $0.cancel() }
        accountRemovalTasks.removeAll()
        onboardingTask?.cancel()
        onboardingTask = nil
        notificationReconcileTask?.cancel()
        notificationReconcileTask = nil
        snoozeTasks.values.forEach { $0.cancel() }
        snoozeTasks.removeAll()
        eventResponseTasks.values.forEach { $0.cancel() }
        eventResponseTasks.removeAll()
        cancellables.removeAll()
    }
}
