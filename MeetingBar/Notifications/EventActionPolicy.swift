//
//  EventActionPolicy.swift
//  MeetingBar
//

import Foundation

/// Configures the time window and link requirement for a per-event action
/// (fullscreen notification, on-start script).
struct EventActionConfig {
    /// Upper bound of the firing window in seconds before the trigger moment.
    let actionTime: TimeInterval

    /// `true` if the action may still fire in the first 15 seconds after the
    /// trigger moment (fullscreen). `false` if the action only runs strictly
    /// before it (on-start script).
    let allowsRecentlyStarted: Bool

    /// `true` if the side-effect should be skipped when the event has no
    /// meeting link, while still updating the processed-events list to
    /// dedup retries. Which events a notification covers is decided by
    /// `NotificationPlanningSettings.Action.applies`.
    let requiresMeetingLink: Bool

    var trigger: NotificationTrigger = .eventStart
}

struct EventActionEvent: Equatable {
    let id: String
    let lastModifiedDate: Date?
    let startDate: Date
    let endDate: Date
    let isAllDay: Bool
    let hasMeetingLink: Bool
}

struct EventActionProcessedEvent: Equatable {
    let id: String
    let lastModifiedDate: Date?
    let eventEndDate: Date
}

enum EventActionPolicy {
    struct Decision: Equatable {
        let updatedProcessed: [EventActionProcessedEvent]
        let shouldFireSideEffect: Bool
    }

    /// Returns `nil` when no Defaults change is needed: either the event is
    /// outside the action window, or it has already been processed at the
    /// current `lastModifiedDate`.
    static func evaluate(
        event: EventActionEvent,
        config: EventActionConfig,
        processed: [EventActionProcessedEvent],
        now: Date
    ) -> Decision? {
        let anchor = config.trigger == .eventEnd ? event.endDate : event.startDate
        let timeInterval = anchor.timeIntervalSince(now)
        let lowerBound = config.allowsRecentlyStarted ? -15.0 : 0.0
        let withinWindow = timeInterval > lowerBound && timeInterval <= config.actionTime
        // All-day events carry an EXCLUSIVE endDate (midnight of the next day
        // per EventKit / Google Calendar), so treat the range as half-open —
        // matching cleanupExpired, which drops entries once now >= endDate.
        let allDayActive = config.trigger == .eventStart
            && event.isAllDay && event.startDate <= now && now < event.endDate
        guard withinWindow || allDayActive else { return nil }

        let matched = processed.first { $0.id == event.id }
        if let matched, matched.lastModifiedDate == event.lastModifiedDate {
            return nil
        }

        var updated = processed
        if matched != nil {
            updated.removeAll { $0.id == event.id }
        }
        updated.append(EventActionProcessedEvent(
            id: event.id,
            lastModifiedDate: event.lastModifiedDate,
            eventEndDate: event.endDate
        ))

        let shouldFire = !config.requiresMeetingLink || event.hasMeetingLink
        return Decision(updatedProcessed: updated, shouldFireSideEffect: shouldFire)
    }

    /// Drops processed-event entries whose underlying event has already ended.
    static func cleanupExpired(_ processed: [EventActionProcessedEvent], now: Date) -> [EventActionProcessedEvent] {
        processed.filter { $0.eventEndDate.timeIntervalSince(now) > 0 }
    }
}

/// The line above a fullscreen alert: how soon the event starts or ends.
enum FullscreenNotificationCountdown: Equatable {
    case startingNow
    case startsIn(minutes: Int)
    case endingNow
    case endsIn(minutes: Int)

    /// Under 30 seconds out reads as "now", so an alert that fires
    /// at the time never says "in 1 min".
    static func make(
        startDate: Date,
        endDate: Date,
        trigger: NotificationTrigger,
        now: Date
    ) -> FullscreenNotificationCountdown {
        let anchor = trigger == .eventEnd ? endDate : startDate
        let seconds = anchor.timeIntervalSince(now)
        let minutes = seconds < 30 ? 0 : max(1, Int((seconds / 60).rounded()))
        switch (trigger, minutes) {
        case (.eventStart, 0): return .startingNow
        case (.eventStart, _): return .startsIn(minutes: minutes)
        case (.eventEnd, 0): return .endingNow
        case (.eventEnd, _): return .endsIn(minutes: minutes)
        }
    }
}
