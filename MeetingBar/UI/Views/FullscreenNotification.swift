//
//  FullscreenNotification.swift
//  MeetingBar
//
//  Created by Andrii Leitsius on 31.07.2023.
//  Copyright © 2023 Andrii Leitsius. All rights reserved.
//

import Defaults
import SwiftUI

enum FullscreenNotificationAction: Equatable {
    case dismiss
    case join
}

struct FullscreenNotificationPresentation: Equatable {
    let actions: [FullscreenNotificationAction]

    static func make(
        for event: MBEvent,
        trigger: NotificationTrigger = .eventStart
    ) -> FullscreenNotificationPresentation {
        FullscreenNotificationPresentation(
            actions: event.meetingLink == nil || trigger == .eventEnd ? [.dismiss] : [.dismiss, .join]
        )
    }
}

/// The popover's details panel, enlarged and centered over a blurred desktop.
/// The countdown above and Dismiss below frame the card symmetrically.
struct FullscreenNotification: View {
    private static let stackSpacing: CGFloat = 22
    private static let cardWidth: CGFloat = 520
    private static let cardPadding: CGFloat = 28
    private static let cardCornerRadius: CGFloat = 18
    private static let outlineWidth: CGFloat = 3
    private static let gutter: CGFloat = 20
    private static let gutterSpacing: CGFloat = 14

    var event: MBEvent
    var trigger: NotificationTrigger = .eventStart
    /// Weak: the window owns this view through its NSHostingView, so a strong
    /// back-reference kept every closed alert (and its backing store) alive.
    weak var window: NSWindow?

    @Environment(\.colorScheme) private var colorScheme
    @Default(.timeFormat) private var timeFormat

    private var palette: TimelinePalette {
        timelinePalette(color: event.displayColor, colorScheme: colorScheme)
    }

    /// The details panel's neutral colors: the alert isn't about the response.
    private var colors: TimelineCardColors {
        timelineCardColors(for: .pending, color: event.displayColor, colorScheme: colorScheme)
    }

    private var calendarSwatch: TimelineRGB {
        timelinePalette(color: event.calendar.color, colorScheme: colorScheme).solid
    }

    var body: some View {
        let presentation = FullscreenNotificationPresentation.make(for: event, trigger: trigger)

        ZStack {
            VisualEffect()
                .ignoresSafeArea()
            VStack(spacing: Self.stackSpacing) {
                SwiftUI.TimelineView(.periodic(from: .now, by: 15)) { context in
                    Text(countdownText(now: context.date))
                        .font(.system(size: 22, weight: .semibold))
                }
                card(showsJoin: presentation.actions.contains(.join))
                dismissButton
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func card(showsJoin: Bool) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text(event.title.isEmpty ? "status_bar_no_title".loco() : event.title)
                .font(.system(size: 28, weight: .bold))
                .fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 12) {
                row(systemImage: "clock") {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(dateText)
                        if !event.isAllDay {
                            Text(timeText)
                                .font(.system(size: 15))
                                .foregroundColor(.secondary)
                        }
                    }
                }
                if let location = visibleLocation {
                    row(systemImage: "mappin.and.ellipse") {
                        Text(location)
                    }
                }
                HStack(spacing: Self.gutterSpacing) {
                    RoundedRectangle(cornerRadius: 4)
                        .fill(Color(calendarSwatch))
                        .frame(width: 14, height: 14)
                        .frame(width: Self.gutter)
                    Text(event.calendar.title)
                        .lineLimit(1)
                }
            }
            .font(.system(size: 16))
            if showsJoin {
                joinRow
            }
        }
        .padding(Self.cardPadding)
        .frame(width: Self.cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Self.cardCornerRadius)
                .fill(Color(palette.surface))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Self.cardCornerRadius)
                .strokeBorder(Color(palette.accent), lineWidth: Self.outlineWidth)
        )
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.16), radius: 35, y: 24)
    }

    private var joinRow: some View {
        HStack(spacing: 12) {
            Image(nsImage: getIconForMeetingService(event.meetingLink?.service))
                .resizable()
                .scaledToFit()
                .frame(width: 22, height: 22)
            Text(linkPreview)
                .font(.system(size: 15))
                .lineLimit(1)
                .truncationMode(.middle)
            Spacer(minLength: 0)
            TimelineJoinButton(
                isPrimary: true,
                size: .fullscreen,
                colors: colors,
                metrics: TimelineMetrics(),
                action: joinEvent
            )
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .frame(height: 56)
        .background(RoundedRectangle(cornerRadius: 12).fill(Color(colors.background)))
    }

    /// One control for both ways out: click it, or press the key it shows.
    private var dismissButton: some View {
        Button(action: dismiss) {
            HStack(spacing: 10) {
                Text("fullscreen_notification_dismiss_action".loco())
                    .font(.system(size: 15, weight: .semibold))
                Text("esc")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundColor(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .overlay(
                        RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(Color.primary.opacity(0.25), lineWidth: 1)
                    )
                    .accessibilityHidden(true)
            }
            .padding(.leading, 18)
            .padding(.trailing, 10)
            .frame(height: 40)
            .background(Capsule().fill(Color.primary.opacity(0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("fullscreen_notification_dismiss_action".loco())
    }

    private func row<Content: View>(
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .top, spacing: Self.gutterSpacing) {
            Image(systemName: systemImage)
                .foregroundColor(.secondary)
                .frame(width: Self.gutter)
            content()
        }
    }

    private func countdownText(now: Date) -> String {
        switch FullscreenNotificationCountdown.make(
            startDate: event.startDate,
            endDate: event.endDate,
            trigger: trigger,
            now: now
        ) {
        case .startingNow: "fullscreen_notification_starting_now".loco()
        case let .startsIn(minutes): "fullscreen_notification_starts_in_minutes".loco(minutes)
        case .endingNow: "fullscreen_notification_ending_now".loco()
        case let .endsIn(minutes): "fullscreen_notification_ends_in_minutes".loco(minutes)
        }
    }

    private var visibleLocation: String? {
        guard let location = event.location?.trimmingCharacters(in: .whitespacesAndNewlines),
              !location.isEmpty
        else { return nil }
        let isBareLink = location.contains("://") && !location.contains(" ")
        return isBareLink ? nil : location
    }

    private var dateText: String {
        let formatter = DateFormatter()
        formatter.locale = I18N.instance.locale
        formatter.setLocalizedDateFormatFromTemplate("EEEEMMMMd")
        let date = formatter.string(from: event.startDate)
        return event.isAllDay
            ? "\(date) · \("status_bar_event_start_time_all_day".loco())"
            : date
    }

    private var timeText: String {
        let formatter = DateFormatter()
        formatter.locale = I18N.instance.locale
        formatter.dateFormat = timeFormat == .am_pm ? "h:mm a" : "HH:mm"
        let minutes = Int(event.endDate.timeIntervalSince(event.startDate) / 60)
        return "status_bar_submenu_duration_all_day".loco(
            formatter.string(from: event.startDate),
            formatter.string(from: event.endDate),
            String(minutes)
        )
    }

    /// Host and short path only: query strings can carry meeting passwords.
    private var linkPreview: String {
        guard let url = event.meetingLink?.url, let rawHost = url.host else { return "" }
        let host = rawHost.hasPrefix("www.") ? String(rawHost.dropFirst(4)) : rawHost
        let path = url.path
        return path.count > 1 && path.count <= 24 ? host + path : host
    }

    func dismiss() {
        window?.close()
    }

    func joinEvent() {
        MeetingOpener.open(event: event)
        window?.close()
    }
}

/// Blurs the desktop behind the borderless alert window.
struct VisualEffect: NSViewRepresentable {
    func makeNSView(context _: Context) -> NSView {
        let view = NSVisualEffectView()
        view.material = .fullScreenUI
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_: NSView, context _: Context) {}
}

#if DEBUG
#Preview {
    FullscreenNotification(event: generateFakeEvent(), window: nil)
}
#endif
