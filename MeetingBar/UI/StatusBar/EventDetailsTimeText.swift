//
//  EventDetailsTimeText.swift
//  MeetingBar
//

import Foundation

/// The details panel's date and time: "Mon, Dec 7 · 10:00 – 10:30 AM", with
/// the duration and repeat rule as a quieter hint below: "30 minutes, weekly on Monday".
struct EventDetailsTimeText: Equatable {
    let primary: String
    let hint: String?

    init(
        start: Date,
        end: Date,
        isAllDay: Bool,
        recurrence: RecurrenceRule? = nil,
        timeFormat: TimeFormat,
        locale: Locale,
        calendar baseCalendar: Calendar = .current
    ) {
        var calendar = baseCalendar
        calendar.locale = locale

        let dateFormatter = DateFormatter()
        dateFormatter.locale = locale
        dateFormatter.calendar = calendar
        dateFormatter.timeZone = calendar.timeZone
        dateFormatter.setLocalizedDateFormatFromTemplate("EEEMMMd")

        if isAllDay {
            // All-day ends are exclusive: an event on Dec 7 ends at midnight on Dec 8.
            let lastDay = calendar.date(byAdding: .second, value: -1, to: end) ?? start
            let days = calendar.isDate(start, inSameDayAs: lastDay)
                ? dateFormatter.string(from: start)
                : "\(dateFormatter.string(from: start)) – \(dateFormatter.string(from: lastDay))"
            primary = "\(days) · \("status_bar_event_start_time_all_day".loco())"
            hint = Self.hint(duration: nil, recurrence: recurrence, start: start, calendar: calendar, locale: locale)
            return
        }

        let timeFormatter = DateFormatter()
        timeFormatter.locale = locale
        timeFormatter.calendar = calendar
        timeFormatter.timeZone = calendar.timeZone
        timeFormatter.dateFormat = timeFormat == .am_pm ? "h:mm a" : "HH:mm"

        if calendar.isDate(start, inSameDayAs: end) {
            primary = "\(dateFormatter.string(from: start)) · "
                + "\(timeFormatter.string(from: start)) – \(timeFormatter.string(from: end))"
        } else {
            primary = "\(dateFormatter.string(from: start)), \(timeFormatter.string(from: start)) – "
                + "\(dateFormatter.string(from: end)), \(timeFormatter.string(from: end))"
        }
        hint = Self.hint(
            duration: Self.duration(from: start, to: end, calendar: calendar),
            recurrence: recurrence,
            start: start,
            calendar: calendar,
            locale: locale
        )
    }

    private static func hint(
        duration: String?,
        recurrence: RecurrenceRule?,
        start: Date,
        calendar: Calendar,
        locale: Locale
    ) -> String? {
        guard let repeats = recurrence?.text(startDate: start, calendar: calendar, locale: locale) else {
            return duration
        }
        guard let duration else {
            return repeats.prefix(1).uppercased(with: locale) + repeats.dropFirst()
        }
        return "status_bar_details_duration_repeat".loco(duration, repeats)
    }

    /// "30 minutes", "2 hours", or "1h 30m": the full form of two units would
    /// read "1 hour, 30 minutes", a comma that clashes with the repeat rule after it.
    private static func duration(from start: Date, to end: Date, calendar: Calendar) -> String? {
        let minutes = Int(end.timeIntervalSince(start) / 60)
        guard minutes > 0 else { return nil }
        let formatter = DateComponentsFormatter()
        formatter.calendar = calendar
        formatter.allowedUnits = [.day, .hour, .minute]
        formatter.unitsStyle = minutes < 60 || minutes % 60 == 0 ? .full : .abbreviated
        return formatter.string(from: TimeInterval(minutes * 60))
    }
}
