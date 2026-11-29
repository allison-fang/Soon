//
//  Helpers.swift
//  MeetingBar
//
//  Created by Andrii Leitsius on 12.06.2020.
//  Copyright © 2020 Andrii Leitsius. All rights reserved.
//
import AppKit
import Cocoa
import Defaults
import EventKit
import Foundation

struct ProcessedEvent: Codable, Defaults.Serializable, Hashable {
    var id: String
    var lastModifiedDate: Date?
    var eventEndDate: Date
}

func cleanUpNotes(_ notes: String) -> String {
    let zoomSeparator = "\n──────────"
    let meetSeparator =
        "-::~:~::~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~:~::~:~::-"
    let cleanNotes =
        notes
        .components(separatedBy: zoomSeparator)[0]
        .components(separatedBy: meetSeparator)[0]
        .htmlTagsStripped()
    return cleanNotes
}

func compareVersions(_ versionX: String, _ versionY: String) -> Bool {
    versionX.compare(versionY, options: .numeric) == .orderedDescending
}

enum InstalledBrowsers {
    /// Apps that can open `https` links, one per bundle ID, sorted by name.
    static func detect(
        appURLs: [URL] = NSWorkspace.shared.urlsForApplications(toOpen: URL(string: "https://example.com")!),
        bundleID: (URL) -> String? = { Bundle(url: $0)?.bundleIdentifier },
        ownBundleID: String? = Bundle.main.bundleIdentifier
    ) -> [Browser] {
        var seen = Set<String>()
        return appURLs
            .filter { url in
                let id = bundleID(url) ?? url.path
                guard id != ownBundleID else { return false }
                return seen.insert(id).inserted
            }
            .map { Browser(name: $0.path.fileName(), path: $0.path) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    /// Name of the app macOS opens `https` links with, if any.
    static func systemDefaultName() -> String? {
        NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.com")!)?
            .path.fileName()
    }
}

enum InstalledMeetingApps {
    /// Opening modes whose service app is installed.
    static func detect(
        handlesScheme: (String) -> Bool = { scheme in
            URL(string: "\(scheme)://").flatMap { NSWorkspace.shared.urlForApplication(toOpen: $0) } != nil
        }
    ) -> Set<MeetingOpeningMode> {
        Set(MeetingOpeningMode.allCases.filter { mode in
            mode.appURLScheme.map(handlesScheme) ?? false
        })
    }
}

func hexStringToUIColor(hex: String) -> NSColor {
    var cString: String = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()

    if cString.hasPrefix("#") {
        cString.remove(at: cString.startIndex)
    }

    if (cString.count) != 6 {
        return NSColor.gray
    }

    var rgbValue: UInt64 = 0
    Scanner(string: cString).scanHexInt64(&rgbValue)

    return NSColor(
        red: CGFloat((rgbValue & 0xFF0000) >> 16) / 255.0,
        green: CGFloat((rgbValue & 0x00FF00) >> 8) / 255.0,
        blue: CGFloat(rgbValue & 0x0000FF) / 255.0,
        alpha: CGFloat(1.0)
    )
}

/*
 * -----------------------
 * MARK: - Fantastical
 * ------------------------
 */

let fantasticalBundleIdentifier = "com.flexibits.fantastical2.mac"

func checkIsFantasticalInstalled() -> Bool {
    NSWorkspace.shared.urlForApplication(withBundleIdentifier: fantasticalBundleIdentifier) != nil
}

func openApplication(bundleIdentifier: String) {
    guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleIdentifier) else { return }
    NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
}

func openInFantastical(startDate: Date, title: String) {
    let dateFormatter = DateFormatter()
    dateFormatter.dateFormat = "yyyy-MM-dd"

    let queryItems = [
        URLQueryItem(name: "date", value: dateFormatter.string(from: startDate)),
        URLQueryItem(name: "title", value: title)
    ]
    var fantasticalUrlComp = URLComponents()
    fantasticalUrlComp.scheme = "x-fantastical3"
    fantasticalUrlComp.host = "show"
    fantasticalUrlComp.queryItems = queryItems

    let fantasticalUrl = fantasticalUrlComp.url!
    fantasticalUrl.openInDefaultBrowser()
}

/*
 * -----------------------
 * MARK: - Clipboard
 * ------------------------
 */

func openLinkFromClipboard() {
    let pasteboard = NSPasteboard.general
    let clipboardContent = pasteboard.string(forType: .string) ?? ""

    if !clipboardContent.isEmpty {
        let meetingLink = detectMeetingLink(
            clipboardContent, customRegexes: Defaults[.customRegexes])

        if let meetingLink = meetingLink {
            MeetingOpener.open(meetingLink: meetingLink)
        } else {
            let validUrl = NSURL(string: clipboardContent)
            if validUrl != nil {
                URL(string: clipboardContent)?.openInDefaultBrowser()
            } else {
                AppMessageCenter.shared.post(.clipboardInvalid)
            }
        }
    } else {
        AppMessageCenter.shared.post(.clipboardEmpty)
    }
}

/// Sample event for SwiftUI previews only.
func generateFakeEvent() -> MBEvent {
    let calendar = MBCalendar(
        title: "Fake calendar", id: "fake_cal", source: nil, email: nil, color: .black)

    let event = MBEvent(
        id: "test_event",
        lastModifiedDate: nil,
        title: "Test event",
        status: .confirmed,
        notes: nil,
        location: nil,
        url: URL(string: "https://zoom.us/j/5551112222")!,
        organizer: nil,
        startDate: Calendar.current.date(byAdding: .minute, value: 3, to: Date())!,
        endDate: Calendar.current.date(byAdding: .minute, value: 33, to: Date())!,
        isAllDay: false,
        recurrent: false,
        calendar: calendar
    )
    return event
}
