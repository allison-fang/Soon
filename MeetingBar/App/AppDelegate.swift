//
//  AppDelegate.swift
//  MeetingBar
//
//  Created by Andrii Leitsius on 24.04.2020.
//  Copyright © 2020 Andrii Leitsius. All rights reserved.
//

import AppKit
import Combine
import Defaults
import KeyboardShortcuts
import UserNotifications

@MainActor
@main
class AppDelegate: NSObject, NSApplicationDelegate {
    var statusBarItem: StatusBarItemController!
    var calendarSync: CalendarSync!
    let notificationScheduler = NotificationScheduler()
    let snoozeService = SnoozeService()
    private var notificationCenterDelegate: NotificationCenterDelegate?
    private var notificationActionHandler: NotificationActionHandler?
    private(set) var appModel: AppModel?
    private let lifecycleObserver = LifecycleObserver()
    private let urlHandler = URLHandler()
    private let windowCoordinator = WindowCoordinator()
    private let updateChecker = UpdateChecker.live()
    private lazy var updateInstaller = UpdateInstaller.live(currentVersion: updateChecker.currentVersion)
    private var updateSubscription: AnyCancellable?

    private var launchTask: Task<Void, Never>?
    private var reopenRequestedDuringLaunch = false
    private var notificationSetupTask: Task<Void, Never>?
    private var statusLoopTask: Task<Void, Never>?

    func applicationDidFinishLaunching(_: Notification) {
        // When launched as a test host, skip the entire launch flow so tests
        // don't trigger onboarding, status bar setup, or calendar sync.
        guard !AppMessageCenter.shouldSuppressSystemUI() else { return }

        // Icon-only buttons rely on tooltips; AppKit's default wait is about a second.
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": 50])

        // Migrate legacy per-provider browser keys → providerBrowsers map
        MeetingOpenPreferencesMigration.migrateDefaultsIfNeeded()
        MeetingOpenPreferencesMigration.migrateToPerServiceListIfNeeded()
        StatusBarTitleFormatMigration.migrateDefaultsIfNeeded()
        EventAppearanceMigration.migrateDefaultsIfNeeded()
        NotificationRuleMigration.migrateDefaultsIfNeeded()

        // Handle windows closing closing
        NotificationCenter.default.addObserver(
            self, selector: #selector(AppDelegate.windowClosed),
            name: NSWindow.willCloseNotification, object: nil
        )
        //

        if let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String {
            Defaults[.appVersion] = appVersion
        }

        statusBarItem = StatusBarItemController()

        NSAppleEventManager.shared().setEventHandler(
            self,
            andSelector: #selector(AppDelegate.handleURLEvent(getURLEvent:replyEvent:)),
            forEventClass: AEEventClass(kInternetEventClass),
            andEventID: AEEventID(kAEGetURL)
        )

        AppSettings.preselectFirstRunProviderIfNeeded()

        startLaunch { [weak self] in
            guard let self else { return }
            let manager = await CalendarSync()
            guard !Task.isCancelled else {
                manager.stop()
                return
            }
            calendarSync = manager
            if Defaults[.onboardingCompleted] {
                setup()
            } else {
                setup(triggerInitialRefresh: false)
                presentOnboardingWindow()
            }
        }
    }

    /// Owns launch initialization and the handoff of reopen requests received
    /// while initialization is suspended. The operation is injectable for tests.
    func startLaunch(initialization: @escaping @MainActor () async -> Void) {
        guard launchTask == nil else { return }
        launchTask = Task { [weak self] in
            await initialization()
            guard let self, !Task.isCancelled else { return }
            if reopenRequestedDuringLaunch {
                reopenRequestedDuringLaunch = false
                handleReopen()
            }
            launchTask = nil
        }
    }

    func applicationShouldHandleReopen(_: NSApplication, hasVisibleWindows _: Bool) -> Bool {
        // Reopening a menu-bar agent is an escape hatch when its status item
        // is hidden. Do not wait for all windows to disappear before routing it.
        if launchTask != nil {
            reopenRequestedDuringLaunch = true
        } else {
            handleReopen()
        }
        return false // WindowCoordinator handled presentation; skip AppKit's default.
    }

    private func handleReopen() {
        if Defaults[.onboardingCompleted] {
            openPreferencesWindow(nil)
        } else {
            presentOnboardingWindow()
        }
    }

    /// Opens the first-run setup window from the cold-launch path when setup is
    /// incomplete.
    func presentOnboardingWindow() {
        guard let appModel else { return }
        windowCoordinator.openOnboardingWindow(
            appModel: appModel,
            onComplete: { [weak appModel] provider in
                guard let appModel else {
                    return .failed("Application state is unavailable")
                }
                let result = await appModel.completeOnboarding(with: provider)
                if result == .success {
                    appModel.handleLaunch()
                }
                return result
            }
        )
    }

    func setup(triggerInitialRefresh: Bool = true) {
        guard appModel == nil else { return }
        let env = AppEnvironment.live(
            calendarSync: calendarSync,
            notificationScheduler: notificationScheduler,
            snoozeService: snoozeService,
            openPreferences: { [weak self] in
                self?.openPreferencesWindow(nil)
            },
            resumeOAuthFlow: { [weak self] url in
                guard let calendarSync = self?.calendarSync else { return }
                calendarSync.repository.resumeAuthorizationFlow(with: url)
            }
        )
        let model = AppModel(environment: env)
        appModel = model
        AppRuntimeBridge.shared.install(appModel: model)

        let actionHandler = NotificationActionHandler(
            isScreenLocked: { [weak model] in model?.state.screenIsLocked ?? false },
            showFullscreen: { [weak self] event, trigger in
                guard let self else { return }
                windowCoordinator.openFullscreenNotificationWindow(
                    event: statusBarItem.eventPresentation(for: event),
                    trigger: trigger,
                    onViewEvent: { [weak self] in self?.statusBarItem.showEvent($0) }
                )
            }
        )
        notificationActionHandler = actionHandler
        notificationScheduler.setActionSink(actionHandler)

        statusBarItem.configure(dependencies: StatusBarDependencies(
            states: model.$state.eraseToAnyPublisher(),
            appState: { [weak model] in model?.state ?? AppState() },
            events: { [weak model] in model?.state.events ?? [] },
            send: { [weak model] action in model?.send(action) },
            openPreferences: { [weak self] in self?.openPreferencesWindow(nil) },
            updateNow: { [weak self] in self?.updateNow() },
            quit: { [weak self] in self?.quit(nil) }
        ))

        let ncDelegate = NotificationCenterDelegate { [weak model] response in
            model?.send(.notificationResponse(response))
        }
        notificationCenterDelegate = ncDelegate
        UNUserNotificationCenter.current().delegate = ncDelegate
        notificationSetupTask = Task { @MainActor [weak self] in
            await ensureNotificationAuthorization()
            guard !Task.isCancelled else { return }
            registerNotificationCategories()
            self?.notificationSetupTask = nil
        }

        startAsyncLoops()

        lifecycleObserver.onScreenLocked = { [weak self] in
            self?.appModel?.handleScreenLock()
        }
        lifecycleObserver.onScreenUnlocked = { [weak self] in
            self?.appModel?.handleScreenUnlock()
        }
        lifecycleObserver.onDidWake = { [weak self] in
            self?.appModel?.handleWake()
            self?.updateChecker.handleWake()
        }
        lifecycleObserver.onNetworkBecameReachable = { [weak self] in
            self?.appModel?.handleNetworkBecameReachable()
            self?.updateChecker.handleNetworkBecameReachable()
        }
        lifecycleObserver.onSystemClockChanged = { [weak self] in
            self?.handleSystemClockChange()
        }
        lifecycleObserver.onTimezoneChanged = { [weak self] in
            self?.handleTimezoneChange()
        }
        lifecycleObserver.onDayChanged = { [weak self] in
            self?.appModel?.handleDayChange()
        }
        lifecycleObserver.start()

        updateSubscription = updateChecker.$availableUpdate
            .removeDuplicates()
            .sink { [weak model] update in model?.send(.availableUpdateChanged(update)) }
        updateChecker.start()

        if triggerInitialRefresh {
            model.handleLaunch()
        }
    }

    /*
     * -----------------------
     * MARK: - Scheduled tasks
     * ------------------------
     */
    private func startAsyncLoops() {
        statusLoopTask?.cancel()

        // Redraw status bar item on hh:mm:00
        statusLoopTask = Task(priority: .utility) { [weak self] in
            while let self, !Task.isCancelled {
                // Compute now & next minute boundary
                let now = Date()
                let calendar = Calendar.current
                let nextMinute = calendar.nextDate(
                    after: now,
                    matching: DateComponents(second: 0),
                    matchingPolicy: .nextTime
                )!

                // Sleep until that boundary
                let interval = nextMinute.timeIntervalSince(now)
                do {
                    try await Task.sleep(
                        nanoseconds: UInt64(max(interval, 0) * Double(NSEC_PER_SEC))
                    )
                } catch {
                    return
                }

                // Advance time-derived state; rendering and notification cleanup observe it.
                await MainActor.run {
                    self.appModel?.handleMinuteTick()
                }
            }
        }
    }

    private func handleSystemClockChange() {
        appModel?.handleSystemClockChange()
        startAsyncLoops()
    }

    private func handleTimezoneChange() {
        appModel?.handleTimezoneChange()
        startAsyncLoops()
    }

    /*
     * -----------------------
     * MARK: - Windows
     * ------------------------
     */

    @objc
    func openPreferencesWindow(_: NSStatusBarButton?) {
        windowCoordinator.openPreferencesWindow(
            appModel: appModel,
            calendarSync: calendarSync,
            updateChecker: updateChecker,
            updateInstaller: updateInstaller
        )
    }

    /// Settings shows the install's progress, or the install command when
    /// this copy can't update itself.
    private func updateNow() {
        if let update = updateChecker.availableUpdate {
            updateInstaller.install(update)
        }
        windowCoordinator.openPreferencesWindow(
            appModel: appModel,
            calendarSync: calendarSync,
            updateChecker: updateChecker,
            updateInstaller: updateInstaller,
            tab: .general
        )
    }

    /// Target of the app menu's Hide item (⌘H). AppKit disables its own
    /// `hide:` for accessory (`LSUIElement`) apps, though hiding still works.
    @IBAction
    func hideApplication(_ sender: Any?) {
        NSApp.hide(sender)
    }

    @objc
    func windowClosed(notification: NSNotification) {
        let window = notification.object as? NSWindow
        windowCoordinator.handleWindowClosed(
            window,
            onboardingCompleted: Defaults[.onboardingCompleted],
            onIncompleteOnboardingClosed: { [weak self] in
                guard let self else { return }
                NSApplication.shared.terminate(self)
            }
        )
    }

    /*
     * -----------------------
     * MARK: - Actions
     * ------------------------
     */

    @objc
    func handleURLEvent(
        getURLEvent event: NSAppleEventDescriptor, replyEvent _: NSAppleEventDescriptor
    ) {
        if let string = event.paramDescriptor(forKeyword: keyDirectObject)?.stringValue,
            let url = URL(string: string) {
            appModel?.send(.openRoute(urlHandler.route(for: url)))
        }
    }

    @objc
    func quit(_: Any?) {
        statusLoopTask?.cancel()
        NSApplication.shared.terminate(self)
    }

    func applicationWillTerminate(_: Notification) {
        launchTask?.cancel()
        launchTask = nil
        notificationSetupTask?.cancel()
        notificationSetupTask = nil
        statusLoopTask?.cancel()
        statusLoopTask = nil
        lifecycleObserver.stop()
        updateChecker.stop()
        updateInstaller.stop()
        updateSubscription = nil
        appModel?.handleWillTerminate()
        notificationScheduler.stop()
        calendarSync?.stop()
    }
}
