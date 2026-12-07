//
//  GoogleCalendarPolicy.swift
//  MeetingBar
//

import Foundation

/// Arbitrates a single resume between two racing callbacks.
///
/// A continuation must be resumed exactly once. When a wait is settled by
/// whichever of two independent callbacks arrives first — a library completion
/// handler and a timeout — the loser has to know to stay silent, and neither
/// side can assume which one that is. `claim()` returns `true` to the first
/// caller and `false` to every caller after it.
///
/// It lives in this file, rather than a utilities module, because only the
/// sources listed in `Package.swift` are reachable from `MeetingBarLogicTests`,
/// and a primitive whose whole job is to be correct under contention is worth
/// keeping under test.
final class SingleResumeGuard: @unchecked Sendable {
    private let lock = NSLock()
    private var isClaimed = false

    /// `true` for the first caller only; every later caller gets `false`.
    func claim() -> Bool {
        lock.lock()
        defer { lock.unlock() }
        if isClaimed { return false }
        isClaimed = true
        return true
    }
}

enum AuthError: LocalizedError {
    case cancelled
    case notSignedIn
    case refreshFailed
    /// The token endpoint could not be reached (offline, VPN still connecting,
    /// captive portal). The stored refresh token is still presumed valid, so
    /// callers must retry later rather than signing the user out.
    case temporarilyUnavailable(underlying: Error)

    var errorDescription: String? {
        switch self {
        case .cancelled:
            return "Google Calendar authorization was cancelled"
        case .notSignedIn:
            return "Google Calendar authorization is required"
        case .refreshFailed:
            return "Google Calendar token refresh failed"
        case let .temporarilyUnavailable(underlying):
            return "Google Calendar is temporarily unreachable: \(underlying.localizedDescription)"
        }
    }
}

enum GoogleCalendarError: LocalizedError, Equatable {
    case unauthorized(URL)
    case forbiddenCalendar(calendarID: String?, url: URL)
    case httpStatus(Int, url: URL)
    case missingItems(URL)
    case invalidPagination(URL)

    var errorDescription: String? {
        switch self {
        case let .unauthorized(url):
            return "Google Calendar authorization failed: \(url.absoluteString)"
        case let .forbiddenCalendar(calendarID, url):
            if let calendarID {
                return "Google Calendar is not accessible: \(calendarID)"
            }
            return "Google Calendar access is forbidden: \(url.absoluteString)"
        case let .httpStatus(statusCode, url):
            return "Google Calendar request failed with HTTP \(statusCode): \(url.absoluteString)"
        case let .missingItems(url):
            return "Google Calendar response did not contain an items array: \(url.absoluteString)"
        case let .invalidPagination(url):
            return "Google Calendar returned an invalid or repeated page token: \(url.absoluteString)"
        }
    }
}

enum GoogleHTTPDecision: Equatable {
    case proceed
    case retryWithForcedTokenRefresh
    /// Surface "reconnect required" to the user without discarding the stored
    /// session. A 401 from the Calendar API only proves the *access* token was
    /// rejected; it says nothing about the refresh token, and a proxy or
    /// captive portal can produce one while the grant is perfectly valid.
    /// Only the token endpoint rejecting the refresh token (which AppAuth
    /// reports through `didEncounterAuthorizationError`) may clear the session.
    case throwAuthRequired
    case throwError(GoogleCalendarError)
}

enum GoogleHTTPStatusPolicy {
    static func classify(
        statusCode: Int,
        url: URL,
        calendarID: String?,
        retrying: Bool,
        responseData: Data? = nil
    ) -> GoogleHTTPDecision {
        // Google's Calendar API reports quota/rate failures as either 403 or 429.
        // These are not permissions errors and must not discard a calendar's events.
        if statusCode == 429 || (statusCode == 403 && isQuotaError(responseData)) {
            return .throwError(.httpStatus(statusCode, url: url))
        }
        switch statusCode {
        case 200...299:
            return .proceed
        case 401:
            return retrying ? .throwAuthRequired : .retryWithForcedTokenRefresh
        case 403:
            return retrying
                ? .throwError(.forbiddenCalendar(calendarID: calendarID, url: url))
                : .retryWithForcedTokenRefresh
        default:
            return .throwError(.httpStatus(statusCode, url: url))
        }
    }

    private static func isQuotaError(_ data: Data?) -> Bool {
        guard let data,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = root["error"] as? [String: Any],
              let details = error["errors"] as? [[String: Any]] else { return false }
        let quotaReasons: Set<String> = [
            "rateLimitExceeded", "userRateLimitExceeded", "quotaExceeded"
        ]
        return details.contains { detail in
            guard let reason = detail["reason"] as? String else { return false }
            return quotaReasons.contains(reason)
        }
    }
}

enum GoogleCalendarBatchPolicy {
    static func finish<Event>(
        events: [Event],
        successfulCalendars: Int,
        forbiddenErrors: [Error]
    ) throws -> [Event] {
        if successfulCalendars == 0, let error = forbiddenErrors.first {
            throw error
        }
        return events
    }
}

enum GoogleIDToken {
    /// The account email in a Google ID token. The token's payload is
    /// unpadded base64url, which `Data(base64Encoded:)` rejects as-is.
    static func email(from idToken: String) -> String? {
        let parts = idToken.split(separator: ".")
        guard parts.count > 1 else { return nil }
        var payload = parts[1]
            .replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        payload += String(repeating: "=", count: (4 - payload.count % 4) % 4)
        guard let data = Data(base64Encoded: payload),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return nil }
        return json["email"] as? String
    }
}

/// An answer to an invitation, in Google Calendar's own `responseStatus` terms.
enum GoogleEventResponse: String, Sendable {
    case accepted
    case declined
    case tentative
}

enum GoogleEventResponseError: Error, Equatable {
    case needsReconnect
    /// `reason` is Google's error reason, such as `forbidden`, for the log.
    case failed(statusCode: Int?, reason: String? = nil)
}

enum GoogleEventResponseDecision: Equatable {
    case proceed
    case retryWithForcedTokenRefresh
    /// The login lacks the write scope or was rejected: only a reconnect helps.
    case needsReconnect
    case failed(statusCode: Int, reason: String?)
}

/// Answering an invitation: which grants allow it, the request that does it,
/// and how Google's reply is read.
enum GoogleEventResponsePolicy {
    /// Not the narrower `calendar.events.owned`: an invitation is owned by
    /// the organizer's calendar, and in 1.10.0 a login holding only that
    /// scope could not answer one.
    static let writeScope = "https://www.googleapis.com/auth/calendar.events"

    private static let sufficientScopes: Set<String> = [
        writeScope,
        "https://www.googleapis.com/auth/calendar"
    ]

    /// `scope` is the space-separated grant AppAuth stores with the login.
    /// Logins made before RSVP support lack every sufficient scope.
    static func allowsResponses(grantedScope scope: String?) -> Bool {
        guard let scope else { return false }
        return scope.split(separator: " ").contains { sufficientScopes.contains(String($0)) }
    }

    /// The event an answer goes to: the occurrence, or the series it repeats
    /// from. Google has no guest-side "this and following".
    static func targetEventID(occurrenceID: String, seriesID: String?, allEvents: Bool) -> String? {
        allEvents ? seriesID : occurrenceID
    }

    /// A PATCH of this one attendee's answer. `attendeesOmitted` tells Google
    /// the list is partial, so every other guest is left as it was.
    static func request(
        calendarID: String,
        eventID: String,
        attendeeEmail: String,
        response: GoogleEventResponse
    ) throws -> URLRequest {
        var comps = URLComponents()
        comps.scheme = "https"
        comps.host = "www.googleapis.com"
        comps.path = "/calendar/v3/calendars/\(calendarID)/events/\(eventID)"
        // Google Calendar tells the organizer when someone answers.
        comps.queryItems = [.init(name: "sendUpdates", value: "all")]
        guard let url = comps.url else { throw URLError(.badURL) }

        var request = URLRequest(url: url)
        request.httpMethod = "PATCH"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(
            withJSONObject: [
                "attendees": [["email": attendeeEmail, "responseStatus": response.rawValue]],
                "attendeesOmitted": true
            ],
            options: [.sortedKeys]
        )
        return request
    }

    static func classify(statusCode: Int, retrying: Bool, responseData: Data?) -> GoogleEventResponseDecision {
        switch statusCode {
        case 200...299:
            return .proceed
        case 401:
            return retrying ? .needsReconnect : .retryWithForcedTokenRefresh
        case 403 where isScopeError(responseData):
            return .needsReconnect
        default:
            return .failed(statusCode: statusCode, reason: errorReason(responseData))
        }
    }

    /// Google's machine-readable reason, e.g. `forbidden` or `notFound`.
    static func errorReason(_ data: Data?) -> String? {
        guard let data,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = root["error"] as? [String: Any] else { return nil }
        let reasons = (error["errors"] as? [[String: Any]] ?? []).compactMap { $0["reason"] as? String }
        return reasons.first ?? error["status"] as? String
    }

    private static func isScopeError(_ data: Data?) -> Bool {
        guard let data,
              let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let error = root["error"] as? [String: Any] else { return false }
        let reasons = (error["errors"] as? [[String: Any]] ?? []).compactMap { $0["reason"] as? String }
        let details = (error["details"] as? [[String: Any]] ?? []).compactMap { $0["reason"] as? String }
        return reasons.contains("insufficientPermissions")
            || details.contains("ACCESS_TOKEN_SCOPE_INSUFFICIENT")
    }
}
