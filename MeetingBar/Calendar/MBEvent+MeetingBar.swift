//
//  MBEvent+MeetingBar.swift
//  MeetingBar
//
//  Adapter layer: Defaults-reading helpers for the data-only MBEvent type.
//  These depend on AppKit and Defaults and must stay in the app target.
//

import AppKit
import Defaults

func getEventDateString(_ event: MBEvent) -> String {
    let eventTimeFormatter = DateFormatter()
    eventTimeFormatter.locale = I18N.instance.locale

    switch Defaults[.timeFormat] {
    case .am_pm:
        eventTimeFormatter.dateFormat = "h:mm a  "
    case .military:
        eventTimeFormatter.dateFormat = "HH:mm"
    }
    let eventStartTime = eventTimeFormatter.string(from: event.startDate)
    let eventEndTime = eventTimeFormatter.string(from: event.endDate)
    let eventDurationMinutes = String(Int(event.endDate.timeIntervalSince(event.startDate) / 60))
    return "status_bar_submenu_duration_all_day".loco(eventStartTime, eventEndTime, eventDurationMinutes)
}

// MARK: - Filtering / next-event helpers

public extension Array where Element == MBEvent {
    /// Drops repeat fetches of an event through the same calendar, and keeps
    /// every calendar's own copy of a shared meeting.
    ///
    /// Google gives every guest's copy of an event the same id, so an event
    /// organized on one selected calendar and awaiting a reply on another
    /// arrives twice with one id. Ids must stay unique, so every copy except
    /// `preferredMeetingCopy` gets its calendar id appended.
    func deduplicatedPerCalendar() -> [MBEvent] {
        let perCalendar = Dictionary(
            map { ("\($0.calendar.id)\n\($0.id)", $0) },
            uniquingKeysWith: { first, _ in first }
        ).values
        return Dictionary(grouping: perCalendar, by: \.id).values.flatMap { copies -> [MBEvent] in
            guard copies.count > 1, let kept = copies.preferredMeetingCopy else { return copies }
            return copies.map { copy in
                guard copy.calendar.id != kept.calendar.id else { return copy }
                var renamed = copy
                renamed.id = "\(copy.id):\(copy.calendar.id)"
                return renamed
            }
        }
    }

    /// One copy of each meeting that appears on several selected calendars,
    /// so it is notified and acted on once.
    func oneCopyPerMeeting() -> [MBEvent] {
        let kept = Set(
            Dictionary(grouping: self) { MeetingKey(identifier: $0.meetingIdentifier, start: $0.startDate) }
                .values.compactMap(\.preferredMeetingCopy?.id)
        )
        return filter { kept.contains($0.id) }
    }

    /// The organizer's copy, else the first calendar's, so the choice is stable across refreshes.
    var preferredMeetingCopy: MBEvent? {
        first { $0.organizer?.isCurrentUser == true } ?? self.min { $0.calendar.id < $1.calendar.id }
    }

    /// Returns only those events that pass all the user's Defaults filters.
    func filtered() -> [MBEvent] {
        let candidates = enumerated().map { index, event in
            EventFilterEvent(event: event, sourceIndex: index)
        }
        return EventFiltering
            .filter(candidates, settings: .current)
            .map { self[$0.sourceIndex] }
    }

    /// From a pre-filtered, sorted array, find the nearest upcoming MBEvent.
    internal func nextEvent(
        settings: EventSelectionSettings,
        linkRequired: Bool = false,
        now: Date
    ) -> MBEvent? {
        let candidates = enumerated().map { index, event in
            EventSelectionEvent(event: event, sourceIndex: index)
        }
        guard let selected = EventSelection.nextEvent(
            from: candidates,
            linkRequired: linkRequired,
            settings: settings,
            now: now
        ) else {
            return nil
        }
        return self[selected.sourceIndex]
    }
}

private struct MeetingKey: Hashable {
    let identifier: String
    let start: Date
}
