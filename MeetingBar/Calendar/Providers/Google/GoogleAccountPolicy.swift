//
//  GoogleAccountPolicy.swift
//  MeetingBar
//

import Foundation

/// The label each connected Google account's login is saved under.
enum GoogleAccountKey {
    private static let placeholderPrefix = "unknown-account:"

    static func make(email: String) -> String {
        email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }

    /// For a login whose email is not known yet. Unique, so two such logins
    /// can never overwrite each other.
    static func placeholder() -> String {
        placeholderPrefix + UUID().uuidString
    }

    static func isPlaceholder(_ key: String) -> Bool {
        key.hasPrefix(placeholderPrefix)
    }

    static func email(for key: String) -> String? {
        isPlaceholder(key) ? nil : key
    }

    /// A Google account's primary calendar ID is the account's email.
    static func email(fromPrimaryCalendarID calendarID: String) -> String? {
        let trimmed = calendarID.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.contains("@"), !trimmed.hasPrefix("@"), !trimmed.hasSuffix("@") else {
            return nil
        }
        return trimmed
    }
}

enum GoogleCredentialRead: Equatable {
    case found(Data)
    case missing
    /// The item exists but the user denied access, or it could not be decoded.
    case unreadable
}

/// The Keychain items Google logins live in.
@MainActor
protocol GoogleCredentialKeychain {
    /// The one item holding every account's login.
    func readLogins() -> GoogleCredentialRead
    @discardableResult func writeLogins(_ data: Data) -> Bool
    /// Earlier versions saved one item per account. Listing them never asks
    /// for the Keychain password; reading each one does.
    func perAccountKeys() -> [String]
    func readPerAccount(_ key: String) -> Data?
    func deletePerAccount(_ key: String)
    /// The single login saved by versions before multiple accounts.
    func readLegacy() -> Data?
    func deleteLegacy()
}

/// Every connected account's login, kept in a single Keychain item.
///
/// Soon is signed without a Team ID, so macOS ties each Keychain item to the
/// exact build that saved it and asks for the password once per item after
/// every update. One item means one prompt, whatever the number of accounts.
@MainActor
final class GoogleCredentialStore {
    private struct SavedLogins: Codable {
        var version = 1
        var accounts: [String: Data]
    }

    private let keychain: GoogleCredentialKeychain
    private var logins: [String: Data] = [:]
    /// The saved item could not be read. Writing would replace logins that
    /// were never loaded, so nothing is written until it can be.
    private var isLocked = false

    /// `legacyAccountKey` returns `nil` when the pre-multi-account login
    /// cannot be read. That login is left exactly where it is.
    init(keychain: GoogleCredentialKeychain, legacyAccountKey: (Data) -> String?) {
        self.keychain = keychain
        guard let saved = readSaved() else {
            isLocked = true
            return
        }
        logins = saved
        moveOldItems(legacyAccountKey: legacyAccountKey)
    }

    func accountKeys() -> [String] { logins.keys.sorted() }

    func load(account: String) -> Data? { logins[account] }

    @discardableResult
    func save(_ data: Data, account: String) -> Bool {
        commit { $0[account] = data }
    }

    func delete(account: String) {
        commit { $0[account] = nil }
    }

    private func commit(_ change: (inout [String: Data]) -> Void) -> Bool {
        if isLocked {
            guard let saved = readSaved() else { return false }
            logins = saved
            isLocked = false
        }
        change(&logins)
        return write(logins)
    }

    private func readSaved() -> [String: Data]? {
        switch keychain.readLogins() {
        case .missing: [:]
        case .unreadable: nil
        case .found(let data): (try? PropertyListDecoder().decode(SavedLogins.self, from: data))?.accounts
        }
    }

    private func write(_ accounts: [String: Data]) -> Bool {
        guard let data = try? PropertyListEncoder().encode(SavedLogins(accounts: accounts)) else { return false }
        return keychain.writeLogins(data)
    }

    /// Moves logins saved by earlier versions into the single item. An old
    /// item is deleted only once the single item reads back with its login,
    /// so a failure at any step keeps the user signed in and is retried at the
    /// next launch. Old items already moved are deleted without being read.
    private func moveOldItems(legacyAccountKey: (Data) -> String?) {
        var merged = logins
        var moved: [String] = []
        for key in keychain.perAccountKeys() {
            if merged[key] == nil {
                guard let data = keychain.readPerAccount(key) else { continue }
                merged[key] = data
            }
            moved.append(key)
        }

        var legacyMoved = false
        if let legacy = keychain.readLegacy() {
            if merged.values.contains(legacy) {
                legacyMoved = true
            } else if let key = legacyAccountKey(legacy) {
                // A newer login for the same account wins.
                if merged[key] == nil { merged[key] = legacy }
                legacyMoved = true
            }
        }

        if merged != logins {
            logins = merged
            guard write(merged), readSaved() == merged else { return }
        }
        // A loop, not forEach(keychain.deletePerAccount): Xcode 16.2's compiler
        // wrongly treats that method reference as throwing.
        for key in moved { keychain.deletePerAccount(key) }
        if legacyMoved { keychain.deleteLegacy() }
    }
}

enum GoogleCalendarHomePolicy {
    /// The account to open Google Calendar's home page as: the first connected
    /// one with a calendar showing, else the first. The browser's own account
    /// numbers aren't visible to the app.
    static func account(connected: [String], showing: [String]) -> String? {
        let showing = Set(showing.map(GoogleAccountKey.make(email:)))
        return connected.first { showing.contains(GoogleAccountKey.make(email: $0)) } ?? connected.first
    }
}

enum GoogleCalendarMergePolicy {
    /// How much of a calendar an account can see. A free/busy copy has no
    /// titles or meeting links, so any fuller copy must win over it.
    static func rank(accessRole: String?) -> Int {
        switch accessRole {
        case "owner": 3
        case "writer": 2
        case "reader": 1
        default: 0
        }
    }

    /// One entry per calendar ID across accounts. When several accounts list
    /// the same calendar, the copy with the most access wins; on a tie, the
    /// earlier account does. The winner keeps the position of the first copy.
    static func merge<Entry>(
        _ accounts: [[Entry]],
        id: (Entry) -> String,
        accessRole: (Entry) -> String?
    ) -> [Entry] {
        var merged: [Entry] = []
        var positions: [String: (index: Int, rank: Int)] = [:]
        for entries in accounts {
            for entry in entries {
                let calendarID = id(entry)
                let rank = rank(accessRole: accessRole(entry))
                if let existing = positions[calendarID] {
                    if rank > existing.rank {
                        merged[existing.index] = entry
                        positions[calendarID] = (existing.index, rank)
                    }
                } else {
                    positions[calendarID] = (merged.count, rank)
                    merged.append(entry)
                }
            }
        }
        return merged
    }
}

enum GoogleAccountErrorPolicy {
    /// Only these mean the account itself must be signed in again.
    static func requiresReauthorization(_ error: Error) -> Bool {
        if let authError = error as? AuthError, case .notSignedIn = authError { return true }
        if let googleError = error as? GoogleCalendarError, case .unauthorized = googleError {
            return true
        }
        return false
    }
}

/// One account's part of a refresh.
struct GoogleAccountResult<Value> {
    let account: String
    let result: Result<[Value], Error>
    /// What to show for this account when its fetch fails: its last good data.
    let fallback: [Value]
}

enum GoogleAccountResults {
    struct Combined<Value> {
        /// What to show for each account, in the order the results came in.
        let valuesByAccount: [(account: String, values: [Value])]
        let failures: [(account: String, error: Error)]

        var values: [Value] { valuesByAccount.flatMap(\.values) }
    }

    /// Joins per-account results so one failing account cannot blank the
    /// others. Only when every account fails is the refresh a failure, which
    /// keeps the whole-provider stale and reconnect states working as before.
    static func combine<Value>(_ results: [GoogleAccountResult<Value>]) throws -> Combined<Value> {
        var valuesByAccount: [(account: String, values: [Value])] = []
        var failures: [(account: String, error: Error)] = []
        for item in results {
            switch item.result {
            case .success(let fetched):
                valuesByAccount.append((item.account, fetched))
            case .failure(let error):
                failures.append((item.account, error))
                valuesByAccount.append((item.account, item.fallback))
            }
        }

        if !results.isEmpty, failures.count == results.count {
            // A reachable-but-failing account is the more useful report: an
            // auth error here would push every account into "reconnect".
            let reported = failures.first { !GoogleAccountErrorPolicy.requiresReauthorization($0.error) }
                ?? failures[0]
            throw reported.error
        }
        return Combined(valuesByAccount: valuesByAccount, failures: failures)
    }
}
