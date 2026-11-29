//
//  NotificationActionRunner.swift
//  MeetingBar
//

import Defaults
import Foundation

/// Evaluates and fires in-app notification actions (fullscreen, script on start)
/// for events that are due at the current moment.
///
/// The runner uses `NotificationRecordStore` to avoid double-firing and
/// `NotificationActionSink` to perform the actual side effect.
@MainActor
final class NotificationActionRunner {
    private let recordStore: NotificationRecordStore
    private weak var actionSink: NotificationActionSink?

    init(recordStore: NotificationRecordStore = NotificationRecordStore(), actionSink: NotificationActionSink? = nil) {
        self.recordStore = recordStore
        self.actionSink = actionSink
    }

    func setActionSink(_ sink: NotificationActionSink?) {
        actionSink = sink
    }

    // MARK: - Record cleanup

    func cleanupExpiredRecords(now: Date) {
        recordStore.cleanupExpired(now: now)
    }

    // MARK: - Due action check

    /// Fire any in-app actions whose trigger time has already passed.
    func fireDueActions(
        events: [MBEvent],
        settings: NotificationPlanningSettings,
        now: Date
    ) {
        let actions = settings.actions.filter(\.kind.isInAppAction)
        for event in events where shouldConsiderActionEvent(event, settings: settings) {
            for action in actions {
                let anchor = action.kind.trigger == .eventEnd ? event.endDate : event.startDate
                let plan = PlannedNotification(
                    eventID: event.id,
                    kind: action.kind,
                    fireDate: anchor.addingTimeInterval(-action.offset),
                    identity: "",
                    offset: action.offset,
                    scope: action.scope
                )
                fireAction(plan: plan, event: event, settings: settings, now: now)
            }
        }
    }

    // MARK: - Scheduled action dispatch

    func fire(
        plan: PlannedNotification, event: MBEvent, settings: NotificationPlanningSettings, now: Date
    ) {
        fireAction(plan: plan, event: event, settings: settings, now: now)
    }

    // MARK: - Private helpers

    private func fireAction(
        plan: PlannedNotification,
        event: MBEvent,
        settings: NotificationPlanningSettings,
        now: Date
    ) {
        // Each fullscreen rule keeps its own record, so a 5-minute and an
        // at-start alert for the same event both show.
        let recordID = plan.kind.isFullscreen
            ? "\(event.id)|\(plan.kind.rawValue)|\(Int(plan.offset))"
            : event.id
        let actionEvent = EventActionEvent(
            id: recordID,
            lastModifiedDate: event.lastModifiedDate,
            startDate: event.startDate,
            endDate: event.endDate,
            isAllDay: event.isAllDay,
            hasMeetingLink: event.meetingLink != nil
        )

        let action = NotificationPlanningSettings.Action(
            kind: plan.kind, offset: plan.offset, scope: plan.scope)
        guard action.applies(
            hasMeetingLink: actionEvent.hasMeetingLink,
            hasGuests: event.hasGuests,
            isAllDay: actionEvent.isAllDay
        ) else { return }

        guard let config = actionConfig(for: plan.kind, offset: plan.offset),
            let decision = EventActionPolicy.evaluate(
                event: actionEvent,
                config: config,
                processed: recordStore.processedRecords(for: plan.kind),
                now: now
            )
        else { return }

        if decision.shouldFireSideEffect {
            guard actionSink?.performNotificationAction(plan.kind, event: event) == true else {
                return
            }
        }

        recordStore.setProcessedRecords(decision.updatedProcessed, for: plan.kind)
    }

    private func actionConfig(
        for kind: NotificationKind,
        offset: TimeInterval
    ) -> EventActionConfig? {
        switch kind {
        case .fullscreenStart, .fullscreenEnd:
            return EventActionConfig(
                actionTime: offset,
                allowsRecentlyStarted: true,
                requiresMeetingLink: false,
                trigger: kind.trigger
            )
        case .scriptOnStart:
            return EventActionConfig(
                actionTime: offset,
                allowsRecentlyStarted: false,
                requiresMeetingLink: false
            )
        case .eventStart, .eventEnd:
            return nil
        }
    }

    private func shouldConsiderActionEvent(
        _ event: MBEvent,
        settings: NotificationPlanningSettings
    ) -> Bool {
        if settings.dismissedEventIDs.contains(event.id) { return false }
        if event.status == .canceled { return false }
        if event.participationStatus == .declined { return false }
        return true
    }
}

extension NotificationKind {
    var isInAppAction: Bool { !isSystemNotification }

    var isFullscreen: Bool { self == .fullscreenStart || self == .fullscreenEnd }
}

// MARK: - Processed-event record persistence

/// Owns read/write access to the persisted processed-event records that track
/// which in-app notification actions have already fired.
///
/// Centralising these Defaults reads and writes makes the runner testable
/// without touching `UserDefaults` and isolates the persistence format from
/// the action-firing logic.
@MainActor
final class NotificationRecordStore {
    // MARK: - Cleanup

    func cleanupExpired(now: Date) {
        Defaults[.processedEventsForFullscreenNotification] =
            EventActionPolicy.cleanupExpired(
                Defaults[.processedEventsForFullscreenNotification].actionRecords,
                now: now
            ).processedEvents
        Defaults[.processedEventsForRunScriptOnEventStart] =
            EventActionPolicy.cleanupExpired(
                Defaults[.processedEventsForRunScriptOnEventStart].actionRecords,
                now: now
            ).processedEvents
    }

    // MARK: - Read

    func processedRecords(for kind: NotificationKind) -> [EventActionProcessedEvent] {
        switch kind {
        case .fullscreenStart, .fullscreenEnd:
            return Defaults[.processedEventsForFullscreenNotification].actionRecords
        case .scriptOnStart:
            return Defaults[.processedEventsForRunScriptOnEventStart].actionRecords
        case .eventStart, .eventEnd:
            return []
        }
    }

    // MARK: - Write

    func setProcessedRecords(_ records: [EventActionProcessedEvent], for kind: NotificationKind) {
        switch kind {
        case .fullscreenStart, .fullscreenEnd:
            Defaults[.processedEventsForFullscreenNotification] = records.processedEvents
        case .scriptOnStart:
            Defaults[.processedEventsForRunScriptOnEventStart] = records.processedEvents
        case .eventStart, .eventEnd:
            break
        }
    }
}

// MARK: - ProcessedEvent bridging

extension EventActionProcessedEvent {
    init(processedEvent: ProcessedEvent) {
        self.init(
            id: processedEvent.id,
            lastModifiedDate: processedEvent.lastModifiedDate,
            eventEndDate: processedEvent.eventEndDate
        )
    }

    var processedEvent: ProcessedEvent {
        ProcessedEvent(
            id: id,
            lastModifiedDate: lastModifiedDate,
            eventEndDate: eventEndDate
        )
    }
}

extension Array where Element == ProcessedEvent {
    var actionRecords: [EventActionProcessedEvent] {
        map(EventActionProcessedEvent.init(processedEvent:))
    }
}

extension Array where Element == EventActionProcessedEvent {
    var processedEvents: [ProcessedEvent] {
        map(\.processedEvent)
    }
}
