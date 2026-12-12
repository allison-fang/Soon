//
//  NotificationPlanningPolicy.swift
//  MeetingBar
//

import Foundation

/// What a user-configured notification is timed against.
enum NotificationTrigger: String, Codable, CaseIterable, Sendable {
    case eventStart
    case eventEnd
}

/// How long before the trigger a notification fires. Raw values are seconds;
/// "at the time" fires 5 seconds early so the alert lands on the minute.
enum NotificationTiming: Int, Codable, CaseIterable, Sendable {
    case atTime = 5
    case oneMinuteBefore = 60
    case threeMinutesBefore = 180
    case fiveMinutesBefore = 300
}

enum NotificationPresentation: String, Codable, CaseIterable, Sendable {
    case system
    case fullscreen
}

/// Which events a notification applies to. Events with a meeting link and
/// guests always qualify; the others are opt-in.
struct NotificationEventScope: Codable, Hashable, Sendable {
    var includesEventsWithoutMeetingLink = true
    var includesEventsWithoutGuests = true

    static let allEvents = NotificationEventScope()
    static let withMeetingLink = NotificationEventScope(includesEventsWithoutMeetingLink: false)
    static let withGuests = NotificationEventScope(includesEventsWithoutGuests: false)

    init(includesEventsWithoutMeetingLink: Bool = true, includesEventsWithoutGuests: Bool = true) {
        self.includesEventsWithoutMeetingLink = includesEventsWithoutMeetingLink
        self.includesEventsWithoutGuests = includesEventsWithoutGuests
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        includesEventsWithoutMeetingLink =
            try container.decodeIfPresent(Bool.self, forKey: .includesEventsWithoutMeetingLink) ?? true
        includesEventsWithoutGuests =
            try container.decodeIfPresent(Bool.self, forKey: .includesEventsWithoutGuests) ?? true
    }

    func includes(hasMeetingLink: Bool, hasGuests: Bool) -> Bool {
        (hasMeetingLink || includesEventsWithoutMeetingLink) && (hasGuests || includesEventsWithoutGuests)
    }
}

/// One entry in the user's list of notifications.
struct NotificationRule: Codable, Equatable, Hashable, Identifiable, Sendable {
    var id: UUID
    var trigger: NotificationTrigger
    var timing: NotificationTiming
    var presentation: NotificationPresentation
    var scope: NotificationEventScope

    init(
        id: UUID = UUID(),
        trigger: NotificationTrigger,
        timing: NotificationTiming,
        presentation: NotificationPresentation,
        scope: NotificationEventScope = .allEvents
    ) {
        self.id = id
        self.trigger = trigger
        self.timing = timing
        self.presentation = presentation
        self.scope = scope
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        trigger = try container.decode(NotificationTrigger.self, forKey: .trigger)
        timing = try container.decode(NotificationTiming.self, forKey: .timing)
        presentation = try container.decode(NotificationPresentation.self, forKey: .presentation)
        scope = (try? container.decodeIfPresent(NotificationEventScope.self, forKey: .scope)) ?? .allEvents
    }

    var kind: NotificationKind {
        switch (trigger, presentation) {
        case (.eventStart, .system): .eventStart
        case (.eventEnd, .system): .eventEnd
        case (.eventStart, .fullscreen): .fullscreenStart
        case (.eventEnd, .fullscreen): .fullscreenEnd
        }
    }

    var offset: TimeInterval { TimeInterval(timing.rawValue) }

    static let defaults: [NotificationRule] = [
        NotificationRule(trigger: .eventStart, timing: .atTime, presentation: .system),
        NotificationRule(trigger: .eventEnd, timing: .atTime, presentation: .system)
    ]
}

/// Categories of per-event reminders MeetingBar can produce.
enum NotificationKind: String, CaseIterable, Equatable, Sendable {
    case eventStart  // system notification before the event begins
    case eventEnd  // system notification before the event ends
    case fullscreenStart = "fullscreen"  // fullscreen overlay before the event begins
    case fullscreenEnd  // fullscreen overlay before the event ends

    var isSystemNotification: Bool {
        self == .eventStart || self == .eventEnd
    }

    var trigger: NotificationTrigger {
        switch self {
        case .eventEnd, .fullscreenEnd: .eventEnd
        case .eventStart, .fullscreenStart: .eventStart
        }
    }
}

/// A single concrete reminder the scheduler should reconcile to the OS.
///
/// `identity` is the stable key the scheduler uses to deduplicate against
/// already-pending requests. Two `PlannedNotification` values with the same
/// `identity` are considered the same scheduled action even if `fireDate`
/// drifts (e.g. across calendar refreshes).
struct PlannedNotification: Equatable, Sendable {
    let eventID: String
    let kind: NotificationKind
    let fireDate: Date
    let identity: String
    /// Seconds before the trigger moment. 0 = at the moment.
    var offset: TimeInterval = 0
    var scope: NotificationEventScope = .allEvents
}

struct NotificationPlanningEvent: Equatable, Sendable {
    enum Status: Equatable, Sendable {
        case active
        case canceled
    }

    enum ParticipationStatus: Equatable, Sendable {
        case active
        case declined
    }

    let id: String
    let startDate: Date
    let endDate: Date
    let status: Status
    let participationStatus: ParticipationStatus
    let isAllDay: Bool
    let hasMeetingLink: Bool
    var hasGuests = true
}

struct NotificationPlanningSettings: Equatable, Sendable {
    struct Action: Equatable, Sendable {
        let kind: NotificationKind
        /// Seconds before the reference moment (start or end). 0 = at the moment.
        let offset: TimeInterval
        var scope: NotificationEventScope = .allEvents

        /// Full screen never covers an all-day event without a link: it would
        /// stay up all day with nothing to join.
        func applies(hasMeetingLink: Bool, hasGuests: Bool, isAllDay: Bool) -> Bool {
            guard scope.includes(hasMeetingLink: hasMeetingLink, hasGuests: hasGuests) else { return false }
            guard kind == .fullscreenStart || kind == .fullscreenEnd else { return true }
            return hasMeetingLink || !isAllDay
        }
    }

    /// Distinct actions to plan for every eligible event.
    let actions: [Action]
    let dismissedEventIDs: Set<String>

    /// Whether to hide the event title in notifications (replaced with a generic label).
    let hideMeetingTitle: Bool

    init(
        actions: [Action],
        dismissedEventIDs: Set<String> = [],
        hideMeetingTitle: Bool = false
    ) {
        var unique: [Action] = []
        for action in actions where !unique.contains(action) {
            unique.append(action)
        }
        self.actions = unique
        self.dismissedEventIDs = dismissedEventIDs
        self.hideMeetingTitle = hideMeetingTitle
    }

    init(
        rules: [NotificationRule],
        dismissedEventIDs: Set<String> = [],
        hideMeetingTitle: Bool = false
    ) {
        self.init(
            actions: rules.map { Action(kind: $0.kind, offset: $0.offset, scope: $0.scope) },
            dismissedEventIDs: dismissedEventIDs,
            hideMeetingTitle: hideMeetingTitle
        )
    }
}

enum NotificationPlanner {
    /// Returns the list of reminders that should be live for the given events
    /// at `now`. Output is sorted ascending by `fireDate`.
    ///
    /// All-day events are deliberately not planned: timed system notifications
    /// at midnight are not useful, and the runtime is responsible for firing
    /// fullscreen for an all-day event while `now` lies
    /// inside the event range. The runtime layer can read the same `events`
    /// list directly for that case.
    static func plan(
        events: [NotificationPlanningEvent],
        settings: NotificationPlanningSettings,
        now: Date
    ) -> [PlannedNotification] {
        var planned: [PlannedNotification] = []

        for event in events
        where shouldConsider(event: event, dismissed: settings.dismissedEventIDs) {
            for action in settings.actions
            where action.applies(
                hasMeetingLink: event.hasMeetingLink, hasGuests: event.hasGuests, isAllDay: event.isAllDay
            ) {
                appendIfDue(action, event: event, now: now, into: &planned)
            }
        }

        return planned.sorted { $0.fireDate < $1.fireDate }
    }

    /// Delivered notifications stay relevant from the earliest start alert until
    /// this long after the event ends.
    static let deliveredMargin = TimeInterval(NotificationTiming.fiveMinutesBefore.rawValue)

    /// Whether a notification already delivered for one of `events` is still worth keeping.
    static func keepsDelivered(
        events: [NotificationPlanningEvent],
        dismissedEventIDs: Set<String>,
        now: Date
    ) -> Bool {
        events.contains {
            shouldConsider(event: $0, dismissed: dismissedEventIDs)
                && $0.startDate.addingTimeInterval(-deliveredMargin) <= now
                && now < $0.endDate.addingTimeInterval(deliveredMargin)
        }
    }

    private static func shouldConsider(event: NotificationPlanningEvent, dismissed: Set<String>)
        -> Bool {
        if dismissed.contains(event.id) { return false }
        if event.status == .canceled { return false }
        if event.participationStatus == .declined { return false }
        if event.isAllDay { return false }
        return true
    }

    private static func appendIfDue(
        _ action: NotificationPlanningSettings.Action,
        event: NotificationPlanningEvent,
        now: Date,
        into planned: inout [PlannedNotification]
    ) {
        let anchor = action.kind.trigger == .eventEnd ? event.endDate : event.startDate
        let fireDate = anchor.addingTimeInterval(-action.offset)
        guard fireDate > now else { return }
        let identity = identity(eventID: event.id, anchor: anchor, kind: action.kind, offset: action.offset)
        // Rules that differ only in scope collapse into one notification per event.
        guard !planned.contains(where: { $0.identity == identity }) else { return }
        planned.append(
            PlannedNotification(
                eventID: event.id,
                kind: action.kind,
                fireDate: fireDate,
                identity: identity,
                offset: action.offset,
                scope: action.scope
            ))
    }

    private static func identity(
        eventID: String,
        anchor: Date,
        kind: NotificationKind,
        offset: TimeInterval
    ) -> String {
        "\(eventID)|\(Int(anchor.timeIntervalSince1970))|\(kind.rawValue)|\(Int(offset))"
    }
}
