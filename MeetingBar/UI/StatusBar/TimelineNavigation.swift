//
//  TimelineNavigation.swift
//  MeetingBar
//

import Foundation

/// The day the timeline shows. `today` follows the clock, so a timeline left
/// on today shows the new day after midnight; any other day stays put.
enum TimelineDay: Equatable, Sendable {
    case today
    case date(Date)

    func start(now: Date, calendar: Calendar) -> Date {
        switch self {
        case .today: calendar.startOfDay(for: now)
        case let .date(date): calendar.startOfDay(for: date)
        }
    }

    func interval(now: Date, calendar: Calendar) -> DateInterval {
        let start = start(now: now, calendar: calendar)
        let end = calendar.date(byAdding: .day, value: 1, to: start) ?? start.addingTimeInterval(86400)
        return DateInterval(start: start, end: end)
    }

    func stepped(by days: Int, now: Date, calendar: Calendar) -> TimelineDay {
        let start = start(now: now, calendar: calendar)
        guard let target = calendar.date(byAdding: .day, value: days, to: start) else { return self }
        return .showing(target, now: now, calendar: calendar)
    }

    static func showing(_ date: Date, now: Date, calendar: Calendar) -> TimelineDay {
        calendar.isDate(date, inSameDayAs: now) ? .today : .date(calendar.startOfDay(for: date))
    }
}

extension EventSelectionPeriod {
    /// The days every refresh fetches, which drive notifications and the next meeting.
    func refreshWindow(now: Date, calendar: Calendar) -> DateInterval {
        let start = calendar.startOfDay(for: now)
        let days = self == .todayAndTomorrow ? 2 : 1
        let end = calendar.date(byAdding: .day, value: days, to: start) ?? start
        return DateInterval(start: start, end: end)
    }
}

extension DateInterval {
    func encloses(_ other: DateInterval) -> Bool {
        start <= other.start && other.end <= end
    }
}
