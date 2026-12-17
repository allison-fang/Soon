//
//  GoogleAccountLinkTests.swift
//  MeetingBarLogicTests
//

import XCTest

@testable import MeetingBarLogic

final class GoogleAccountLinkTests: XCTestCase {
    private func link(_ string: String, as account: String?) -> String {
        GoogleAccountLink.url(URL(string: string)!, openingAs: account).absoluteString
    }

    func testNamesTheAccount() {
        XCTAssertEqual(
            link("https://calendar.google.com/", as: "user@example.com"),
            "https://calendar.google.com/?authuser=user@example.com"
        )
    }

    func testWithoutAnAccountTheLinkIsUnchanged() {
        XCTAssertEqual(link("https://calendar.google.com/", as: nil), "https://calendar.google.com/")
    }

    func testReplacesTheAccountAndKeepsTheRestAsWritten() {
        XCTAssertEqual(
            link("https://www.google.com/calendar/event?eid=a%2Bb%3D&authuser=0#top", as: "user@example.com"),
            "https://www.google.com/calendar/event?eid=a%2Bb%3D&authuser=user@example.com#top"
        )
    }

    func testEncodesPlusSoItIsNotReadAsASpace() {
        XCTAssertEqual(
            link("https://meet.google.com/abc-defg-hij", as: "user+work@example.com"),
            "https://meet.google.com/abc-defg-hij?authuser=user%2Bwork@example.com"
        )
    }

    func testDropsGmailPlusAliases() {
        XCTAssertEqual(
            link("https://calendar.google.com/", as: "user+work@gmail.com"),
            "https://calendar.google.com/?authuser=user@gmail.com"
        )
    }

    func testRecognizesGoogleHosts() {
        let google = ["https://www.google.com/calendar", "https://mail.google.com/mail/#all/abc", "https://google.com/"]
        let other = ["https://notgoogle.com/", "https://google.com.example/", "ical://ekevent/google.com"]
        XCTAssertTrue(google.allSatisfy { GoogleAccountLink.isGoogle(URL(string: $0)!) })
        XCTAssertFalse(other.contains { GoogleAccountLink.isGoogle(URL(string: $0)!) })
    }

    func testRecognizesMeetHosts() {
        XCTAssertTrue(GoogleAccountLink.isMeet(URL(string: "https://meet.google.com/abc-defg-hij")!))
        XCTAssertTrue(GoogleAccountLink.isMeet(URL(string: "https://stream.meet.google.com/stream/abc")!))
        XCTAssertFalse(GoogleAccountLink.isMeet(URL(string: "https://docs.google.com/document")!))
    }

    func testMeetStreamsOpenAsTheAccount() {
        let link = MeetingLinkDetector.detect(
            location: "https://stream.meet.google.com/stream/abc12ab1-abc1-1234-123a-a1234a1abc12",
            eventURL: nil,
            notes: nil,
            calendarEmail: "user@example.com",
            currentUserEmail: nil
        )
        XCTAssertEqual(link?.service, .meetStream)
        XCTAssertEqual(
            link?.url.absoluteString,
            "https://stream.meet.google.com/stream/abc12ab1-abc1-1234-123a-a1234a1abc12?authuser=user@example.com"
        )
    }

    // MARK: - Google Calendar's home page

    func testHomeUsesTheFirstAccountWithACalendarShowing() {
        XCTAssertEqual(
            GoogleCalendarHomePolicy.account(
                connected: ["a@example.com", "B@example.com", "c@example.com"],
                showing: ["c@example.com", "b@example.com"]
            ),
            "B@example.com"
        )
    }

    func testHomeFallsBackToTheFirstAccount() {
        XCTAssertEqual(
            GoogleCalendarHomePolicy.account(connected: ["a@example.com", "b@example.com"], showing: []),
            "a@example.com"
        )
        XCTAssertNil(GoogleCalendarHomePolicy.account(connected: [], showing: ["a@example.com"]))
    }
}
