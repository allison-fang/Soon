//
//  GoogleEventResponsePolicyTests.swift
//  MeetingBarLogicTests
//

import Foundation
import XCTest

@testable import MeetingBarLogic

@MainActor
final class GoogleEventResponsePolicyTests: XCTestCase {
    func testOnlyLoginsWithAWriteScopeCanAnswer() {
        let readOnly = "email https://www.googleapis.com/auth/calendar.calendarlist.readonly "
            + "https://www.googleapis.com/auth/calendar.events.readonly"

        XCTAssertFalse(GoogleEventResponsePolicy.allowsResponses(grantedScope: nil))
        XCTAssertFalse(GoogleEventResponsePolicy.allowsResponses(grantedScope: readOnly))
        XCTAssertTrue(GoogleEventResponsePolicy.allowsResponses(
            grantedScope: readOnly + " " + GoogleEventResponsePolicy.writeScope
        ))
        XCTAssertTrue(GoogleEventResponsePolicy.allowsResponses(
            grantedScope: "https://www.googleapis.com/auth/calendar.events"
        ))
        // 1.10.0's narrower grant could not answer invitations: reconnect for the wider one.
        XCTAssertFalse(GoogleEventResponsePolicy.allowsResponses(
            grantedScope: readOnly + " https://www.googleapis.com/auth/calendar.events.owned"
        ))
    }

    func testReadsGooglesErrorReason() {
        let forbidden = Data(#"{"error":{"code":403,"errors":[{"reason":"forbidden"}],"status":"PERMISSION_DENIED"}}"#.utf8)
        let statusOnly = Data(#"{"error":{"code":404,"status":"NOT_FOUND"}}"#.utf8)

        XCTAssertEqual(GoogleEventResponsePolicy.errorReason(forbidden), "forbidden")
        XCTAssertEqual(GoogleEventResponsePolicy.errorReason(statusOnly), "NOT_FOUND")
        XCTAssertNil(GoogleEventResponsePolicy.errorReason(Data("{}".utf8)))
    }

    func testRequestPatchesOnlyTheUsersOwnAnswer() throws {
        let request = try GoogleEventResponsePolicy.request(
            calendarID: "guest@example.com",
            eventID: "abc123_20261203T170000Z",
            attendeeEmail: "guest@example.com",
            response: .tentative
        )

        XCTAssertEqual(request.httpMethod, "PATCH")
        XCTAssertEqual(
            request.url?.absoluteString,
            "https://www.googleapis.com/calendar/v3/calendars/guest@example.com/events/"
                + "abc123_20261203T170000Z?sendUpdates=all"
        )
        let body = try XCTUnwrap(request.httpBody.flatMap {
            try JSONSerialization.jsonObject(with: $0) as? [String: Any]
        })
        XCTAssertEqual(body["attendeesOmitted"] as? Bool, true)
        let attendees = try XCTUnwrap(body["attendees"] as? [[String: String]])
        XCTAssertEqual(attendees, [["email": "guest@example.com", "responseStatus": "tentative"]])
    }

    func testAnswerGoesToTheOccurrenceOrItsSeries() {
        XCTAssertEqual(
            GoogleEventResponsePolicy.targetEventID(
                occurrenceID: "abc123_20261203T170000Z", seriesID: "abc123", allEvents: false
            ),
            "abc123_20261203T170000Z"
        )
        XCTAssertEqual(
            GoogleEventResponsePolicy.targetEventID(
                occurrenceID: "abc123_20261203T170000Z", seriesID: "abc123", allEvents: true
            ),
            "abc123"
        )
        XCTAssertNil(GoogleEventResponsePolicy.targetEventID(occurrenceID: "single", seriesID: nil, allEvents: true))
    }

    func testRequestEscapesCalendarIDs() throws {
        let request = try GoogleEventResponsePolicy.request(
            calendarID: "team#1@group.calendar.google.com",
            eventID: "event",
            attendeeEmail: "guest@example.com",
            response: .accepted
        )

        XCTAssertTrue(request.url!.absoluteString.contains("/calendars/team%231@group.calendar.google.com/"))
    }

    func testClassifiesReplies() {
        let scopeError = Data(#"{"error":{"code":403,"errors":[{"reason":"insufficientPermissions"}]}}"#.utf8)
        let forbidden = Data(#"{"error":{"code":403,"errors":[{"reason":"forbidden"}]}}"#.utf8)

        XCTAssertEqual(GoogleEventResponsePolicy.classify(statusCode: 200, retrying: false, responseData: nil), .proceed)
        XCTAssertEqual(
            GoogleEventResponsePolicy.classify(statusCode: 401, retrying: false, responseData: nil),
            .retryWithForcedTokenRefresh
        )
        XCTAssertEqual(
            GoogleEventResponsePolicy.classify(statusCode: 401, retrying: true, responseData: nil),
            .needsReconnect
        )
        XCTAssertEqual(
            GoogleEventResponsePolicy.classify(statusCode: 403, retrying: false, responseData: scopeError),
            .needsReconnect
        )
        XCTAssertEqual(
            GoogleEventResponsePolicy.classify(statusCode: 403, retrying: false, responseData: forbidden),
            .failed(statusCode: 403, reason: "forbidden")
        )
        XCTAssertEqual(
            GoogleEventResponsePolicy.classify(statusCode: 500, retrying: false, responseData: nil),
            .failed(statusCode: 500, reason: nil)
        )
    }

    func testClientRefreshesTokenOnceThenSendsAgain() async throws {
        var requests: [URLRequest] = []
        var token = "expired"
        let client = GoogleCalendarHTTPClient(
            transport: { request in
                requests.append(request)
                let status = requests.count == 1 ? 401 : 200
                return (Data("{}".utf8), HTTPURLResponse(
                    url: request.url!, statusCode: status, httpVersion: nil, headerFields: nil
                )!)
            },
            accessToken: { force in
                if force { token = "fresh" }
                return token
            }
        )
        let request = try GoogleEventResponsePolicy.request(
            calendarID: "guest@example.com", eventID: "event", attendeeEmail: "guest@example.com", response: .declined
        )

        try await client.sendResponse(request)

        XCTAssertEqual(requests.map { $0.value(forHTTPHeaderField: "Authorization") }, ["Bearer expired", "Bearer fresh"])
        XCTAssertEqual(requests.map(\.httpMethod), ["PATCH", "PATCH"])
    }

    func testClientReportsAFailedAnswer() async throws {
        let client = GoogleCalendarHTTPClient(
            transport: { request in
                (Data("{}".utf8), HTTPURLResponse(url: request.url!, statusCode: 500, httpVersion: nil, headerFields: nil)!)
            },
            accessToken: { _ in "token" }
        )
        let request = try GoogleEventResponsePolicy.request(
            calendarID: "guest@example.com", eventID: "event", attendeeEmail: "guest@example.com", response: .accepted
        )

        do {
            try await client.sendResponse(request)
            XCTFail("Expected a failure")
        } catch {
            XCTAssertEqual(error as? GoogleEventResponseError, .failed(statusCode: 500))
        }
    }
}
