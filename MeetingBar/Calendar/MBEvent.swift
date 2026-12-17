//
//  MBEvent.swift
//  MeetingBar
//
//  Created by Andrii Leitsius on 09.04.2022.
//  Copyright © 2022 Andrii Leitsius. All rights reserved.
//

import AppKit

public enum MBEventStatus: Int, Sendable {
    case none = 0
    case confirmed = 1
    case tentative = 2
    case canceled = 3
}

public struct MBEventOrganizer: Hashable, Sendable {
    let name: String
    let email: String?
    let isCurrentUser: Bool

    init(email: String? = nil, name: String?, isCurrentUser: Bool = false) {
        self.email = email
        self.name = name ?? email ?? "status_bar_submenu_attendees_no_name".loco()
        self.isCurrentUser = isCurrentUser
    }
}

public enum MBEventAttendeeStatus: Int, Sendable {
    case unknown = 0
    case pending = 1
    case accepted = 2
    case declined = 3
    case tentative = 4
    case delegated = 5
    case completed = 6
    case inProcess = 7
}

/// The user's answer to an invitation.
public enum MBEventResponse: Sendable, CaseIterable {
    case accepted
    case declined
    case tentative

    var attendeeStatus: MBEventAttendeeStatus {
        switch self {
        case .accepted: return .accepted
        case .declined: return .declined
        case .tentative: return .tentative
        }
    }
}

/// Which occurrences of a repeating event an answer covers.
public enum MBEventResponseScope: Sendable {
    case thisEvent
    case allEvents
}

public struct MBEventAttendee: Hashable, Sendable {
    public let name: String
    public let email: String?
    public let status: MBEventAttendeeStatus
    public var optional = false
    public let isCurrentUser: Bool

    init(email: String?, name: String? = nil, status: MBEventAttendeeStatus, optional: Bool = false, isCurrentUser: Bool = false) {
        self.email = email
        self.name = name ?? email ?? "status_bar_submenu_attendees_no_name".loco()
        self.status = status
        self.optional = optional
        self.isCurrentUser = isCurrentUser
    }
}

/// Google Calendar's event types that Soon draws differently.
public enum MBEventKind: Sendable {
    case regular
    case outOfOffice
    case focusTime
    case fromGmail
}

public struct MBEvent: Identifiable, Hashable, Sendable {
    public var id: String

    /// Identifies the same meeting across calendars. Defaults to `id`, but
    /// EventKit uses the raw `calendarItemIdentifier`, since its `id` is
    /// per-occurrence.
    public let meetingIdentifier: String

    public let lastModifiedDate: Date?
    public let calendar: MBCalendar
    /// A color picked for this event alone, such as Google Calendar's per-event
    /// color. `nil` when the event uses its calendar's color.
    public let color: NSColor?
    public var displayColor: NSColor { color ?? calendar.color }
    public let title: String
    public var status: MBEventStatus
    public var participationStatus: MBEventAttendeeStatus = .unknown
    public var meetingLink: MeetingLink?
    var meetingLinkCandidate: MeetingLinkCandidate?
    var alternateMeetingLinkCandidates: [MeetingLinkCandidate] = []
    public var organizer: MBEventOrganizer?
    public let url: URL?
    /// Structured meeting URL exposed by the provider (e.g. Google Calendar's
    /// `conferenceData.entryPoints[type=video]`). When set, this beats links
    /// found in `url`, `location`, or `notes` regardless of what those fields
    /// contain. EventKit has no equivalent, so this is `nil` for those events.
    public let conferenceURL: URL?
    /// Provider-specific URL that opens this event in its source calendar app.
    /// EventKit: an `ical://ekevent/<identifier>` link. Google: the event's web
    /// `htmlLink` when available. `nil` when the source has no usable URL, in
    /// which case the "Open in Calendar" menu action is hidden.
    public let calendarOpenURL: URL?
    /// The connected Google account this event came through. On a shared
    /// calendar, the attendee marked as the current user is the calendar's
    /// owner, so only this says who is signed in. `nil` for EventKit.
    public let googleAccount: String?
    public let kind: MBEventKind
    /// The email a Gmail-created event came from, when the provider shares it.
    public let sourceURL: URL?
    public let notes: String?
    public let location: String?
    public let startDate: Date
    public let endDate: Date
    public var isAllDay: Bool
    public let recurrent: Bool
    public var attendees: [MBEventAttendee] = []
    /// The provider can send the user's answer to this invitation from Soon.
    public var canRespond = false
    /// How the event repeats, when the provider includes it with the event.
    public var recurrenceRule: RecurrenceRule?
    /// The Google series this occurrence belongs to. Google sends the series'
    /// rule only with the series itself, so it's fetched when the details open.
    public var recurrenceSeries: RecurrenceSeriesKey?

    init(id: String,
         meetingIdentifier: String? = nil,
         lastModifiedDate: Date?,
         title: String?,
         status: MBEventStatus,
         notes: String?,
         location: String?,
         url: URL?,
         conferenceURL: URL? = nil,
         calendarOpenURL: URL? = nil,
         organizer: MBEventOrganizer?,
         attendees: [MBEventAttendee] = [],
         startDate: Date,
         endDate: Date,
         isAllDay: Bool,
         recurrent: Bool,
         calendar: MBCalendar,
         color: NSColor? = nil,
         kind: MBEventKind = .regular,
         sourceURL: URL? = nil,
         googleAccount: String? = nil) {
        self.calendar = calendar
        self.color = color
        self.kind = kind
        self.sourceURL = sourceURL
        self.id = id
        self.meetingIdentifier = meetingIdentifier ?? id
        self.lastModifiedDate = lastModifiedDate
        self.title = title ?? "status_bar_no_title".loco()
        self.status = status

        self.isAllDay = isAllDay
        if !isAllDay, startDate != endDate {
            // Treat events from midnight to midnight as an all-day event
            let startDateIsMidnight = Calendar.current.startOfDay(for: startDate) == startDate
            let endDateIsMidnight = Calendar.current.startOfDay(for: endDate) == endDate
            if startDateIsMidnight, endDateIsMidnight {
                self.isAllDay = true
            }
        }

        self.notes = notes
        self.location = location
        self.url = url
        self.conferenceURL = conferenceURL
        self.calendarOpenURL = calendarOpenURL
        self.googleAccount = googleAccount

        self.organizer = organizer
        self.attendees = attendees
        self.startDate = startDate
        self.endDate = endDate
        self.recurrent = recurrent

        let currentUser = attendees.first(where: { $0.isCurrentUser })
        if let currentUser {
            participationStatus = currentUser.status
        }

        let meetingLinkCandidates = MeetingLinkDetector.allCandidates(
            conferenceURL: conferenceURL,
            location: location,
            eventURL: url,
            notes: notes,
            calendarEmail: calendar.email,
            currentUserEmail: googleAccount ?? currentUser?.email
        )
        meetingLinkCandidate = meetingLinkCandidates.first
        alternateMeetingLinkCandidates = Array(meetingLinkCandidates.dropFirst())
        if let meetingLinkCandidate {
            meetingLink = MeetingLink(service: meetingLinkCandidate.service, url: meetingLinkCandidate.url)
        }
    }
}

extension MBEvent {
    /// Whether answering `event` for `scope` also answers this one: the same
    /// calendar's copy, and for all events, any occurrence of its series.
    func isAnswered(by event: MBEvent, scope: MBEventResponseScope) -> Bool {
        guard calendar.id == event.calendar.id else { return false }
        if id == event.id { return true }
        guard scope == .allEvents, let recurrenceSeries else { return false }
        return recurrenceSeries == event.recurrenceSeries
    }

    /// This event as it reads once the user's answer is saved.
    func responding(_ response: MBEventResponse) -> MBEvent {
        var event = self
        event.participationStatus = response.attendeeStatus
        event.attendees = attendees.map { attendee in
            guard attendee.isCurrentUser else { return attendee }
            return MBEventAttendee(
                email: attendee.email,
                name: attendee.name,
                status: response.attendeeStatus,
                optional: attendee.optional,
                isCurrentUser: true
            )
        }
        return event
    }
}
