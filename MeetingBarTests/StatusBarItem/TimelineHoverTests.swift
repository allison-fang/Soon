//
//  TimelineHoverTests.swift
//  MeetingBar
//

import AppKit
import SwiftUI
import XCTest

@testable import MeetingBar

/// Moves and clicks a pointer over the real timeline, scrolled so a timed card
/// runs under the header, the top bar and the footer.
@MainActor
final class TimelineHoverTests: BaseTestCase {
    private var window: NSWindow!
    private var hovered: Set<String> = []
    private var clicked: [String] = []
    private let model = StatusBarPopoverModel()
    private let metrics = TimelineMetrics()

    override func setUp() async throws {
        try await super.setUp()
        let noon = Calendar.current.date(bySettingHour: 12, minute: 0, second: 0, of: Date())!
        let midnight = Calendar.current.startOfDay(for: noon)
        var appState = AppState()
        appState.events = [
            makeFakeEvent(
                id: "ALL", start: midnight,
                end: Calendar.current.date(byAdding: .day, value: 1, to: midnight)!, isAllDay: true
            ),
            makeFakeEvent(id: "TIMED", start: midnight.addingTimeInterval(3600), end: midnight.addingTimeInterval(23 * 3600))
        ]
        appState.selectedCalendarIDs = ["work"]
        let state = StatusBarMenuState.make(from: appState, settings: .current, now: noon)
        model.presentation = StatusBarPopoverPresenter.presentation(for: state, now: noon)
        model.maxTimelineHeight = 400
        model.onEventHover = { [unowned self] card, isHovering in
            if isHovering { hovered.insert(card.cardID) } else { hovered.remove(card.cardID) }
        }
        model.onEventClick = { [unowned self] in clicked.append($0.cardID) }

        let view = NSHostingView(rootView: StatusBarPopoverView(model: model))
        window = NSWindow(
            contentRect: NSRect(x: -10_000, y: -10_000, width: 10, height: 10),
            styleMask: .borderless, backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFront(nil)
        settle()
        window.setContentSize(view.fittingSize)
        settle()
        model.scroll(toOffset: 600)
        settle()
    }

    override func tearDown() async throws {
        window.close()
        window = nil
        try await super.tearDown()
    }

    private func settle() {
        window.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.2))
    }

    // MARK: Points

    private var scrollView: NSScrollView {
        model.anchor(id: "TIMED")!.enclosingScrollView!
    }

    /// In the window, `offset` below the top of the timeline's scroll area.
    private func point(x: CGFloat, below offset: CGFloat) -> NSPoint {
        let top = scrollView.convert(scrollView.bounds, to: nil).maxY
        return NSPoint(x: x, y: top - offset)
    }

    private var topBar: CGFloat { scrollView.contentInsets.top }
    private var header: CGFloat { metrics.dayHeaderHeight(model.presentation.days[0], in: model.presentation) }
    private let cardX: CGFloat = 150

    private var onAllDayCard: NSPoint {
        let frame = model.anchor(id: "ALL")!.convert(model.anchor(id: "ALL")!.bounds, to: nil)
        return NSPoint(x: cardX, y: frame.midY)
    }
    private var onHeaderTitle: NSPoint { point(x: cardX, below: topBar + 14) }
    private var onTopBar: NSPoint { point(x: cardX + 60, below: topBar / 2) }
    private var onFooter: NSPoint {
        point(x: cardX + 60, below: scrollView.bounds.height - scrollView.contentInsets.bottom / 2)
    }
    private var onTimedCard: NSPoint { point(x: cardX, below: topBar + header + 60) }

    // MARK: Pointer

    private func event(_ type: NSEvent.EventType, at point: NSPoint) -> NSEvent {
        NSEvent.mouseEvent(
            with: type, location: point, modifierFlags: [],
            timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
            context: nil, eventNumber: 0, clickCount: 1, pressure: 1
        )!
    }

    /// What the tracking areas send: each one under the pointer, whatever covers it.
    private func move(to point: NSPoint) {
        for id in ["ALL", "TIMED"] {
            let view = model.anchor(id: id)!
            if view.bounds.contains(view.convert(point, from: nil)) {
                view.mouseMoved(with: event(.mouseMoved, at: point))
            } else {
                view.mouseExited(with: event(.mouseMoved, at: point))
            }
        }
    }

    private func enter(at point: NSPoint) {
        for id in ["ALL", "TIMED"] {
            let view = model.anchor(id: id)!
            if view.bounds.contains(view.convert(point, from: nil)) {
                view.mouseEntered(with: event(.mouseMoved, at: point))
            }
        }
    }

    private func click(at point: NSPoint) {
        window.sendEvent(event(.leftMouseDown, at: point))
        window.sendEvent(event(.leftMouseUp, at: point))
        settle()
    }

    // MARK: Tests

    func testTheTimedCardRunsUnderEverythingThatFloats() {
        let timed = model.anchor(id: "TIMED")!
        for point in [onAllDayCard, onHeaderTitle, onTopBar, onFooter, onTimedCard] {
            XCTAssertTrue(timed.bounds.contains(timed.convert(point, from: nil)))
        }
    }

    func testOnlyTheCardOnTopIsHovered() {
        enter(at: onAllDayCard)
        XCTAssertEqual(hovered, ["ALL"])
    }

    func testACardUnderTheHeaderOrBarsIsNotHovered() {
        for point in [onHeaderTitle, onTopBar, onFooter] {
            enter(at: point)
            XCTAssertEqual(hovered, [])
        }
    }

    func testHoverFollowsThePointerOutFromUnderTheHeaderAndBack() {
        enter(at: onHeaderTitle)
        move(to: onTimedCard)
        XCTAssertEqual(hovered, ["TIMED"])
        move(to: onAllDayCard)
        XCTAssertFalse(hovered.contains("TIMED"))
    }

    func testClicksReachOnlyWhatIsOnTop() {
        click(at: onHeaderTitle)
        click(at: onTopBar)
        click(at: onFooter)
        XCTAssertEqual(clicked, [])
        click(at: onAllDayCard)
        XCTAssertEqual(clicked, ["ALL"])
        click(at: onTimedCard)
        XCTAssertEqual(clicked, ["ALL", "TIMED"])
    }
}
