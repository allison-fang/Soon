//
//  ProviderBrowserMigrationTests.swift
//  MeetingBarTests
//
//  Verifies the pure MeetingOpenPreferencesMigration.migrate() logic and
//  the Defaults-backed migrateDefaultsIfNeeded() runner.
//
//  Phase 3 PR 6: six legacy per-provider browser Defaults keys are consolidated
//  into the unified providerBrowsers map.
//

import Defaults
import XCTest

@testable import MeetingBar

@MainActor
final class ProviderBrowserMigrationTests: BaseTestCase {
    private let defaultBrowser = Browser(name: "Default Browser", path: "")
    private let zoomApp = Browser(name: "Zoom", path: "")
    private let teamsApp = Browser(name: "Teams", path: "")
    private let chrome = Browser(name: "Google Chrome", path: "/Applications/Google Chrome.app")

    // MARK: - Pure migration logic

    func testMigrateReturnsEmptyMapWhenAllBrowsersAreSystemDefault() {
        let legacy: [(String, Browser)] = [
            ("Google Meet", defaultBrowser),
            ("Zoom", defaultBrowser)
        ]
        let result = MeetingOpenPreferencesMigration.migrate(
            legacyValues: legacy,
            systemDefault: defaultBrowser
        )
        XCTAssertTrue(result.isEmpty)
    }

    func testMigrateIncludesOnlyNonDefaultEntries() {
        let legacy: [(String, Browser)] = [
            ("Google Meet", defaultBrowser),
            ("Zoom", zoomApp),
            ("Microsoft Teams", teamsApp)
        ]
        let result = MeetingOpenPreferencesMigration.migrate(
            legacyValues: legacy,
            systemDefault: defaultBrowser
        )
        XCTAssertNil(result["Google Meet"])
        XCTAssertEqual(result["Zoom"], zoomApp)
        XCTAssertEqual(result["Microsoft Teams"], teamsApp)
    }

    func testMigratePreservesCustomBrowserEntry() {
        let legacy: [(String, Browser)] = [
            ("Zoom", chrome)
        ]
        let result = MeetingOpenPreferencesMigration.migrate(
            legacyValues: legacy,
            systemDefault: defaultBrowser
        )
        XCTAssertEqual(result["Zoom"], chrome)
    }

    func testMigrateHandlesEmptyInput() {
        let result = MeetingOpenPreferencesMigration.migrate(
            legacyValues: [],
            systemDefault: defaultBrowser
        )
        XCTAssertTrue(result.isEmpty)
    }

    // MARK: - Defaults-backed migration runner

    func testMigrateDefaultsIfNeeded_populatesMapFromLegacyKeys() {
        // Arrange: set a non-default legacy browser key
        Defaults[.zoomBrowser] = zoomApp
        Defaults[.providerBrowsers] = [:]

        // Act
        MeetingOpenPreferencesMigration.migrateDefaultsIfNeeded()

        // Assert: providerBrowsers map should contain the zoom entry
        XCTAssertEqual(Defaults[.providerBrowsers]["Zoom"], zoomApp)
    }

    func testMigrateDefaultsIfNeeded_skipsWhenAlreadyPopulated() {
        // Arrange: map already populated
        let existingMap = ["Zoom": chrome]
        Defaults[.providerBrowsers] = existingMap
        Defaults[.zoomBrowser] = zoomApp

        // Act
        MeetingOpenPreferencesMigration.migrateDefaultsIfNeeded()

        // Assert: existing map is unchanged
        XCTAssertEqual(Defaults[.providerBrowsers]["Zoom"], chrome)
    }

    func testMigrateDefaultsIfNeeded_doesNotWriteWhenAllLegacyKeysAreDefault() {
        // Arrange: all legacy keys at their default (systemDefaultBrowser)
        Defaults[.providerBrowsers] = [:]

        // Act
        MeetingOpenPreferencesMigration.migrateDefaultsIfNeeded()

        // Assert: map stays empty (no migration needed)
        XCTAssertTrue(Defaults[.providerBrowsers].isEmpty)
    }

    func testMigrateDefaultsIfNeeded_migratesAllSixProviders() {
        let meet = Browser(name: "MeetInOne", path: "")
        let slack = Browser(name: "Slack", path: "")
        let riverside = Browser(name: "Riverside", path: "")
        let jitsi = Browser(name: "Jitsi", path: "")
        Defaults[.meetBrowser] = meet
        Defaults[.zoomBrowser] = zoomApp
        Defaults[.teamsBrowser] = teamsApp
        Defaults[.jitsiBrowser] = jitsi
        Defaults[.slackBrowser] = slack
        Defaults[.riversideBrowser] = riverside
        Defaults[.providerBrowsers] = [:]

        MeetingOpenPreferencesMigration.migrateDefaultsIfNeeded()

        let prefs = Defaults[.providerBrowsers]
        XCTAssertEqual(prefs["Google Meet"], meet)
        XCTAssertEqual(prefs["Zoom"], zoomApp)
        XCTAssertEqual(prefs["Microsoft Teams"], teamsApp)
        XCTAssertEqual(prefs["Jitsi"], jitsi)
        XCTAssertEqual(prefs["Slack"], slack)
        XCTAssertEqual(prefs["Riverside"], riverside)
    }

    // MARK: - MeetingSettings snapshot includes providerBrowsers

    func testMeetingSettings_providerBrowsers_reflectsDefaults() {
        Defaults[.providerBrowsers] = ["Zoom": zoomApp]
        XCTAssertEqual(AppSettings.current.meetings.providerBrowsers["Zoom"], zoomApp)
    }

    // MARK: - Per-service list

    private var meet: MeetingProvider { MeetingProvider.provider(for: .meet)! }
    private var zoom: MeetingProvider { MeetingProvider.provider(for: .zoom)! }
    private var teams: MeetingProvider { MeetingProvider.provider(for: .teams)! }
    private var slack: MeetingProvider { MeetingProvider.provider(for: .slack)! }
    private var jitsi: MeetingProvider { MeetingProvider.provider(for: .jitsi)! }
    private let legacyDefaultBrowser = Defaults.Key<Browser>("defaultBrowser", default: systemDefaultBrowser)

    func testPerServicePreferencesCopiesCustomDefaultToUnsetFixedServices() {
        let safari = Browser(name: "Safari", path: "/Applications/Safari.app")
        let result = MeetingOpenPreferencesMigration.perServicePreferences(
            providerBrowsers: [zoom.id: chrome],
            providerOpeningModes: [meet.id: MeetingOpeningMode.googleMeetPWA.rawValue],
            defaultBrowser: safari
        )

        XCTAssertEqual(
            result.providerBrowsers,
            [meet.id: safari, zoom.id: chrome, teams.id: safari, slack.id: safari]
        )
        XCTAssertEqual(result.providerOpeningModes, [meet.id: MeetingOpeningMode.googleMeetPWA.rawValue])
    }

    func testPerServicePreferencesLeavesSystemDefaultUnset() {
        let result = MeetingOpenPreferencesMigration.perServicePreferences(
            providerBrowsers: [:],
            providerOpeningModes: [:],
            defaultBrowser: defaultBrowser
        )

        XCTAssertTrue(result.providerBrowsers.isEmpty)
        XCTAssertTrue(result.providerOpeningModes.isEmpty)
    }

    func testPerServicePreferencesTurnsNativeAppSentinelsIntoModes() {
        let result = MeetingOpenPreferencesMigration.perServicePreferences(
            providerBrowsers: [zoom.id: zoomApp, jitsi.id: jitsiAppBrowser],
            providerOpeningModes: [:],
            defaultBrowser: defaultBrowser
        )

        XCTAssertEqual(result.providerOpeningModes, [
            zoom.id: MeetingOpeningMode.zoomApp.rawValue,
            jitsi.id: MeetingOpeningMode.jitsiApp.rawValue
        ])
        XCTAssertTrue(result.providerBrowsers.isEmpty)
        XCTAssertTrue(MeetingProviderOpeningSelectionPolicy.hasRule(
            provider: jitsi,
            providerBrowsers: result.providerBrowsers,
            providerOpeningModes: result.providerOpeningModes
        ))
    }

    func testMigrateToPerServiceListPreservesOpeningAndRunsOnce() {
        let other = Browser(name: "Arc", path: "/Applications/Arc.app")
        Defaults[legacyDefaultBrowser] = chrome
        Defaults[.providerBrowsers] = [:]
        Defaults[.meetingLinksPerServiceMigrated] = false

        MeetingOpenPreferencesMigration.migrateToPerServiceListIfNeeded()

        XCTAssertEqual(
            MeetingOpenSettings.current.resolvedOpening(for: .teams, explicit: nil),
            ResolvedMeetingOpening(mode: nil, browser: chrome)
        )
        XCTAssertEqual(Defaults[legacyDefaultBrowser], systemDefaultBrowser)
        XCTAssertTrue(Defaults[.meetingLinksPerServiceMigrated])

        Defaults[legacyDefaultBrowser] = other
        MeetingOpenPreferencesMigration.migrateToPerServiceListIfNeeded()
        XCTAssertEqual(Defaults[.providerBrowsers][MeetingServices.teams.rawValue], chrome)
    }
}
