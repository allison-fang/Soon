//
//  RecurrenceRuleText.swift
//  MeetingBar
//

import Foundation

extension RecurrenceRule {
    /// Google Calendar's wording in lower case, to follow the duration:
    /// "weekly on Monday", "every weekday", "monthly on the first Monday".
    func text(startDate: Date, calendar baseCalendar: Calendar = .current, locale: Locale) -> String {
        var calendar = baseCalendar
        calendar.locale = locale
        let interval = String(interval)

        let repeats: String
        switch frequency {
        case .daily:
            repeats = self.interval == 1
                ? "status_bar_details_repeat_daily".loco()
                : "status_bar_details_repeat_every_days".loco(interval)
        case .weekly:
            let weekdays: Set<Weekday>
            if case let .weekdays(days) = pattern {
                weekdays = days
            } else {
                weekdays = [calendar.component(.weekday, from: startDate)]
            }
            if self.interval == 1, weekdays == [2, 3, 4, 5, 6] {
                repeats = "status_bar_details_repeat_every_weekday".loco()
            } else {
                let names = Self.weekdayNames(weekdays, calendar: calendar, locale: locale)
                repeats = self.interval == 1
                    ? "status_bar_details_repeat_weekly_on".loco(names)
                    : "status_bar_details_repeat_every_weeks_on".loco(interval, names)
            }
        case .monthly:
            switch pattern {
            case let .nthWeekday(position, weekday):
                let ordinal = Self.ordinal(position)
                let name = calendar.standaloneWeekdaySymbols[weekday - 1]
                repeats = self.interval == 1
                    ? "status_bar_details_repeat_monthly_on_nth_weekday".loco(ordinal, name)
                    : "status_bar_details_repeat_every_months_on_nth_weekday".loco(interval, ordinal, name)
            default:
                var day = calendar.component(.day, from: startDate)
                if case let .monthDay(monthDay) = pattern { day = monthDay }
                repeats = self.interval == 1
                    ? "status_bar_details_repeat_monthly_on_day".loco(String(day))
                    : "status_bar_details_repeat_every_months_on_day".loco(interval, String(day))
            }
        case .yearly:
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate("MMMMd")
            let date = formatter.string(from: startDate)
            repeats = self.interval == 1
                ? "status_bar_details_repeat_annually_on".loco(date)
                : "status_bar_details_repeat_every_years_on".loco(interval, date)
        }

        switch end {
        case .never:
            return repeats
        case let .count(count):
            return "status_bar_details_repeat_times".loco(repeats, String(count))
        case let .until(date):
            let formatter = DateFormatter()
            formatter.locale = locale
            formatter.calendar = calendar
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate("MMMdyyyy")
            return "status_bar_details_repeat_until".loco(repeats, formatter.string(from: date))
        }
    }

    /// In the locale's week order: "Monday and Wednesday".
    private static func weekdayNames(_ weekdays: Set<Weekday>, calendar: Calendar, locale: Locale) -> String {
        let ordered = weekdays.sorted {
            ($0 - calendar.firstWeekday + 7) % 7 < ($1 - calendar.firstWeekday + 7) % 7
        }
        let formatter = ListFormatter()
        formatter.locale = locale
        let names = ordered.map { calendar.standaloneWeekdaySymbols[$0 - 1] }
        return formatter.string(from: names) ?? names.joined(separator: ", ")
    }

    private static func ordinal(_ position: Int) -> String {
        switch position {
        case 1: return "status_bar_details_repeat_first".loco()
        case 2: return "status_bar_details_repeat_second".loco()
        case 3: return "status_bar_details_repeat_third".loco()
        case 4: return "status_bar_details_repeat_fourth".loco()
        default: return "status_bar_details_repeat_last".loco()
        }
    }
}
