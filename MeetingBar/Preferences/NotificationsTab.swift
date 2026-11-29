//
//  NotificationsTab.swift
//  MeetingBar
//

import Defaults
import SwiftUI

struct NotificationsTab: View {
    @Default(.notificationRules) var storedRules

    private var rules: Binding<[NotificationRule]> {
        Binding(
            get: { storedRules ?? NotificationRule.defaults },
            set: { storedRules = $0 }
        )
    }

    private var showsDisabledWarning: Bool {
        rules.wrappedValue.contains { $0.presentation == .system } && checkNotificationSettings().1
    }

    var body: some View {
        PreferencesGroupedForm {
            NotificationTriggerSections(
                trigger: .eventStart, rules: rules, showsDisabledWarning: showsDisabledWarning)
            NotificationTriggerSections(trigger: .eventEnd, rules: rules)
        }
    }
}

/// One card per notification under the trigger's heading.
private struct NotificationTriggerSections: View {
    let trigger: NotificationTrigger
    @Binding var rules: [NotificationRule]
    var showsDisabledWarning = false

    private var firstRuleID: UUID? {
        rules.first { $0.trigger == trigger }?.id
    }

    var body: some View {
        if firstRuleID == nil {
            Section {
                Text("notifications_list_empty".loco())
                    .foregroundStyle(.secondary)
            } header: {
                header
            }
        }

        ForEach($rules) { $rule in
            if rule.trigger == trigger {
                Section {
                    NotificationRuleRows(rule: $rule) {
                        rules.removeAll { $0.id == rule.id }
                    }
                } header: {
                    if rule.id == firstRuleID {
                        header
                    }
                }
            }
        }
    }

    // The warning is its own container, so it rides in the first header
    // rather than inside a card.
    private var header: some View {
        VStack(alignment: .leading, spacing: 20) {
            if showsDisabledWarning {
                SystemNotificationsDisabledWarning()
                    .font(.body)
            }
            HStack {
                Text(trigger.sectionTitleKey.loco())
                Spacer()
                Button("notifications_add_button".loco()) {
                    rules.append(NotificationRule(trigger: trigger, timing: .atTime, presentation: .system))
                }
            }
        }
    }
}

private extension NotificationTrigger {
    var sectionTitleKey: String {
        switch self {
        case .eventStart: "notifications_section_event_start"
        case .eventEnd: "notifications_section_event_end"
        }
    }
}

/// A sentence ("System notification 1 minute before"), then indented rows
/// that opt in events without a meeting link or guests.
private struct NotificationRuleRows: View {
    @Binding var rule: NotificationRule
    let onRemove: () -> Void

    var body: some View {
        HStack {
            Picker(preferenceLabel("notifications_alert_style_title"), selection: $rule.presentation) {
                Text("notifications_alert_style_system".loco()).tag(NotificationPresentation.system)
                Text("notifications_alert_style_fullscreen".loco()).tag(NotificationPresentation.fullscreen)
            }
            .labelsHidden()
            .fixedSize()

            Picker(preferenceLabel("notifications_timing_title"), selection: $rule.timing) {
                Text(atTimeKey.loco()).tag(NotificationTiming.atTime)
                Text("general_one_minute_before".loco()).tag(NotificationTiming.oneMinuteBefore)
                Text("general_three_minute_before".loco()).tag(NotificationTiming.threeMinutesBefore)
                Text("general_five_minute_before".loco()).tag(NotificationTiming.fiveMinutesBefore)
            }
            .labelsHidden()
            .fixedSize()

            Spacer()

            Button(action: onRemove) {
                Image(systemName: "minus.circle")
            }
            .buttonStyle(.borderless)
            .help("general_delete".loco())
            .accessibilityLabel("general_delete".loco())
        }

        Group {
            Toggle(
                "notifications_include_without_link".loco(),
                isOn: $rule.scope.includesEventsWithoutMeetingLink
            )
            Toggle(
                "notifications_include_without_guests".loco(),
                isOn: $rule.scope.includesEventsWithoutGuests
            )
        }
        .toggleStyle(.checkbox)
        .padding(.leading, 16)
    }

    private var atTimeKey: String {
        switch rule.trigger {
        case .eventStart: "notifications_timing_at_start"
        case .eventEnd: "notifications_timing_at_end"
        }
    }
}

private struct SystemNotificationsDisabledWarning: View {
    var body: some View {
        PreferencesNoticeBanner(text: "notifications_disabled_warning".loco(), tone: .warning) {
            Button("notifications_open_system_settings_button".loco()) {
                NSWorkspace.shared.open(Links.notificationPreferences)
            }
        }
    }
}

#Preview {
    NotificationsTab().frame(width: 600, height: 500)
}
