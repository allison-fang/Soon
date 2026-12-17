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

enum TimelineMode: String, CaseIterable, Sendable {
    case day
    case week

    var stepDays: Int {
        switch self {
        case .day: 1
        case .week: 7
        }
    }
}

enum WeekStart: String, CaseIterable, Sendable {
    case sunday
    case monday

    /// `Calendar.firstWeekday` numbering: 1 is Sunday.
    var firstWeekday: Int {
        switch self {
        case .sunday: 1
        case .monday: 2
        }
    }
}

extension Calendar {
    func startingWeeks(on start: WeekStart) -> Calendar {
        var calendar = self
        calendar.firstWeekday = start.firstWeekday
        return calendar
    }
}

extension TimelineDay {
    /// The day itself, or its week from the calendar's first weekday.
    func range(in mode: TimelineMode, now: Date, calendar: Calendar) -> DateInterval {
        let day = interval(now: now, calendar: calendar)
        switch mode {
        case .day: return day
        case .week: return calendar.dateInterval(of: .weekOfYear, for: day.start) ?? day
        }
    }
}

extension DateInterval {
    func days(calendar: Calendar) -> [DateInterval] {
        dayStarts(calendar: calendar).map { start in
            DateInterval(start: start, end: calendar.date(byAdding: .day, value: 1, to: start) ?? start)
        }
    }

    func dayStarts(calendar: Calendar) -> [Date] {
        var starts: [Date] = []
        var day = calendar.startOfDay(for: start)
        while day < end {
            starts.append(day)
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return starts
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
    /// Whether an event shows in this range. Ends are exclusive, so one ending
    /// at midnight stays off the next day; one without a length shows where it starts.
    func shows(from eventStart: Date, to eventEnd: Date) -> Bool {
        eventStart < end && (eventEnd > start || eventStart >= start)
    }

    func encloses(_ other: DateInterval) -> Bool {
        start <= other.start && other.end <= end
    }

    /// The ranges of as many days just before and just after, which ‹ and › reach.
    func neighbors(calendar: Calendar) -> [DateInterval] {
        let days = dayStarts(calendar: calendar).count
        guard let before = calendar.date(byAdding: .day, value: -days, to: start),
              let after = calendar.date(byAdding: .day, value: days, to: end)
        else { return [] }
        return [DateInterval(start: before, end: start), DateInterval(start: end, end: after)]
    }
}
