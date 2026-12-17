//
//  GoogleAccountLink.swift
//  MeetingBar
//

import Foundation

/// Links that open under one Google account instead of the browser's default.
enum GoogleAccountLink {
    private static let meetHosts: Set<String> = ["meet.google.com", "stream.meet.google.com"]

    static func isGoogle(_ url: URL) -> Bool {
        guard let host = webHost(of: url) else { return false }
        return host == "google.com" || host.hasSuffix(".google.com")
    }

    static func isMeet(_ url: URL) -> Bool {
        webHost(of: url).map(meetHosts.contains) ?? false
    }

    /// `url` set to open as `account`, replacing any account it already names.
    static func url(_ url: URL, openingAs account: String?) -> URL {
        guard let account,
              var components = URLComponents(url: url, resolvingAgainstBaseURL: false)
        else { return url }
        var allowed = CharacterSet.urlQueryAllowed
        // A bare "+" in a query reads as a space, which would break plus-addresses.
        allowed.remove(charactersIn: "+&=#")
        var items = components.percentEncodedQueryItems ?? []
        items.removeAll { $0.name == "authuser" }
        items.append(URLQueryItem(
            name: "authuser",
            value: canonicalAccount(from: account).addingPercentEncoding(withAllowedCharacters: allowed)
        ))
        components.percentEncodedQueryItems = items
        return components.url ?? url
    }

    private static func webHost(of url: URL) -> String? {
        guard ["http", "https"].contains(url.scheme?.lowercased()) else { return nil }
        return url.host?.lowercased()
    }

    /// Personal Gmail plus-addresses are delivery aliases, not separate sign-in
    /// accounts. Preserve other domains: an address alone cannot establish
    /// whether a custom domain uses Google Workspace or supports these aliases.
    private static func canonicalAccount(from email: String) -> String {
        guard let atIndex = email.firstIndex(of: "@") else { return email }
        let domain = email[email.index(after: atIndex)...].lowercased()
        guard domain == "gmail.com" || domain == "googlemail.com" else { return email }

        let localPart = email[..<atIndex]
        guard let plusIndex = localPart.firstIndex(of: "+"),
              plusIndex > email.startIndex,
              email.index(after: plusIndex) < atIndex
        else { return email }
        // Keep dots, capitalization and the original domain spelling intact.
        return String(email[..<plusIndex]) + String(email[atIndex...])
    }
}
