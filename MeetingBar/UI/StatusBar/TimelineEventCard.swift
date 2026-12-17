//
//  TimelineEventCard.swift
//  MeetingBar
//

import AppKit
import SwiftUI

extension Color {
    init(_ rgb: TimelineRGB) {
        self.init(.sRGB, red: rgb.red, green: rgb.green, blue: rgb.blue, opacity: 1)
    }
}

extension TimelineRGB {
    init(_ color: NSColor) {
        let srgb = color.usingColorSpace(.sRGB) ?? .gray
        self.init(
            red: Double(srgb.redComponent),
            green: Double(srgb.greenComponent),
            blue: Double(srgb.blueComponent)
        )
    }
}

/// Past and dismissed events stay in their color, only quieter.
func timelineCardColors(
    for response: TimelineEventResponse,
    kind: MBEventKind = .regular,
    color: NSColor,
    colorScheme: ColorScheme,
    isDimmed: Bool = false
) -> TimelineCardColors {
    let palette = timelinePalette(color: color, colorScheme: colorScheme)
    return kind == .outOfOffice
        ? palette.outOfOfficeColors(isDimmed: isDimmed)
        : palette.colors(for: response, isDimmed: isDimmed)
}

func timelineAccent(color: NSColor, colorScheme: ColorScheme) -> Color {
    Color(timelinePalette(color: color, colorScheme: colorScheme).accent)
}

func timelinePalette(color: NSColor, colorScheme: ColorScheme) -> TimelinePalette {
    TimelinePalette(
        calendar: TimelineRGB(color),
        scheme: colorScheme == .dark ? .dark : .light
    )
}

struct TimelineStripes: View {
    let color: Color

    var body: some View {
        Canvas { context, size in
            var path = Path()
            var x = -size.height
            while x < size.width {
                path.move(to: CGPoint(x: x, y: size.height))
                path.addLine(to: CGPoint(x: x + size.height, y: 0))
                x += 11
            }
            context.stroke(path, with: .color(color), lineWidth: 5)
        }
    }
}

/// Fill and border of a card in a given state, shared with the details chip.
struct TimelineCardBackground: View {
    let colors: TimelineCardColors
    let cornerRadius: CGFloat
    /// The calendar's color down the leading edge, under an event's own color.
    var leadingStripe: TimelineRGB?
    var leadingStripeWidth: CGFloat = 0

    private var shape: RoundedRectangle {
        RoundedRectangle(cornerRadius: cornerRadius)
    }

    var body: some View {
        ZStack {
            Color(colors.background)
            if let stripes = colors.stripes {
                TimelineStripes(color: Color(stripes))
            }
            if let leadingStripe {
                Color(leadingStripe)
                    .frame(width: leadingStripeWidth)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .clipShape(shape)
        .overlay {
            if let border = colors.border {
                shape.strokeBorder(Color(border), lineWidth: 1)
            }
        }
    }
}

struct TimelineAvatar: View {
    let guest: TimelineGuest
    let fill: Color
    let text: Color
    var size: CGFloat = 16
    var ring: Color?

    var body: some View {
        Text(guest.initial)
            .font(.system(size: size * 0.52, weight: .semibold))
            .foregroundColor(text)
            .lineLimit(1)
            .frame(width: size, height: size)
            .background(Circle().fill(fill))
            .overlay {
                if let ring {
                    Circle().stroke(ring, lineWidth: 1.5)
                }
            }
    }
}

struct TimelineAvatarStack: View {
    private static let maxVisible = 3

    let guests: [TimelineGuest]
    let colors: TimelineCardColors
    let size: CGFloat

    private var overflow: Int { max(guests.count - Self.maxVisible, 0) }

    var body: some View {
        HStack(spacing: -4) {
            ForEach(guests.prefix(Self.maxVisible)) { guest in
                TimelineAvatar(
                    guest: guest,
                    fill: Color(colors.avatarFill),
                    text: Color(colors.avatarText),
                    size: size,
                    ring: Color(colors.background)
                )
            }
            if overflow > 0 {
                Text("+\(overflow)")
                    .font(.system(size: size * 0.6, weight: .semibold))
                    .foregroundColor(Color(colors.detail))
                    .padding(.leading, 7)
            }
        }
        .accessibilityHidden(true)
    }
}

/// The icon alone on cards, so every card looks the same whatever its size;
/// spelled out in the details panel.
struct TimelineJoinButton: View {
    enum Size {
        case card
        case compactCard
        case details
        case fullscreen
    }

    let isPrimary: Bool
    var size: Size = .card
    let colors: TimelineCardColors
    let metrics: TimelineMetrics
    let action: () -> Void

    private var title: String { "notifications_meetingbar_join_event_action".loco() }

    private var fill: TimelineRGB {
        isPrimary ? colors.primaryActionFill : colors.quietActionFill
    }

    private var text: TimelineRGB {
        isPrimary ? colors.primaryActionText : colors.quietActionText
    }

    private var height: CGFloat {
        switch size {
        case .card: metrics.joinHeight
        case .compactCard: metrics.compactJoinHeight
        case .details: 24
        case .fullscreen: 36
        }
    }

    private var iconSize: CGFloat {
        switch size {
        case .card: 9
        case .compactCard: 7
        case .details: 10
        case .fullscreen: 13
        }
    }

    private var horizontalPadding: CGFloat {
        switch size {
        case .card: 5
        case .compactCard: 4
        case .details: 12
        case .fullscreen: 20
        }
    }

    private var titleSize: CGFloat { size == .fullscreen ? 15 : 12 }

    var body: some View {
        Button(action: action) {
            HStack(spacing: size == .fullscreen ? 6 : 4) {
                Image(systemName: "video.fill")
                    .font(.system(size: iconSize, weight: .semibold))
                if size == .details || size == .fullscreen {
                    Text(title)
                        .font(.system(size: titleSize, weight: .semibold))
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, horizontalPadding)
            .foregroundColor(Color(text))
            .frame(height: height)
            .background(Capsule().fill(Color(fill)))
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .fixedSize()
        .help(title)
        .accessibilityLabel(title)
    }
}

/// Draws one event at a size derived from its duration, showing as much as
/// that height can carry.
struct TimelineEventCard: View {
    let event: TimelineEventPresentation
    let size: CGSize
    let metrics: TimelineMetrics
    /// Under the pointer: the card takes a tint and a shadow.
    let isHovered: Bool
    /// Clicked, so its details stay open: the card grows and takes a shadow.
    let isSelected: Bool
    var visibility = TimelineCardVisibility()
    /// Set when the card scrolls under a pinned header this tall.
    var headerHeight: CGFloat?
    let onJoin: () -> Void
    let onClick: () -> Void
    let onHover: (Bool) -> Void
    let registerAnchor: (TimelineAnchorView) -> Void

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var isDimmed: Bool { event.phase == .past || event.isDismissed }

    private var colors: TimelineCardColors {
        timelineCardColors(
            for: event.response,
            kind: event.event.kind,
            color: event.event.displayColor,
            colorScheme: colorScheme,
            isDimmed: isDimmed
        )
    }

    /// The calendar's own card in this state supplies the stripe's color.
    private var calendarStripe: TimelineRGB? {
        guard event.event.color != nil else { return nil }
        let calendarColors = timelineCardColors(
            for: event.response,
            kind: event.event.kind,
            color: event.event.calendar.color,
            colorScheme: colorScheme,
            isDimmed: isDimmed
        )
        return calendarColors.border ?? calendarColors.background
    }

    private var isPrimaryJoin: Bool {
        (event.isNext || event.phase == .current) && !isDimmed && event.response != .declined
    }

    private var otherGuests: [TimelineGuest] { event.guests.filter { !$0.isCurrentUser } }

    private var fit: TimelineCardContent {
        TimelineCardContent(
            width: size.width,
            height: size.height,
            oneRowHeight: metrics.cardRowHeight,
            twoRowHeight: metrics.twoRowCardHeight,
            threeRowHeight: metrics.threeRowCardHeight,
            hasGuests: visibility.guests && !otherGuests.isEmpty,
            hasDescription: visibility.description && event.descriptionPreview != nil
        )
    }

    var body: some View {
        let fit = fit
        return content(fit)
            .padding(.horizontal, metrics.cardHorizontalPadding)
            .padding(.leading, calendarStripe == nil ? 0 : metrics.cardCalendarStripeWidth)
            .padding(.vertical, fit.centersTitle ? 0 : metrics.cardVerticalPadding)
            .frame(
                width: size.width,
                height: size.height,
                alignment: fit.centersTitle ? .leading : .topLeading
            )
            .background(raisedBackground)
            .animation(growAnimation, value: isSelected)
            .animation(.easeOut(duration: 0.15), value: isRaised)
            .contentShape(RoundedRectangle(cornerRadius: metrics.cardCornerRadius))
            .onTapGesture(perform: onClick)
            .background(TimelineAnchor(
                onHover: onHover, cursor: .pointingHand, headerHeight: headerHeight, register: registerAnchor
            ))
            .accessibilityElement(children: .combine)
            .accessibilityLabel(TimelineEventAccessibility.label(for: event))
            .accessibilityAddTraits(event.canJoin ? .isButton : [])
            .accessibilityAction {
                if event.canJoin { onJoin() }
            }
    }

    @ViewBuilder
    private func content(_ fit: TimelineCardContent) -> some View {
        if fit.rows == 1 {
            titleRow(fit)
        } else {
            VStack(alignment: .leading, spacing: metrics.cardRowSpacing) {
                titleRow(fit)
                if fit.showsAvatars {
                    TimelineAvatarStack(guests: otherGuests, colors: colors, size: metrics.avatarSize)
                        .frame(height: metrics.cardRowHeight)
                }
                if fit.showsDescription, let description = event.descriptionPreview {
                    detailText(description)
                        .frame(height: metrics.cardRowHeight)
                }
            }
        }
    }

    private func titleRow(_ fit: TimelineCardContent) -> some View {
        HStack(spacing: 6) {
            titleText(size: fit.isCompact ? metrics.cardCompactTitleSize : metrics.cardTitleSize)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)

            if event.canJoin {
                TimelineJoinButton(
                    isPrimary: isPrimaryJoin,
                    size: fit.isCompact ? .compactCard : .card,
                    colors: colors,
                    metrics: metrics,
                    action: onJoin
                )
            }
        }
        .frame(height: fit.isCompact ? size.height : metrics.cardRowHeight)
    }

    private func titleText(size: CGFloat) -> Text {
        let title = event.response == .declined ? Text(event.title).strikethrough() : Text(event.title)
        let symbol = event.isDismissed ? "bell.slash" : event.event.kind.timelineSymbol
        let text = symbol.map { Text(Image(systemName: $0)) + Text(" ") + title } ?? title
        return text
            .font(.system(size: size, weight: .semibold))
            .foregroundColor(Color(colors.title))
    }

    private func detailText(_ text: String) -> some View {
        Text(text)
            .font(.system(size: metrics.cardDetailSize))
            .foregroundColor(Color(colors.detail))
            .lineLimit(1)
            .truncationMode(.tail)
    }

    private var isRaised: Bool { isHovered || isSelected }

    /// Grows the fill rather than scaling the card, which would stretch its text.
    private var growth: CGFloat {
        isSelected && !reduceMotion ? metrics.cardSelectedGrowth : 0
    }

    private var growAnimation: Animation {
        isSelected && !reduceMotion ? metrics.selectedSpring : .easeOut(duration: 0.15)
    }

    private var raisedBackground: some View {
        let radius = metrics.cardCornerRadius + growth
        return TimelineCardBackground(
            colors: colors,
            cornerRadius: radius,
            leadingStripe: calendarStripe,
            leadingStripeWidth: metrics.cardCalendarStripeWidth
        )
        .overlay(hoverTint(cornerRadius: radius))
        .padding(-growth)
        .shadow(
            color: .black.opacity(isRaised ? 0.28 : 0),
            radius: isRaised ? 6 : 0,
            y: isRaised ? 2 : 0
        )
    }

    private func hoverTint(cornerRadius: CGFloat) -> some View {
        RoundedRectangle(cornerRadius: cornerRadius)
            .fill(colorScheme == .dark ? Color.white : Color.black)
            .opacity(isHovered ? (colorScheme == .dark ? metrics.hoverLightening : metrics.hoverDarkening) : 0)
            .animation(metrics.hoverTintAnimation, value: isHovered)
    }
}

extension MBEventKind {
    /// The marks Google Calendar puts before these events' titles.
    var timelineSymbol: String? {
        switch self {
        case .outOfOffice: "calendar.badge.minus"
        case .focusTime: "headphones"
        case .regular, .fromGmail: nil
        }
    }
}

/// Response icon and color, shared by the details chip and guest badges.
struct TimelineResponseStyle: Equatable {
    let systemImage: String
    let tint: Color

    static let going = TimelineResponseStyle(systemImage: "checkmark", tint: .green)
    static let maybe = TimelineResponseStyle(systemImage: "questionmark", tint: .gray)
    static let notGoing = TimelineResponseStyle(systemImage: "xmark", tint: .red)
    static let awaitingReply = TimelineResponseStyle(systemImage: "clock", tint: .secondary)
    static let canceled = TimelineResponseStyle(systemImage: "nosign", tint: .red)

    static func of(_ event: TimelineEventPresentation) -> TimelineResponseStyle {
        if event.isCanceled { return .canceled }
        switch event.response {
        case .accepted: return .going
        case .pending: return .awaitingReply
        case .tentative: return .maybe
        case .declined: return .notGoing
        }
    }

    /// Guests who haven't answered get no badge.
    static func of(_ status: MBEventAttendeeStatus) -> TimelineResponseStyle? {
        switch status {
        case .accepted: return .going
        case .tentative: return .maybe
        case .declined: return .notGoing
        default: return nil
        }
    }
}

/// The grid conveys time and response visually, so spoken labels state them.
@MainActor
enum TimelineEventAccessibility {
    static func label(for event: TimelineEventPresentation) -> String {
        ([event.title, timeText(for: event.event)]
            + (event.showsResponse ? [responseText(for: event)] : [])
            + (event.isDismissed ? ["status_bar_event_dismissed_mark".loco()] : []))
            .joined(separator: ", ")
    }

    static func responseText(for event: TimelineEventPresentation) -> String {
        if event.isCanceled {
            return "status_bar_details_status_canceled".loco()
        }
        switch event.response {
        case .accepted: return "status_bar_details_status_accepted".loco()
        case .pending: return "status_bar_details_status_pending".loco()
        case .tentative: return "status_bar_details_status_tentative".loco()
        case .declined: return "status_bar_details_status_declined".loco()
        }
    }

    private static func timeText(for event: MBEvent) -> String {
        guard !event.isAllDay else { return "status_bar_event_start_time_all_day".loco() }
        let formatter = DateIntervalFormatter()
        formatter.locale = I18N.instance.locale
        formatter.dateStyle = .none
        formatter.timeStyle = .short
        return formatter.string(from: event.startDate, to: event.endDate)
    }
}

/// Bridges a piece of the timeline to AppKit. SwiftUI's `onHover` follows the
/// active app, but this panel never activates it, so hover needs a tracking
/// area that is always live. Scrolling goes through the same view because
/// `ScrollViewProxy` misplaces offset content on macOS.
struct TimelineAnchor: NSViewRepresentable {
    var onHover: ((Bool) -> Void)?
    var cursor: NSCursor?
    var headerHeight: CGFloat?
    var register: (TimelineAnchorView) -> Void = { _ in }

    func makeNSView(context _: Context) -> TimelineAnchorView {
        TimelineAnchorView()
    }

    func updateNSView(_ view: TimelineAnchorView, context _: Context) {
        view.onHover = onHover
        view.cursor = cursor
        view.headerHeight = headerHeight
        register(view)
    }
}

final class TimelineAnchorView: NSView {
    var onHover: ((Bool) -> Void)?
    var cursor: NSCursor?
    /// Set when this view scrolls under a pinned header this tall.
    var headerHeight: CGFloat?
    private var trackingArea: NSTrackingArea?
    private var isHovered = false

    var screenFrame: NSRect? {
        window?.convertToScreen(convert(bounds, to: nil))
    }

    /// `topInset` keeps the view clear of a pinned header above it.
    func scrollIntoView(topInset: CGFloat = 0) {
        var rect = bounds
        rect.size.height += topInset
        if isFlipped { rect.origin.y -= topInset }
        scrollToVisible(rect)
    }

    /// Scrolls so this view sits `ratio` of the way down the visible area.
    /// `ratio` is measured in the part of the viewport below `topInset`.
    func scrollToViewportPosition(_ ratio: CGFloat, below topInset: CGFloat = 0) {
        guard let scrollView = enclosingScrollView,
              let document = scrollView.documentView
        else { return }

        let frame = convert(bounds, to: document)
        let top = document.isFlipped ? frame.minY : document.bounds.maxY - frame.maxY
        let visible = max(scrollView.visibleHeight - topInset, 0)
        scrollView.scrollDocument(toVisibleTop: top - topInset - visible * ratio)
    }

    /// One area is enough: `.inVisibleRect` follows the view as it moves. A new
    /// area under the mouse sends another mouseEntered, and the raise animation
    /// relayouts every frame.
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        guard trackingArea == nil else { return }
        let area = NSTrackingArea(
            rect: .zero,
            options: [.mouseEnteredAndExited, .mouseMoved, .cursorUpdate, .activeAlways, .inVisibleRect],
            owner: self
        )
        addTrackingArea(area)
        trackingArea = area
    }

    override func hitTest(_: NSPoint) -> NSView? { nil }

    override func mouseEntered(with event: NSEvent) {
        pointerMoved(with: event)
    }

    /// The hosting view underneath resets the cursor as the mouse moves.
    override func mouseMoved(with event: NSEvent) {
        pointerMoved(with: event)
    }

    override func mouseExited(with _: NSEvent) {
        endHover()
    }

    private func pointerMoved(with event: NSEvent) {
        guard !isCovered(at: event.locationInWindow) else {
            endHover()
            return
        }
        cursor?.set()
        guard !isHovered else { return }
        isHovered = true
        onHover?(true)
    }

    private func endHover() {
        guard isHovered else { return }
        isHovered = false
        if cursor != nil { NSCursor.arrow.set() }
        onHover?(false)
    }

    /// Tracking areas ignore what is drawn over them: the header and the bars
    /// that float over the timeline.
    private func isCovered(at point: NSPoint) -> Bool {
        guard let headerHeight, let scrollView = enclosingScrollView else { return false }
        let frame = scrollView.convert(scrollView.bounds, to: nil)
        let insets = scrollView.contentInsets
        return point.y > frame.maxY - insets.top - headerHeight || point.y < frame.minY + insets.bottom
    }

    override func cursorUpdate(with event: NSEvent) {
        guard !isCovered(at: event.locationInWindow) else { return }
        if let cursor {
            cursor.set()
        } else {
            super.cursorUpdate(with: event)
        }
    }
}

extension NSScrollView {
    /// The height left between the bars that float over the content.
    var visibleHeight: CGFloat {
        contentView.bounds.height - contentInsets.top - contentInsets.bottom
    }

    /// Scrolls so `offset`, measured from the document's top, sits just below
    /// the top bar, clamped to the document.
    func scrollDocument(toVisibleTop offset: CGFloat) {
        guard let document = documentView else { return }
        let clip = contentView
        let maxOffset = max(document.bounds.height - visibleHeight, 0)
        let top = min(max(offset, 0), maxOffset)
        let y = document.isFlipped ? top - contentInsets.top : maxOffset - top - contentInsets.bottom
        clip.scroll(to: NSPoint(x: clip.bounds.minX, y: y))
        reflectScrolledClipView(clip)
    }
}
