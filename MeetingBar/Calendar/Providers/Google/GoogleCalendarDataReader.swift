import AppKit
import Foundation

/// Google Calendar's authenticated HTTP results -> calendar/event domain data.
/// GCEventStore retains AppAuth, Keychain, and the real network transport.
@MainActor
struct GoogleCalendarDataReader {
    typealias FetchJSON = @MainActor (_ url: URL, _ calendarID: String?) async throws -> [[String: Any]]

    /// Enough to load a week at once without tripping Google's per-user rate limit.
    static let concurrentRequests = 4

    let userEmail: String?
    let fetchJSON: FetchJSON

    func fetchCalendars() async throws -> [MBCalendar] {
        try await fetchCalendarEntries().map(\.calendar)
    }

    func fetchCalendarEntries() async throws -> [GoogleCalendarListEntry] {
        let url = URL(
            string: "https://www.googleapis.com/calendar/v3/users/me/calendarList?maxResults=250&showHidden=true"
        )!
        let items = try await fetchJSON(url, nil)

        return items.compactMap { item -> GoogleCalendarListEntry? in
            guard let title = item["summary"] as? String,
                  let calendarID = item["id"] as? String,
                  let backgroundColor = item["backgroundColor"] as? String else { return nil }

            return GoogleCalendarListEntry(
                calendar: MBCalendar(
                    title: title,
                    id: calendarID,
                    source: userEmail ?? "google_calendar_account_fallback".loco(),
                    email: userEmail,
                    color: hexStringToUIColor(hex: backgroundColor)
                ),
                accessRole: item["accessRole"] as? String,
                isPrimary: item["primary"] as? Bool ?? false
            )
        }
    }

    func fetchEvents(for calendars: [MBCalendar], from: Date, to: Date) async throws -> [MBEvent] {
        let formatter = ISO8601DateFormatter()
        let timeMin = formatter.string(from: from)
        let timeMax = formatter.string(from: to)
        let results = await concurrently(calendars, limit: Self.concurrentRequests) { calendar in
            let url = try GCEventStore.eventsURL(calendarID: calendar.id, timeMin: timeMin, timeMax: timeMax)
            let items = try await fetchJSON(url, calendar.id)
            return items.compactMap { GCEventStore.GCParser.event(from: $0, calendar: calendar) }
        }
        var events: [MBEvent] = []
        var forbiddenErrors: [Error] = []
        var successfulCalendars = 0

        for (calendar, result) in zip(calendars, results) {
            switch result {
            case .success(let calendarEvents):
                events.append(contentsOf: calendarEvents)
                successfulCalendars += 1
            case .failure(let error as GoogleCalendarError):
                guard case .forbiddenCalendar = error else { throw error }
                MeetingBarLogger.calendar.warning(
                    "Skipping inaccessible Google calendar \(calendar.id, privacy: .private): \(error.localizedDescription, privacy: .private)"
                )
                forbiddenErrors.append(error)
            case .failure(let error):
                throw error
            }
        }

        return try GoogleCalendarBatchPolicy.finish(
            events: events.deduplicatedPerCalendar(),
            successfulCalendars: successfulCalendars,
            forbiddenErrors: forbiddenErrors
        )
    }
}

struct GoogleCalendarListEntry: Sendable {
    let calendar: MBCalendar
    let accessRole: String?
    let isPrimary: Bool

    func withAccountEmail(_ email: String) -> GoogleCalendarListEntry {
        GoogleCalendarListEntry(
            calendar: MBCalendar(
                title: calendar.title,
                id: calendar.id,
                source: email,
                email: email,
                color: calendar.color
            ),
            accessRole: accessRole,
            isPrimary: isPrimary
        )
    }
}
