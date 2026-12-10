//
//  EventKitSourceSelectionPolicyTests.swift
//  MeetingBarLogicTests
//

import XCTest

@testable import MeetingBarLogic

final class EventKitSourceSelectionPolicyTests: XCTestCase {
    private let work = [
        EventKitCalendarSource(calendarID: "work-1", sourceID: "work"),
        EventKitCalendarSource(calendarID: "work-2", sourceID: "work")
    ]
    private let home = [
        EventKitCalendarSource(calendarID: "home-1", sourceID: "home"),
        EventKitCalendarSource(calendarID: "home-2", sourceID: "home")
    ]

    func testFirstRunWithNoSelectionSelectsEverything() {
        let result = EventKitSourceSelectionPolicy.resolve(
            calendars: work + home, knownSourceIDs: nil, selectedIDs: [])
        XCTAssertEqual(result, EventKitSourceSelection(
            calendarIDsToSelect: ["work-1", "work-2", "home-1", "home-2"],
            knownSourceIDs: ["work", "home"]))
    }

    func testFirstRunWithExistingSelectionOnlyRecordsAccounts() {
        let result = EventKitSourceSelectionPolicy.resolve(
            calendars: work + home, knownSourceIDs: nil, selectedIDs: ["work-1"])
        XCTAssertEqual(result, EventKitSourceSelection(
            calendarIDsToSelect: [], knownSourceIDs: ["work", "home"]))
    }

    func testNewAccountSelectsAllItsCalendars() {
        let result = EventKitSourceSelectionPolicy.resolve(
            calendars: work + home, knownSourceIDs: ["work"], selectedIDs: ["work-1"])
        XCTAssertEqual(result, EventKitSourceSelection(
            calendarIDsToSelect: ["home-1", "home-2"], knownSourceIDs: ["work", "home"]))
    }

    func testDeselectedCalendarsOfKnownAccountsStayOff() {
        let result = EventKitSourceSelectionPolicy.resolve(
            calendars: work + home, knownSourceIDs: ["work", "home"], selectedIDs: [])
        XCTAssertNil(result)
    }

    func testNewCalendarInKnownAccountStaysOff() {
        let added = EventKitCalendarSource(calendarID: "work-3", sourceID: "work")
        let result = EventKitSourceSelectionPolicy.resolve(
            calendars: work + [added], knownSourceIDs: ["work"], selectedIDs: ["work-1"])
        XCTAssertNil(result)
    }

    func testEmptyCalendarListRecordsNothing() {
        XCTAssertNil(EventKitSourceSelectionPolicy.resolve(
            calendars: [], knownSourceIDs: nil, selectedIDs: ["work-1"]))
    }

    func testCalendarsWithoutSourceAreIgnored() {
        let unsourced = EventKitCalendarSource(calendarID: "other", sourceID: nil)
        XCTAssertNil(EventKitSourceSelectionPolicy.resolve(
            calendars: [unsourced], knownSourceIDs: nil, selectedIDs: []))

        let result = EventKitSourceSelectionPolicy.resolve(
            calendars: home + [unsourced], knownSourceIDs: [], selectedIDs: [])
        XCTAssertEqual(result?.calendarIDsToSelect, ["home-1", "home-2"])
    }

    func testRemovedAccountStaysKnown() {
        let result = EventKitSourceSelectionPolicy.resolve(
            calendars: home, knownSourceIDs: ["work"], selectedIDs: [])
        XCTAssertEqual(result?.knownSourceIDs, ["work", "home"])
    }
}
