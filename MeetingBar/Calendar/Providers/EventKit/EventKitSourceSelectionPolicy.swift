//
//  EventKitSourceSelectionPolicy.swift
//  MeetingBar
//

import Foundation

struct EventKitCalendarSource: Equatable, Sendable {
    let calendarID: String
    let sourceID: String?
}

struct EventKitSourceSelection: Equatable, Sendable {
    let calendarIDsToSelect: [String]
    let knownSourceIDs: Set<String>
}

/// Turns on every calendar of an Apple Calendar account Soon has not seen
/// before. Calendars of known accounts are left as the user set them.
enum EventKitSourceSelectionPolicy {
    /// Returns nil when nothing needs saving.
    static func resolve(
        calendars: [EventKitCalendarSource],
        knownSourceIDs: Set<String>?,
        selectedIDs: Set<String>
    ) -> EventKitSourceSelection? {
        let sourced = calendars.filter { $0.sourceID != nil }
        // An empty list can mean no access yet; recording it would make every
        // account look new later.
        guard !sourced.isEmpty else { return nil }
        let currentSourceIDs = Set(sourced.compactMap(\.sourceID))

        guard let knownSourceIDs else {
            // No selection yet means a fresh install or the first switch to
            // Apple Calendar. Otherwise keep the choices made before upgrading.
            let toSelect = selectedIDs.isEmpty ? sourced.map(\.calendarID) : []
            return EventKitSourceSelection(
                calendarIDsToSelect: toSelect,
                knownSourceIDs: currentSourceIDs
            )
        }

        let newSourceIDs = currentSourceIDs.subtracting(knownSourceIDs)
        guard !newSourceIDs.isEmpty else { return nil }
        let toSelect = sourced
            .filter { newSourceIDs.contains($0.sourceID ?? "") && !selectedIDs.contains($0.calendarID) }
            .map(\.calendarID)
        return EventKitSourceSelection(
            calendarIDsToSelect: toSelect,
            knownSourceIDs: knownSourceIDs.union(newSourceIDs)
        )
    }
}
