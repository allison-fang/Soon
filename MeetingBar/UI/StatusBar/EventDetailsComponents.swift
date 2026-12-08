//
//  EventDetailsComponents.swift
//  MeetingBar
//

import SwiftUI

/// The details panel's pieces, shared with the full-screen alert at a larger scale.
enum EventDetailsScale {
    case popover
    case fullscreen

    var gutter: CGFloat { self == .popover ? 16 : 20 }
    var gutterSpacing: CGFloat { self == .popover ? 10 : 14 }

    var joinSize: TimelineJoinButton.Size { self == .popover ? .details : .fullscreen }
}

/// The calendar's color beside the title, centred on its first line.
struct EventCalendarTile: View {
    let calendar: MBCalendar
    var scale: EventDetailsScale = .popover

    @Environment(\.colorScheme) private var colorScheme

    private var side: CGFloat { scale == .popover ? 13 : 17 }
    private var lineHeight: CGFloat { scale == .popover ? 19 : 34 }

    var body: some View {
        RoundedRectangle(cornerRadius: scale == .popover ? 3 : 4)
            .fill(Color(timelinePalette(color: calendar.color, colorScheme: colorScheme).solid))
            .frame(width: side, height: side)
            .frame(width: scale.gutter, height: lineHeight)
            .contentShape(Rectangle())
            .help(calendar.title)
            .accessibilityElement()
            .accessibilityLabel(calendar.title)
    }
}

/// Status colors, not the calendar's, so the response reads at a glance.
/// An unanswered invitation is an empty dashed outline: a blank to fill in.
struct EventResponseChip: View {
    let event: TimelineEventPresentation
    var showsMenuIndicator = false
    var scale: EventDetailsScale = .popover

    private var fontSize: CGFloat { scale == .popover ? 10.5 : 14 }
    private var iconSize: CGFloat { scale == .popover ? 9 : 11 }
    private var height: CGFloat { scale == .popover ? 19 : 25 }
    private var cornerRadius: CGFloat { scale == .popover ? 4 : 5 }

    var body: some View {
        let isUnanswered = !event.isCanceled && event.response == .pending
        let style = TimelineResponseStyle.of(event)
        return HStack(spacing: scale == .popover ? 4 : 5) {
            if event.isSendingResponse {
                ProgressView()
                    .controlSize(.mini)
                    .scaleEffect(0.7)
                    .frame(width: iconSize, height: iconSize)
            } else if !isUnanswered {
                Image(systemName: style.systemImage)
                    .font(.system(size: iconSize, weight: .bold))
            }
            Text(isUnanswered
                ? "status_bar_details_rsvp".loco()
                : TimelineEventAccessibility.responseText(for: event))
                .font(.system(size: fontSize, weight: .semibold))
            if showsMenuIndicator {
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
            }
        }
        .foregroundColor(style.tint)
        .lineLimit(1)
        .fixedSize()
        .padding(.horizontal, scale == .popover ? 7 : 9)
        .frame(height: height)
        .background(
            RoundedRectangle(cornerRadius: cornerRadius)
                .fill(isUnanswered ? Color.clear : style.tint.opacity(0.16))
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius)
                .strokeBorder(
                    style.tint.opacity(isUnanswered ? 0.6 : 0),
                    style: StrokeStyle(lineWidth: 1, dash: [3, 2])
                )
        )
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius))
        .accessibilityElement(children: .combine)
    }
}

/// One meeting link: its service's icon, the link, and Join. Copy is optional.
struct EventLinkRow: View {
    let service: MeetingServices?
    let preview: String
    var scale: EventDetailsScale = .popover
    let colors: TimelineCardColors
    let metrics: TimelineMetrics
    var copy: (() -> Void)?
    let join: () -> Void

    private var iconSide: CGFloat { scale == .popover ? 14 : 20 }

    var body: some View {
        HStack(spacing: scale.gutterSpacing) {
            icon
                .frame(width: scale.gutter)
            HStack(spacing: scale == .popover ? 7 : 10) {
                previewText
                Spacer(minLength: 0)
                if let copy {
                    Button(action: copy) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 11, weight: .medium))
                    }
                    .buttonStyle(TimelineButtonStyle(isIconOnly: true))
                    .help("status_bar_submenu_copy_meeting_link".loco())
                    .accessibilityLabel("status_bar_submenu_copy_meeting_link".loco())
                }
                TimelineJoinButton(
                    isPrimary: true,
                    size: scale.joinSize,
                    colors: colors,
                    metrics: metrics,
                    action: join
                )
            }
            .padding(.leading, scale == .popover ? 9 : 14)
            .padding(.trailing, scale == .popover ? 4 : 8)
            .frame(height: scale == .popover ? 32 : 52)
            .background(
                RoundedRectangle(cornerRadius: scale == .popover ? 8 : 12)
                    .fill(Color(colors.background))
            )
        }
    }

    /// A service with its own icon shows it; any other link a generic one.
    @ViewBuilder
    private var icon: some View {
        if let service, service != .url,
           let provider = MeetingProvider.provider(for: service),
           provider.iconName != "no_online_session" {
            Image(nsImage: getIconForMeetingService(service))
                .resizable()
                .scaledToFit()
                .frame(width: iconSide, height: iconSide)
        } else {
            let image = Image(systemName: "video").foregroundColor(.secondary)
            if scale == .fullscreen {
                image.font(.system(size: 16))
            } else {
                image
            }
        }
    }

    /// The popover's text keeps the panel's own font.
    @ViewBuilder
    private var previewText: some View {
        let text = Text(preview)
            .lineLimit(1)
            .truncationMode(.middle)
        if scale == .fullscreen {
            text.font(.system(size: 15))
        } else {
            text
        }
    }
}
