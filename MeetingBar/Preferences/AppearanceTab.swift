//
//  AppearanceTab.swift
//  MeetingBar
//
//  Created by Andrii Leitsius on 13.01.2021.
//  Copyright © 2021 Andrii Leitsius. All rights reserved.
//

import Defaults
import SwiftUI

struct AppearanceTab: View {
    var body: some View {
        PreferencesGroupedForm {
            StatusBarSection()
            EventsSection()
            EventDetailsSection()
        }
    }
}

// MARK: - Events

struct EventsSection: View {
    @Default(.declinedEventsAppereance) var declinedEventsAppereance
    @Default(.personalEventsAppereance) var personalEventsAppereance
    @Default(.pastEventsAppereance) var pastEventsAppereance
    @Default(.allDayEvents) var allDayEvents
    @Default(.nonAllDayEvents) var nonAllDayEvents
    @Default(.showPendingEvents) var showPendingEvents
    @Default(.showTentativeEvents) var showTentativeEvents
    @Default(.showCardGuests) var showCardGuests
    @Default(.showCardDescription) var showCardDescription
    @Default(.weekStart) var weekStart

    var body: some View {
        Section(header: Text("preferences_appearance_events_title".loco())) {
            Toggle(
                preferenceLabel("preferences_appearance_events_all_day_title"),
                isOn: isShown($allDayEvents, shown: .show, hidden: .hide)
            )
            Toggle(
                preferenceLabel("preferences_appearance_events_no_meeting_link_title"),
                isOn: isShown($nonAllDayEvents, shown: .show, hidden: .hide_without_meeting_link)
            )
            Toggle(
                preferenceLabel("preferences_appearance_events_without_guest_title"),
                isOn: isShown($personalEventsAppereance, shown: .show_active, hidden: .hide)
            )
        }

        Section {
            Toggle(
                preferenceLabel("preferences_appearance_events_pending_title"),
                isOn: isShown($showPendingEvents, shown: .show, hidden: .hide)
            )
            Toggle(
                preferenceLabel("preferences_appearance_events_tentative_title"),
                isOn: isShown($showTentativeEvents, shown: .show, hidden: .hide)
            )
            Toggle(
                preferenceLabel("preferences_appearance_events_declined_title"),
                isOn: isShown($declinedEventsAppereance, shown: .strikethrough, hidden: .hide)
            )
            Toggle(
                preferenceLabel("preferences_appearance_events_past_title"),
                isOn: isShown($pastEventsAppereance, shown: .show_inactive, hidden: .hide)
            )
        }

        Section {
            Toggle(preferenceLabel("preferences_appearance_show_guests_title"), isOn: $showCardGuests)
            Toggle(preferenceLabel("preferences_appearance_show_description_title"), isOn: $showCardDescription)
        }

        Section {
            Picker(preferenceLabel("preferences_appearance_week_start_title"), selection: $weekStart) {
                ForEach(WeekStart.allCases, id: \.self) { start in
                    Text(weekdayName(start)).tag(start)
                }
            }
            .pickerStyle(.radioGroup)
        }
    }

    private func weekdayName(_ start: WeekStart) -> String {
        let formatter = DateFormatter()
        formatter.locale = I18N.instance.locale
        return formatter.standaloneWeekdaySymbols[start.firstWeekday - 1]
    }
}

// MARK: - Event details

struct EventDetailsSection: View {
    @Default(.showDetailsDateAndTime) var showDetailsDateAndTime
    @Default(.showDetailsLocation) var showDetailsLocation
    @Default(.showDetailsGuests) var showDetailsGuests
    @Default(.showDetailsDescription) var showDetailsDescription

    var body: some View {
        Section(header: Text("preferences_appearance_details_title".loco())) {
            Toggle(
                preferenceLabel("preferences_appearance_details_date_time_title"),
                isOn: $showDetailsDateAndTime
            )
            Toggle(preferenceLabel("preferences_appearance_details_location_title"), isOn: $showDetailsLocation)
            Toggle(preferenceLabel("preferences_appearance_show_guests_title"), isOn: $showDetailsGuests)
            Toggle(preferenceLabel("preferences_appearance_show_description_title"), isOn: $showDetailsDescription)
        }
    }
}

// MARK: - Status bar

struct StatusBarSection: View {
    @Default(.eventTitleIconFormat) var eventTitleIconFormat
    @Default(.eventTitleFormat) var eventTitleFormat
    @Default(.eventTimeFormat) var eventTimeFormat
    @Default(.statusbarEventTitleLength) var statusbarEventTitleLength
    @Default(.showEventMaxTimeUntilEventThreshold) var showEventMaxTimeUntilEventThreshold
    @Default(.showEventMaxTimeUntilEventEnabled) var showEventMaxTimeUntilEventEnabled
    @Default(.ongoingEventVisibility) var ongoingEventVisibility
    @Default(.showEventsForPeriod) var showEventsForPeriod

    var body: some View {
        Section(header: Text("preferences_appearance_status_bar_title".loco())) {
            Toggle(
                preferenceLabel("preferences_appearance_status_bar_icon_title"),
                isOn: isShown($eventTitleIconFormat, shown: .appicon, hidden: .none)
            )
            PreferencesChildPickerRow(
                title: preferenceLabel("preferences_appearance_status_bar_icon_type_title"),
                selection: shownValue($eventTitleIconFormat, hidden: .none, fallback: .appicon)
            ) {
                iconOption(.appicon, iconName: MenuStyleConstants.appIconName,
                           titleKey: "preferences_appearance_status_bar_icon_app_icon_value")
                iconOption(.calendar, iconName: EventTitleIconFormat.calendar.rawValue,
                           titleKey: "preferences_appearance_status_bar_icon_calendar_icon_value")
                iconOption(.eventtype, iconName: EventTitleIconFormat.eventtype.rawValue,
                           titleKey: "preferences_appearance_status_bar_icon_specific_icon_value")
            }
            .disabled(eventTitleIconFormat == .none)

            Toggle(
                preferenceLabel("preferences_appearance_status_bar_title_title"),
                isOn: isShown($eventTitleFormat, shown: .show, hidden: .none)
            )
            PreferencesChildPickerRow(
                title: preferenceLabel("preferences_appearance_status_bar_title_type_title"),
                selection: shownValue($eventTitleFormat, hidden: .none, fallback: .show)
            ) {
                Text("preferences_appearance_status_bar_title_event_title_value".loco())
                    .tag(EventTitleFormat.show)
                Text("preferences_appearance_status_bar_title_generic_value".loco())
                    .tag(EventTitleFormat.generic)
            }
            .disabled(eventTitleFormat == .none)

            PreferencesChildStepperRow(
                title: "preferences_appearance_status_bar_title_max_length".loco(),
                valueText: "preferences_appearance_status_bar_title_shorten_stepper".loco(statusbarEventTitleLength),
                value: $statusbarEventTitleLength,
                range: statusbarEventTitleLengthLimits.min ... statusbarEventTitleLengthLimits.max,
                step: 5
            )
            .disabled(eventTitleFormat != .show)

            Toggle(
                preferenceLabel("preferences_appearance_status_bar_time_title"),
                isOn: isShown($eventTimeFormat, shown: .show, hidden: .hide)
            )
            PreferencesChildPickerRow(
                title: preferenceLabel("preferences_appearance_status_bar_time_position_title"),
                selection: shownValue($eventTimeFormat, hidden: .hide, fallback: .show)
            ) {
                ForEach(PreferencesStatusBarTimePosition.allCases, id: \.format) { option in
                    Text(option.titleKey.loco()).tag(option.format)
                }
            }
            .disabled(eventTimeFormat == .hide)
        }

        Section {
            Picker(
                preferenceLabel("preferences_appearance_status_bar_next_event_period_title"),
                selection: $showEventsForPeriod
            ) {
                Text("preferences_appearance_events_show_events_for_today_value".loco())
                    .tag(ShowEventsForPeriod.today)
                Text("preferences_appearance_events_show_events_for_today_tomorrow_value".loco())
                    .tag(ShowEventsForPeriod.today_n_tomorrow)
            }
            .pickerStyle(.radioGroup)

            Toggle(
                preferenceLabel("preferences_appearance_status_bar_next_event_toggle"),
                isOn: $showEventMaxTimeUntilEventEnabled
            )

            PreferencesChildStepperRow(
                title: "preferences_appearance_status_bar_next_event_window".loco(),
                valueText: "preferences_appearance_status_bar_next_event_stepper".loco(
                    showEventMaxTimeUntilEventThreshold),
                value: $showEventMaxTimeUntilEventThreshold,
                range: 5 ... 720,
                step: 5
            )
            .disabled(!showEventMaxTimeUntilEventEnabled)

            Toggle(
                preferenceLabel("preferences_appearance_status_bar_ongoing_title"),
                isOn: isShown($ongoingEventVisibility, shown: .showTenMinBeforeNext, hidden: .hideImmediateAfter)
            )
            PreferencesChildPickerRow(
                title: preferenceLabel("preferences_appearance_status_bar_ongoing_duration_title"),
                selection: shownValue(
                    $ongoingEventVisibility, hidden: .hideImmediateAfter, fallback: .showTenMinBeforeNext)
            ) {
                Text("preferences_appearance_status_bar_ongoing_time_ten_after_value".loco())
                    .tag(OngoingEventVisibility.showTenMinAfter)
                Text("preferences_appearance_status_bar_ongoing_time_ten_before_next_value".loco())
                    .tag(OngoingEventVisibility.showTenMinBeforeNext)
            }
            .disabled(ongoingEventVisibility == .hideImmediateAfter)
        }
    }

    private func iconOption(_ format: EventTitleIconFormat, iconName: String, titleKey: String) -> some View {
        HStack {
            Image(nsImage: getImage(iconName: iconName))
                .resizable()
                .frame(width: 16.0, height: 16.0)
            Text(titleKey.loco())
        }
        .tag(format)
    }

    func getImage(iconName: String) -> NSImage {
        let icon = NSImage(named: iconName)
        icon!.size = NSSize(width: 16, height: 16)
        return icon!
    }
}

// MARK: - Bindings

/// Maps a stored setting to an on/off switch. Turning it on writes `shown`.
private func isShown<Value: Equatable>(_ value: Binding<Value>, shown: Value, hidden: Value) -> Binding<Bool> {
    Binding(
        get: { value.wrappedValue != hidden },
        set: { value.wrappedValue = $0 ? shown : hidden }
    )
}

/// The child picker's selection while its parent switch is off shows `fallback`
/// instead of the hidden value, which has no option of its own.
private func shownValue<Value: Equatable>(_ value: Binding<Value>, hidden: Value, fallback: Value) -> Binding<Value> {
    Binding(
        get: { value.wrappedValue == hidden ? fallback : value.wrappedValue },
        set: { value.wrappedValue = $0 }
    )
}

#Preview {
    AppearanceTab().frame(width: 700, height: 620)
}
