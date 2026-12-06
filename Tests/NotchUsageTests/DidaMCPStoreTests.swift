import Foundation
import NotchUsageCore

@MainActor
enum DidaMCPStoreTests {
    static func run() async {
        await TestCase.run("Dida MCP store replaces a token then refreshes from a new connection") {
            try await replacesTokenAndRefreshes()
        }
        await TestCase.run("Dida MCP store clears only an unauthorized token") {
            try await clearsUnauthorizedToken()
        }
        await TestCase.run("Dida MCP store retains token for incompatible tools") {
            try await retainsTokenForIncompatibleTools()
        }
        await TestCase.run("Dida MCP store identifies an unreadable task response") {
            try await identifiesUnreadableTaskResponse()
        }
        await TestCase.run("Dida MCP store ignores a fetch finishing after token replacement") {
            try await ignoresStaleResponseAfterTokenReplacement()
        }
    }

    private static func replacesTokenAndRefreshes() async throws {
        let tokens = MemoryMCPTokenStore(token: nil)
        let fetcher = StubDidaFetcher(fetchOutcomes: [.success(snapshot())])
        let store = TickTickStore(fetcher: fetcher, tokenStore: tokens)

        let state = await store.replaceToken(" new-token ")

        TestCase.expectEqual(try tokens.loadToken(), "new-token")
        TestCase.expectEqual(state.snapshot?.tasks.map(\.id), ["task"])
        TestCase.expectEqual(await fetcher.fetchCallCount, 1)
        TestCase.expectEqual(await fetcher.invalidationCount, 1)
    }

    private static func clearsUnauthorizedToken() async throws {
        let tokens = MemoryMCPTokenStore(token: "valid-token")
        let fetcher = StubDidaFetcher(fetchOutcomes: [.success(snapshot())], completeOutcomes: [.unauthorized])
        let store = TickTickStore(fetcher: fetcher, tokenStore: tokens)
        _ = await store.refreshIfStale(now: now, maxAge: 0, calendar: calendar)

        let state = await store.complete(snapshot().tasks[0])

        TestCase.expectEqual(state, .reconnectRequired(cached: snapshot()))
        TestCase.expectNil(try tokens.loadToken())
    }

    private static func retainsTokenForIncompatibleTools() async throws {
        let tokens = MemoryMCPTokenStore(token: "valid-token")
        let fetcher = StubDidaFetcher(fetchOutcomes: [.incompatible])
        let store = TickTickStore(fetcher: fetcher, tokenStore: tokens)

        let state = await store.refreshIfStale(now: now, maxAge: 0, calendar: calendar)

        guard case .incompatible = state else { throw MCPStoreTestError.unavailable }
        TestCase.expectEqual(try tokens.loadToken(), "valid-token")
    }

    private static func identifiesUnreadableTaskResponse() async throws {
        let tokens = MemoryMCPTokenStore(token: "valid-token")
        let fetcher = StubDidaFetcher(fetchOutcomes: [.failure(.invalidResponse)])
        let store = TickTickStore(fetcher: fetcher, tokenStore: tokens)

        let state = await store.refreshIfStale(now: now, maxAge: 0, calendar: calendar)

        TestCase.expectEqual(
            state,
            .incompatible(cached: nil, message: "滴答清单 Open API 返回的任务数据无法解析")
        )
    }

    private static func ignoresStaleResponseAfterTokenReplacement() async throws {
        let tokens = MemoryMCPTokenStore(token: "old-token")
        let fetcher = SuspendedDidaFetcher()
        let store = TickTickStore(fetcher: fetcher, tokenStore: tokens)
        let refresh = Task { await store.refreshIfStale(now: now, maxAge: 0, calendar: calendar) }
        await fetcher.waitForFetch(count: 1)

        let replacement = Task { await store.replaceToken("new-token") }
        await fetcher.waitForFetch(count: 2)
        await fetcher.resumeNext(with: snapshot())

        let result = await refresh.value
        TestCase.expectEqual(result.snapshot, nil)
        await fetcher.resumeNext(with: snapshot())
        TestCase.expectEqual((await replacement.value).snapshot?.tasks.map(\.id), ["task"])
        TestCase.expectEqual(try tokens.loadToken(), "new-token")
    }

    private static func snapshot() -> TickTickTaskSnapshot {
        TickTickTaskSnapshot(
            tasks: [TickTickTask(id: "task", projectID: "inbox", title: "任务", dueDate: now)],
            projects: [TickTickProject(id: "inbox", name: "收集箱", permission: "write")],
            defaultProjectID: "inbox",
            fetchedAt: now
        )
    }

    private static let now = Date(timeIntervalSince1970: 1_790_000_000)
    private static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }()
}

private final class MemoryMCPTokenStore: DidaMCPTokenStoring, @unchecked Sendable {
    private var token: String?

    init(token: String?) {
        self.token = token
    }

    func loadToken() throws -> String? { token }
    func saveToken(_ token: String) throws { self.token = token.trimmingCharacters(in: .whitespacesAndNewlines) }
    func clearToken() throws { token = nil }
    func clearLegacyOAuthCredentials() throws {}
}

private actor StubDidaFetcher: DidaMCPTaskFetching {
    enum FetchOutcome: Sendable { case success(TickTickTaskSnapshot), incompatible, failure(MCPClientError) }
    enum WriteOutcome: Sendable { case success, unauthorized }

    private var fetchOutcomes: [FetchOutcome]
    private var completeOutcomes: [WriteOutcome]
    private(set) var fetchCallCount = 0
    private(set) var invalidationCount = 0

    init(fetchOutcomes: [FetchOutcome], completeOutcomes: [WriteOutcome] = [.success]) {
        self.fetchOutcomes = fetchOutcomes
        self.completeOutcomes = completeOutcomes
    }

    func fetchSnapshot(now: Date, calendar: Calendar) async throws -> TickTickTaskSnapshot {
        fetchCallCount += 1
        guard !fetchOutcomes.isEmpty else { throw MCPStoreTestError.unavailable }
        switch fetchOutcomes.removeFirst() {
        case let .success(snapshot): return snapshot
        case .incompatible: throw MCPClientError.incompatibleTools
        case let .failure(error): throw error
        }
    }

    func complete(task: TickTickTask) async throws {
        guard !completeOutcomes.isEmpty else { return }
        switch completeOutcomes.removeFirst() {
        case .success: return
        case .unauthorized: throw MCPClientError.unauthorized
        }
    }

    func create(title: String, projectID: String, today: Date, calendar: Calendar) async throws {}

    func invalidateConnection() async {
        invalidationCount += 1
    }
}

private actor SuspendedDidaFetcher: DidaMCPTaskFetching {
    private var continuations: [CheckedContinuation<TickTickTaskSnapshot, Error>] = []
    private var fetchCount = 0

    func fetchSnapshot(now: Date, calendar: Calendar) async throws -> TickTickTaskSnapshot {
        return try await withCheckedThrowingContinuation { continuation in
            fetchCount += 1
            continuations.append(continuation)
        }
    }

    func complete(task: TickTickTask) async throws {}
    func create(title: String, projectID: String, today: Date, calendar: Calendar) async throws {}

    func waitForFetch(count: Int) async {
        while fetchCount < count { await Task.yield() }
    }

    func resumeNext(with snapshot: TickTickTaskSnapshot) {
        guard !continuations.isEmpty else { return }
        continuations.removeFirst().resume(returning: snapshot)
    }
}

private enum MCPStoreTestError: Error {
    case unavailable
}
