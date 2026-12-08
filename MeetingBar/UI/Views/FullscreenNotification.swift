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
    case viewEvent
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
            actions: event.meetingLink == nil || trigger == .eventEnd
                ? [.viewEvent, .dismiss]
                : [.viewEvent, .dismiss, .join]
        )
    }
}

/// The popover's details panel, enlarged and centered over a blurred desktop.
/// The countdown above and the buttons below frame the card symmetrically.
struct FullscreenNotification: View {
    private static let stackSpacing: CGFloat = 22
    private static let cardWidth: CGFloat = 560
    private static let cardPadding: CGFloat = 28
    private static let sectionSpacing: CGFloat = 16
    private static let cardCornerRadius: CGFloat = 18
    private static let outlineWidth: CGFloat = 3
    private static let scale = EventDetailsScale.fullscreen

    var event: TimelineEventPresentation
    var trigger: NotificationTrigger = .eventStart
    /// Weak: the window owns this view through its NSHostingView, so a strong
    /// back-reference kept every closed alert (and its backing store) alive.
    weak var window: NSWindow?
    var onViewEvent: @MainActor (MBEvent) -> Void = { _ in }

    @Environment(\.colorScheme) private var colorScheme
    @Default(.timeFormat) private var timeFormat

    private var mbEvent: MBEvent { event.event }

    private var palette: TimelinePalette {
        timelinePalette(color: mbEvent.displayColor, colorScheme: colorScheme)
    }

    /// The details panel's neutral colors: the alert isn't about the response.
    private var colors: TimelineCardColors {
        timelineCardColors(for: .pending, color: mbEvent.displayColor, colorScheme: colorScheme)
    }

    private var timeText: EventDetailsTimeText {
        EventDetailsTimeText(
            start: mbEvent.startDate,
            end: mbEvent.endDate,
            isAllDay: mbEvent.isAllDay,
            recurrence: event.recurrenceRule,
            timeFormat: timeFormat,
            locale: I18N.instance.locale
        )
    }

    var body: some View {
        let presentation = FullscreenNotificationPresentation.make(for: mbEvent, trigger: trigger)

        ZStack {
            VisualEffect()
                .ignoresSafeArea()
            VStack(spacing: Self.stackSpacing) {
                SwiftUI.TimelineView(.periodic(from: .now, by: 15)) { context in
                    Text(countdownText(now: context.date))
                        .font(.system(size: 22, weight: .semibold))
                }
                card(showsJoin: presentation.actions.contains(.join))
                HStack(spacing: 12) {
                    capsuleButton(
                        "fullscreen_notification_view_event_action".loco(),
                        action: viewEvent
                    )
                    capsuleButton(
                        "fullscreen_notification_dismiss_action".loco(),
                        keyHint: "esc",
                        action: dismiss
                    )
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func card(showsJoin: Bool) -> some View {
        let showsBody = showsJoin || visibleLocation != nil
        return VStack(alignment: .leading, spacing: 0) {
            header
                .padding([.horizontal, .top], Self.cardPadding)
                .padding(.bottom, showsBody ? 22 : Self.cardPadding)
            if showsBody {
                Divider()
                VStack(alignment: .leading, spacing: Self.sectionSpacing) {
                    if showsJoin {
                        links
                    }
                    if let location = visibleLocation {
                        row(systemImage: "mappin.and.ellipse") {
                            Text(location)
                        }
                    }
                }
                .padding(.horizontal, Self.cardPadding)
                .padding(.top, 22)
                .padding(.bottom, Self.cardPadding)
            }
        }
        .font(.system(size: 16))
        .frame(width: Self.cardWidth, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: Self.cardCornerRadius)
                .fill(Color(palette.surface))
        )
        .overlay(
            RoundedRectangle(cornerRadius: Self.cardCornerRadius)
                .strokeBorder(Color(palette.accent), lineWidth: Self.outlineWidth)
        )
        .clipShape(RoundedRectangle(cornerRadius: Self.cardCornerRadius))
        .shadow(color: .black.opacity(colorScheme == .dark ? 0.5 : 0.16), radius: 35, y: 24)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: Self.sectionSpacing) {
            HStack(alignment: .top, spacing: Self.scale.gutterSpacing) {
                EventCalendarTile(calendar: mbEvent.calendar, scale: Self.scale)
                VStack(alignment: .leading, spacing: 9) {
                    Text(event.title)
                        .font(.system(size: 28, weight: .bold))
                        .fixedSize(horizontal: false, vertical: true)
                    if event.showsResponse {
                        EventResponseChip(event: event, scale: Self.scale)
                    }
                }
            }
            row(systemImage: "clock") {
                VStack(alignment: .leading, spacing: 3) {
                    Text(timeText.primary)
                    if let hint = timeText.hint {
                        Text(hint)
                            .font(.system(size: 15))
                            .foregroundColor(.secondary)
                    }
                }
            }
        }
    }

    /// Any link may be the one the meeting uses, so each gets Join.
    private var links: some View {
        VStack(alignment: .leading, spacing: 8) {
            EventLinkRow(
                service: mbEvent.meetingLink?.service,
                preview: event.linkPreview ?? "",
                scale: Self.scale,
                colors: colors,
                metrics: TimelineMetrics(),
                join: joinEvent
            )
            ForEach(event.alternateLinks) { link in
                EventLinkRow(
                    service: link.candidate.service,
                    preview: link.preview,
                    scale: Self.scale,
                    colors: colors,
                    metrics: TimelineMetrics(),
                    join: { join(link.candidate) }
                )
            }
        }
    }

    /// The same capsule for every way out; Dismiss also shows its key.
    private func capsuleButton(
        _ title: String,
        keyHint: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 10) {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                if let keyHint {
                    Text(keyHint)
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
            }
            .padding(.leading, 18)
            .padding(.trailing, keyHint == nil ? 18 : 10)
            .frame(height: 40)
            .background(Capsule().fill(Color.primary.opacity(0.1)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func row<Content: View>(
        systemImage: String,
        @ViewBuilder content: () -> Content
    ) -> some View {
        HStack(alignment: .top, spacing: Self.scale.gutterSpacing) {
            Image(systemName: systemImage)
                .foregroundColor(.secondary)
                .frame(width: Self.scale.gutter)
            content()
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func countdownText(now: Date) -> String {
        switch FullscreenNotificationCountdown.make(
            startDate: mbEvent.startDate,
            endDate: mbEvent.endDate,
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
        guard let location = mbEvent.location?.trimmingCharacters(in: .whitespacesAndNewlines),
              !location.isEmpty
        else { return nil }
        let isBareLink = location.contains("://") && !location.contains(" ")
        return isBareLink ? nil : location
    }

    func dismiss() {
        window?.close()
    }

    func viewEvent() {
        window?.close()
        onViewEvent(mbEvent)
    }

    func joinEvent() {
        MeetingOpener.open(event: mbEvent)
        window?.close()
    }

    private func join(_ candidate: MeetingLinkCandidate) {
        MeetingOpener.open(meetingLink: MeetingLink(service: candidate.service, url: candidate.url))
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
    let now = Date()
    let state = StatusBarMenuState.make(from: AppState(), now: now, day: .today)
    FullscreenNotification(
        event: StatusBarPopoverPresenter(state: state, now: now).event(generateFakeEvent()),
        window: nil
    )
}
#endif
