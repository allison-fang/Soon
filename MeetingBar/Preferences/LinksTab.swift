//
//  LinksTab.swift
//  MeetingBar
//
//  Created by Andrii Leitsius on 13.01.2021.
//  Copyright © 2021 Andrii Leitsius. All rights reserved.
//

import Defaults
import SwiftUI

struct LinksTab: View {
    @Default(.providerBrowsers) private var providerBrowsers
    @Default(.providerOpeningModes) private var providerOpeningModes

    @State private var installedBrowsers: [Browser] = []
    @State private var systemDefaultName: String?
    @State private var installedApps: Set<MeetingOpeningMode> = []

    private var addableProviders: [MeetingProvider] { MeetingProvider.addableInPreferences }

    private func hasRule(_ provider: MeetingProvider) -> Bool {
        MeetingProviderOpeningSelectionPolicy.hasRule(
            provider: provider,
            providerBrowsers: providerBrowsers,
            providerOpeningModes: providerOpeningModes
        )
    }

    var body: some View {
        PreferencesGroupedForm {
            Section {
                ForEach(MeetingProvider.fixedInPreferences, id: \.id) { provider in
                    picker(for: provider)
                }
                ForEach(addableProviders.filter(hasRule), id: \.id) { provider in
                    picker(for: provider, onRemove: { removeRule(for: provider) })
                }
                Menu("preferences_services_link_add_rule".loco()) {
                    ForEach(addableProviders.filter { !hasRule($0) }, id: \.id) { provider in
                        Button(provider.displayName) { addRule(for: provider) }
                    }
                }
                .menuStyle(.borderedButton)
                .menuIndicator(.hidden)
                .fixedSize()
            }
        }
        .onAppear {
            installedBrowsers = InstalledBrowsers.detect()
            systemDefaultName = InstalledBrowsers.systemDefaultName()
            installedApps = InstalledMeetingApps.detect()
        }
    }

    private func picker(for provider: MeetingProvider, onRemove: (() -> Void)? = nil) -> some View {
        MeetingProviderOpeningPicker(
            provider: provider,
            installedBrowsers: installedBrowsers,
            installedApps: installedApps,
            systemDefaultName: systemDefaultName,
            onRemove: onRemove
        )
    }

    private func addRule(for provider: MeetingProvider) {
        apply(MeetingProviderOpeningSelectionPolicy.addingRule(
            provider: provider,
            installedApps: installedApps,
            providerBrowsers: providerBrowsers,
            providerOpeningModes: providerOpeningModes
        ))
    }

    private func removeRule(for provider: MeetingProvider) {
        apply(MeetingProviderOpeningSelectionPolicy.removingRule(
            provider: provider,
            providerBrowsers: providerBrowsers,
            providerOpeningModes: providerOpeningModes
        ))
    }

    private func apply(_ preferences: MeetingProviderOpeningPreferences) {
        providerBrowsers = preferences.providerBrowsers
        providerOpeningModes = preferences.providerOpeningModes
    }
}

struct MeetingProviderOpeningPicker: View {
    let provider: MeetingProvider
    /// Fixed label width for legacy column layouts (onboarding). When nil,
    /// the picker renders as a regular form row with a natural label.
    var labelWidth: CGFloat?

    var installedBrowsers: [Browser] = []
    var installedApps: Set<MeetingOpeningMode> = []
    var systemDefaultName: String?
    var onRemove: (() -> Void)?

    @Default(.providerBrowsers) private var providerBrowsers
    @Default(.providerOpeningModes) private var providerOpeningModes

    private var selectedValue: MeetingProviderOpeningSelection {
        MeetingProviderOpeningSelectionPolicy.selected(
            provider: provider,
            providerBrowsers: providerBrowsers,
            providerOpeningModes: providerOpeningModes,
            installedApps: installedApps
        )
    }

    private var selection: Binding<MeetingProviderOpeningSelection> {
        Binding(
            get: { selectedValue },
            set: { newSelection in
                let updated = MeetingProviderOpeningSelectionPolicy.updating(
                    provider: provider,
                    selection: newSelection,
                    providerBrowsers: providerBrowsers,
                    providerOpeningModes: providerOpeningModes
                )
                providerBrowsers = updated.providerBrowsers
                providerOpeningModes = updated.providerOpeningModes
            }
        )
    }

    private var browserOptions: [Browser] {
        let selectedBrowser: Browser
        switch selectedValue {
        case .browser(let browser):
            selectedBrowser = browser
        case .mode:
            selectedBrowser = systemDefaultBrowser
        }
        return BrowserPickerOptions.make(
            configured: installedBrowsers,
            selected: selectedBrowser
        )
    }

    var body: some View {
        if let onRemove {
            HStack {
                picker
                Button(action: onRemove) {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                .help("general_delete".loco())
                .accessibilityLabel("general_delete".loco())
            }
        } else {
            picker
        }

        if case let .mode(mode) = selectedValue,
           let helpKey = mode.helpKey {
            Text(helpKey.loco())
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.leading, labelWidth.map { $0 + 8 } ?? 16)
        }
    }

    private var picker: some View {
        Picker(selection: selection, label: pickerLabel) {
            ForEach(provider.openingModes, id: \.self) { mode in
                Text(mode.titleKey.loco()).tag(
                    MeetingProviderOpeningSelection.mode(mode)
                )
            }
            ForEach(browserOptions, id: \.self) { browser in
                Text(browser.pickerTitle(systemDefaultName: systemDefaultName))
                    .tag(MeetingProviderOpeningSelection.browser(browser))
            }
        }
    }

    @ViewBuilder
    private var pickerLabel: some View {
        let label = Text("preferences_services_link_service_title".loco(provider.displayName))
        if let labelWidth {
            label.frame(width: labelWidth, alignment: .leading)
        } else {
            label
        }
    }
}

#Preview {
    LinksTab().padding().frame(width: 700, height: 620)
}
