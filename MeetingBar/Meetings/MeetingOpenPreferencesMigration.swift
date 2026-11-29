//
//  MeetingOpenPreferencesMigration.swift
//  MeetingBar
//
//  One-time migration from per-provider Defaults keys (meetBrowser, zoomBrowser,
//  …) to the unified providerBrowsers map.
//
//  Phase 3 PR 6: opening strategies now read from providerBrowsers instead of
//  individual per-provider keys. Old keys are kept for one release cycle and
//  removed in PR 7.
//

import Defaults
import Foundation

enum MeetingOpenPreferencesMigration {
    // MARK: - Pure migration logic (testable without Defaults)

    /// Builds a provider-browser map from legacy individual browser values.
    /// An entry is only written when `browser` differs from `systemDefault`,
    /// because the absent-key behaviour in strategies is already "use default browser".
    static func migrate(
        legacyValues: [(providerID: String, browser: Browser)],
        systemDefault: Browser
    ) -> [String: Browser] {
        var result: [String: Browser] = [:]
        for (id, browser) in legacyValues where browser != systemDefault {
            result[id] = browser
        }
        return result
    }

    // MARK: - Defaults-backed runner

    /// Reads the legacy per-provider browser keys and populates the unified
    /// `providerBrowsers` map. Skips if the map already has entries.
    static func migrateDefaultsIfNeeded() {
        guard Defaults[.providerBrowsers].isEmpty else { return }
        let legacy: [(String, Browser)] = [
            (MeetingServices.meet.rawValue, Defaults[.meetBrowser]),
            (MeetingServices.zoom.rawValue, Defaults[.zoomBrowser]),
            (MeetingServices.teams.rawValue, Defaults[.teamsBrowser]),
            (MeetingServices.jitsi.rawValue, Defaults[.jitsiBrowser]),
            (MeetingServices.slack.rawValue, Defaults[.slackBrowser]),
            (MeetingServices.riverside.rawValue, Defaults[.riversideBrowser])
        ]
        let migrated = migrate(legacyValues: legacy, systemDefault: systemDefaultBrowser)
        if !migrated.isEmpty {
            Defaults[.providerBrowsers] = migrated
        }
    }

    // MARK: - Per-service list

    private static let legacyBrowserList = Defaults.Key<[Browser]>("browsers", default: [])
    private static let legacyDefaultBrowser = Defaults.Key<Browser>("defaultBrowser", default: systemDefaultBrowser)

    /// Meeting Links dropped its app-wide default browser. The fixed services
    /// keep a custom default so they open where they did, and a legacy
    /// native-app sentinel becomes an explicit opening mode so its browser
    /// fallback can hold the old default. Any other service with a saved
    /// choice shows as an added rule.
    static func perServicePreferences(
        providerBrowsers: [String: Browser],
        providerOpeningModes: [String: String],
        defaultBrowser: Browser
    ) -> MeetingProviderOpeningPreferences {
        var browsers = providerBrowsers
        var modes = providerOpeningModes
        let customDefault = defaultBrowser.path.isEmpty ? nil : defaultBrowser

        for provider in MeetingProvider.all where !provider.openingModes.isEmpty {
            if let saved = browsers[provider.id],
               let mode = legacyOpeningMode(for: provider, browser: saved) {
                if modes[provider.id] == nil {
                    modes[provider.id] = mode.rawValue
                }
                browsers[provider.id] = customDefault
            }
        }
        for provider in MeetingProvider.fixedInPreferences where browsers[provider.id] == nil {
            browsers[provider.id] = customDefault
        }
        return MeetingProviderOpeningPreferences(
            providerBrowsers: browsers,
            providerOpeningModes: modes
        )
    }

    static func migrateToPerServiceListIfNeeded() {
        guard !Defaults[.meetingLinksPerServiceMigrated] else { return }
        let migrated = perServicePreferences(
            providerBrowsers: Defaults[.providerBrowsers],
            providerOpeningModes: Defaults[.providerOpeningModes],
            defaultBrowser: Defaults[legacyDefaultBrowser]
        )
        Defaults[.providerBrowsers] = migrated.providerBrowsers
        Defaults[.providerOpeningModes] = migrated.providerOpeningModes
        Defaults.reset(legacyBrowserList, legacyDefaultBrowser)
        Defaults[.meetingLinksPerServiceMigrated] = true
    }
}
