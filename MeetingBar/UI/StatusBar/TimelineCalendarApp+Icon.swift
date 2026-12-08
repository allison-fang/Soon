//
//  TimelineCalendarApp+Icon.swift
//  MeetingBar
//

import AppKit
import SwiftUI

extension TimelineCalendarApp {
    /// A Google event's web link opens Google Calendar; anything else opens Calendar.
    init(eventURL url: URL?) {
        self = url?.host?.contains("google.com") == true ? .googleCalendar : .calendar
    }

    /// Google Calendar has no Mac app, so its logo is bundled.
    var icon: NSImage? {
        switch self {
        case .googleCalendar:
            return NSImage(named: "google_calendar_icon")
        case .calendar:
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal")
                .map { NSWorkspace.shared.icon(forFile: $0.path) }
        }
    }
}

/// A calendar app's logo, or a calendar symbol if the app can't be found.
struct CalendarAppIcon: View {
    let app: TimelineCalendarApp
    var size: CGFloat = 16

    var body: some View {
        if let icon = app.icon {
            Image(nsImage: icon)
                .resizable()
                .interpolation(.high)
                .frame(width: size, height: size)
        } else {
            Image(systemName: "calendar")
        }
    }
}
