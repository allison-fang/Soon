//
//  GoogleAccountPolicyTests.swift
//  MeetingBarLogicTests
//

import XCTest

@testable import MeetingBarLogic

@MainActor
private final class FakeCredentialKeychain: GoogleCredentialKeychain {
    var logins: Data?
    var loginsDenied = false
    var failWrites = false
    var perAccount: [String: Data] = [:]
    var deniedPerAccount: Set<String> = []
    var legacy: Data?
    private(set) var oldItemReads = 0

    func readLogins() -> GoogleCredentialRead {
        if loginsDenied { return .unreadable }
        return logins.map(GoogleCredentialRead.found) ?? .missing
    }
    func writeLogins(_ data: Data) -> Bool {
        guard !failWrites else { return false }
        logins = data
        return true
    }
    func perAccountKeys() -> [String] { Array(perAccount.keys) }
    func readPerAccount(_ key: String) -> Data? {
        oldItemReads += 1
        return deniedPerAccount.contains(key) ? nil : perAccount[key]
    }
    func deletePerAccount(_ key: String) { perAccount[key] = nil }
    func readLegacy() -> Data? {
        if legacy != nil { oldItemReads += 1 }
        return legacy
    }
    func deleteLegacy() { legacy = nil }
}

@MainActor
final class GoogleCredentialStoreTests: XCTestCase {
    private let work = Data("work-login".utf8)
    private let home = Data("home-login".utf8)
    private let keychain = FakeCredentialKeychain()

    private func open(legacyKey: String? = "work@example.com") -> GoogleCredentialStore {
        GoogleCredentialStore(keychain: keychain) { _ in legacyKey }
    }

    private func logins(_ store: GoogleCredentialStore) -> [String: Data] {
        Dictionary(uniqueKeysWithValues: store.accountKeys().map { ($0, store.load(account: $0)!) })
    }

    func testNothingIsWrittenForNewUsers() {
        let store = open()

        XCTAssertTrue(store.accountKeys().isEmpty)
        XCTAssertNil(keychain.logins)
    }

    func testPerAccountItemsMoveIntoOneItemAndLaterLaunchesReadOnlyThatItem() {
        keychain.perAccount = ["work@example.com": work, "home@example.com": home]

        XCTAssertEqual(logins(open()), ["work@example.com": work, "home@example.com": home])
        XCTAssertTrue(keychain.perAccount.isEmpty)
        XCTAssertEqual(keychain.oldItemReads, 2)

        XCTAssertEqual(logins(open()), ["work@example.com": work, "home@example.com": home])
        XCTAssertEqual(keychain.oldItemReads, 2)
    }

    func testLegacyLoginMovesUnderItsAccount() {
        keychain.legacy = work

        XCTAssertEqual(logins(open()), ["work@example.com": work])
        XCTAssertNil(keychain.legacy)
    }

    func testUnreadableLegacyLoginIsLeftUntouched() {
        keychain.legacy = work

        XCTAssertTrue(open(legacyKey: nil).accountKeys().isEmpty)
        XCTAssertEqual(keychain.legacy, work)
        XCTAssertNil(keychain.logins)
    }

    func testFailedWriteKeepsOldItemsAndTheAccountsStillWork() {
        keychain.perAccount = ["work@example.com": work]
        keychain.legacy = home
        keychain.failWrites = true

        let store = open(legacyKey: "home@example.com")

        XCTAssertEqual(logins(store), ["work@example.com": work, "home@example.com": home])
        XCTAssertEqual(keychain.perAccount, ["work@example.com": work])
        XCTAssertEqual(keychain.legacy, home)

        keychain.failWrites = false
        XCTAssertEqual(logins(open(legacyKey: "home@example.com")), ["work@example.com": work, "home@example.com": home])
        XCTAssertTrue(keychain.perAccount.isEmpty)
        XCTAssertNil(keychain.legacy)
    }

    func testDeniedOldItemStaysAndMovesAtALaterLaunch() {
        keychain.perAccount = ["work@example.com": work, "home@example.com": home]
        keychain.deniedPerAccount = ["home@example.com"]

        XCTAssertEqual(logins(open()), ["work@example.com": work])
        XCTAssertEqual(keychain.perAccount, ["home@example.com": home])

        keychain.deniedPerAccount = []
        XCTAssertEqual(logins(open()), ["work@example.com": work, "home@example.com": home])
        XCTAssertTrue(keychain.perAccount.isEmpty)
    }

    func testOldItemsAlreadyMovedAreDeletedWithoutBeingRead() {
        open().save(work, account: "work@example.com")
        keychain.perAccount = ["work@example.com": Data("older".utf8)]
        keychain.legacy = work

        XCTAssertEqual(logins(open()), ["work@example.com": work])
        XCTAssertTrue(keychain.perAccount.isEmpty)
        XCTAssertNil(keychain.legacy)
        XCTAssertEqual(keychain.oldItemReads, 1)
    }

    func testNewerLoginIsNotOverwrittenByTheLegacyOne() {
        open().save(home, account: "work@example.com")
        keychain.legacy = work

        XCTAssertEqual(logins(open()), ["work@example.com": home])
        XCTAssertNil(keychain.legacy)
    }

    func testSignInAndRemovalRewriteTheOneItem() {
        let store = open()
        store.save(work, account: "work@example.com")
        store.save(home, account: "home@example.com")
        XCTAssertEqual(logins(open()), ["work@example.com": work, "home@example.com": home])

        store.delete(account: "work@example.com")
        XCTAssertEqual(logins(open()), ["home@example.com": home])

        store.delete(account: "home@example.com")
        XCTAssertTrue(open().accountKeys().isEmpty)
    }

    func testDeniedItemIsNeverOverwritten() {
        open().save(work, account: "work@example.com")
        let saved = keychain.logins
        keychain.loginsDenied = true

        let store = open()

        XCTAssertTrue(store.accountKeys().isEmpty)
        XCTAssertFalse(store.save(home, account: "home@example.com"))
        XCTAssertEqual(keychain.logins, saved)

        keychain.loginsDenied = false
        XCTAssertTrue(store.save(home, account: "home@example.com"))
        XCTAssertEqual(logins(open()), ["work@example.com": work, "home@example.com": home])
    }
}

final class GoogleAccountKeyTests: XCTestCase {
    func testKeyIgnoresCaseAndSurroundingSpace() {
        XCTAssertEqual(GoogleAccountKey.make(email: " Work@Example.com "), "work@example.com")
    }

    func testPlaceholdersAreUniqueAndHaveNoEmail() {
        let first = GoogleAccountKey.placeholder()
        let second = GoogleAccountKey.placeholder()

        XCTAssertNotEqual(first, second)
        XCTAssertTrue(GoogleAccountKey.isPlaceholder(first))
        XCTAssertNil(GoogleAccountKey.email(for: first))
        XCTAssertEqual(GoogleAccountKey.email(for: "work@example.com"), "work@example.com")
    }

    func testPrimaryCalendarIDGivesTheAccountEmail() {
        XCTAssertEqual(
            GoogleAccountKey.email(fromPrimaryCalendarID: "work@example.com"),
            "work@example.com"
        )
        XCTAssertNil(GoogleAccountKey.email(fromPrimaryCalendarID: "primary"))
        XCTAssertNil(GoogleAccountKey.email(fromPrimaryCalendarID: "@"))
    }
}

final class GoogleCalendarMergePolicyTests: XCTestCase {
    private struct Entry: Equatable {
        let account: String
        let id: String
        let role: String?
    }

    private func merge(_ accounts: [[Entry]]) -> [Entry] {
        GoogleCalendarMergePolicy.merge(accounts, id: \.id, accessRole: \.role)
    }

    func testCalendarsFromDifferentAccountsAreAllKept() {
        let work = [Entry(account: "work", id: "work@example.com", role: "owner")]
        let personal = [Entry(account: "personal", id: "me@example.com", role: "owner")]

        XCTAssertEqual(merge([work, personal]), work + personal)
    }

    func testSharedCalendarIsListedOnceUnderTheAccountThatOwnsIt() {
        let work = [Entry(account: "work", id: "family", role: "reader")]
        let personal = [Entry(account: "personal", id: "family", role: "owner")]

        XCTAssertEqual(merge([work, personal]), personal)
    }

    func testFreeBusyCopyNeverBeatsOneWithDetails() {
        let work = [Entry(account: "work", id: "team", role: "freeBusyReader")]
        let personal = [Entry(account: "personal", id: "team", role: "reader")]

        XCTAssertEqual(merge([work, personal]), personal)
    }

    func testEqualAccessKeepsTheFirstAccountsCopyInItsPlace() {
        let work = [
            Entry(account: "work", id: "holidays", role: "reader"),
            Entry(account: "work", id: "work@example.com", role: "owner")
        ]
        let personal = [Entry(account: "personal", id: "holidays", role: "reader")]

        XCTAssertEqual(merge([work, personal]), work)
    }
}

final class GoogleAccountResultsTests: XCTestCase {
    private struct Offline: Error {}

    func testOneFailingAccountKeepsItsLastKnownDataAndTheOthersFresh() throws {
        let combined = try GoogleAccountResults.combine([
            GoogleAccountResult(account: "work", result: .failure(AuthError.notSignedIn), fallback: ["old-work"]),
            GoogleAccountResult(account: "personal", result: .success(["new-personal"]), fallback: [])
        ])

        XCTAssertEqual(combined.values, ["old-work", "new-personal"])
        XCTAssertEqual(combined.failures.map(\.account), ["work"])
        XCTAssertEqual(combined.valuesByAccount.map(\.account), ["work", "personal"])
    }

    func testEveryAccountFailingIsAFailure() {
        XCTAssertThrowsError(try GoogleAccountResults.combine([
            GoogleAccountResult(account: "work", result: .failure(Offline()), fallback: ["old"]),
            GoogleAccountResult<String>(account: "personal", result: .failure(Offline()), fallback: [])
        ])) { error in
            XCTAssertTrue(error is Offline)
        }
    }

    func testWhenAllFailAConnectionProblemIsReportedOverOneAccountsSignIn() {
        XCTAssertThrowsError(try GoogleAccountResults.combine([
            GoogleAccountResult<String>(account: "work", result: .failure(AuthError.notSignedIn), fallback: []),
            GoogleAccountResult<String>(account: "personal", result: .failure(Offline()), fallback: [])
        ])) { error in
            XCTAssertTrue(error is Offline)
        }
    }

    func testEveryAccountNeedingSignInReportsSignIn() {
        XCTAssertThrowsError(try GoogleAccountResults.combine([
            GoogleAccountResult<String>(account: "work", result: .failure(AuthError.notSignedIn), fallback: []),
            GoogleAccountResult<String>(
                account: "personal",
                result: .failure(GoogleCalendarError.unauthorized(URL(string: "https://example.com")!)),
                fallback: []
            )
        ])) { error in
            XCTAssertTrue(GoogleAccountErrorPolicy.requiresReauthorization(error))
        }
    }

    func testNoAccountsIsAnEmptySuccess() throws {
        let combined = try GoogleAccountResults.combine([GoogleAccountResult<String>]())
        XCTAssertTrue(combined.values.isEmpty)
    }

    func testOnlySignInErrorsRequireReauthorization() {
        XCTAssertTrue(GoogleAccountErrorPolicy.requiresReauthorization(AuthError.notSignedIn))
        XCTAssertFalse(GoogleAccountErrorPolicy.requiresReauthorization(
            AuthError.temporarilyUnavailable(underlying: Offline())
        ))
        XCTAssertFalse(GoogleAccountErrorPolicy.requiresReauthorization(
            GoogleCalendarError.httpStatus(500, url: URL(string: "https://example.com")!)
        ))
    }
}
