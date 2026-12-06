import Foundation
import NotchUsageCore

@MainActor
enum TickTickStoreTests {
    static func run() async {
        await TestCase.run("TickTick store reuses fresh cached snapshot") { try await reusesFreshCachedSnapshot() }
        await TestCase.run("TickTick store reports partial project refresh") { try await reportsPartialProjectRefresh() }
        await TestCase.run("TickTick store removes completed task and rolls back failure") { try await removesCompletedTaskAndRollsBackFailure() }
        await TestCase.run("TickTick store adds through selected default project") { try await addsThroughSelectedDefaultProject() }
        await TestCase.run("TickTick store requires default project before adding") { try await requiresDefaultProjectBeforeAdding() }
        await TestCase.run("TickTick store uses user selected default project") { try await usesUserSelectedDefaultProject() }
        await TestCase.run("TickTick quick add routes to the chosen writable list without changing the default") {
            try await routesQuickAddToChosenProject()
        }
        await TestCase.run("TickTick store clears token on unauthorized write") { try await clearsTokenOnUnauthorizedWrite() }
        await TestCase.run("TickTick store requires reconnection when post-create refresh is unauthorized") { try await requiresReconnectionWhenPostCreateRefreshIsUnauthorized() }
        await TestCase.run("TickTick store shares concurrent refresh") { try await sharesConcurrentRefresh() }
        await TestCase.run("TickTick store ignores a refresh that finishes after disconnect") { try await ignoresRefreshThatFinishesAfterDisconnect() }
    }

    private static func reusesFreshCachedSnapshot() async throws {
        let fetchedAt = Date(timeIntervalSince1970: 1_000)
        let fetcher = StoreMCPFetcher(fetchOutcomes: [.success(snapshot(fetchedAt: fetchedAt))])
        let store = TickTickStore(fetcher: fetcher, tokenStore: tokens())
        _ = await store.refreshIfStale(now: fetchedAt, maxAge: 300, calendar: calendar)
        _ = await store.refreshIfStale(now: Date(timeIntervalSince1970: 1_100), maxAge: 300, calendar: calendar)
        TestCase.expectEqual(await fetcher.fetchCallCount, 1)
    }

    private static func reportsPartialProjectRefresh() async throws {
        let value = snapshot(fetchedAt: now, partial: true)
        let store = TickTickStore(fetcher: StoreMCPFetcher(fetchOutcomes: [.success(value)]), tokenStore: tokens())
        TestCase.expectEqual(await store.refreshIfStale(now: now, maxAge: 0, calendar: calendar), .loaded(value, warning: "部分清单暂时无法更新"))
    }

    private static func removesCompletedTaskAndRollsBackFailure() async throws {
        let cached = snapshot(fetchedAt: now)
        let successFetcher = StoreMCPFetcher(fetchOutcomes: [.success(cached)], completeOutcomes: [.success])
        let successStore = TickTickStore(fetcher: successFetcher, tokenStore: tokens())
        _ = await successStore.refreshIfStale(now: now, maxAge: 0, calendar: calendar)
        let completed = await successStore.complete(cached.tasks[0])
        TestCase.expectEqual(completed.snapshot?.tasks, [])
        TestCase.expectEqual(await successFetcher.completedTaskIDs, ["task"])

        let failureFetcher = StoreMCPFetcher(fetchOutcomes: [.success(cached)], completeOutcomes: [.failure])
        let failureStore = TickTickStore(fetcher: failureFetcher, tokenStore: tokens())
        _ = await failureStore.refreshIfStale(now: now, maxAge: 0, calendar: calendar)
        TestCase.expectEqual(await failureStore.complete(cached.tasks[0]), .failed(cached: cached, message: "任务未同步"))
        TestCase.expectEqual((await failureStore.snapshot())?.tasks, cached.tasks)
    }

    private static func addsThroughSelectedDefaultProject() async throws {
        let initial = snapshot(fetchedAt: now)
        let afterCreate = TickTickTaskSnapshot(tasks: initial.tasks + [TickTickTask(id: "new", projectID: "inbox", title: "写周报", startDate: now)], projects: initial.projects, defaultProjectID: "inbox", fetchedAt: now.addingTimeInterval(1))
        let fetcher = StoreMCPFetcher(fetchOutcomes: [.success(initial), .success(afterCreate)], createOutcomes: [.success])
        let store = TickTickStore(fetcher: fetcher, tokenStore: tokens())
        _ = await store.refreshIfStale(now: now, maxAge: 0, calendar: calendar)
        let state = await store.add(title: " 写周报 ", now: now, calendar: calendar)
        TestCase.expectEqual(await fetcher.createdRequests, [.init(title: "写周报", projectID: "inbox")])
        TestCase.expectEqual(state.snapshot?.tasks.map(\.id), ["task", "new"])
    }

    private static func requiresDefaultProjectBeforeAdding() async throws {
        let initial = TickTickTaskSnapshot(tasks: [], projects: [], defaultProjectID: nil, fetchedAt: now)
        let store = TickTickStore(fetcher: StoreMCPFetcher(fetchOutcomes: [.success(initial)]), tokenStore: tokens())
        _ = await store.refreshIfStale(now: now, maxAge: 0, calendar: calendar)
        TestCase.expectEqual(await store.add(title: "写周报", now: now, calendar: calendar), .failed(cached: initial, message: "请先选择默认清单"))
    }

    private static func usesUserSelectedDefaultProject() async throws {
        let projects = [
            TickTickProject(id: "inbox", name: "收集箱", permission: "write"),
            TickTickProject(id: "work", name: "工作", permission: "write"),
        ]
        let initial = TickTickTaskSnapshot(tasks: [], projects: projects, defaultProjectID: "inbox", fetchedAt: now)
        let afterCreate = TickTickTaskSnapshot(tasks: [TickTickTask(id: "new", projectID: "work", title: "写周报", startDate: now)], projects: projects, defaultProjectID: "work", fetchedAt: now.addingTimeInterval(1))
        let fetcher = StoreMCPFetcher(fetchOutcomes: [.success(initial), .success(afterCreate)], createOutcomes: [.success])
        let store = TickTickStore(fetcher: fetcher, tokenStore: tokens())
        _ = await store.refreshIfStale(now: now, maxAge: 0, calendar: calendar)
        _ = await store.setDefaultProject("work")
        _ = await store.add(title: "写周报", now: now, calendar: calendar)
        TestCase.expectEqual(await fetcher.createdRequests, [.init(title: "写周报", projectID: "work")])
    }

    private static func routesQuickAddToChosenProject() async throws {
        let projects = [
            TickTickProject(id: "default", name: "收集箱", permission: "write"),
            TickTickProject(id: "work", name: "工作", permission: "write"),
            TickTickProject(id: "shared", name: "共享清单", permission: "read"),
        ]
        let initial = TickTickTaskSnapshot(tasks: [], projects: projects, defaultProjectID: "default", fetchedAt: now)
        let fetcher = StoreMCPFetcher(fetchOutcomes: [.success(initial), .failure, .failure])
        let suite = "TickTickQuickAddTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = UserDefaultsTickTickDefaultProjectStore(defaults: defaults)
        let store = TickTickStore(fetcher: fetcher, tokenStore: tokens(), preferences: preferences)
        _ = await store.refreshIfStale(now: now, maxAge: 0, calendar: calendar)

        let chosen = await store.add(title: "写周报", projectID: "work", now: now, calendar: calendar)
        TestCase.expectEqual(chosen.snapshot?.tasks.first?.projectID, "work")
        TestCase.expectEqual(chosen.snapshot?.defaultProjectID, "default")
        TestCase.expectEqual(try preferences.loadDefaultProjectID(), "default")

        _ = await store.add(title: "只读目标", projectID: "shared", now: now, calendar: calendar)
        _ = await store.add(title: "下一项任务", now: now, calendar: calendar)
        TestCase.expectEqual(await fetcher.createdRequests, [
            .init(title: "写周报", projectID: "work"),
            .init(title: "下一项任务", projectID: "default"),
        ])
    }

    private static func clearsTokenOnUnauthorizedWrite() async throws {
        let cached = snapshot(fetchedAt: now)
        let tokenStore = tokens()
        let fetcher = StoreMCPFetcher(fetchOutcomes: [.success(cached)], completeOutcomes: [.unauthorized])
        let store = TickTickStore(fetcher: fetcher, tokenStore: tokenStore)
        _ = await store.refreshIfStale(now: now, maxAge: 0, calendar: calendar)
        TestCase.expectEqual(await store.complete(cached.tasks[0]), .reconnectRequired(cached: cached))
        TestCase.expectNil(try tokenStore.loadToken())
    }

    private static func requiresReconnectionWhenPostCreateRefreshIsUnauthorized() async throws {
        let initial = snapshot(fetchedAt: now)
        let tokenStore = tokens()
        let fetcher = StoreMCPFetcher(fetchOutcomes: [.success(initial), .unauthorized], createOutcomes: [.success])
        let store = TickTickStore(fetcher: fetcher, tokenStore: tokenStore)
        _ = await store.refreshIfStale(now: now, maxAge: 0, calendar: calendar)
        let state = await store.add(title: "写周报", now: now, calendar: calendar)
        guard case let .reconnectRequired(cached) = state else { throw StoreTestError.unavailable }
        TestCase.expectEqual(cached?.tasks.count, 2)
        TestCase.expectNil(try tokenStore.loadToken())
    }

    private static func sharesConcurrentRefresh() async throws {
        let fetcher = StoreMCPFetcher(fetchOutcomes: [.success(snapshot(fetchedAt: now))], delayNanoseconds: 25_000_000)
        let store = TickTickStore(fetcher: fetcher, tokenStore: tokens())
        async let first = store.refreshIfStale(now: now, maxAge: 0, calendar: calendar)
        async let second = store.refreshIfStale(now: now, maxAge: 0, calendar: calendar)
        _ = await (first, second)
        TestCase.expectEqual(await fetcher.fetchCallCount, 1)
    }

    private static func ignoresRefreshThatFinishesAfterDisconnect() async throws {
        let fetcher = SuspendedStoreMCPFetcher()
        let store = TickTickStore(fetcher: fetcher, tokenStore: tokens())
        let refresh = Task { await store.refreshIfStale(now: now, maxAge: 0, calendar: calendar) }
        await fetcher.waitForFetch()
        TestCase.expectEqual(await store.disconnect(), .disconnected)
        await fetcher.resume(with: snapshot(fetchedAt: now))
        TestCase.expectEqual(await refresh.value, .disconnected)
        TestCase.expectNil(await store.snapshot())
    }

    private static func snapshot(fetchedAt: Date, partial: Bool = false) -> TickTickTaskSnapshot {
        TickTickTaskSnapshot(tasks: [TickTickTask(id: "task", projectID: "inbox", title: "任务", dueDate: now)], projects: [TickTickProject(id: "inbox", name: "收集箱", permission: "write")], defaultProjectID: "inbox", fetchedAt: fetchedAt, hasPartialFailure: partial)
    }

    private static func tokens() -> StoreTokenStore { StoreTokenStore(token: "test-token") }
    private static let now = Date(timeIntervalSince1970: 1_790_000_000)
    private static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(secondsFromGMT: 0)!
        return value
    }()
}

private final class StoreTokenStore: DidaMCPTokenStoring, @unchecked Sendable {
    private var token: String?
    init(token: String?) { self.token = token }
    func loadToken() throws -> String? { token }
    func saveToken(_ token: String) throws { self.token = token }
    func clearToken() throws { token = nil }
    func clearLegacyOAuthCredentials() throws {}
}

private actor StoreMCPFetcher: DidaMCPTaskFetching {
    enum FetchOutcome: Sendable { case success(TickTickTaskSnapshot), failure, unauthorized }
    enum WriteOutcome: Sendable { case success, failure, unauthorized }
    struct CreateRequest: Equatable, Sendable { let title: String; let projectID: String }

    private var fetchOutcomes: [FetchOutcome]
    private var completeOutcomes: [WriteOutcome]
    private var createOutcomes: [WriteOutcome]
    private let delayNanoseconds: UInt64
    private(set) var fetchCallCount = 0
    private(set) var completedTaskIDs: [String] = []
    private(set) var createdRequests: [CreateRequest] = []

    init(fetchOutcomes: [FetchOutcome], completeOutcomes: [WriteOutcome] = [.success], createOutcomes: [WriteOutcome] = [.success], delayNanoseconds: UInt64 = 0) {
        self.fetchOutcomes = fetchOutcomes
        self.completeOutcomes = completeOutcomes
        self.createOutcomes = createOutcomes
        self.delayNanoseconds = delayNanoseconds
    }

    func fetchSnapshot(now: Date, calendar: Calendar) async throws -> TickTickTaskSnapshot {
        fetchCallCount += 1
        if delayNanoseconds > 0 { try await Task.sleep(nanoseconds: delayNanoseconds) }
        guard !fetchOutcomes.isEmpty else { throw StoreTestError.unavailable }
        switch fetchOutcomes.removeFirst() {
        case let .success(snapshot): return snapshot
        case .failure: throw StoreTestError.unavailable
        case .unauthorized: throw MCPClientError.unauthorized
        }
    }

    func complete(task: TickTickTask) async throws {
        completedTaskIDs.append(task.id)
        guard !completeOutcomes.isEmpty else { return }
        switch completeOutcomes.removeFirst() {
        case .success: return
        case .failure: throw StoreTestError.unavailable
        case .unauthorized: throw MCPClientError.unauthorized
        }
    }

    func create(title: String, projectID: String, today: Date, calendar: Calendar) async throws {
        createdRequests.append(CreateRequest(title: title, projectID: projectID))
        guard !createOutcomes.isEmpty else { return }
        switch createOutcomes.removeFirst() {
        case .success: return
        case .failure: throw StoreTestError.unavailable
        case .unauthorized: throw MCPClientError.unauthorized
        }
    }
}

private actor SuspendedStoreMCPFetcher: DidaMCPTaskFetching {
    private var continuation: CheckedContinuation<TickTickTaskSnapshot, Error>?
    private var started = false

    func fetchSnapshot(now: Date, calendar: Calendar) async throws -> TickTickTaskSnapshot {
        started = true
        return try await withCheckedThrowingContinuation { continuation in self.continuation = continuation }
    }
    func complete(task: TickTickTask) async throws {}
    func create(title: String, projectID: String, today: Date, calendar: Calendar) async throws {}
    func waitForFetch() async { while !started { await Task.yield() } }
    func resume(with snapshot: TickTickTaskSnapshot) { continuation?.resume(returning: snapshot); continuation = nil }
}

private enum StoreTestError: Error { case unavailable }
