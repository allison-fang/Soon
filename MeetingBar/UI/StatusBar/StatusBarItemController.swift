//
//  StatusBarItemController.swift
//  MeetingBar
//
//  Created by Andrii Leitsius on 12.06.2020.
//  Copyright © 2020 Andrii Leitsius. All rights reserved.
//

import Cocoa
import Combine
import Defaults
import KeyboardShortcuts
import SwiftUI

enum MenuStyleConstants {
    static let defaultFontSize: CGFloat = 13
    static let appIconName = "menuBarIcon"
    static let calendarCheckmarkIconName = "iconCalendarCheckmark"
    static let calendarIconName = "iconCalendar"
    static let iconSize: NSSize = .init(width: 16, height: 16)
    static let updateBadgeSymbolName = "arrow.down.circle.fill"

    /// Loads a named asset; if the asset is missing or has been renamed,
    /// falls back to the bundle's runtime app icon and finally to a 1x1
    /// placeholder so the menu bar never crashes on a misconfigured Defaults
    /// value or a renamed asset.
    static func iconNamed(_ name: String) -> NSImage {
        if let image = NSImage(named: name) {
            return image
        }
        if let appIcon = NSImage(named: NSImage.applicationIconName) {
            return appIcon
        }
        return NSImage(size: NSSize(width: 1, height: 1))
    }

    /// Not a template, so the menu bar keeps its accent fill.
    static func updateBadge() -> NSImage? {
        let configuration = NSImage.SymbolConfiguration(pointSize: 13, weight: .regular)
            .applying(NSImage.SymbolConfiguration(paletteColors: [.white, .controlAccentColor]))
        let image = NSImage(
            systemSymbolName: updateBadgeSymbolName,
            accessibilityDescription: "status_bar_popover_update_available".loco()
        )?.withSymbolConfiguration(configuration)
        image?.isTemplate = false
        return image
    }
}

struct StatusBarDependencies {
    var states: AnyPublisher<AppState, Never> = Empty().eraseToAnyPublisher()
    var appState: @MainActor () -> AppState = { AppState() }
    var events: @MainActor () -> [MBEvent] = { [] }
    var send: @MainActor (AppAction) -> Void = { _ in }
    var openPreferences: @MainActor () -> Void = {}
    var updateNow: @MainActor () -> Void = {}
    var quit: @MainActor () -> Void = {}
}

/// creates the item in the system status bar, presents the timeline popover and controls the whole lifecycle.
@MainActor
final class StatusBarItemController {
    var statusItem: NSStatusItem!
    let popover = StatusBarPopoverController()

    /// Current event list, driven by the AppModel state.
    /// A non-nil `_eventsOverride` takes precedence (used by tests to inject
    /// events without wiring up the full app model chain).
    private var _eventsOverride: [MBEvent]?
    var events: [MBEvent] {
        get { _eventsOverride ?? dependencies.events() }
        set { _eventsOverride = newValue }
    }

    /// Hosting view used to render the stacked (time-under-title) layout. Kept
    /// around so successive updates reuse the same view (and its Auto Layout
    /// constraints) instead of re-adding a subview on every refresh.
    var stackedHostingView: NSHostingView<StatusBarStackedTitleView>?

    private var dependencies = StatusBarDependencies()
    /// Kept while Soon runs, so the popover reopens on the last day shown.
    private(set) var timelineDay: TimelineDay = .today

    private var cancellables = Set<AnyCancellable>()
    private var stateCancellable: AnyCancellable?

    init() {
        statusItem = NSStatusBar.system.statusItem(
            withLength: NSStatusItem.variableLength
        )

        statusItem.button?.target = self
        statusItem.button?.action = #selector(statusMenuBarAction)
        // Mouse down only: the popover toggles, so also acting on mouse up
        // would close it again within the same click.
        statusItem.button?.sendAction(on: [
            NSEvent.EventTypeMask.rightMouseDown, NSEvent.EventTypeMask.leftMouseDown
        ])

        // Temporary icon before app delegate setup
        statusItem.button?.image = MenuStyleConstants.iconNamed(MenuStyleConstants.appIconName)
        statusItem.button?.image?.size = MenuStyleConstants.iconSize
        statusItem.button?.imagePosition = .imageLeft

        popover.model.actions = popoverActions()
        popover.onClockTick = { [weak self] in self?.updateMenu() }
        popover.onClose = { [weak self] in self?.dependencies.send(.timelineRangeShown(nil)) }

        setupDefaultsObservers()
        setupKeyboardShortcuts()
    }

    private func setupDefaultsObservers() {
        // For all these keys, just redraw:
        Defaults.publisher(
            keys: .statusbarEventTitleLength, .eventTimeFormat,
            .eventTitleIconFormat, .showEventMaxTimeUntilEventThreshold,
            .showEventMaxTimeUntilEventEnabled,
            .timeFormat, .timelineZoom, .timelineAllDayExpanded, .weekStart,
            .pastEventsAppereance, .declinedEventsAppereance,
            .eventTitleFormat,
            .showCardGuests, .showCardDescription,
            .showDetailsDateAndTime, .showDetailsLocation,
            .showDetailsGuests, .showDetailsDescription,
            options: []
        )
        .receive(on: DispatchQueue.main)
        .sink { [weak self] _ in
            self?.updateTitle()
            self?.updateMenu()
        }
        .store(in: &cancellables)
    }

    private func setupKeyboardShortcuts() {
        KeyboardShortcuts.onKeyUp(for: .joinEventShortcut) {
            Task { @MainActor in self.joinNextMeeting() }
        }

        KeyboardShortcuts.onKeyUp(for: .openMenuShortcut) {
            Task { @MainActor in self.openMenu() }
        }

        KeyboardShortcuts.onKeyUp(for: .openClipboardShortcut, action: openLinkFromClipboard)

        KeyboardShortcuts.onKeyUp(for: .toggleMeetingTitleVisibilityShortcut) {
            Task { @MainActor in self.dependencies.send(.toggleMeetingTitleVisibility) }
        }
    }

    @objc
    func statusMenuBarAction(sender _: NSStatusItem) {
        let event = NSApp.currentEvent

        if event?.type == .rightMouseUp {
            // Right button click
            joinNextMeeting()
        } else if event == nil || event?.type == .leftMouseDown {
            if popover.isClosingClick(event) { return }
            openMenu()
        }
    }

    func openMenu() {
        guard !popover.isOpen else {
            popover.close(returnFocus: true)
            return
        }
        guard let button = statusItem.button else { return }

        dependencies.send(.timelineRangeShown(timelineRange))
        let state = menuState()
        popover.timeFormat = state.timeFormat
        popover.update(StatusBarPopoverPresenter.presentation(for: state, now: Date()))
        popover.open(relativeTo: button)
    }

    func configure(dependencies: StatusBarDependencies) {
        self.dependencies = dependencies
        stateCancellable = dependencies.states
            .removeDuplicates()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.updateTitle()
                self?.updateMenu()
            }
    }

    func updateTitle() {
        let now = Date()
        let presentation = StatusBarPresenter.presentation(
            nextEvent: events.nextEvent(settings: .current, now: now).map(StatusBarEventPresentationInput.init),
            settings: .current,
            now: now,
            calendar: statusBarCalendar()
        )

        renderStatusBar(presentation, showsUpdateBadge: dependencies.appState().availableUpdate != nil)
    }

    func renderStatusBar(_ presentation: StatusBarPresentation, showsUpdateBadge: Bool = false) {
        let badge = showsUpdateBadge ? MenuStyleConstants.updateBadge() : nil
        guard let button = statusItem.button else { return }

        button.image = nil
        button.title = ""
        button.attributedTitle = NSAttributedString(string: "")
        button.toolTip = nil
        button.setAccessibilityLabel(nil)
        button.setAccessibilityValue(nil)
        button.alignment = .center
        button.cell?.lineBreakMode = .byTruncatingTail

        // The stacked (time-under-title) layout is drawn by a SwiftUI hosting
        // view for crisp two-line rendering; every other layout uses the
        // button's own image + (attributed) title.
        if presentation.mode == .nextEvent, presentation.layout == .stacked,
           !presentation.title.isEmpty || !presentation.time.isEmpty {
            renderStackedTitle(presentation, badge: badge, button: button)
            return
        }

        removeStackedHostingView()

        switch presentation.icon {
        case .asset(let name):
            button.image = MenuStyleConstants.iconNamed(name)
            button.image?.size = MenuStyleConstants.iconSize
        case .meetingService(let service):
            button.image = getIconForMeetingService(service)
        case .none:
            break
        }
        button.imagePosition = button.image?.name() == "no_online_session" ? .noImage : .imageLeft

        if presentation.mode == .nextEvent {
            let title = StatusBarTitleRenderer.attributedTitle(for: presentation)
            button.attributedTitle = button.image != nil && button.imagePosition == .imageLeft && title.length > 0
                ? StatusBarTitleRenderer.addingIconGap(to: title)
                : title
            button.toolTip = presentation.tooltip
        }

        ensureStatusBarButtonIsVisible(button)

        if let badge {
            button.attributedTitle = StatusBarTitleRenderer.appendingBadge(badge, to: button.attributedTitle)
            button.toolTip = button.toolTip ?? "status_bar_popover_update_available".loco()
        }
    }

    /// Renders the stacked layout into an `NSHostingView` centered in the
    /// status button. Because the hosting view carries the whole visual (icon
    /// + both text lines), the button's own image/title are left empty and the
    /// status item is sized from the hosting view's intrinsic width.
    private func renderStackedTitle(
        _ presentation: StatusBarPresentation,
        badge: NSImage?,
        button: NSStatusBarButton
    ) {
        let rootView = StatusBarStackedTitleView(
            icon: stackedIcon(for: presentation.icon),
            title: presentation.title,
            time: presentation.time,
            style: presentation.titleStyle,
            badge: badge
        )

        let hostingView: NSHostingView<StatusBarStackedTitleView>
        if let existing = stackedHostingView {
            hostingView = existing
            hostingView.rootView = rootView
            hostingView.isHidden = false
        } else {
            hostingView = StatusBarStackedHostingView(rootView: rootView)
            hostingView.translatesAutoresizingMaskIntoConstraints = false
            button.addSubview(hostingView)
            NSLayoutConstraint.activate([
                hostingView.centerXAnchor.constraint(equalTo: button.centerXAnchor),
                hostingView.centerYAnchor.constraint(equalTo: button.centerYAnchor)
            ])
            stackedHostingView = hostingView
        }

        // Keep an empty (zero-size) image rather than clearing it to nil. A
        // status button that hosts a custom subview but has a nil image does
        // not pick up the menu bar's inactive-display dimming, so its content
        // stays bright on secondary monitors; an empty image keeps the button
        // in its normal image-drawing mode (matching how SpotMenu configures
        // its hosting-view status item) so the whole item dims like native ones.
        button.image = NSImage()
        button.imagePosition = .imageLeft
        button.toolTip = presentation.tooltip
        button.setAccessibilityLabel(presentation.tooltip ?? presentation.title)
        button.setAccessibilityValue(presentation.time)

        hostingView.layoutSubtreeIfNeeded()
        statusItem.length = hostingView.intrinsicContentSize.width
    }

    /// Resolves the icon shown alongside the stacked title. Returns `nil` for
    /// the "no icon" case and for the hidden `no_online_session` sentinel, so
    /// the hosting view simply omits the image.
    private func stackedIcon(for icon: StatusBarIcon) -> NSImage? {
        let image: NSImage?
        switch icon {
        case .asset(let name):
            let asset = MenuStyleConstants.iconNamed(name)
            asset.size = MenuStyleConstants.iconSize
            image = asset
        case .meetingService(let service):
            image = getIconForMeetingService(service)
        case .none:
            image = nil
        }
        return image?.name() == "no_online_session" ? nil : image
    }

    private func removeStackedHostingView() {
        guard stackedHostingView != nil else { return }
        stackedHostingView?.removeFromSuperview()
        stackedHostingView = nil
        statusItem.length = NSStatusItem.variableLength
    }

    private func ensureStatusBarButtonIsVisible(_ button: NSStatusBarButton) {
        // A set-but-suppressed image (imagePosition == .noImage, e.g. the
        // "no_online_session" sentinel) is not visible, so treat it the same as a
        // missing image — otherwise the status item can render completely blank.
        guard button.image == nil || button.imagePosition == .noImage,
              button.title.isEmpty,
              button.attributedTitle.string.isEmpty
        else { return }

        button.image = MenuStyleConstants.iconNamed(MenuStyleConstants.appIconName)
        button.image?.size = MenuStyleConstants.iconSize
        button.imagePosition = .imageLeft
    }

    /*
     * -----------------------
     * MARK: - POPOVER
     * ------------------------
     */

    func updateMenu() {
        guard popover.isOpen else { return }
        popover.update(popoverPresentation())
    }

    /// An event as the details panel shows it, for the full-screen alert.
    func eventPresentation(for event: MBEvent, now: Date = Date()) -> TimelineEventPresentation {
        StatusBarPopoverPresenter(state: menuState(now: now), now: now).event(event)
    }

    /// Opens the popover on the event's day with its details pinned.
    func showEvent(_ event: MBEvent) {
        let now = Date()
        timelineDay = .showing(event.startDate, now: now, calendar: .current)
        if popover.isOpen {
            dependencies.send(.timelineRangeShown(timelineRange))
            updateMenu()
        } else {
            openMenu()
        }
        // Waits for the popover's own first scroll to now.
        DispatchQueue.main.async { [weak self] in
            self?.popover.reveal(eventID: event.id)
        }
    }

    func popoverPresentation(now: Date = Date()) -> StatusBarPopoverPresentation {
        StatusBarPopoverPresenter.presentation(for: menuState(now: now), now: now)
    }

    private func menuState(now: Date = Date()) -> StatusBarMenuState {
        var appState = dependencies.appState()
        appState.events = events
        return StatusBarMenuState.make(from: appState, now: now, day: timelineDay)
    }

    private func popoverActions() -> StatusBarPopoverActions {
        StatusBarPopoverActions(
            join: { [weak self] event in
                self?.popover.close()
                self?.dependencies.send(.joinMeeting(eventID: event.id))
            },
            joinCandidate: { [weak self] candidate in
                self?.popover.close()
                MeetingOpener.open(
                    meetingLink: MeetingLink(service: candidate.service, url: candidate.url))
            },
            copyLink: { [weak self] event in
                self?.popover.close()
                self?.copyMeetingLink(of: event)
            },
            copyCandidate: { [weak self] candidate in
                self?.popover.close()
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(candidate.url.absoluteString, forType: .string)
            },
            loadDetails: { [weak self] event in
                self?.dependencies.send(.loadRecurrenceRule(eventID: event.id))
            },
            dismiss: { [weak self] event in self?.dismiss(event: event) },
            undismiss: { [weak self] event in
                self?.dependencies.send(.undismissMeeting(eventID: event.id))
            },
            respond: { [weak self] event, response, scope in
                self?.dependencies.send(.respondToEvent(eventID: event.id, response: response, scope: scope))
            },
            openInCalendar: { [weak self] url in
                self?.popover.close()
                url.openInDefaultBrowser()
            },
            openCalendarApp: { [weak self] app in
                guard let self else { return }
                popover.close()
                switch app {
                case .googleCalendar: dependencies.appState().googleCalendarURL.openInDefaultBrowser()
                case .calendar: openApplication(bundleIdentifier: "com.apple.iCal")
                }
            },
            performNotice: { [weak self] action in self?.perform(action) },
            refresh: { [weak self] in self?.dependencies.send(.refreshCalendars) },
            showPrevious: { [weak self] in self?.stepTimeline(by: -1) },
            showNext: { [weak self] in self?.stepTimeline(by: 1) },
            showToday: { [weak self] in
                self?.showTimelineDay(.today)
                DispatchQueue.main.async { self?.popover.model.scrollToNow() }
            },
            showMode: { [weak self] mode in
                Defaults[.timelineMode] = mode
                guard let self else { return }
                showTimelineDay(timelineDay)
            },
            openPreferences: { [weak self] in
                self?.popover.close()
                self?.dependencies.openPreferences()
            },
            updateNow: { [weak self] in
                self?.popover.close()
                self?.dependencies.updateNow()
            },
            quit: { [weak self] in
                self?.popover.close()
                self?.dependencies.quit()
            }
        )
    }

    /// Steps a day, or a week in week view.
    func stepTimeline(by steps: Int) {
        let days = steps * Defaults[.timelineMode].stepDays
        showTimelineDay(timelineDay.stepped(by: days, now: Date(), calendar: .current))
    }

    func showTimelineDay(_ day: TimelineDay) {
        timelineDay = day
        guard popover.isOpen else { return }
        dependencies.send(.timelineRangeShown(timelineRange))
        updateMenu()
    }

    private var timelineRange: DateInterval {
        timelineDay.range(
            in: Defaults[.timelineMode],
            now: Date(),
            calendar: Calendar.current.startingWeeks(on: Defaults[.weekStart])
        )
    }

    /*
     * -----------------------
     * MARK: - Actions
     * ------------------------
     */

    @objc
    func joinNextMeeting() {
        if let nextEvent = events.nextEvent(settings: .current, now: Date()) {
            dependencies.send(.joinMeeting(eventID: nextEvent.id))
        } else {
            AppMessageCenter.shared.post(.nextMeetingMissing)
        }
    }

    func dismiss(event: MBEvent) {
        dependencies.send(.dismissMeeting(eventID: event.id))
    }

    func copyMeetingLink(of event: MBEvent) {
        if let meetingLink = event.meetingLink {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(meetingLink.url.absoluteString, forType: .string)
        } else {
            AppMessageCenter.shared.post(.meetingLinkMissing(title: event.title))
        }
    }

    private func perform(_ action: StatusBarNoticeAction) {
        switch action {
        case .reconnect:
            popover.close()
            dependencies.send(.reconnectProvider)
        case .reconnectAccount(let id):
            popover.close()
            dependencies.send(.reconnectCalendarAccount(id))
        case .grantPermission:
            popover.close()
            // macOS lists an app in Privacy settings only after it has asked once.
            if EventKitReadAccessError.current() == .notDetermined {
                dependencies.send(.reconnectProvider)
            } else {
                NSWorkspace.shared.open(Links.calendarPreferences)
            }
        case .refresh:
            dependencies.send(.refreshCalendars)
        case .openPreferences:
            popover.close()
            dependencies.openPreferences()
        }
    }
}

@MainActor
enum StatusBarTitleRenderer {
    static func attributedTitle(for presentation: StatusBarPresentation) -> NSAttributedString {
        switch presentation.layout {
        case .none:
            return NSAttributedString(string: "")
        case .inline(let showTime):
            var eventTitle = presentation.title
            if showTime {
                eventTitle += " " + presentation.time
            }
            return NSAttributedString(
                string: eventTitle,
                attributes: titleAttributes(
                    style: presentation.titleStyle,
                    font: NSFont.systemFont(ofSize: MenuStyleConstants.defaultFontSize)
                )
            )
        case .stacked:
            // The stacked layout is rendered by `StatusBarStackedTitleView`
            // through an NSHostingView (see `StatusBarItemController`), so the
            // attributed title is intentionally empty here.
            return NSAttributedString(string: "")
        }
    }

    /// AppKit's default image-to-title gap reads cramped in the menu bar.
    static func addingIconGap(to title: NSAttributedString) -> NSAttributedString {
        let result = NSMutableAttributedString(
            string: "\u{2009}",
            attributes: title.attributes(at: 0, effectiveRange: nil)
        )
        result.append(title)
        return result
    }

    /// Trails whatever the item shows, so a meeting countdown keeps its place.
    static func appendingBadge(_ badge: NSImage, to title: NSAttributedString) -> NSAttributedString {
        let font = NSFont.systemFont(ofSize: MenuStyleConstants.defaultFontSize)
        let attachment = NSTextAttachment()
        attachment.image = badge
        attachment.bounds = NSRect(
            x: 0,
            y: ((font.capHeight - badge.size.height) / 2).rounded(),
            width: badge.size.width,
            height: badge.size.height
        )
        let result = NSMutableAttributedString(attributedString: title)
        result.append(NSAttributedString(string: "\u{2009}", attributes: [.font: font]))
        result.append(NSAttributedString(attachment: attachment))
        return result
    }

    private static func titleAttributes(
        style: StatusBarTitleStyle,
        font: NSFont
    ) -> [NSAttributedString.Key: Any] {
        var attributes: [NSAttributedString.Key: Any] = [
            .font: font
        ]
        switch style {
        case .normal:
            break
        case .inactive:
            attributes[.foregroundColor] = NSColor.disabledControlTextColor
        case .underlined:
            attributes[.underlineStyle] =
                NSUnderlineStyle.single.rawValue
                | NSUnderlineStyle.patternDot.rawValue
                | NSUnderlineStyle.byWord.rawValue
        }
        return attributes
    }
}

private func statusBarCalendar() -> Calendar {
    var calendar = Calendar.current
    calendar.locale = I18N.instance.locale
    return calendar
}

enum NextEventState {
    case none
    case afterThreshold(MBEvent)
    case nextEvent(MBEvent)
}
