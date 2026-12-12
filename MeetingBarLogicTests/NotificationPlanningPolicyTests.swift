//
//  NotificationPlannerTests.swift
//  MeetingBarLogicTests
//

import XCTest

@testable import MeetingBarLogic

final class NotificationPlannerTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)

    private func event(
        id: String = "evt",
        startsIn: TimeInterval,
        duration: TimeInterval = 1800,
        status: NotificationPlanningEvent.Status = .active,
        participation: NotificationPlanningEvent.ParticipationStatus = .active,
        allDay: Bool = false,
        hasMeetingLink: Bool = true
    ) -> NotificationPlanningEvent {
        NotificationPlanningEvent(
            id: id,
            startDate: now.addingTimeInterval(startsIn),
            endDate: now.addingTimeInterval(startsIn + duration),
            status: status,
            participationStatus: participation,
            isAllDay: allDay,
            hasMeetingLink: hasMeetingLink
        )
    }

    private static let allRules = [
        NotificationRule(trigger: .eventStart, timing: .oneMinuteBefore, presentation: .system),
        NotificationRule(trigger: .eventEnd, timing: .fiveMinutesBefore, presentation: .system),
        NotificationRule(trigger: .eventStart, timing: .atTime, presentation: .fullscreen),
        NotificationRule(trigger: .eventEnd, timing: .atTime, presentation: .fullscreen)
    ]

    private let allEnabled = NotificationPlanningSettings(rules: allRules)

    private let allDisabled = NotificationPlanningSettings(rules: [])

    private func keepsDelivered(_ events: [NotificationPlanningEvent], dismissed: Set<String> = []) -> Bool {
        NotificationPlanner.keepsDelivered(events: events, dismissedEventIDs: dismissed, now: now)
    }

    func testDeliveredNotificationsAreKeptFromFiveMinutesBeforeStartToFiveMinutesAfterEnd() {
        XCTAssertFalse(keepsDelivered([]))
        XCTAssertFalse(keepsDelivered([event(startsIn: 301)]))
        XCTAssertTrue(keepsDelivered([event(startsIn: 300)]))
        XCTAssertTrue(keepsDelivered([event(startsIn: -900)]))
        XCTAssertTrue(keepsDelivered([event(startsIn: -2099)]))
        XCTAssertFalse(keepsDelivered([event(startsIn: -2100)]))
    }

    func testDeliveredNotificationsAreNotKeptForEventsThatNeverNotify() {
        XCTAssertFalse(keepsDelivered([event(startsIn: -900, status: .canceled)]))
        XCTAssertFalse(keepsDelivered([event(startsIn: -900, participation: .declined)]))
        XCTAssertFalse(keepsDelivered([event(startsIn: -900, allDay: true)]))
        XCTAssertFalse(keepsDelivered([event(id: "dismissed", startsIn: -900)], dismissed: ["dismissed"]))
    }

    func testPlanMembershipDoesNotDependOnProviderEventOrdering() {
        let inputs = [
            event(id: "later", startsIn: 1800),
            event(id: "early", startsIn: 600),
            event(id: "middle", startsIn: 1200)
        ]
        let forward = NotificationPlanner.plan(events: inputs, settings: allEnabled, now: now)
        let reverse = NotificationPlanner.plan(events: inputs.reversed(), settings: allEnabled, now: now)

        XCTAssertEqual(Set(forward.map(\.identity)), Set(reverse.map(\.identity)))
        XCTAssertEqual(forward.count, reverse.count)
    }

    func testReschedulingOneMeetingKeepsOtherMeetingsNotificationIdentities() {
        let stable = event(id: "stable", startsIn: 600)
        let moving = event(id: "moving", startsIn: 1200)
        let updated = event(id: "moving", startsIn: 1500)
        let before = NotificationPlanner.plan(events: [stable, moving], settings: allEnabled, now: now)
        let after = NotificationPlanner.plan(events: [stable, updated], settings: allEnabled, now: now)

        XCTAssertEqual(
            Set(before.filter { $0.eventID == "stable" }.map(\.identity)),
            Set(after.filter { $0.eventID == "stable" }.map(\.identity))
        )
        XCTAssertNotEqual(
            Set(before.filter { $0.eventID == "moving" }.map(\.identity)),
            Set(after.filter { $0.eventID == "moving" }.map(\.identity))
        )
    }

    func testEmptyEventListProducesNothing() {
        XCTAssertEqual(
            NotificationPlanner.plan(events: [], settings: allEnabled, now: now),
            []
        )
    }

    func testNothingPlannedWhenAllDisabled() {
        let plans = NotificationPlanner.plan(
            events: [event(startsIn: 600)],
            settings: allDisabled,
            now: now
        )
        XCTAssertEqual(plans, [])
    }

    func testAllKindsForOneFutureEvent() {
        let plans = NotificationPlanner.plan(
            events: [event(startsIn: 600)],
            settings: allEnabled,
            now: now
        )
        XCTAssertEqual(Set(plans.map(\.kind)), Set(NotificationKind.allCases))
    }

    func testNoLinkEventSkipsFullscreenScopedToMeetingLinks() {
        let settings = NotificationPlanningSettings(rules: [NotificationRule(
            trigger: .eventStart, timing: .atTime, presentation: .fullscreen, scope: .withMeetingLink)])
        let plans = NotificationPlanner.plan(
            events: [event(startsIn: 600, hasMeetingLink: false)],
            settings: settings,
            now: now
        )

        XCTAssertFalse(plans.map(\.kind).contains { $0 == .fullscreenStart || $0 == .fullscreenEnd })
    }

    func testNoLinkEventPlansFullscreenForAllEvents() {
        let settings = NotificationPlanningSettings(
            rules: [NotificationRule(trigger: .eventStart, timing: .atTime, presentation: .fullscreen)]
        )

        let plans = NotificationPlanner.plan(
            events: [event(startsIn: 600, hasMeetingLink: false)],
            settings: settings,
            now: now
        )

        XCTAssertEqual(plans.map(\.kind), [.fullscreenStart])
    }

    func testNoLinkFullscreenStillRespectsEventFilters() {
        let settings = NotificationPlanningSettings(
            rules: [NotificationRule(trigger: .eventStart, timing: .oneMinuteBefore, presentation: .fullscreen)],
            dismissedEventIDs: ["dismissed"]
        )
        let events = [
            event(id: "dismissed", startsIn: 600, hasMeetingLink: false),
            event(startsIn: 600, status: .canceled, hasMeetingLink: false),
            event(startsIn: 600, participation: .declined, hasMeetingLink: false),
            event(startsIn: 600, allDay: true, hasMeetingLink: false)
        ]
        XCTAssertTrue(NotificationPlanner.plan(events: events, settings: settings, now: now).isEmpty)
    }

    func testFireDateIsAnchorMinusOffset() {
        let evt = event(startsIn: 600, duration: 1800)
        let plans = NotificationPlanner.plan(events: [evt], settings: allEnabled, now: now)

        let plansByKind = Dictionary(uniqueKeysWithValues: plans.map { ($0.kind, $0) })
        XCTAssertEqual(plansByKind[.eventStart]?.fireDate, evt.startDate.addingTimeInterval(-60))
        XCTAssertEqual(plansByKind[.eventEnd]?.fireDate, evt.endDate.addingTimeInterval(-300))
        XCTAssertEqual(plansByKind[.fullscreenStart]?.fireDate, evt.startDate.addingTimeInterval(-5))
        XCTAssertEqual(plansByKind[.fullscreenEnd]?.fireDate, evt.endDate.addingTimeInterval(-5))
    }

    func testCancelledEventProducesNothing() {
        let plans = NotificationPlanner.plan(
            events: [event(startsIn: 600, status: .canceled)],
            settings: allEnabled,
            now: now
        )
        XCTAssertEqual(plans, [])
    }

    func testDeclinedEventProducesNothing() {
        let plans = NotificationPlanner.plan(
            events: [event(startsIn: 600, participation: .declined)],
            settings: allEnabled,
            now: now
        )
        XCTAssertEqual(plans, [])
    }

    func testDismissedEventProducesNothing() {
        let settings = NotificationPlanningSettings(
            rules: Self.allRules,
            dismissedEventIDs: ["evt"]
        )
        let plans = NotificationPlanner.plan(
            events: [event(startsIn: 600)],
            settings: settings,
            now: now
        )
        XCTAssertEqual(plans, [])
    }

    func testAllDayEventProducesNothing() {
        let plans = NotificationPlanner.plan(
            events: [event(startsIn: 600, allDay: true)],
            settings: allEnabled,
            now: now
        )
        XCTAssertEqual(plans, [])
    }

    func testFireDateInPastIsSkipped() {
        let plans = NotificationPlanner.plan(
            events: [event(startsIn: -30, duration: 600)],
            settings: allEnabled,
            now: now
        )

        XCTAssertEqual(plans.map(\.kind), [.eventEnd, .fullscreenEnd])
    }

    func testBackToBackEventsBothPlanned() {
        let first = event(id: "A", startsIn: 600, duration: 1800)
        let second = event(id: "B", startsIn: 2400, duration: 1800)
        let plans = NotificationPlanner.plan(
            events: [first, second],
            settings: allEnabled,
            now: now
        )
        let eventIDs = Set(plans.map(\.eventID))
        XCTAssertEqual(eventIDs, Set(["A", "B"]))
    }

    func testOutputSortedAscendingByFireDate() {
        let near = event(id: "near", startsIn: 600)
        let far = event(id: "far", startsIn: 7200)
        let plans = NotificationPlanner.plan(
            events: [far, near],
            settings: allEnabled,
            now: now
        )
        let dates = plans.map(\.fireDate)
        XCTAssertEqual(dates, dates.sorted())
    }

    func testIdentityIsStableForSameEventAndKind() {
        let evt = event(startsIn: 600)
        let first = NotificationPlanner.plan(events: [evt], settings: allEnabled, now: now)
        let second = NotificationPlanner.plan(events: [evt], settings: allEnabled, now: now)
        XCTAssertEqual(first.map(\.identity), second.map(\.identity))
    }

    func testIdentityChangesWhenEventStartDateChanges() {
        let original = event(startsIn: 600)
        let rescheduled = event(startsIn: 900)

        let plansBefore = NotificationPlanner.plan(
            events: [original], settings: allEnabled, now: now
        )
        let plansAfter = NotificationPlanner.plan(
            events: [rescheduled], settings: allEnabled, now: now
        )
        XCTAssertNotEqual(plansBefore.first?.identity, plansAfter.first?.identity)
    }

    func testIdentityIsStableWhenOnlyLastModifiedChanges() {
        let original = event(startsIn: 600)
        let sameTimeNewModified = NotificationPlanningEvent(
            id: original.id,
            startDate: original.startDate,
            endDate: original.endDate,
            status: original.status,
            participationStatus: original.participationStatus,
            isAllDay: original.isAllDay,
            hasMeetingLink: original.hasMeetingLink
        )

        let plansBefore = NotificationPlanner.plan(
            events: [original], settings: allEnabled, now: now
        )
        let plansAfter = NotificationPlanner.plan(
            events: [sameTimeNewModified], settings: allEnabled, now: now
        )
        XCTAssertEqual(plansBefore.map(\.identity), plansAfter.map(\.identity))
    }

    func testIdentityIncludesKindAndOffset() {
        let evt = event(startsIn: 600)
        let plans = NotificationPlanner.plan(events: [evt], settings: allEnabled, now: now)
        let identities = plans.map(\.identity)
        XCTAssertEqual(Set(identities).count, identities.count)
    }

    func testDuplicateRulesPlanOnce() {
        let rule = NotificationRule(trigger: .eventStart, timing: .oneMinuteBefore, presentation: .system)
        let settings = NotificationPlanningSettings(rules: [rule, NotificationRule(
            trigger: rule.trigger, timing: rule.timing, presentation: rule.presentation)])

        let plans = NotificationPlanner.plan(events: [event(startsIn: 600)], settings: settings, now: now)

        XCTAssertEqual(plans.map(\.kind), [.eventStart])
    }

    func testSameTriggerAtDifferentTimingsPlansEach() {
        let settings = NotificationPlanningSettings(rules: [
            NotificationRule(trigger: .eventStart, timing: .fiveMinutesBefore, presentation: .fullscreen),
            NotificationRule(trigger: .eventStart, timing: .atTime, presentation: .fullscreen)
        ])
        let evt = event(startsIn: 600)

        let plans = NotificationPlanner.plan(events: [evt], settings: settings, now: now)

        XCTAssertEqual(plans.map(\.fireDate), [
            evt.startDate.addingTimeInterval(-300), evt.startDate.addingTimeInterval(-5)
        ])
        XCTAssertEqual(plans.map(\.offset), [300, 5])
        XCTAssertEqual(Set(plans.map(\.identity)).count, 2)
    }

    func testRuleOrderDoesNotChangeIdentities() {
        let evt = event(startsIn: 600)
        let forward = NotificationPlanner.plan(events: [evt], settings: allEnabled, now: now)
        let reversed = NotificationPlanner.plan(
            events: [evt],
            settings: NotificationPlanningSettings(
                rules: Self.allRules.reversed()),
            now: now
        )

        XCTAssertEqual(Set(forward.map(\.identity)), Set(reversed.map(\.identity)))
    }

    func testScopedRulesOnlyPlanForMatchingEvents() {
        let settings = NotificationPlanningSettings(rules: [
            NotificationRule(trigger: .eventStart, timing: .atTime, presentation: .system, scope: .withGuests)
        ])
        var solo = event(id: "solo", startsIn: 600)
        solo.hasGuests = false
        let meeting = event(id: "meeting", startsIn: 600)

        let plans = NotificationPlanner.plan(events: [solo, meeting], settings: settings, now: now)

        XCTAssertEqual(plans.map(\.eventID), ["meeting"])
    }

    func testRulesDifferingOnlyInScopePlanOnce() {
        let settings = NotificationPlanningSettings(rules: [
            NotificationRule(trigger: .eventStart, timing: .atTime, presentation: .system),
            NotificationRule(trigger: .eventStart, timing: .atTime, presentation: .system, scope: .withGuests)
        ])

        let plans = NotificationPlanner.plan(events: [event(startsIn: 600)], settings: settings, now: now)

        XCTAssertEqual(plans.count, 1)
    }
}
