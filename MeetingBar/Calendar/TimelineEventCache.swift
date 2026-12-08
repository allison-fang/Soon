//
//  TimelineEventCache.swift
//  MeetingBar
//

import Foundation

/// Events the timeline fetched outside the refresh window, kept by day so a
/// day or week seen recently shows at once while it reloads.
struct TimelineEventCache<Event: Equatable>: Equatable {
    struct Day: Equatable {
        var events: [Event]
        var fetchedAt: Date
        var lastShown: Date
        /// The calendar may have changed since: still shown, but reloaded when next shown.
        var isStale = false
    }

    /// A day not fetched for this long is gone.
    static var maxAge: TimeInterval { 30 * 60 }
    /// A day fetched this recently is not fetched again when shown.
    static var reloadAfter: TimeInterval { 60 }
    /// The least recently shown days go first past this many.
    static var capacity: Int { 42 }

    private(set) var days: [Date: Day] = [:]

    var allEvents: [Event] {
        days.values.flatMap(\.events)
    }

    func day(starting start: Date, now: Date) -> Day? {
        guard let day = days[start], now.timeIntervalSince(day.fetchedAt) < Self.maxAge else { return nil }
        return day
    }

    /// Whether any day of the range outside `skipping` is missing, stale or due a reload.
    func needsFetch(_ range: DateInterval, skipping window: DateInterval?, calendar: Calendar, now: Date) -> Bool {
        range.dayStarts(calendar: calendar).contains { start in
            if let window, window.start <= start, start < window.end { return false }
            guard let day = day(starting: start, now: now) else { return true }
            return day.isStale || now.timeIntervalSince(day.fetchedAt) >= Self.reloadAfter
        }
    }

    /// Replaces every day of the range with the fetched events that start on it.
    mutating func store(
        _ events: [Event],
        in range: DateInterval,
        calendar: Calendar,
        now: Date,
        startDate: (Event) -> Date
    ) {
        var fetched: [Date: [Event]] = [:]
        for start in range.dayStarts(calendar: calendar) {
            fetched[start] = []
        }
        for event in events {
            let start = calendar.startOfDay(for: startDate(event))
            fetched[start]?.append(event)
        }
        for (start, events) in fetched {
            days[start] = Day(events: events, fetchedAt: now, lastShown: days[start]?.lastShown ?? now)
        }
    }

    mutating func markShown(_ range: DateInterval, calendar: Calendar, now: Date) {
        for start in range.dayStarts(calendar: calendar) {
            days[start]?.lastShown = now
        }
    }

    mutating func markStale() {
        days = days.mapValues { day in
            var day = day
            day.isStale = true
            return day
        }
    }

    /// Drops every day outside `range` and marks the rest stale.
    mutating func removeAll(keeping range: DateInterval?, calendar: Calendar) {
        let kept = Set(range?.dayStarts(calendar: calendar) ?? [])
        days = days.filter { kept.contains($0.key) }
        markStale()
    }

    mutating func updateEvents(_ transform: (Event) -> Event) {
        days = days.mapValues { day in
            var day = day
            day.events = day.events.map(transform)
            return day
        }
    }

    /// Drops expired days, then the least recently shown past `capacity`.
    /// Days of the kept ranges stay.
    mutating func evict(now: Date, keeping ranges: [DateInterval], calendar: Calendar) {
        let kept = Set(ranges.flatMap { $0.dayStarts(calendar: calendar) })
        days = days.filter { kept.contains($0.key) || now.timeIntervalSince($0.value.fetchedAt) < Self.maxAge }
        let evictable = days.filter { !kept.contains($0.key) }
            .sorted { $0.value.lastShown < $1.value.lastShown }
        for (start, _) in evictable.prefix(max(0, days.count - Self.capacity)) {
            days[start] = nil
        }
    }
}
