//
//  RecurrenceRule.swift
//  MeetingBar
//

import Foundation

/// How an event repeats, in the shapes the details panel can put into words.
/// Rules outside them parse to `nil`, so the panel never shows a wrong rule.
public struct RecurrenceRule: Equatable, Hashable, Sendable {
    public enum Frequency: Sendable {
        case daily, weekly, monthly, yearly
    }

    /// `Calendar` weekday numbers: 1 is Sunday.
    public typealias Weekday = Int

    public enum Pattern: Equatable, Hashable, Sendable {
        /// Repeats on the start date's own day, weekday or date.
        case simple
        case weekdays(Set<Weekday>)
        case monthDay(Int)
        /// `position` is 1–4, or -1 for the last.
        case nthWeekday(position: Int, weekday: Weekday)
    }

    public enum End: Equatable, Hashable, Sendable {
        case never
        case count(Int)
        case until(Date)
    }

    public var frequency: Frequency
    public var interval: Int
    public var pattern: Pattern
    public var end: End

    public init(frequency: Frequency, interval: Int = 1, pattern: Pattern = .simple, end: End = .never) {
        self.frequency = frequency
        self.interval = interval
        self.pattern = pattern
        self.end = end
    }

    /// Parses Google's `recurrence` lines. More than one `RRULE`, or any part
    /// that changes which days match beyond what `Pattern` holds, gives `nil`.
    /// `EXDATE` and `RDATE` lines are skipped: Google Calendar's own wording ignores them too.
    public static func parse(googleRecurrence lines: [String]) -> RecurrenceRule? {
        let rules = lines.filter { $0.uppercased().hasPrefix("RRULE:") }
        guard rules.count == 1 else { return nil }
        return parse(rrule: String(rules[0].dropFirst("RRULE:".count)))
    }

    public static func parse(rrule: String) -> RecurrenceRule? {
        var parts: [String: String] = [:]
        for part in rrule.split(separator: ";") {
            let pair = part.split(separator: "=", maxSplits: 1).map { String($0).uppercased() }
            guard pair.count == 2 else { return nil }
            parts[pair[0]] = pair[1]
        }

        let frequency: Frequency
        switch parts.removeValue(forKey: "FREQ") {
        case "DAILY": frequency = .daily
        case "WEEKLY": frequency = .weekly
        case "MONTHLY": frequency = .monthly
        case "YEARLY": frequency = .yearly
        default: return nil
        }

        var interval = 1
        if let value = parts.removeValue(forKey: "INTERVAL") {
            guard let parsed = Int(value), parsed >= 1 else { return nil }
            interval = parsed
        }

        var end = End.never
        if let value = parts.removeValue(forKey: "COUNT") {
            guard let count = Int(value), count >= 1 else { return nil }
            end = .count(count)
        }
        if let value = parts.removeValue(forKey: "UNTIL") {
            guard end == .never, let date = untilDate(value) else { return nil }
            end = .until(date)
        }
        // Only changes which day starts a week, not which days match.
        parts.removeValue(forKey: "WKST")

        var pattern = Pattern.simple
        let byDay = parts.removeValue(forKey: "BYDAY")
        let byMonthDay = parts.removeValue(forKey: "BYMONTHDAY")
        let byMonth = parts.removeValue(forKey: "BYMONTH")
        guard parts.isEmpty else { return nil }

        switch frequency {
        case .daily:
            guard byDay == nil, byMonthDay == nil, byMonth == nil else { return nil }
        case .weekly:
            guard byMonthDay == nil, byMonth == nil else { return nil }
            if let byDay {
                let days = byDay.split(separator: ",").map { weekday(String($0)) }
                guard !days.isEmpty, days.allSatisfy({ $0 != nil }) else { return nil }
                pattern = .weekdays(Set(days.compactMap { $0 }))
            }
        case .monthly:
            guard byMonth == nil, byDay == nil || byMonthDay == nil else { return nil }
            if let byMonthDay {
                guard let day = Int(byMonthDay), (1 ... 31).contains(day) else { return nil }
                pattern = .monthDay(day)
            } else if let byDay {
                guard let nth = nthWeekday(byDay) else { return nil }
                pattern = nth
            }
        case .yearly:
            guard byDay == nil, byMonthDay == nil, byMonth == nil else { return nil }
        }

        return RecurrenceRule(frequency: frequency, interval: interval, pattern: pattern, end: end)
    }

    private static let weekdayCodes = ["SU": 1, "MO": 2, "TU": 3, "WE": 4, "TH": 5, "FR": 6, "SA": 7]

    private static func weekday(_ code: String) -> Weekday? {
        weekdayCodes[code]
    }

    /// "2MO" or "-1FR": the second Monday, the last Friday.
    private static func nthWeekday(_ value: String) -> Pattern? {
        guard value.count >= 3, !value.contains(",") else { return nil }
        let code = String(value.suffix(2))
        guard let weekday = weekday(code),
              let position = Int(value.dropLast(2)),
              (1 ... 4).contains(position) || position == -1
        else { return nil }
        return .nthWeekday(position: position, weekday: weekday)
    }

    /// `UNTIL` is a UTC date-time ("20270301T075959Z") or, for all-day
    /// events, a date, read as local so it shows as the same day.
    private static func untilDate(_ value: String) -> Date? {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = value.hasSuffix("Z") ? TimeZone(identifier: "UTC") : .current
        for format in ["yyyyMMdd'T'HHmmss'Z'", "yyyyMMdd'T'HHmmss", "yyyyMMdd"] {
            formatter.dateFormat = format
            if let date = formatter.date(from: value) { return date }
        }
        return nil
    }
}

/// Identifies one Google series across its occurrences.
public struct RecurrenceSeriesKey: Hashable, Sendable {
    public let calendarID: String
    public let seriesID: String

    public init(calendarID: String, seriesID: String) {
        self.calendarID = calendarID
        self.seriesID = seriesID
    }
}
