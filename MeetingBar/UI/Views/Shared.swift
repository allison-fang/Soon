//
//  Shared.swift
//  MeetingBar
//
//  Created by Andrii Leitsius on 13.01.2021.
//  Copyright © 2021 Andrii Leitsius. All rights reserved.
//

import Defaults
import Foundation
import LaunchAtLogin
import SwiftUI
import UserNotifications

func checkNotificationSettings() -> (Bool, Bool) {
    let center = UNUserNotificationCenter.current()
    let group = DispatchGroup()
    let result = NotificationSettingsResult()
    group.enter()

    center.getNotificationSettings { notificationSettings in
        result.update(
            noAlertStyle: notificationSettings.alertStyle != .alert,
            notificationsDisabled: notificationSettings.authorizationStatus == .denied
        )
        group.leave()
    }

    group.wait()
    return result.value
}

/// `UNUserNotificationCenter.getNotificationSettings` invokes a Sendable
/// callback. This tiny holder keeps the synchronous Preferences helper
/// warning-free while the callback writes its result.
private final class NotificationSettingsResult: @unchecked Sendable {
    private let lock = NSLock()
    private var storedValue = (noAlertStyle: false, notificationsDisabled: false)

    var value: (Bool, Bool) {
        lock.withLock { storedValue }
    }

    func update(noAlertStyle: Bool, notificationsDisabled: Bool) {
        lock.withLock {
            storedValue = (noAlertStyle, notificationsDisabled)
        }
    }
}

struct LaunchAtLoginANDPreferredLanguagePicker: View {
    @Default(.preferredLanguage) var preferredLanguage

    var body: some View {
        LaunchAtLogin.Toggle {
            Text("preferences_general_option_login_launch".loco())
        }

        Picker(
            preferenceLabel("preferences_general_option_preferred_language_title"),
            selection: $preferredLanguage
        ) {
            Text("preferences_general_option_preferred_language_system_value".loco()).tag(AppLanguage.system)
            Section {
                Group {
                    Text("English").tag(AppLanguage.english)
                    Text("Українська").tag(AppLanguage.ukrainian)
                    Text("Deutsch").tag(AppLanguage.german)
                    Text("Français").tag(AppLanguage.french)
                    Text("Hrvatski").tag(AppLanguage.croatian)
                    Text("Norsk").tag(AppLanguage.norwegian)
                    Text("Čeština").tag(AppLanguage.czech)
                    Text("日本語").tag(AppLanguage.japanese)
                    Text("Polski").tag(AppLanguage.polish)
                    Text("עברית‎").tag(AppLanguage.hebrew)
                }
                Group {
                    Text("Türkçe").tag(AppLanguage.turkish)
                    Text("Italiano").tag(AppLanguage.italian)
                    Text("Español").tag(AppLanguage.spanish)
                    Text("Português").tag(AppLanguage.portuguese)
                    Text("Slovenčina").tag(AppLanguage.slovak)
                    Text("Nederlands").tag(AppLanguage.dutch)
                }
            }
        }
    }
}

#Preview {
    VStack(alignment: .leading) {
        LaunchAtLoginANDPreferredLanguagePicker()
    }.padding()
}
