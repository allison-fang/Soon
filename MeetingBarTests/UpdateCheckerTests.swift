//
//  UpdateCheckerTests.swift
//  MeetingBarTests
//

import XCTest

@testable import MeetingBar

@MainActor
final class UpdateCheckerTests: BaseTestCase {
    private final class Recorder: @unchecked Sendable {
        var fetchCount = 0
        var result: Result<LatestRelease, Error> = .success(UpdateCheckerTests.release("v1.3.0"))
    }

    private final class Counter: @unchecked Sendable {
        var value = 0
    }

    nonisolated private static func release(_ tag: String) -> LatestRelease {
        LatestRelease(
            tagName: tag,
            htmlURL: URL(string: "https://github.com/allison-fang/Soon/releases/tag/\(tag)")!,
            draft: false,
            prerelease: false
        )
    }

    /// Sleeps until the task is cancelled. `Task.sleep(nanoseconds: .max)`
    /// overflows its deadline on newer runtimes and returns at once.
    nonisolated private static func sleepUntilCancelled() async throws {
        try await Task.sleep(nanoseconds: 365 * 24 * 60 * 60 * NSEC_PER_SEC)
    }

    private let now = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private var lastCheck: Date?
    private let recorder = Recorder()

    private func makeChecker(
        currentVersion: String = "1.2.0",
        automaticChecksAllowed: Bool = true,
        sleep: @escaping @Sendable (TimeInterval) async throws -> Void = { _ in try await UpdateCheckerTests.sleepUntilCancelled() }
    ) -> UpdateChecker {
        let recorder = recorder
        return UpdateChecker(dependencies: .init(
            currentVersion: currentVersion,
            automaticChecksAllowed: automaticChecksAllowed,
            lastCheck: { [unowned self] in lastCheck },
            setLastCheck: { [unowned self] in lastCheck = $0 },
            now: { [unowned self] in now },
            fetchLatestRelease: {
                recorder.fetchCount += 1
                return try recorder.result.get()
            },
            sleep: sleep
        ))
    }

    func testLaunchChecksEvenWhenCheckedRecently() async {
        lastCheck = now.addingTimeInterval(-60)
        let checker = makeChecker()
        checker.start()
        await checker.waitForCheck()
        checker.stop()

        XCTAssertEqual(recorder.fetchCount, 1)
        let expected = AvailableUpdate(version: "1.3.0", releaseURL: Self.release("v1.3.0").htmlURL)
        XCTAssertEqual(checker.availableUpdate, expected)
        XCTAssertEqual(checker.status, .available(expected))
        XCTAssertEqual(checker.lastResult, UpdateCheckResult(outcome: .available, finishedAt: now))
        XCTAssertEqual(lastCheck, now)
    }

    func testHourlyTickChecksEvenRightAfterAnotherCheck() async {
        let release = AsyncStream<Void>.makeStream()
        let secondTickStarted = AsyncStream<Void>.makeStream()
        let sleeps = Counter()
        let checker = makeChecker(sleep: { interval in
            XCTAssertEqual(interval, 60 * 60)
            sleeps.value += 1
            if sleeps.value == 1 {
                for await _ in release.stream { return }
            } else {
                secondTickStarted.continuation.yield()
                try await Self.sleepUntilCancelled()
            }
        })
        checker.start()
        await checker.waitForCheck()
        XCTAssertEqual(lastCheck, now)

        release.continuation.yield()
        for await _ in secondTickStarted.stream { break }
        await checker.waitForCheck()
        checker.stop()
        XCTAssertEqual(recorder.fetchCount, 2)
    }

    func testWakeChecksOnlyAfterAnHour() async {
        let checker = makeChecker()
        lastCheck = now.addingTimeInterval(-UpdateCheckPolicy.checkInterval + 60)
        checker.handleWake()
        await checker.waitForCheck()
        XCTAssertEqual(recorder.fetchCount, 0)

        lastCheck = now.addingTimeInterval(-UpdateCheckPolicy.checkInterval)
        checker.handleWake()
        await checker.waitForCheck()
        XCTAssertEqual(recorder.fetchCount, 1)
    }

    func testNetworkReturningRetriesAFailedCheck() async {
        recorder.result = .failure(URLError(.notConnectedToInternet))
        let checker = makeChecker()
        checker.checkNow()
        await checker.waitForCheck()

        recorder.result = .success(Self.release("v1.3.0"))
        checker.handleNetworkBecameReachable()
        await checker.waitForCheck()
        XCTAssertEqual(recorder.fetchCount, 2)
        XCTAssertNotNil(checker.availableUpdate)
    }

    func testDebugBuildsNeverCheckAutomatically() async {
        let checker = makeChecker(automaticChecksAllowed: false)
        checker.start()
        checker.checkIfDue()
        await checker.waitForCheck()
        checker.stop()
        XCTAssertEqual(recorder.fetchCount, 0)
        XCTAssertEqual(checker.status, .idle)
        XCTAssertNil(checker.lastResult)
    }

    func testUpToDateClearsAnEarlierUpdate() async {
        let checker = makeChecker()
        checker.checkNow()
        await checker.waitForCheck()
        XCTAssertNotNil(checker.availableUpdate)

        recorder.result = .success(Self.release("v1.2.0"))
        checker.checkNow()
        await checker.waitForCheck()
        XCTAssertNil(checker.availableUpdate)
        XCTAssertEqual(checker.status, .upToDate)
        XCTAssertEqual(checker.lastResult, UpdateCheckResult(outcome: .upToDate, finishedAt: now))
    }

    func testFailureKeepsLastCheckSoTheNextTriggerRetries() async {
        recorder.result = .failure(URLError(.notConnectedToInternet))
        let checker = makeChecker()
        checker.checkNow()
        await checker.waitForCheck()

        XCTAssertEqual(checker.status, .failed)
        XCTAssertEqual(checker.lastResult, UpdateCheckResult(outcome: .failed, finishedAt: now))
        XCTAssertNil(lastCheck)
        XCTAssertNil(checker.availableUpdate)
    }

    func testConcurrentTriggersShareOneRequest() async {
        let checker = makeChecker()
        checker.checkNow()
        checker.checkNow()
        checker.handleWake()
        await checker.waitForCheck()
        XCTAssertEqual(recorder.fetchCount, 1)
    }
}
