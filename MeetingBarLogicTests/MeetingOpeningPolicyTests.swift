//
//  MeetingOpeningPolicyTests.swift
//  MeetingBarLogicTests
//

import XCTest

@testable import MeetingBarLogic

final class MeetingOpeningPolicyTests: XCTestCase {
    private let meetingURL = URL(string: "https://meet.google.com/abc-defg-hij")!
    private let eventURL = URL(string: "https://calendar.example.test/event")!

    func testMeetingLinkWinsOverEventURL() {
        let meetingLink = MeetingLink(service: .meet, url: meetingURL)
        let action = MeetingOpeningPolicy.action(
            for: MeetingOpeningEvent(
                title: "Standup",
                meetingLink: meetingLink,
                eventURL: eventURL
            )
        )

        XCTAssertEqual(action, .openMeetingLink(meetingLink))
    }

    func testEventURLIsFallbackWhenMeetingLinkMissing() {
        let action = MeetingOpeningPolicy.action(
            for: MeetingOpeningEvent(
                title: "Standup",
                meetingLink: nil,
                eventURL: eventURL
            )
        )

        XCTAssertEqual(action, .openEventURL(eventURL))
    }

    func testMissingLinksProduceMissingLinkNotificationAction() {
        let action = MeetingOpeningPolicy.action(
            for: MeetingOpeningEvent(
                title: "Standup",
                meetingLink: nil,
                eventURL: nil
            )
        )

        XCTAssertEqual(action, .notifyMissingLink(title: "Standup"))
    }
}
