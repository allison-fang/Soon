//
//  EventActionPolicyTests.swift
//  MeetingBarLogicTests
//

import XCTest

@testable import MeetingBarLogic

final class EventActionPolicyTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func eventStartingIn(
        _ secondsFromNow: TimeInterval,
        withLink: Bool = true,
        allDay: Bool = false,
        lastModifiedDate: Date? = Date(timeIntervalSinceReferenceDate: 700_000_000)
    ) -> EventActionEvent {
        EventActionEvent(
            id: "evt-1",
            lastModifiedDate: lastModifiedDate,
            startDate: now.addingTimeInterval(secondsFromNow),
            endDate: now.addingTimeInterval(secondsFromNow + 1800),
            isAllDay: allDay,
            hasMeetingLink: withLink
        )
    }

    private let fullscreenLikeConfig = EventActionConfig(
        actionTime: 60,
        allowsRecentlyStarted: true,
        requiresMeetingLink: true
    )

    private let scriptLikeConfig = EventActionConfig(
        actionTime: 60,
        allowsRecentlyStarted: false,
        requiresMeetingLink: true
    )

    func testScopeLimitsWhichEventsAnActionCovers() {
        func applies(_ scope: NotificationEventScope, link: Bool, guests: Bool) -> Bool {
            NotificationPlanningSettings.Action(kind: .eventStart, offset: 60, scope: scope)
                .applies(hasMeetingLink: link, hasGuests: guests, isAllDay: false)
        }

        XCTAssertTrue(applies(.allEvents, link: false, guests: false))
        XCTAssertTrue(applies(.withMeetingLink, link: true, guests: false))
        XCTAssertFalse(applies(.withMeetingLink, link: false, guests: true))
        XCTAssertTrue(applies(.withGuests, link: false, guests: true))
        XCTAssertFalse(applies(.withGuests, link: true, guests: false))
        let neither = NotificationEventScope(
            includesEventsWithoutMeetingLink: false, includesEventsWithoutGuests: false)
        XCTAssertTrue(applies(neither, link: true, guests: true))
        XCTAssertFalse(applies(neither, link: true, guests: false))
        XCTAssertFalse(applies(neither, link: false, guests: true))
    }

    func testFullscreenNeverCoversAllDayEventWithoutLink() {
        let fullscreen = NotificationPlanningSettings.Action(kind: .fullscreenStart, offset: 60)
        let system = NotificationPlanningSettings.Action(kind: .eventStart, offset: 60)

        XCTAssertFalse(fullscreen.applies(hasMeetingLink: false, hasGuests: true, isAllDay: true))
        XCTAssertTrue(fullscreen.applies(hasMeetingLink: true, hasGuests: true, isAllDay: true))
        XCTAssertTrue(fullscreen.applies(hasMeetingLink: false, hasGuests: true, isAllDay: false))
        XCTAssertTrue(system.applies(hasMeetingLink: false, hasGuests: true, isAllDay: true))
    }

    func testCleanupExpiredDropsEndedEntries() {
        let processed = [
            EventActionProcessedEvent(id: "ended", lastModifiedDate: nil, eventEndDate: now.addingTimeInterval(-1)),
            EventActionProcessedEvent(id: "active", lastModifiedDate: nil, eventEndDate: now.addingTimeInterval(60))
        ]
        let kept = EventActionPolicy.cleanupExpired(processed, now: now)
        XCTAssertEqual(kept.map(\.id), ["active"])
    }

    func testEvaluateReturnsNilOutsideWindow() {
        let event = eventStartingIn(120)
        let decision = EventActionPolicy.evaluate(
            event: event, config: fullscreenLikeConfig, processed: [], now: now
        )
        XCTAssertNil(decision)
    }

    func testEvaluateFiresInsideWindow() {
        let event = eventStartingIn(30)
        let decision = EventActionPolicy.evaluate(
            event: event, config: fullscreenLikeConfig, processed: [], now: now
        )
        XCTAssertNotNil(decision)
        XCTAssertTrue(decision?.shouldFireSideEffect ?? false)
        XCTAssertEqual(decision?.updatedProcessed.map(\.id), ["evt-1"])
    }

    func testEvaluateFiresAtActionBoundary() {
        let event = eventStartingIn(60)
        let decision = EventActionPolicy.evaluate(
            event: event, config: fullscreenLikeConfig, processed: [], now: now
        )
        XCTAssertNotNil(decision)
    }

    func testEvaluateAllowsRecentlyStartedWhenConfigured() {
        let event = eventStartingIn(-10)
        let decision = EventActionPolicy.evaluate(
            event: event, config: fullscreenLikeConfig, processed: [], now: now
        )
        XCTAssertNotNil(decision)
    }

    func testEndTriggerUsesEventEndDate() {
        let config = EventActionConfig(
            actionTime: 60, allowsRecentlyStarted: true, requiresMeetingLink: false, trigger: .eventEnd)

        // Starts in 30s but ends in 30 minutes: outside an end-anchored window.
        XCTAssertNil(EventActionPolicy.evaluate(
            event: eventStartingIn(30), config: config, processed: [], now: now))
        // Ends in 30s.
        XCTAssertNotNil(EventActionPolicy.evaluate(
            event: eventStartingIn(30 - 1800), config: config, processed: [], now: now))
    }

    func testEndTriggerDoesNotFireThroughoutAllDayEvent() {
        let config = EventActionConfig(
            actionTime: 60, allowsRecentlyStarted: true, requiresMeetingLink: false, trigger: .eventEnd)
        let allDay = eventStartingIn(-3600, allDay: true)

        XCTAssertNil(EventActionPolicy.evaluate(event: allDay, config: config, processed: [], now: now))
    }

    func testEvaluateRejectsRecentlyStartedForScriptConfig() {
        let event = eventStartingIn(-10)
        let decision = EventActionPolicy.evaluate(
            event: event, config: scriptLikeConfig, processed: [], now: now
        )
        XCTAssertNil(decision)
    }

    func testEvaluateAllDayEventActiveDuringRange() {
        let allDay = EventActionEvent(
            id: "all-day",
            lastModifiedDate: nil,
            startDate: now.addingTimeInterval(-3600),
            endDate: now.addingTimeInterval(3600),
            isAllDay: true,
            hasMeetingLink: true
        )
        let decision = EventActionPolicy.evaluate(
            event: allDay, config: fullscreenLikeConfig, processed: [], now: now
        )
        XCTAssertNotNil(decision)
    }

    func testEvaluateAllDayEventInactiveAtExclusiveEndDate() {
        // All-day events carry an EXCLUSIVE endDate (midnight of the next day,
        // per EventKit / Google Calendar). At that instant the event is already
        // over, so no action should fire — matching cleanupExpired, which drops
        // entries once now >= endDate.
        let allDay = EventActionEvent(
            id: "all-day-ended",
            lastModifiedDate: nil,
            startDate: now.addingTimeInterval(-86_400),
            endDate: now,
            isAllDay: true,
            hasMeetingLink: true
        )
        let decision = EventActionPolicy.evaluate(
            event: allDay, config: fullscreenLikeConfig, processed: [], now: now
        )
        XCTAssertNil(
            decision,
            "an all-day event that has reached its exclusive endDate is no longer active")
    }

    func testEvaluateSkipsAlreadyProcessedEvent() {
        let event = eventStartingIn(30)
        let processed = [
            EventActionProcessedEvent(
                id: event.id,
                lastModifiedDate: event.lastModifiedDate,
                eventEndDate: event.endDate
            )
        ]
        let decision = EventActionPolicy.evaluate(
            event: event, config: fullscreenLikeConfig, processed: processed, now: now
        )
        XCTAssertNil(decision)
    }

    func testEvaluateReprocessesAfterReschedule() {
        let event = eventStartingIn(30)
        let stale = EventActionProcessedEvent(
            id: event.id,
            lastModifiedDate: event.lastModifiedDate?.addingTimeInterval(-3600),
            eventEndDate: event.endDate
        )
        let decision = EventActionPolicy.evaluate(
            event: event, config: fullscreenLikeConfig, processed: [stale], now: now
        )
        XCTAssertNotNil(decision)
        XCTAssertEqual(decision?.updatedProcessed.count, 1)
        XCTAssertEqual(decision?.updatedProcessed.first?.lastModifiedDate, event.lastModifiedDate)
    }

    func testEvaluateUpdatesProcessedEvenWhenLinkMissing() {
        let event = eventStartingIn(30, withLink: false)
        let decision = EventActionPolicy.evaluate(
            event: event, config: fullscreenLikeConfig, processed: [], now: now
        )
        XCTAssertNotNil(decision)
        XCTAssertFalse(decision?.shouldFireSideEffect ?? true)
        XCTAssertEqual(decision?.updatedProcessed.map(\.id), ["evt-1"])
    }

    func testEvaluateScriptConfigDoesNotFireWithoutLink() {
        let event = eventStartingIn(30, withLink: false)
        let decision = EventActionPolicy.evaluate(
            event: event, config: scriptLikeConfig, processed: [], now: now
        )
        XCTAssertNotNil(decision)
        XCTAssertFalse(decision?.shouldFireSideEffect ?? true)
    }

    // MARK: - Fullscreen countdown

    private func countdown(
        secondsToAnchor: TimeInterval,
        trigger: NotificationTrigger
    ) -> FullscreenNotificationCountdown {
        let anchor = now.addingTimeInterval(secondsToAnchor)
        return FullscreenNotificationCountdown.make(
            startDate: trigger == .eventStart ? anchor : anchor.addingTimeInterval(-1800),
            endDate: trigger == .eventEnd ? anchor : anchor.addingTimeInterval(1800),
            trigger: trigger,
            now: now
        )
    }

    func testCountdownAtTheTimeReadsNow() {
        XCTAssertEqual(countdown(secondsToAnchor: 5, trigger: .eventStart), .startingNow)
        XCTAssertEqual(countdown(secondsToAnchor: 5, trigger: .eventEnd), .endingNow)
    }

    func testCountdownAfterTheAnchorStillReadsNow() {
        XCTAssertEqual(countdown(secondsToAnchor: -10, trigger: .eventStart), .startingNow)
    }

    func testCountdownRoundsToTheTimingTheAlertFiredFor() {
        XCTAssertEqual(countdown(secondsToAnchor: 178, trigger: .eventStart), .startsIn(minutes: 3))
        XCTAssertEqual(countdown(secondsToAnchor: 300, trigger: .eventEnd), .endsIn(minutes: 5))
    }

    func testCountdownNeverReadsZeroMinutes() {
        XCTAssertEqual(countdown(secondsToAnchor: 31, trigger: .eventStart), .startsIn(minutes: 1))
    }
}
