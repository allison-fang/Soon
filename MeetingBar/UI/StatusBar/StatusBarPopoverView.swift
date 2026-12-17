//
//  StatusBarPopoverView.swift
//  MeetingBar
//

import AppKit
import SwiftUI

struct StatusBarPopoverActions {
    var join: @MainActor (MBEvent) -> Void = { _ in }
    var joinCandidate: @MainActor (MeetingLinkCandidate) -> Void = { _ in }
    var copyLink: @MainActor (MBEvent) -> Void = { _ in }
    var copyCandidate: @MainActor (MeetingLinkCandidate) -> Void = { _ in }
    /// Fetches what the details show but the event doesn't carry, such as a Google series' repeat rule.
    var loadDetails: @MainActor (MBEvent) -> Void = { _ in }
    var dismiss: @MainActor (MBEvent) -> Void = { _ in }
    var undismiss: @MainActor (MBEvent) -> Void = { _ in }
    var respond: @MainActor (MBEvent, MBEventResponse, MBEventResponseScope) -> Void = { _, _, _ in }
    var openInCalendar: @MainActor (URL) -> Void = { _ in }
    var openCalendarApp: @MainActor (TimelineCalendarApp) -> Void = { _ in }
    var performNotice: @MainActor (StatusBarNoticeAction) -> Void = { _ in }
    var refresh: @MainActor () -> Void = {}
    var showPrevious: @MainActor () -> Void = {}
    var showNext: @MainActor () -> Void = {}
    var showToday: @MainActor () -> Void = {}
    var showMode: @MainActor (TimelineMode) -> Void = { _ in }
    var openPreferences: @MainActor () -> Void = {}
    var updateNow: @MainActor () -> Void = {}
    var quit: @MainActor () -> Void = {}
}

/// One event's card; an overnight event has several.
struct TimelineCardKey: Equatable {
    let eventID: String
    let cardID: String
}

@MainActor
final class StatusBarPopoverModel: ObservableObject {
    @Published var presentation = StatusBarPopoverPresentation()
    @Published var highlightedEventID: String?
    /// The card under the pointer, or the one reached with the arrow keys.
    @Published var hoveredEventID: String?
    /// The clicked event, whose details stay open.
    @Published var pinnedEventID: String?

    var maxTimelineHeight: CGFloat = 520
    #if DEBUG
        /// Offscreen rendering can't blur, so screenshots get solid chrome and no debug frame.
        var rendersForScreenshot = false
    #endif
    var actions = StatusBarPopoverActions()
    var onEventHover: @MainActor (TimelineCardKey, Bool) -> Void = { _, _ in }
    var onEventClick: @MainActor (TimelineCardKey) -> Void = { _ in }
    var onZoom: @MainActor (TimelineZoom) -> Void = { _ in }
    var onAllDayExpanded: @MainActor (Bool) -> Void = { _ in }

    private let anchors = NSMapTable<NSString, TimelineAnchorView>.strongToWeakObjects()

    func registerAnchor(_ view: TimelineAnchorView, id: String) {
        anchors.setObject(view, forKey: id as NSString)
    }

    func anchor(id: String) -> TimelineAnchorView? {
        anchors.object(forKey: id as NSString)
    }

    func removeAllAnchors() {
        anchors.removeAllObjects()
    }

    func scroll(toOffset offset: CGFloat) {
        anchors.objectEnumerator()?.allObjects
            .lazy.compactMap { ($0 as? NSView)?.enclosingScrollView }.first?
            .scrollDocument(toVisibleTop: offset)
    }

    /// A day without the now line starts at its first meeting, not midnight
    /// or the end of a meeting from the day before.
    func scrollToNow() {
        let starting = presentation.days.flatMap { day in
            day.timedEvents.filter { $0.event.event.startDate >= day.id }
        }
        let firstEvent = (starting.isEmpty ? presentation.days.flatMap(\.timedEvents) : starting)
            .min { $0.placement.top < $1.placement.top }
        let target = anchor(id: TimelineGrid.nowAnchorID) ?? firstEvent.flatMap { anchor(id: $0.cardID) }
        // A pinned header with all-day events is too tall to scroll under.
        let metrics = TimelineMetrics()
        let header = presentation.mode == .week
            ? metrics.weekHeaderHeight(presentation)
            : presentation.days.first.map { metrics.dayHeaderHeight($0, in: presentation) } ?? 0
        target?.scrollToViewportPosition(TimelineGrid.nowViewportPosition, below: header)
    }
}

enum TimelineGrid {
    static let gutter: CGFloat = 52
    static let nowViewportPosition: CGFloat = 0.25
    static let nowAnchorID = "timeline.now"
    static let scrollSpace = "timeline.scroll"
}

struct TimelineMetrics {
    let width: CGFloat = 372
    let trailingInset: CGFloat = 10
    let edgeInset: CGFloat = 12
    let cardGap: CGFloat = 1
    let cardCornerRadius: CGFloat = 5
    let cardCalendarStripeWidth: CGFloat = 4
    let cardSelectedGrowth: CGFloat = 1
    let selectedSpring = Animation.spring(response: 0.25, dampingFraction: 0.6)
    let detailsOutlineWidth: CGFloat = 2
    /// Hover darkens a card in light mode and lightens it in dark mode.
    let hoverDarkening: Double = 0.05
    let hoverLightening: Double = 0.1
    let hoverTintAnimation: Animation = .easeOut(duration: 0.3)
    let cardHorizontalPadding: CGFloat = 6
    let cardVerticalPadding: CGFloat = 3
    let cardRowHeight: CGFloat = 16
    let cardRowSpacing: CGFloat = 1
    let cardTitleSize: CGFloat = 12
    let cardCompactTitleSize: CGFloat = 10
    let cardDetailSize: CGFloat = 10.5
    let avatarSize: CGFloat = 16
    let joinHeight: CGFloat = 16
    let compactJoinHeight: CGFloat = 11
    let allDayRowHeight: CGFloat = 22
    let allDayRowSpacing: CGFloat = 2
    let dayTitleHeight: CGFloat = 22
    let dayHeaderSpacing: CGFloat = 6
    let dayHeaderVerticalPadding: CGFloat = 8
    let dayHeaderFadeHeight: CGFloat = 16
    let emptyDayHeight: CGFloat = 64
    let maxTimelineHeight: CGFloat = 540
    let footerHeight: CGFloat = 34
    let topBarTopPadding: CGFloat = 8
    /// Small, so the pinned day header below reads as part of the top bar.
    let topBarBottomPadding: CGFloat = 2
    let detailsWidth: CGFloat = 320
    let detailsPadding: CGFloat = 14
    let detailsSpacing: CGFloat = 12
    let detailsRowSpacing: CGFloat = 6
    let detailsAvatarSize: CGFloat = 22
    let hourLabelHeight: CGFloat = 12
    let weekColumnWidth: CGFloat = 108
    let weekdayHeaderHeight: CGFloat = 40

    func width(_ presentation: StatusBarPopoverPresentation) -> CGFloat {
        guard presentation.mode == .week, !presentation.days.isEmpty else { return width }
        return TimelineGrid.gutter + weekColumnWidth * CGFloat(presentation.days.count) + trailingInset
    }

    /// Hour labels are centered on their line, so the first and last stick
    /// out by half a label; this leaves the day header's padding beyond that.
    var gridVerticalInset: CGFloat {
        dayHeaderVerticalPadding + hourLabelHeight / 2
    }

    var bottomChromeHeight: CGFloat { footerHeight + 4 + 1 }

    var twoRowCardHeight: CGFloat { cardHeight(rows: 2) }
    var threeRowCardHeight: CGFloat { cardHeight(rows: 3) }

    private func cardHeight(rows: Int) -> CGFloat {
        cardRowHeight * CGFloat(rows) + cardRowSpacing * CGFloat(rows - 1) + cardVerticalPadding * 2
    }

    func allDayHeight(rows: Int) -> CGFloat {
        CGFloat(rows) * allDayRowHeight - allDayRowSpacing
    }

    private func allDayHeaderHeight(rows: Int) -> CGFloat {
        rows == 0 ? 0 : dayHeaderSpacing + allDayHeight(rows: rows)
    }

    /// Sticky, so scrolling to a card has to clear it.
    func dayHeaderHeight(_ day: TimelineDayPresentation, in presentation: StatusBarPopoverPresentation) -> CGFloat {
        let allDay = allDayHeaderHeight(rows: presentation.allDayRows(day).rows)
        return dayHeaderVerticalPadding * 2 + dayTitleHeight + allDay + 1
    }

    func dayBodyHeight(_ day: TimelineDayPresentation) -> CGFloat {
        if day.emptyMessage != nil { return emptyDayHeight }
        return day.gridHeight > 0 ? CGFloat(day.gridHeight) + gridVerticalInset * 2 : 0
    }

    /// The week's columns share one header, tall enough for every all-day lane.
    func weekHeaderHeight(_ presentation: StatusBarPopoverPresentation) -> CGFloat {
        let allDay = allDayHeaderHeight(rows: presentation.allDayBarRows.rows)
        return dayHeaderVerticalPadding * 2 + dayTitleHeight + dayHeaderSpacing + weekdayHeaderHeight + allDay + 1
    }

    func headerHeight(above eventID: String, in presentation: StatusBarPopoverPresentation) -> CGFloat {
        if presentation.mode == .week { return weekHeaderHeight(presentation) }
        guard let day = presentation.days.first(where: { day in
            day.timedEvents.contains { $0.id == eventID }
        }) else { return 0 }
        return dayHeaderHeight(day, in: presentation)
    }

    /// Includes the divider after each day but the last.
    func timelineHeight(_ presentation: StatusBarPopoverPresentation) -> CGFloat {
        let days = presentation.days
        if presentation.mode == .week, let first = days.first {
            return weekHeaderHeight(presentation) + dayBodyHeight(first)
        }
        return days.reduce(CGFloat(0)) { $0 + dayHeaderHeight($1, in: presentation) + dayBodyHeight($1) + 1 } - (days.isEmpty ? 0 : 1)
    }

    /// Where to scroll so an event shows just below its pinned day header.
    /// The timeline is lazy, so later days have no views to ask until then.
    func scrollOffset(toShow eventID: String, in presentation: StatusBarPopoverPresentation) -> CGFloat? {
        if presentation.mode == .week {
            for day in presentation.days {
                if day.allDayEvents.contains(where: { $0.id == eventID }) { return 0 }
                if let placed = day.timedEvents.first(where: { $0.id == eventID }) {
                    return gridVerticalInset + CGFloat(placed.placement.top)
                }
            }
            return nil
        }
        var dayTop: CGFloat = 0
        for day in presentation.days {
            if day.allDayEvents.contains(where: { $0.id == eventID }) {
                return dayTop
            }
            if let placed = day.timedEvents.first(where: { $0.id == eventID }) {
                return dayTop + gridVerticalInset + CGFloat(placed.placement.top)
            }
            dayTop += dayHeaderHeight(day, in: presentation) + dayBodyHeight(day) + 1
        }
        return nil
    }
}

struct StatusBarPopoverView: View {
    @ObservedObject var model: StatusBarPopoverModel

    private var presentation: StatusBarPopoverPresentation { model.presentation }
    private let metrics = TimelineMetrics()
    @State private var topChromeHeight: CGFloat = 0
    @Environment(\.colorScheme) private var colorScheme

    private var chromeMaterial: AnyShapeStyle {
        #if DEBUG
            if model.rendersForScreenshot {
                return AnyShapeStyle(Color(nsColor: .windowBackgroundColor))
            }
        #endif
        return AnyShapeStyle(.regularMaterial)
    }

    var body: some View {
        Group {
            if presentation.days.isEmpty {
                VStack(spacing: 0) {
                    topBar
                        .background(chromeMaterial)
                    if let notice = presentation.notice {
                        Divider()
                        TimelineUnavailableState(notice: notice) {
                            model.actions.performNotice(notice.action)
                        }
                    }
                    bottomChrome
                }
            } else {
                timeline
            }
        }
        .frame(width: metrics.width(presentation))
        #if DEBUG
            .overlay(
                RoundedRectangle(cornerRadius: StatusBarPopoverController.cornerRadius)
                    .strokeBorder(Color.orange, lineWidth: model.rendersForScreenshot ? 0 : 2)
                    .allowsHitTesting(false)
            )
        #endif
    }

    private var topBar: some View {
        HStack(spacing: 8) {
            if !presentation.days.isEmpty {
                modePicker
            }
            if presentation.timelineHeight > 0 {
                SegmentedButtons(segments: [
                    zoomSegment(
                        to: presentation.zoom.zoomedOut,
                        systemImage: "minus.magnifyingglass",
                        title: "status_bar_popover_zoom_out".loco()
                    ),
                    zoomSegment(
                        to: presentation.zoom.zoomedIn,
                        systemImage: "plus.magnifyingglass",
                        title: "status_bar_popover_zoom_in".loco()
                    )
                ], showsTitles: false)
                .fixedSize()
            }
            Spacer(minLength: 0)
            if let update = presentation.updateAvailableText {
                updateButton(help: update)
            }
            settingsButton
        }
        .controlSize(.small)
        .padding(.horizontal, metrics.edgeInset)
        .padding(.top, metrics.topBarTopPadding)
        .padding(.bottom, metrics.topBarBottomPadding)
    }

    private var modePicker: some View {
        SegmentedButtons(
            segments: [
                SegmentedButtons.Segment(title: "status_bar_popover_day_view".loco()) {
                    model.actions.showMode(.day)
                },
                SegmentedButtons.Segment(title: "status_bar_popover_week_view".loco()) {
                    model.actions.showMode(.week)
                }
            ],
            selectedIndex: TimelineMode.allCases.firstIndex(of: presentation.mode)
        )
        .fixedSize()
    }

    private func zoomSegment(to zoom: TimelineZoom?, systemImage: String, title: String) -> SegmentedButtons.Segment {
        SegmentedButtons.Segment(title: title, systemImage: systemImage, isEnabled: zoom != nil) {
            if let zoom { model.onZoom(zoom) }
        }
    }

    private func updateButton(help: String) -> some View {
        Button {
            model.actions.updateNow()
        } label: {
            HStack(spacing: 4) {
                Image(systemName: MenuStyleConstants.updateBadgeSymbolName)
                    .symbolRenderingMode(.palette)
                    .foregroundStyle(.white, Color.accentColor)
                Text("status_bar_popover_update_now".loco())
            }
        }
        .buttonStyle(TimelineButtonStyle(tint: .accentColor, height: 20))
        .fixedSize()
        .help(help)
    }

    private var settingsButton: some View {
        Button {
            model.actions.openPreferences()
        } label: {
            Label("status_bar_preferences".loco(), systemImage: "gearshape")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .fixedSize()
        .help("status_bar_preferences".loco())
    }

    private func dayHeader(_ day: TimelineDayPresentation) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: metrics.dayHeaderSpacing) {
                rangeTitle
                    .padding(.horizontal, metrics.edgeInset)
                allDayEvents(day)
            }
            .padding(.vertical, metrics.dayHeaderVerticalPadding)
            Divider()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .mask(dayHeaderMask)
        .background(dayHeaderBackground)
        .accessibilityElement(children: .contain)
    }

    /// The top bar has no blur of its own, so a header being pushed off has
    /// to disappear under it rather than show through. The scroll space
    /// starts below the top bar: 0 is pinned, below 0 is being pushed off.
    private var dayHeaderMask: some View {
        GeometryReader { proxy in
            let hidden = min(max(-proxy.frame(in: .named(TimelineGrid.scrollSpace)).minY, 0), proxy.size.height)
            VStack(spacing: 0) {
                Color.clear.frame(height: hidden)
                // Grows in as the header leaves, so a pinned header has no fade.
                LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                    .frame(height: min(hidden, metrics.dayHeaderFadeHeight))
                Rectangle()
            }
        }
    }

    /// The pinned header's blur also fills the top bar, so the two share one
    /// blur. A header being pushed off keeps that top-bar blur but loses its
    /// own above the top bar's edge, so the bar never blurs the leaving header.
    /// It takes clicks, which would otherwise reach the cards scrolled under it.
    private var dayHeaderBackground: some View {
        GeometryReader { proxy in
            let top = proxy.frame(in: .named(TimelineGrid.scrollSpace)).minY
            let height = proxy.size.height
            let isPinned = top <= 0.5 && top > -height
            let start = isPinned ? -top - topChromeHeight : max(-top, 0)
            Rectangle()
                .fill(chromeMaterial)
                .frame(height: max(height - start, 0))
                .offset(y: start)
        }
    }

    private var rangeTitle: some View {
        HStack(spacing: 8) {
            Text(presentation.title)
                .font(.system(size: 13, weight: .semibold))
            Spacer(minLength: 0)
            rangeNavigation
        }
        .frame(height: metrics.dayTitleHeight)
    }

    private var rangeNavigation: some View {
        let isWeek = presentation.mode == .week
        return HStack(spacing: 8) {
            Button("status_bar_section_today".loco(), action: model.actions.showToday)
                .buttonStyle(.bordered)
                .disabled(presentation.includesToday)
                .fixedSize()
            SegmentedButtons(segments: [
                SegmentedButtons.Segment(
                    title: isWeek ? "status_bar_popover_previous_week".loco() : "status_bar_popover_previous_day".loco(),
                    systemImage: "chevron.left",
                    action: model.actions.showPrevious
                ),
                SegmentedButtons.Segment(
                    title: isWeek ? "status_bar_popover_next_week".loco() : "status_bar_popover_next_day".loco(),
                    systemImage: "chevron.right",
                    action: model.actions.showNext
                )
            ], showsTitles: false)
            .fixedSize()
        }
        .controlSize(.small)
    }

    /// Lines up with the timed cards below, leaving the gutter for the toggle.
    @ViewBuilder
    private func allDayEvents(_ day: TimelineDayPresentation) -> some View {
        let rows = presentation.allDayRows(day)
        if rows.rows > 0 {
            HStack(alignment: .top, spacing: 0) {
                allDayGutter(showsToggle: TimelineAllDayRows.canCollapse(eventCount: day.allDayEvents.count))
                allDayColumn(day, rows: rows, width: metrics.width - TimelineGrid.gutter - metrics.trailingInset)
            }
        }
    }

    private func allDayGutter(showsToggle: Bool) -> some View {
        HStack(spacing: 0) {
            if showsToggle { allDayToggle }
        }
        .frame(width: TimelineGrid.gutter - 8, alignment: .trailing)
        .frame(width: TimelineGrid.gutter, alignment: .leading)
    }

    private var allDayToggle: some View {
        let isExpanded = presentation.allDayExpanded
        let title = isExpanded
            ? "status_bar_popover_all_day_collapse".loco()
            : "status_bar_popover_all_day_expand".loco()
        return Button {
            model.onAllDayExpanded(!isExpanded)
        } label: {
            Label(title, systemImage: isExpanded ? "chevron.up" : "chevron.down")
        }
        .labelStyle(.iconOnly)
        .buttonStyle(TimelineButtonStyle(isIconOnly: true))
        .help(title)
    }

    @ViewBuilder
    private func allDayColumn(_ day: TimelineDayPresentation, rows: TimelineAllDayRows, width: CGFloat) -> some View {
        let size = CGSize(
            width: width - metrics.cardGap * 2,
            height: metrics.allDayRowHeight - metrics.allDayRowSpacing
        )
        let content = VStack(spacing: metrics.allDayRowSpacing) {
            ForEach(Array(day.allDayEvents.prefix(rows.cardCount))) { card($0, size: size) }
            if rows.hasHiddenEvents {
                allDayMoreButton(count: rows.moreCount, size: size)
            }
        }
        Group {
            if rows.scrolls {
                ScrollView(showsIndicators: false) { content }
            } else {
                content
            }
        }
        .frame(width: width, height: metrics.allDayHeight(rows: rows.rows), alignment: .top)
    }

    private func allDayMoreButton(count: Int, size: CGSize) -> some View {
        Button {
            model.onAllDayExpanded(true)
        } label: {
            Text("status_bar_popover_all_day_more".loco(count))
                .padding(.horizontal, metrics.cardHorizontalPadding)
                .frame(width: size.width, height: size.height, alignment: .leading)
        }
        .buttonStyle(AllDayMoreButtonStyle(metrics: metrics))
    }

    /// Each day's header stays pinned while that day scrolls by, until the
    /// next day's header pushes it off. The bars float over the timeline so it
    /// blurs under them; the top bar takes its blur from the pinned header.
    private var timeline: some View {
        ScrollView(showsIndicators: false) {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                if presentation.mode == .week {
                    Section(header: weekHeader) { weekGrid }
                } else {
                    ForEach(presentation.days) { day in
                        Section(header: dayHeader(day)) {
                            dayBody(day)
                            if day.id != presentation.days.last?.id {
                                Divider()
                            }
                        }
                    }
                }
            }
        }
        .coordinateSpace(name: TimelineGrid.scrollSpace)
        .safeAreaInset(edge: .top, spacing: 0) { topChrome }
        .safeAreaInset(edge: .bottom, spacing: 0) { bottomChrome }
        .frame(
            height: min(metrics.timelineHeight(presentation), model.maxTimelineHeight)
                + topChromeHeight + metrics.bottomChromeHeight
        )
    }

    private var topChrome: some View {
        VStack(spacing: 0) {
            topBar
            if let notice = presentation.notice {
                TimelineNoticeBanner(notice: notice, metrics: metrics) {
                    model.actions.performNotice(notice.action)
                }
                Divider()
            }
        }
        .background(GeometryReader { proxy in
            Color.clear.preference(key: TopChromeHeightKey.self, value: proxy.size.height)
        })
        .onPreferenceChange(TopChromeHeightKey.self) { topChromeHeight = $0 }
    }

    private var bottomChrome: some View {
        VStack(spacing: 0) {
            Divider()
            footer
        }
        .background(chromeMaterial)
    }

    @ViewBuilder
    private func dayBody(_ day: TimelineDayPresentation) -> some View {
        if let message = day.emptyMessage {
            Text(message)
                .font(.system(size: 12))
                .foregroundColor(.secondary)
                .frame(maxWidth: .infinity)
                .frame(height: metrics.emptyDayHeight)
        } else if day.gridHeight > 0 {
            grid(day)
        }
    }

    private func grid(_ day: TimelineDayPresentation) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(day.hourLabels) { label in
                hourLine(label, isNearNow: isNearNow(label, in: day))
            }
            ForEach(day.timedEvents) { placed in
                let frame = cardFrame(placed.placement)
                timedCard(placed, size: frame.size, below: metrics.dayHeaderHeight(day, in: presentation))
                    .padding(.leading, frame.minX)
                    .padding(.top, frame.minY)
            }
            if let now = day.now {
                nowIndicator(now)
            }
        }
        .frame(
            width: metrics.width,
            height: CGFloat(day.gridHeight),
            alignment: .topLeading
        )
        .padding(.vertical, metrics.gridVerticalInset)
        .background {
            if let color = day.outOfOfficeColor {
                Color(timelinePalette(color: color, colorScheme: colorScheme).outOfOfficeShade)
            }
        }
    }

    private func isNearNow(_ label: TimelineHourLabel, in day: TimelineDayPresentation) -> Bool {
        guard let now = day.now else { return false }
        return abs(label.offset - now.offset) < 15
    }

    private func hourLine(_ label: TimelineHourLabel, isNearNow: Bool) -> some View {
        HStack(spacing: 6) {
            Text(label.text)
                .font(.system(size: 10).monospacedDigit())
                .foregroundColor(.secondary)
                .frame(width: TimelineGrid.gutter - 8, alignment: .trailing)
                .opacity(isNearNow ? 0 : 1)
            Rectangle()
                .fill(Color.primary.opacity(0.07))
                .frame(height: 1)
        }
        .frame(height: metrics.hourLabelHeight)
        .padding(.top, CGFloat(label.offset) - metrics.hourLabelHeight / 2)
        .padding(.trailing, metrics.trailingInset)
    }

    /// In a week, the line marks only today's column: other days aren't at
    /// this time. The pill stays with the hour labels; when today is the
    /// first column the line reaches it, and otherwise starts at a dot.
    private func nowIndicator(_ now: TimelineNowIndicator, column: Int? = nil) -> some View {
        HStack(spacing: 0) {
            nowPill(now.text)
                .frame(width: TimelineGrid.gutter - 8, alignment: .trailing)
            if let column {
                let reachesPill = column == 0
                let dot: CGFloat = 7
                HStack(spacing: 0) {
                    if !reachesPill {
                        Circle()
                            .fill(Color.red)
                            .frame(width: dot, height: dot)
                    }
                    Rectangle()
                        .fill(Color.red)
                        .frame(height: 1.5)
                }
                .frame(width: metrics.weekColumnWidth + (reachesPill ? 8 : dot / 2))
                .padding(.leading, reachesPill ? 0 : 8 + metrics.weekColumnWidth * CGFloat(column) - dot / 2)
                .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                Rectangle()
                    .fill(Color.red)
                    .frame(height: 1.5)
            }
        }
        .frame(height: 14)
        .background(
            TimelineAnchor(register: { model.registerAnchor($0, id: TimelineGrid.nowAnchorID) })
        )
        .padding(.top, CGFloat(now.offset) - 7)
        .padding(.trailing, metrics.trailingInset)
        .allowsHitTesting(false)
    }

    private func nowPill(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .semibold).monospacedDigit())
            .foregroundColor(.white)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 5)
            .frame(height: 14)
            .background(Capsule().fill(Color.red))
    }

    // MARK: - Week

    private var weekHeader: some View {
        let rows = presentation.allDayBarRows
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: metrics.dayHeaderSpacing) {
                rangeTitle
                    .padding(.horizontal, metrics.edgeInset)
                weekColumns { weekdayHeader($0) }
                    .frame(height: metrics.weekdayHeaderHeight)
                if rows.rows > 0 {
                    ZStack(alignment: .topLeading) {
                        if rows.scrolls {
                            ScrollView(showsIndicators: false) { allDayBars(rows) }
                        } else {
                            allDayBars(rows)
                        }
                        allDayGutter(showsToggle: presentation.canCollapseAllDay)
                    }
                    .frame(height: metrics.allDayHeight(rows: rows.rows))
                }
            }
            .padding(.vertical, metrics.dayHeaderVerticalPadding)
            Divider()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .mask(dayHeaderMask)
        .background(dayHeaderBackground)
        .accessibilityElement(children: .contain)
    }

    private func allDayBars(_ rows: TimelineAllDayBarRows) -> some View {
        ZStack(alignment: .topLeading) {
            ForEach(presentation.visibleAllDayBars) { bar in
                let frame = allDayBarFrame(columns: bar.placement.columns, lane: bar.placement.lane)
                card(bar.event, size: frame.size)
                    .padding(.leading, frame.minX)
                    .padding(.top, frame.minY)
            }
            ForEach(Array(rows.moreCounts.enumerated()), id: \.offset) { day, count in
                if count > 0 {
                    let frame = allDayBarFrame(columns: day ..< day + 1, lane: rows.rows - 1)
                    allDayMoreButton(count: count, size: frame.size)
                        .padding(.leading, frame.minX)
                        .padding(.top, frame.minY)
                }
            }
        }
        .frame(
            width: metrics.width(presentation),
            height: metrics.allDayHeight(rows: rows.contentRows),
            alignment: .topLeading
        )
    }

    private func allDayBarFrame(columns: Range<Int>, lane: Int) -> CGRect {
        CGRect(
            x: TimelineGrid.gutter + metrics.weekColumnWidth * CGFloat(columns.lowerBound) + metrics.cardGap,
            y: metrics.allDayRowHeight * CGFloat(lane),
            width: metrics.weekColumnWidth * CGFloat(columns.count) - metrics.cardGap * 2,
            height: metrics.allDayRowHeight - metrics.allDayRowSpacing
        )
    }

    private func weekColumns(
        @ViewBuilder _ content: @escaping (TimelineDayPresentation) -> some View
    ) -> some View {
        HStack(spacing: 0) {
            ForEach(presentation.days) { day in
                content(day).frame(width: metrics.weekColumnWidth)
            }
        }
        .padding(.leading, TimelineGrid.gutter)
    }

    private func weekdayHeader(_ day: TimelineDayPresentation) -> some View {
        VStack(spacing: 2) {
            Text(day.weekdayText)
                .font(.system(size: 10, weight: .semibold))
                .foregroundColor(day.isToday ? .accentColor : .secondary)
            Text(day.dayNumberText)
                .font(.system(size: 14, weight: .medium).monospacedDigit())
                .foregroundColor(day.isToday ? .white : .primary)
                .frame(width: 24, height: 24)
                .background(Circle().fill(day.isToday ? Color.accentColor : .clear))
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(day.dateText)
    }

    private var weekGrid: some View {
        let days = presentation.days
        let height = CGFloat(days.first?.gridHeight ?? 0)
        let todayIndex = days.firstIndex(where: \.isToday)
        let now = todayIndex.flatMap { days[$0].now }
        let headerHeight = metrics.weekHeaderHeight(presentation)
        return ZStack(alignment: .topLeading) {
            weekColumns { day in
                ZStack(alignment: .leading) {
                    Color.clear
                    if let color = day.outOfOfficeColor {
                        Color(timelinePalette(color: color, colorScheme: colorScheme).outOfOfficeShade)
                    }
                    Rectangle()
                        .fill(Color.primary.opacity(0.07))
                        .frame(width: 1)
                }
            }
            .frame(height: height)
            ForEach(days.first?.hourLabels ?? []) { label in
                hourLine(label, isNearNow: now.map { abs(label.offset - $0.offset) < 15 } ?? false)
            }
            ForEach(Array(days.enumerated()), id: \.element.id) { index, day in
                ForEach(day.timedEvents) { placed in
                    let frame = cardFrame(
                        placed.placement,
                        left: TimelineGrid.gutter + metrics.weekColumnWidth * CGFloat(index),
                        width: metrics.weekColumnWidth
                    )
                    timedCard(placed, size: frame.size, below: headerHeight)
                        .padding(.leading, frame.minX)
                        .padding(.top, frame.minY)
                }
            }
            if let todayIndex, let now {
                nowIndicator(now, column: todayIndex)
            }
        }
        .frame(width: metrics.width(presentation), height: height, alignment: .topLeading)
        .padding(.vertical, metrics.gridVerticalInset)
    }

    private func cardFrame(
        _ placement: TimelinePlacement,
        left: CGFloat = TimelineGrid.gutter,
        width: CGFloat? = nil
    ) -> CGRect {
        let available = width ?? metrics.width - TimelineGrid.gutter - metrics.trailingInset
        let columnWidth = available / CGFloat(max(placement.columnCount, 1))
        return CGRect(
            x: left + columnWidth * CGFloat(placement.column),
            y: CGFloat(placement.top) + metrics.cardGap,
            width: columnWidth - metrics.cardGap * 2,
            height: CGFloat(placement.height) - metrics.cardGap * 2
        )
    }

    private func timedCard(_ placed: TimelinePlacedEvent, size: CGSize, below headerHeight: CGFloat) -> some View {
        card(placed.event, id: placed.cardID, size: size, headerHeight: headerHeight)
    }

    /// A selected card grows past its slot, so it sits above its neighbors.
    /// `headerHeight` is for a card that scrolls under the pinned header.
    private func card(
        _ event: TimelineEventPresentation,
        id: String? = nil,
        size: CGSize,
        headerHeight: CGFloat? = nil
    ) -> some View {
        let key = TimelineCardKey(eventID: event.id, cardID: id ?? event.id)
        let isHovered = model.hoveredEventID == event.id
        let isSelected = model.pinnedEventID == event.id
        return TimelineEventCard(
            event: event,
            size: size,
            metrics: metrics,
            isHovered: isHovered,
            isSelected: isSelected,
            visibility: presentation.cardVisibility,
            headerHeight: headerHeight,
            onJoin: { model.actions.join(event.event) },
            onClick: { model.onEventClick(key) },
            onHover: { model.onEventHover(key, $0) },
            registerAnchor: { model.registerAnchor($0, id: key.cardID) }
        )
        .zIndex(isSelected ? 2 : isHovered ? 1 : 0)
    }

    private var footer: some View {
        HStack(spacing: 8) {
            iconButton("general_refresh".loco(), systemImage: "arrow.clockwise", action: model.actions.refresh)
            if let updated = presentation.lastUpdatedText {
                Text(updated)
                    .font(.system(size: 11))
                    .foregroundColor(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
            Button {
                model.actions.openCalendarApp(presentation.calendarApp)
            } label: {
                Label {
                    Text(openCalendarAppTitle)
                } icon: {
                    CalendarAppIcon(app: presentation.calendarApp, size: 14)
                }
            }
            .labelStyle(.iconOnly)
            .buttonStyle(.bordered)
            .fixedSize()
            .help(openCalendarAppTitle)
            iconButton("status_bar_quit".loco(), systemImage: "power", action: model.actions.quit)
        }
        .controlSize(.small)
        .padding(.horizontal, metrics.edgeInset)
        .frame(height: metrics.footerHeight + 4)
    }

    private func iconButton(_ title: String, systemImage: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: systemImage)
        }
        .labelStyle(.iconOnly)
        .buttonStyle(.bordered)
        .fixedSize()
        .help(title)
    }

    private var openCalendarAppTitle: String {
        switch presentation.calendarApp {
        case .googleCalendar: "status_bar_popover_open_google_calendar".loco()
        case .calendar: "status_bar_popover_open_calendar".loco()
        }
    }
}

/// Sized like the all-day card it stands in for, and as quiet as the timeline's buttons.
private struct AllDayMoreButtonStyle: ButtonStyle {
    let metrics: TimelineMetrics

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: metrics.cardDetailSize, weight: .medium))
            .foregroundColor(.secondary)
            .lineLimit(1)
            .background(
                RoundedRectangle(cornerRadius: metrics.cardCornerRadius)
                    .fill(Color.primary.opacity(configuration.isPressed ? 0.14 : 0.06))
            )
            .contentShape(RoundedRectangle(cornerRadius: metrics.cardCornerRadius))
    }
}

/// Quiet secondary actions: clearly buttons, never louder than Join.
struct TimelineButtonStyle: ButtonStyle {
    var isIconOnly = false
    var tint: Color?
    var height: CGFloat = 24

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .modifier(TimelineButtonLook(isPressed: configuration.isPressed, isIconOnly: isIconOnly, tint: tint, height: height))
    }
}

struct TimelineButtonLook: ViewModifier {
    let isPressed: Bool
    var isIconOnly = false
    var tint: Color?
    var height: CGFloat = 24

    @Environment(\.isEnabled) private var isEnabled

    func body(content: Content) -> some View {
        content
            .font(.system(size: 11.5, weight: .medium))
            .foregroundColor(Color.primary.opacity(isEnabled ? 1 : 0.3))
            .lineLimit(1)
            .padding(.horizontal, isIconOnly ? 0 : 9)
            .frame(width: isIconOnly ? height : nil, height: height)
            .background(
                RoundedRectangle(cornerRadius: 6)
                    .fill(tint.map { $0.opacity(isPressed ? 0.32 : 0.2) } ?? Color.primary.opacity(isPressed ? 0.14 : 0.06))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(tint.map { $0.opacity(0.4) } ?? Color.primary.opacity(0.1), lineWidth: 0.5)
            )
            .contentShape(RoundedRectangle(cornerRadius: 6))
    }
}

/// Shown instead of the timeline when the calendar can't be read: an empty
/// grid there would look like a free day.
private struct TimelineUnavailableState: View {
    let notice: StatusBarNotice
    let action: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.system(size: 28))
                .foregroundColor(.orange)
            Text(notice.title)
                .font(.system(size: 13, weight: .semibold))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
            Button(notice.actionTitle, action: action)
                .buttonStyle(TimelineButtonStyle())
                .padding(.top, 2)
        }
        .padding(.horizontal, 32)
        .padding(.vertical, 36)
        .frame(maxWidth: .infinity)
    }
}

/// The settings window's warning banner, inset under the top buttons.
private struct TimelineNoticeBanner: View {
    let notice: StatusBarNotice
    let metrics: TimelineMetrics
    let action: () -> Void

    var body: some View {
        PreferencesNoticeBanner(text: notice.title, tone: .warning) {
            Button(notice.actionTitle, action: action)
        }
        .controlSize(.small)
        .padding(.horizontal, metrics.edgeInset)
        .padding(.top, 6)
        .padding(.bottom, 10)
    }
}

/// Joined buttons, each with an icon and a title. AppKit sets a segment's icon
/// about 4pt from its edge but leaves about 10pt after the title, so each icon
/// carries the difference. Without titles, the title is the tooltip and the
/// spoken label.
struct SegmentedButtons: NSViewRepresentable {
    struct Segment {
        let title: String
        var systemImage: String?
        var isEnabled = true
        let action: () -> Void
    }

    let segments: [Segment]
    var showsTitles = true
    /// Makes the control a picker with this segment chosen.
    var selectedIndex: Int?

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSSegmentedControl {
        let control = NSSegmentedControl()
        control.trackingMode = .momentary
        control.controlSize = .small
        control.font = .systemFont(ofSize: NSFont.systemFontSize(for: .small))
        control.target = context.coordinator
        control.action = #selector(Coordinator.select(_:))
        return control
    }

    func updateNSView(_ control: NSSegmentedControl, context: Context) {
        context.coordinator.segments = segments
        control.trackingMode = selectedIndex == nil ? .momentary : .selectOne
        control.segmentCount = segments.count
        for (index, segment) in segments.enumerated() {
            let image = segment.systemImage.map { name in
                let image: NSImage = showsTitles ? .paddedSymbol(name, leading: 6.5) : .paddedSymbol(name)
                image.accessibilityDescription = segment.title
                return image
            }
            control.setLabel(showsTitles ? segment.title : "", forSegment: index)
            control.setImage(image, forSegment: index)
            control.setEnabled(segment.isEnabled, forSegment: index)
            control.setToolTip(segment.title, forSegment: index)
        }
        if let selectedIndex {
            control.selectedSegment = selectedIndex
        }
    }

    final class Coordinator: NSObject {
        var segments: [Segment] = []

        @objc func select(_ control: NSSegmentedControl) {
            guard segments.indices.contains(control.selectedSegment) else { return }
            segments[control.selectedSegment].action()
        }
    }
}

extension NSImage {
    /// A template SF Symbol at small-control size with transparent room before it.
    static func paddedSymbol(_ name: String, leading: CGFloat = 0) -> NSImage {
        let config = NSImage.SymbolConfiguration(pointSize: NSFont.systemFontSize(for: .small), weight: .regular)
        guard let symbol = NSImage(systemSymbolName: name, accessibilityDescription: nil)?
            .withSymbolConfiguration(config)
        else { return NSImage() }
        let size = NSSize(width: symbol.size.width + leading, height: symbol.size.height)
        let image = NSImage(size: size, flipped: false) { _ in
            symbol.draw(in: NSRect(origin: NSPoint(x: leading, y: 0), size: symbol.size))
            return true
        }
        image.isTemplate = true
        return image
    }
}

private struct TopChromeHeightKey: PreferenceKey {
    static let defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) { value = max(value, nextValue()) }
}
