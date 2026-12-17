//
//  TimelineLayout.swift
//  MeetingBar
//

import CoreGraphics
import Foundation

struct TimelineLayoutEvent: Equatable {
    let id: String
    let start: Date
    let end: Date
}

struct TimelinePlacement: Equatable {
    let id: String
    let top: Double
    let height: Double
    let column: Int
    let columnCount: Int
}

/// How much of the day fits on screen. Raw values are stored in settings.
enum TimelineZoom: String, CaseIterable, Sendable {
    case fullDay
    case wide
    case medium
    case close
    case closest

    /// `fullDay` fits all 24 hours in the shortest popover timeline.
    var hourHeight: Double {
        switch self {
        case .fullDay: 20
        case .wide: 36
        case .medium: 56
        case .close: 84
        case .closest: 112
        }
    }

    var zoomedIn: TimelineZoom? { step(by: 1) }
    var zoomedOut: TimelineZoom? { step(by: -1) }

    private func step(by offset: Int) -> TimelineZoom? {
        let levels = Self.allCases
        guard let index = levels.firstIndex(of: self) else { return nil }
        let next = index + offset
        return levels.indices.contains(next) ? levels[next] : nil
    }
}

/// Vertical scale of the grid. Short meetings keep `minimumEventHeight`, tall
/// enough for one compact line of title: 15 minutes at `medium` zoom, so a
/// 15-minute meeting shows its real length from there up. Overlap is judged
/// on that visual height, not on real duration.
struct TimelineScale: Equatable {
    static let standard = TimelineScale(hourHeight: TimelineZoom.close.hourHeight, minimumEventHeight: 14)

    let hourHeight: Double
    let minimumEventHeight: Double

    /// Zoom changes the hours on screen, never the one-line minimum.
    func zoomed(to zoom: TimelineZoom) -> TimelineScale {
        TimelineScale(hourHeight: zoom.hourHeight, minimumEventHeight: minimumEventHeight)
    }
}

struct TimelineWindow: Equatable {
    let start: Date
    let end: Date
    var scale: TimelineScale = .standard

    var height: Double { offset(of: end) }

    func offset(of date: Date) -> Double {
        date.timeIntervalSince(start) / 3600 * scale.hourHeight
    }

    func contains(_ date: Date) -> Bool {
        date >= start && date <= end
    }
}

extension TimelineWindow {
    /// Always the whole day, however few events it has.
    init(day: DateInterval, scale: TimelineScale) {
        self.init(start: day.start, end: day.end, scale: scale)
    }
}

/// What an event card shows at its size. Rows below the title stack in
/// priority order, guests then notes, each dropping when there is no room,
/// so whatever shows stays left-aligned without gaps. The title and Join
/// always stay, with the title truncating beside Join. Only a card too short
/// for a second row centers its title; taller ones keep it at the top. A card
/// shorter than one row is compact: smaller title and Join, no padding.
struct TimelineCardContent: Equatable {
    static let avatarsMinimumWidth = 90.0

    let isCompact: Bool
    let centersTitle: Bool
    let showsAvatars: Bool
    let showsDescription: Bool

    var rows: Int { 1 + (showsAvatars ? 1 : 0) + (showsDescription ? 1 : 0) }

    init(
        width: Double,
        height: Double,
        oneRowHeight: Double,
        twoRowHeight: Double,
        threeRowHeight: Double,
        hasGuests: Bool,
        hasDescription: Bool
    ) {
        isCompact = height < oneRowHeight
        centersTitle = height < twoRowHeight
        let spareRows = height >= threeRowHeight ? 2 : height >= twoRowHeight ? 1 : 0
        showsAvatars = hasGuests && spareRows > 0 && width >= Self.avatarsMinimumWidth
        showsDescription = hasDescription && spareRows > (showsAvatars ? 1 : 0)
    }
}

/// A day's all-day area. Collapsed, a day with more events than fit shows its
/// first ones and a row counting the rest; expanded, a long list scrolls.
struct TimelineAllDayRows: Equatable {
    static let collapsedRows = 2
    static let expandedRows = 5

    /// Shown as cards, in order; the rest are counted.
    let cardCount: Int
    /// The number on the "N more" row, or 0 for no such row.
    let moreCount: Int
    let rows: Int
    let scrolls: Bool

    var hasHiddenEvents: Bool { moreCount > 0 }

    init(eventCount: Int, isExpanded: Bool) {
        if !isExpanded, eventCount > Self.collapsedRows {
            cardCount = Self.collapsedRows - 1
            moreCount = eventCount - cardCount
            rows = Self.collapsedRows
        } else {
            cardCount = eventCount
            moreCount = 0
            rows = isExpanded ? min(eventCount, Self.expandedRows) : eventCount
        }
        scrolls = cardCount > rows
    }

    /// Only a day that would hide events gets the expand toggle.
    static func canCollapse(eventCount: Int) -> Bool {
        eventCount > collapsedRows
    }
}

/// An all-day event in the week header: one bar over every day it covers.
struct TimelineAllDayBar: Equatable {
    let id: String
    let columns: Range<Int>
    let lane: Int
}

/// The week's all-day area. Collapsed, a bar hides on all its days when any of
/// them needs its second row to count the events that don't fit.
struct TimelineAllDayBarRows: Equatable {
    let hiddenIDs: Set<String>
    /// The number on each day's "N more" row, or 0 for no such row.
    let moreCounts: [Int]
    let rows: Int
    /// Every lane's worth, of which `rows` fit without scrolling.
    let contentRows: Int

    var scrolls: Bool { contentRows > rows }

    init(bars: [TimelineAllDayBar], dayCount: Int, isExpanded: Bool) {
        let lanes = TimelineLayout.laneCount(bars)
        guard !isExpanded, TimelineAllDayRows.canCollapse(eventCount: lanes) else {
            hiddenIDs = []
            moreCounts = Array(repeating: 0, count: dayCount)
            rows = isExpanded ? min(lanes, TimelineAllDayRows.expandedRows) : lanes
            contentRows = lanes
            return
        }
        let moreRow = TimelineAllDayRows.collapsedRows - 1
        let overflowing = bars.filter { $0.lane > moreRow }
        let crowded = Set(overflowing.flatMap(\.columns))
        let hidden = overflowing + bars.filter { $0.lane == moreRow && !crowded.isDisjoint(with: $0.columns) }
        hiddenIDs = Set(hidden.map(\.id))
        moreCounts = (0 ..< dayCount).map { day in hidden.filter { $0.columns.contains(day) }.count }
        rows = TimelineAllDayRows.collapsedRows
        contentRows = rows
    }
}

enum TimelineLayout {
    /// Stacks all-day events in the fewest lanes, longer ones on top, so each
    /// stays on one line across its days.
    static func allDayBars(for events: [TimelineLayoutEvent], in days: [DateInterval]) -> [TimelineAllDayBar] {
        let spans = events.enumerated().compactMap { index, event -> (index: Int, id: String, columns: Range<Int>)? in
            let covered = days.indices.filter { days[$0].shows(from: event.start, to: event.end) }
            guard let first = covered.first, let last = covered.last else { return nil }
            return (index, event.id, first ..< last + 1)
        }
        .sorted {
            if $0.columns.lowerBound != $1.columns.lowerBound { return $0.columns.lowerBound < $1.columns.lowerBound }
            if $0.columns.count != $1.columns.count { return $0.columns.count > $1.columns.count }
            return $0.index < $1.index
        }

        var laneEnds: [Int] = []
        return spans.map { span in
            let lane = laneEnds.firstIndex { $0 <= span.columns.lowerBound } ?? laneEnds.count
            if lane == laneEnds.count {
                laneEnds.append(span.columns.upperBound)
            } else {
                laneEnds[lane] = span.columns.upperBound
            }
            return TimelineAllDayBar(id: span.id, columns: span.columns, lane: lane)
        }
    }

    static func laneCount(_ bars: [TimelineAllDayBar]) -> Int {
        bars.map { $0.lane + 1 }.max() ?? 0
    }

    static func hourTicks(in window: TimelineWindow, calendar: Calendar) -> [Date] {
        var ticks: [Date] = []
        var tick = hourFloor(window.start, calendar: calendar)
        if tick < window.start, let next = calendar.date(byAdding: .hour, value: 1, to: tick) {
            tick = next
        }
        while tick <= window.end {
            ticks.append(tick)
            guard let next = calendar.date(byAdding: .hour, value: 1, to: tick) else { break }
            tick = next
        }
        return ticks
    }

    /// Lays overlapping events side by side, Google Calendar style: every
    /// event in a chain of overlaps shares one column count.
    static func placements(
        for events: [TimelineLayoutEvent],
        in window: TimelineWindow
    ) -> [TimelinePlacement] {
        let visible = events
            .filter { $0.end > window.start && $0.start < window.end }
            .sorted {
                if $0.start != $1.start { return $0.start < $1.start }
                if $0.end != $1.end { return $0.end > $1.end }
                return $0.id < $1.id
            }

        var placements: [TimelinePlacement] = []
        var cluster: [TimelinePlacement] = []
        var columnBottoms: [Double] = []

        func closeCluster() {
            placements += cluster.map {
                TimelinePlacement(
                    id: $0.id,
                    top: $0.top,
                    height: $0.height,
                    column: $0.column,
                    columnCount: columnBottoms.count
                )
            }
            cluster = []
            columnBottoms = []
        }

        for event in visible {
            let top = window.offset(of: max(event.start, window.start))
            let height = max(
                window.offset(of: min(event.end, window.end)) - top,
                window.scale.minimumEventHeight
            )
            if let clusterBottom = columnBottoms.max(), top >= clusterBottom {
                closeCluster()
            }

            let column = columnBottoms.firstIndex { $0 <= top } ?? columnBottoms.count
            if column == columnBottoms.count {
                columnBottoms.append(top + height)
            } else {
                columnBottoms[column] = top + height
            }
            cluster.append(
                TimelinePlacement(id: event.id, top: top, height: height, column: column, columnCount: 0)
            )
        }
        closeCluster()
        return placements
    }

    private static func hourFloor(_ date: Date, calendar: Calendar) -> Date {
        calendar.dateInterval(of: .hour, for: date)?.start ?? date
    }
}

enum StatusBarPopoverPlacement {
    static let screenMargin: CGFloat = 8
    static let buttonGap: CGFloat = 6
    static let detailsGap: CGFloat = 8

    /// Whether the popover closed during the click at `clickTime`, by the
    /// event clock.
    static func closedDuringClick(clickTime: TimeInterval, closeTime: TimeInterval) -> Bool {
        closeTime >= clickTime
    }

    static let statusItemClickSlop: CGFloat = 12
    static let itemPressInterval: TimeInterval = 1

    /// The status item takes clicks past its button's frame: a few points to
    /// either side, and up to the top of the screen.
    static func isOnStatusItem(_ point: CGPoint, button: CGRect) -> Bool {
        point.y >= button.minY
            && abs(point.x - button.midX) <= button.width / 2 + statusItemClickSlop
    }

    /// Whether the item's action at `actionTime` belongs to the press on the
    /// item that closed the popover at `closeTime`, both by the uptime clock.
    static func isActionForItemPress(actionTime: TimeInterval, closeTime: TimeInterval) -> Bool {
        (0 ..< itemPressInterval).contains(actionTime - closeTime)
    }

    /// Centers under the status item, kept fully on screen.
    static func popoverFrame(size: CGSize, button: CGRect, visible: CGRect) -> CGRect {
        let maxX = visible.maxX - screenMargin - size.width
        let x = max(visible.minX + screenMargin, min(button.midX - size.width / 2, maxX))
        return CGRect(
            x: x,
            y: max(visible.minY + screenMargin, button.minY - buttonGap - size.height),
            width: size.width,
            height: size.height
        )
    }

    /// Prefers the left of the popover, falling back to the right, then to
    /// whichever edge of the screen is available.
    static func detailsFrame(
        size: CGSize,
        anchor: CGRect,
        popover: CGRect,
        visible: CGRect
    ) -> CGRect {
        let left = popover.minX - detailsGap - size.width
        let right = popover.maxX + detailsGap
        let x: CGFloat
        if left >= visible.minX + screenMargin {
            x = left
        } else if right + size.width <= visible.maxX - screenMargin {
            x = right
        } else {
            x = visible.minX + screenMargin
        }

        let top = min(anchor.maxY, visible.maxY - screenMargin)
        return CGRect(
            x: x,
            y: max(visible.minY + screenMargin, top - size.height),
            width: size.width,
            height: size.height
        )
    }
}
