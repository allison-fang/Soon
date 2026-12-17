//
//  StatusBarPopoverController.swift
//  MeetingBar
//

import AppKit
import Defaults
import SwiftUI

/// A borderless panel that can take key status without activating the app.
final class StatusBarPanel: NSPanel {
    var onCancel: (() -> Void)?
    var onKeyDown: ((NSEvent) -> Bool)?
    var onKeyEquivalent: ((NSEvent) -> Bool)?

    private let acceptsKey: Bool

    init(acceptsKey: Bool) {
        self.acceptsKey = acceptsKey
        super.init(
            contentRect: .zero,
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        isFloatingPanel = true
        level = .popUpMenu
        hidesOnDeactivate = false
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        isReleasedWhenClosed = false
        animationBehavior = .none
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient, .ignoresCycle]
    }

    override var canBecomeKey: Bool { acceptsKey }
    override var canBecomeMain: Bool { false }

    override func cancelOperation(_: Any?) {
        onCancel?()
    }

    override func keyDown(with event: NSEvent) {
        if onKeyDown?(event) != true {
            super.keyDown(with: event)
        }
    }

    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        onKeyEquivalent?(event) == true || super.performKeyEquivalent(with: event)
    }
}

/// The details panel is never key, so its first click must reach its buttons.
final class StatusBarPanelHostingView<Content: View>: NSHostingView<Content> {
    override func acceptsFirstMouse(for _: NSEvent?) -> Bool { true }
}

enum StatusBarPopoverKey {
    static let returnKey: UInt16 = 36
    static let tab: UInt16 = 48
    static let escape: UInt16 = 53
    static let keypadEnter: UInt16 = 76
    static let leftArrow: UInt16 = 123
    static let rightArrow: UInt16 = 124
    static let downArrow: UInt16 = 125
    static let upArrow: UInt16 = 126
}

@MainActor
final class StatusBarPopoverController {
    static let cornerRadius: CGFloat = 12
    private static let detailsMaxHeight: CGFloat = 560
    private static let chromeHeight: CGFloat = 160
    private static let clockInterval: TimeInterval = 30
    private static let showDetailsDelay: TimeInterval = 0.2
    private static let switchDetailsDelay: TimeInterval = 0.12
    private static let hideDetailsDelay: TimeInterval = 0.25

    let model = StatusBarPopoverModel()

    var onClose: () -> Void = {}
    var onClockTick: () -> Void = {}
    var timeFormat: TimeFormat = .military

    private var panel: StatusBarPanel?
    private var hostingView: NSView?
    private var detailsPanel: StatusBarPanel?
    private var detailsEvent: TimelineEventPresentation?
    /// The card the details sit beside.
    private var detailsCardID: String?
    /// Set by clicking a card: its details stay open while the pointer moves
    /// elsewhere, until a click away or on the same card.
    private var pinnedEventID: String? {
        didSet { model.pinnedEventID = pinnedEventID }
    }
    private var hoveredCard: TimelineCardKey?
    private var responseDraft: EventResponseDraft?
    private var pendingDetailsChange: DispatchWorkItem?
    /// When the popover last closed, by the event clock.
    private var closeTime: TimeInterval?
    /// Set when a press on the status item closed the popover from outside.
    private var closedByItemPress = false
    private var monitors: [Any] = []
    private var observers: [NSObjectProtocol] = []
    private var clock: Timer?
    private weak var anchorButton: NSStatusBarButton?

    var isOpen: Bool { panel != nil }

    private let metrics = TimelineMetrics()

    init() {
        model.onEventHover = { [weak self] card, isHovering in
            self?.eventHoverChanged(card, isHovering: isHovering)
        }
        model.onEventClick = { [weak self] card in
            self?.eventClicked(card)
        }
        model.onZoom = { Defaults[.timelineZoom] = $0 }
        model.onAllDayExpanded = { Defaults[.timelineAllDayExpanded] = $0 }
    }

    func update(_ presentation: StatusBarPopoverPresentation) {
        let zoomChanged = presentation.zoom != model.presentation.zoom
        let old = model.presentation
        let dayChanged = old.mode != presentation.mode || old.title != presentation.title
            || old.days.allSatisfy(\.timedEvents.isEmpty) != presentation.days.allSatisfy(\.timedEvents.isEmpty)
        model.presentation = presentation
        guard isOpen else { return }
        refitPanel()
        refreshDetails()
        if zoomChanged || dayChanged {
            DispatchQueue.main.async { [weak self] in self?.model.scrollToNow() }
        }
    }

    // MARK: - Showing

    func open(relativeTo button: NSStatusBarButton) {
        guard panel == nil,
              let buttonWindow = button.window,
              let screen = buttonWindow.screen ?? NSScreen.main
        else { return }

        anchorButton = button
        model.maxTimelineHeight = min(
            metrics.maxTimelineHeight,
            screen.visibleFrame.height - Self.chromeHeight
        )

        let hosting = StatusBarPanelHostingView(rootView: StatusBarPopoverView(model: model))
        let panel = StatusBarPanel(acceptsKey: true)
        panel.contentView = Self.container(for: hosting)
        panel.onCancel = { [weak self] in self?.close(returnFocus: true) }
        panel.onKeyDown = { [weak self] in self?.handleKeyDown($0) ?? false }
        panel.onKeyEquivalent = { [weak self] in self?.handleKeyEquivalent($0) ?? false }

        self.panel = panel
        hostingView = hosting
        refitPanel()
        // AppKit shows `.help` tooltips only while the app is active.
        NSApp.activate(ignoringOtherApps: true)
        panel.makeKeyAndOrderFront(nil)
        // Waits for the first layout pass, and for the button's own mouse
        // tracking, which clears its highlight.
        DispatchQueue.main.async { [weak self, weak button] in
            self?.model.scrollToNow()
            button?.highlight(true)
        }
        startMonitoring(panel)
    }

    /// `returnFocus` hands activation back to the previous app when nothing
    /// else will take it, such as on Escape or a second click on the status item.
    func close(returnFocus: Bool = false) {
        guard let panel else { return }
        pendingDetailsChange?.cancel()
        pendingDetailsChange = nil
        hideDetails()
        stopMonitoring()

        panel.orderOut(nil)
        self.panel = nil
        closeTime = ProcessInfo.processInfo.systemUptime
        hostingView = nil
        hoveredCard = nil
        model.hoveredEventID = nil
        model.highlightedEventID = nil
        model.removeAllAnchors()
        anchorButton?.highlight(false)
        anchorButton = nil
        onClose()
        if returnFocus {
            NSApp.deactivate()
        }
    }

    private func refitPanel() {
        guard let panel, let hostingView, let screen = currentScreen else { return }
        hostingView.layoutSubtreeIfNeeded()
        let frame = StatusBarPopoverPlacement.popoverFrame(
            size: hostingView.fittingSize,
            button: anchorFrame,
            visible: screen.visibleFrame
        )
        panel.setFrame(frame, display: true)
        panel.invalidateShadow()
    }

    private var anchorFrame: NSRect {
        guard let button = anchorButton, let window = button.window else { return .zero }
        return window.convertToScreen(button.convert(button.bounds, to: nil))
    }

    private var currentScreen: NSScreen? {
        anchorButton?.window?.screen ?? NSScreen.main
    }

    private static func container(for content: NSView) -> NSView {
        let effect = NSVisualEffectView()
        effect.material = .popover
        effect.blendingMode = .behindWindow
        effect.state = .active
        effect.maskImage = roundedMask(radius: cornerRadius)

        content.translatesAutoresizingMaskIntoConstraints = false
        effect.addSubview(content)
        NSLayoutConstraint.activate([
            content.leadingAnchor.constraint(equalTo: effect.leadingAnchor),
            content.trailingAnchor.constraint(equalTo: effect.trailingAnchor),
            content.topAnchor.constraint(equalTo: effect.topAnchor),
            content.bottomAnchor.constraint(equalTo: effect.bottomAnchor)
        ])
        return effect
    }

    private static func roundedMask(radius: CGFloat) -> NSImage {
        let edge = radius * 2 + 1
        let image = NSImage(size: NSSize(width: edge, height: edge), flipped: false) { rect in
            NSColor.black.setFill()
            NSBezierPath(roundedRect: rect, xRadius: radius, yRadius: radius).fill()
            return true
        }
        image.capInsets = NSEdgeInsets(top: radius, left: radius, bottom: radius, right: radius)
        image.resizingMode = .stretch
        return image
    }

    // MARK: - Dismissal

    private func startMonitoring(_ panel: NSPanel) {
        let closeOnOutsideClick: NSEvent.EventTypeMask = [.leftMouseDown, .rightMouseDown]

        if let global = NSEvent.addGlobalMonitorForEvents(
            matching: closeOnOutsideClick,
            handler: { [weak self] _ in
                MainActor.assumeIsolated { self?.closeFromOutside() }
            }
        ) {
            monitors.append(global)
        }
        if let local = NSEvent.addLocalMonitorForEvents(
            matching: closeOnOutsideClick,
            handler: { [weak self] event in
                nonisolated(unsafe) let click = event
                MainActor.assumeIsolated {
                    guard let self else { return }
                    if self.isOutsideClick(click) {
                        self.closeFromOutside()
                    } else if click.window === self.panel {
                        self.unpinOnClickAway()
                    }
                }
                return event
            }
        ) {
            monitors.append(local)
        }

        let center = NotificationCenter.default
        observers = [
            center.addObserver(
                forName: NSWindow.didResignKeyNotification,
                object: panel,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.closeFromOutside() }
            },
            center.addObserver(
                forName: NSApplication.didChangeScreenParametersNotification,
                object: nil,
                queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.close() }
            }
        ]

        clock = Timer.scheduledTimer(withTimeInterval: Self.clockInterval, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.onClockTick() }
        }
    }

    private func stopMonitoring() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        clock?.invalidate()
        clock = nil
    }

    /// Whether `event` is the status item click that just closed the popover.
    /// On macOS 26 the menu bar is drawn by Control Center, so a click on the
    /// item can reach the outside-click monitor, or take key status from the
    /// panel, before the item's action runs on that same click.
    ///
    /// On macOS 27 the item's mouse-down reaches the app tens of milliseconds
    /// after the panel resigned key, stamped later than the close, so the
    /// event clock alone misses it. A close while the mouse is down on the
    /// item is recorded and answers the next action once.
    func isClosingClick(_ event: NSEvent?) -> Bool {
        guard let closeTime else { return false }
        if closedByItemPress {
            closedByItemPress = false
            if StatusBarPopoverPlacement.isActionForItemPress(
                actionTime: ProcessInfo.processInfo.systemUptime, closeTime: closeTime
            ) {
                return true
            }
        }
        guard let event else { return false }
        return StatusBarPopoverPlacement.closedDuringClick(clickTime: event.timestamp, closeTime: closeTime)
    }

    /// Closes for a click or focus change outside the popover, noting whether
    /// that was a press on the status item, whose action follows.
    private func closeFromOutside() {
        let onItem = NSEvent.pressedMouseButtons != 0
            && StatusBarPopoverPlacement.isOnStatusItem(NSEvent.mouseLocation, button: anchorFrame)
        close()
        closedByItemPress = onItem
    }

    private func isOutsideClick(_ event: NSEvent) -> Bool {
        // The status button toggles the popover itself; closing here too would
        // reopen it on the same click.
        event.window !== panel
            && event.window !== detailsPanel
            && event.window !== anchorButton?.window
    }

    // MARK: - Details

    private func eventHoverChanged(_ card: TimelineCardKey, isHovering: Bool) {
        guard isHovering != (hoveredCard == card) else { return }
        let id = card.eventID
        hoveredCard = isHovering ? card : nil
        model.hoveredEventID = hoveredCard?.eventID
        guard pinnedEventID == nil else { return }

        if isHovering {
            model.highlightedEventID = id
            let delay = detailsPanel == nil ? Self.showDetailsDelay : Self.switchDetailsDelay
            scheduleDetailsChange(after: delay) { [weak self] in
                self?.showDetails(eventID: id, cardID: card.cardID)
            }
        } else if model.highlightedEventID == id {
            scheduleDetailsChange(after: Self.hideDetailsDelay) { [weak self] in
                self?.hideDetails()
                self?.model.highlightedEventID = nil
            }
        }
    }

    private func eventClicked(_ card: TimelineCardKey) {
        let id = card.eventID
        pendingDetailsChange?.cancel()
        if pinnedEventID == id {
            hideDetails()
            return
        }
        model.highlightedEventID = id
        showDetails(eventID: id, cardID: card.cardID)
        if detailsEvent?.id == id {
            pinnedEventID = id
        }
    }

    /// Card clicks pin or unpin themselves; any other click in the timeline
    /// lets go.
    private func unpinOnClickAway() {
        guard pinnedEventID != nil, hoveredCard == nil else { return }
        hideDetails()
        model.highlightedEventID = nil
    }

    private func detailsHoverChanged(isHovering: Bool) {
        if isHovering {
            pendingDetailsChange?.cancel()
        } else if pinnedEventID == nil {
            scheduleDetailsChange(after: Self.hideDetailsDelay) { [weak self] in
                self?.hideDetails()
                self?.model.highlightedEventID = nil
            }
        }
    }

    private func scheduleDetailsChange(
        after delay: TimeInterval,
        _ change: @escaping @MainActor () -> Void
    ) {
        pendingDetailsChange?.cancel()
        let work = DispatchWorkItem { MainActor.assumeIsolated { change() } }
        pendingDetailsChange = work
        DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
    }

    private func refreshDetails() {
        guard let detailsEvent else { return }
        guard let event = model.presentation.events.first(where: { $0.id == detailsEvent.id }) else {
            hideDetails()
            return
        }
        // The clock ticks while the panel is read; rebuilding it would reset its scroll.
        if event != detailsEvent {
            showDetails(eventID: event.id, cardID: detailsCardID)
        }
    }

    private func showDetails(eventID: String, cardID: String? = nil) {
        let cardID = cardID ?? eventID
        guard let panel,
              let screen = currentScreen,
              let event = model.presentation.events.first(where: { $0.id == eventID }),
              let anchor = (model.anchor(id: cardID) ?? model.anchor(id: eventID))?.screenFrame
        else { return }
        model.actions.loadDetails(event.event)

        if responseDraft?.eventID != eventID {
            responseDraft = nil
        }
        let metrics = metrics
        let content = EventDetailsView(
            event: event,
            metrics: metrics,
            timeFormat: timeFormat,
            actions: model.actions,
            visibility: model.presentation.detailsVisibility,
            responseDraft: responseDraft,
            onResponseDraftChange: { [weak self] draft in
                self?.responseDraftChanged(draft, eventID: eventID, cardID: cardID)
            }
        )
        let fitted = content.fitted(
            maxHeight: min(Self.detailsMaxHeight, screen.visibleFrame.height - 16)
        )
        let root = EventDetailsContainer(
            content: fitted.view,
            color: event.event.displayColor,
            outlineWidth: metrics.detailsOutlineWidth,
            onHover: { [weak self] in self?.detailsHoverChanged(isHovering: $0) }
        )
        let details = detailsPanel ?? makeDetailsPanel()
        details.contentView = Self.container(for: StatusBarPanelHostingView(rootView: root))
        details.setFrame(
            StatusBarPopoverPlacement.detailsFrame(
                size: CGSize(width: metrics.detailsWidth, height: fitted.height),
                anchor: anchor,
                popover: panel.frame,
                visible: screen.visibleFrame
            ),
            display: true
        )
        details.invalidateShadow()
        details.orderFront(nil)
        detailsEvent = event
        detailsCardID = cardID
    }

    /// Scrolls to an event and pins its details, as a click on its card would.
    func reveal(eventID: String) {
        guard isOpen, model.presentation.events.contains(where: { $0.id == eventID }) else { return }
        if !model.presentation.visibleEvents.contains(where: { $0.id == eventID }) {
            model.presentation.allDayExpanded = true
            model.onAllDayExpanded(true)
        }
        pendingDetailsChange?.cancel()
        hideDetails()
        model.highlightedEventID = eventID
        let topInset = pinnedHeaderHeight(above: eventID)
        if let offset = metrics.scrollOffset(toShow: eventID, in: model.presentation) {
            model.scroll(toOffset: offset)
        }
        // The card, and so its anchor, exists only once scrolled near.
        DispatchQueue.main.async { [weak self] in
            guard let self, let anchor = model.anchor(id: eventID) else { return }
            anchor.scrollIntoView(topInset: topInset)
            showDetails(eventID: eventID)
            if detailsEvent?.id == eventID {
                pinnedEventID = eventID
            }
        }
    }

    /// The card resizes the panel, so it is rebuilt and refitted. An open
    /// card pins the details, so moving the pointer away can't lose it.
    private func responseDraftChanged(_ draft: EventResponseDraft?, eventID: String, cardID: String?) {
        pendingDetailsChange?.cancel()
        responseDraft = draft
        if draft != nil {
            pinnedEventID = eventID
        }
        showDetails(eventID: eventID, cardID: cardID)
    }

    private func makeDetailsPanel() -> StatusBarPanel {
        let details = StatusBarPanel(acceptsKey: false)
        detailsPanel = details
        return details
    }

    private func hideDetails() {
        detailsPanel?.orderOut(nil)
        detailsPanel = nil
        detailsEvent = nil
        detailsCardID = nil
        pinnedEventID = nil
        responseDraft = nil
    }

    // MARK: - Keyboard

    /// Like a menu, the panel ignores other typing instead of beeping. Tab
    /// stays with AppKit so Full Keyboard Access can reach the buttons.
    private func handleKeyDown(_ event: NSEvent) -> Bool {
        switch event.keyCode {
        case StatusBarPopoverKey.downArrow:
            moveHighlight(by: 1)
        case StatusBarPopoverKey.upArrow:
            moveHighlight(by: -1)
        case StatusBarPopoverKey.leftArrow:
            model.actions.showPrevious()
        case StatusBarPopoverKey.rightArrow:
            model.actions.showNext()
        case StatusBarPopoverKey.escape:
            if let eventID = responseDraft?.eventID {
                responseDraftChanged(nil, eventID: eventID, cardID: detailsCardID)
            } else {
                close()
            }
        case StatusBarPopoverKey.returnKey, StatusBarPopoverKey.keypadEnter:
            if let event = highlightedEvent, event.canJoin {
                model.actions.join(event.event)
            }
        case StatusBarPopoverKey.tab:
            return false
        default:
            guard event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty else { return true }
            switch event.charactersIgnoringModifiers?.lowercased() {
            case "t": model.actions.showToday()
            case "d": model.actions.showMode(.day)
            case "w": model.actions.showMode(.week)
            default: break
            }
        }
        return true
    }

    private func handleKeyEquivalent(_ event: NSEvent) -> Bool {
        let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        // ⌘+ needs Shift on most layouts.
        if modifiers == [.command, .shift], event.charactersIgnoringModifiers == "+" {
            zoom(to: model.presentation.zoom.zoomedIn)
            return true
        }
        guard modifiers == .command else { return false }
        switch event.charactersIgnoringModifiers {
        case ",":
            model.actions.openPreferences()
        case "q":
            model.actions.quit()
        case "r":
            model.actions.refresh()
        case "=", "+":
            zoom(to: model.presentation.zoom.zoomedIn)
        case "-":
            zoom(to: model.presentation.zoom.zoomedOut)
        case "0":
            Defaults.reset(.timelineZoom)
        default:
            return false
        }
        return true
    }

    private func zoom(to zoom: TimelineZoom?) {
        guard let zoom else { return }
        model.onZoom(zoom)
    }

    private var highlightedEvent: TimelineEventPresentation? {
        model.presentation.events.first { $0.id == model.highlightedEventID }
    }

    private func pinnedHeaderHeight(above eventID: String) -> CGFloat {
        metrics.headerHeight(above: eventID, in: model.presentation)
    }

    private func moveHighlight(by step: Int) {
        let events = model.presentation.visibleEvents
        guard !events.isEmpty else { return }
        pinnedEventID = nil

        let index: Int
        if let current = events.firstIndex(where: { $0.id == model.highlightedEventID }) {
            index = min(max(current + step, 0), events.count - 1)
        } else {
            index = events.firstIndex(where: \.isNext) ?? 0
        }

        let id = events[index].id
        model.highlightedEventID = id
        model.hoveredEventID = id
        let topInset = pinnedHeaderHeight(above: id)
        if let anchor = model.anchor(id: id) {
            anchor.scrollIntoView(topInset: topInset)
        } else if let offset = metrics.scrollOffset(toShow: id, in: model.presentation) {
            // Scrolling near the card builds it; its exact frame is known only then.
            model.scroll(toOffset: offset)
            DispatchQueue.main.async { [weak self] in
                self?.model.anchor(id: id)?.scrollIntoView(topInset: topInset)
            }
        }
        scheduleDetailsChange(after: Self.switchDetailsDelay) { [weak self] in
            self?.showDetails(eventID: id)
        }
    }
}

private struct EventDetailsContainer: View {
    let content: EventDetailsView
    let color: NSColor
    let outlineWidth: CGFloat
    let onHover: (Bool) -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: StatusBarPopoverController.cornerRadius)
                    .strokeBorder(
                        timelineAccent(color: color, colorScheme: colorScheme),
                        lineWidth: outlineWidth
                    )
                    .allowsHitTesting(false)
            )
            .background(TimelineAnchor(onHover: onHover))
    }
}
