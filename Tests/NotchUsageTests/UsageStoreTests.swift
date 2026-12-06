import Foundation
import NotchUsageCore

@MainActor
enum UsageStoreTests {
    static func run() async {
        await TestCase.run("fresh snapshot does not fetch twice") {
            try await freshSnapshotDoesNotFetchTwice()
        }
        await TestCase.run("failure retains last successful snapshot") {
            try await failureRetainsLastSuccessfulSnapshot()
        }
        await TestCase.run("missing CLI is explained before any successful fetch") {
            try await missingCLIIsExplainedBeforeAnySuccessfulFetch()
        }
        await TestCase.run("concurrent refreshes share one fetch") {
            try await concurrentRefreshesShareOneFetch()
        }
        await TestCase.run("manual refresh ignores a fresh cached snapshot") {
            try await manualRefreshIgnoresFreshCachedSnapshot()
        }
        await TestCase.run("timed-out status check identifies the local Codex check") {
            try await timedOutStatusCheckIdentifiesLocalCodexCheck()
        }
    }

    private static func freshSnapshotDoesNotFetchTwice() async throws {
        let time = Date(timeIntervalSince1970: 1_000)
        let snapshot = UsageSnapshot(remainingPercent: 97, resetAt: nil, resetCredits: 3, fetchedAt: time)
        let fetcher = StubFetcher(outcomes: [.success(snapshot)])
        let store = UsageStore(fetcher: fetcher)

        _ = await store.refreshIfStale(now: time, maxAge: 300)
        _ = await store.refreshIfStale(now: Date(timeIntervalSince1970: 1_100), maxAge: 300)

        TestCase.expectEqual(await fetcher.callCount, 1)
    }

    private static func failureRetainsLastSuccessfulSnapshot() async throws {
        let time = Date(timeIntervalSince1970: 1_000)
        let snapshot = UsageSnapshot(remainingPercent: 97, resetAt: nil, resetCredits: 3, fetchedAt: time)
        let fetcher = StubFetcher(outcomes: [.success(snapshot), .failure])
        let store = UsageStore(fetcher: fetcher)

        _ = await store.refreshIfStale(now: time, maxAge: 0)
        let state = await store.refreshIfStale(now: Date(timeIntervalSince1970: 1_400), maxAge: 0)

        TestCase.expectEqual(state, .failed(cached: snapshot, message: "暂时无法更新"))
    }

    private static func missingCLIIsExplainedBeforeAnySuccessfulFetch() async throws {
        let time = Date(timeIntervalSince1970: 1_000)
        let fetcher = StubFetcher(outcomes: [.cliNotFound])
        let store = UsageStore(fetcher: fetcher)

        let state = await store.refreshIfStale(now: time, maxAge: 0)

        TestCase.expectEqual(state, .failed(cached: nil, message: "未找到 Codex CLI"))
    }

    private static func concurrentRefreshesShareOneFetch() async throws {
        let time = Date(timeIntervalSince1970: 1_000)
        let snapshot = UsageSnapshot(remainingPercent: 97, resetAt: nil, resetCredits: 3, fetchedAt: time)
        let fetcher = StubFetcher(outcomes: [.success(snapshot)], delayNanoseconds: 25_000_000)
        let store = UsageStore(fetcher: fetcher)

        async let first = store.refreshIfStale(now: time, maxAge: 0)
        async let second = store.refreshIfStale(now: time, maxAge: 0)
        _ = await (first, second)

        TestCase.expectEqual(await fetcher.callCount, 1)
    }

    private static func manualRefreshIgnoresFreshCachedSnapshot() async throws {
        let time = Date(timeIntervalSince1970: 1_000)
        let cached = UsageSnapshot(remainingPercent: 97, resetAt: nil, resetCredits: 3, fetchedAt: time)
        let refreshed = UsageSnapshot(remainingPercent: 91, resetAt: nil, resetCredits: 2, fetchedAt: time)
        let fetcher = StubFetcher(outcomes: [.success(cached), .success(refreshed)])
        let store = UsageStore(fetcher: fetcher)

        _ = await store.refreshIfStale(now: time, maxAge: 300)
        let state = await store.refresh(now: time)

        TestCase.expectEqual(state, .loaded(refreshed))
        TestCase.expectEqual(await fetcher.callCount, 2)
    }

    private static func timedOutStatusCheckIdentifiesLocalCodexCheck() async throws {
        let time = Date(timeIntervalSince1970: 1_000)
        let fetcher = StubFetcher(outcomes: [.timedOut])
        let store = UsageStore(fetcher: fetcher)

        let state = await store.refresh(now: time)

        TestCase.expectEqual(state, .failed(cached: nil, message: "本机 Codex 状态检查超时"))
    }
}

private actor StubFetcher: CodexUsageFetching {
    enum Outcome: Sendable {
        case success(UsageSnapshot)
        case failure
        case cliNotFound
        case timedOut
    }

    private var outcomes: [Outcome]
    private let delayNanoseconds: UInt64
    private(set) var callCount = 0

    init(outcomes: [Outcome], delayNanoseconds: UInt64 = 0) {
        self.outcomes = outcomes
        self.delayNanoseconds = delayNanoseconds
    }

    func fetch(now: Date) async throws -> UsageSnapshot {
        callCount += 1
        if delayNanoseconds > 0 {
            try await Task.sleep(nanoseconds: delayNanoseconds)
        }
        guard !outcomes.isEmpty else { throw StubError.unavailable }
        switch outcomes.removeFirst() {
        case let .success(snapshot): return snapshot
        case .failure: throw StubError.unavailable
        case .cliNotFound: throw UsageClientError.cliNotFound
        case .timedOut: throw UsageClientError.timedOut
        }
    }
}

private enum StubError: Error {
    case unavailable
}
