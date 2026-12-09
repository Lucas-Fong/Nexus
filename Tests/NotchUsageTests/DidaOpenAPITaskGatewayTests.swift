import Foundation
import NotchUsageCore

@MainActor
enum DidaOpenAPITaskGatewayTests {
    static func run() async {
        await TestCase.run("Dida Open API reads inbox and project tasks before selecting overdue and today") {
            try await readsInboxAndProjectTasks()
        }
        await TestCase.run("TickTick workbench reuses an Open API snapshot when switching date ranges") {
            try await reusesSnapshotForDateRanges()
        }
        await TestCase.run("Dida Open API completes and creates tasks with documented REST routes") {
            try await completesAndCreatesTasks()
        }
        await TestCase.run("TickTick store displays the task returned by Open API without reloading projects") {
            try await insertsCreatedTaskWithoutReloadingProjects()
        }
        await TestCase.run("A TickTick refresh started before creation cannot remove the newly created task") {
            try await keepsCreatedTaskWhenOlderRefreshFinishes()
        }
    }

    private static func readsInboxAndProjectTasks() async throws {
        let transport = RecordingDidaOpenAPITransport(responses: [
            response([
                ["id": "work", "name": "工作", "closed": false, "permission": "write", "sortOrder": 1],
                ["id": "archived", "name": "已归档", "closed": true, "permission": "write", "sortOrder": 2],
            ]),
            response([
                "tasks": [
                    ["id": "inbox-future", "projectId": "inbox", "title": "收集箱明天", "dueDate": "2026-09-30T09:00:00.000+0800"],
                ],
            ]),
            response([
                "tasks": [
                    ["id": "overdue", "projectId": "work", "title": "逾期", "dueDate": "2026-09-28T18:00:00.000+0800"],
                    ["id": "today", "projectId": "work", "title": "今天", "dueDate": "2026-09-29T18:00:00.000+0800"],
                    ["id": "future", "projectId": "work", "title": "明天", "dueDate": "2026-09-30T09:00:00.000+0800"],
                ],
            ]),
        ])
        let gateway = DidaOpenAPITaskGateway(
            tokenStore: FixtureDidaOpenAPITokenStore(),
            transport: transport
        )

        let snapshot = try await gateway.fetchSnapshot(now: now, calendar: calendar)
        let requests = await transport.requests

        TestCase.expectEqual(snapshot.tasks.map(\.id), ["overdue", "today"])
        TestCase.expectEqual(snapshot.projects.map(\.id), ["work", "archived", "inbox"])
        TestCase.expectEqual(snapshot.defaultProjectID, "work")
        TestCase.expectEqual(snapshot.hasPartialFailure, false)
        TestCase.expectEqual(requests.map(requestPath), [
            "/open/v1/project",
            "/open/v1/project/work/data",
            "/open/v1/project/inbox/data",
        ])
        TestCase.expectEqual(requests.map(\.httpMethod), ["GET", "GET", "GET"])
        TestCase.expectEqual(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-open-api-token" }, true)
    }

    private static func completesAndCreatesTasks() async throws {
        let transport = RecordingDidaOpenAPITransport(responses: [
            MCPHTTPResponse(statusCode: 204, headers: [:], data: Data()),
            MCPHTTPResponse(statusCode: 201, headers: [:], data: Data()),
        ])
        let gateway = DidaOpenAPITaskGateway(
            tokenStore: FixtureDidaOpenAPITokenStore(),
            transport: transport
        )

        try await gateway.complete(task: TickTickTask(id: "task-1", projectID: "work", title: "完成我"))
        try await gateway.create(title: "新增任务", projectID: "work", today: now, calendar: calendar)
        let requests = await transport.requests
        let createdTask = try requestJSON(requests[1])

        TestCase.expectEqual(requests.map(requestPath), [
            "/open/v1/project/work/task/task-1/complete",
            "/open/v1/task",
        ])
        TestCase.expectEqual(requests.map(\.httpMethod), ["POST", "POST"])
        TestCase.expectEqual(requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer fixture-open-api-token")
        TestCase.expectEqual(createdTask["title"] as? String, "新增任务")
        TestCase.expectEqual(createdTask["projectId"] as? String, "work")
        TestCase.expectEqual(createdTask["isAllDay"] as? Bool, true)
        TestCase.expectEqual(createdTask["startDate"] as? String, "2026-09-29T00:00:00+0800")
    }

    private static func reusesSnapshotForDateRanges() async throws {
        let transport = RecordingDidaOpenAPITransport(responses: [
            response([["id": "inbox", "name": "收集箱", "permission": "write"]]),
            response(["tasks": [
                ["id": "outside-range", "projectId": "inbox", "title": "范围外", "dueDate": "2026-10-13T00:00:00+0800"],
                ["id": "fourteenth-day", "projectId": "inbox", "title": "第 14 天", "dueDate": "2026-10-12T00:00:00+0800"],
                ["id": "seventh-day", "projectId": "inbox", "title": "第 7 天", "dueDate": "2026-10-05T00:00:00+0800"],
                ["id": "day-after", "projectId": "inbox", "title": "后天", "startDate": "2026-10-01T00:00:00+0800"],
                ["id": "tomorrow", "projectId": "inbox", "title": "明天", "dueDate": "2026-09-30T15:00:00+0800"],
                ["id": "today", "projectId": "inbox", "title": "今天", "dueDate": "2026-09-29T17:00:00+0800"],
                ["id": "overdue", "projectId": "inbox", "title": "逾期", "dueDate": "2026-09-28T09:00:00+0800"],
            ]]),
        ])
        let gateway = DidaOpenAPITaskGateway(
            tokenStore: FixtureDidaOpenAPITokenStore(),
            transport: transport,
            includeAllTasksInSnapshot: true
        )
        let snapshot = try await gateway.fetchSnapshot(now: now, calendar: calendar)
        let states: [TickTickLoadState] = [.loaded(snapshot, warning: nil), .loading(snapshot)]
        for state in states {
            let expectedRanges: [(TickTickTaskRange, [String])] = [
                (.today, ["today"]),
                (.nextThreeDays, ["today", "tomorrow", "day-after"]),
                (.nextSevenDays, ["today", "tomorrow", "day-after", "seventh-day"]),
                (.nextFourteenDays, ["today", "tomorrow", "day-after", "seventh-day", "fourteenth-day"]),
            ]
            for (range, expectedTasks) in expectedRanges {
                let upcoming = TickTickNotchPresentation.visibleTasks(
                    for: state, range: range, includesOverdue: false, now: now, calendar: calendar
                )
                let withOverdue = TickTickNotchPresentation.visibleTasks(
                    for: state, range: range, includesOverdue: true, now: now, calendar: calendar
                )
                TestCase.expectEqual(upcoming.map(\.id), expectedTasks)
                TestCase.expectEqual(withOverdue.map(\.id), ["overdue"] + expectedTasks)
            }
        }
        TestCase.expectEqual(await transport.requests.count, 2)
    }

    private static func insertsCreatedTaskWithoutReloadingProjects() async throws {
        let existingTask: [String: Any] = [
            "id": "existing", "projectId": "inbox", "title": "原有任务",
            "startDate": "2026-09-29T00:00:00+0800", "isAllDay": true,
        ]
        let createdTask: [String: Any] = [
            "id": "created", "projectId": "inbox", "title": "新任务",
            "startDate": "2026-09-29T00:00:00+0800", "isAllDay": true,
        ]
        let transport = RecordingDidaOpenAPITransport(responses: [
            response([["id": "inbox", "name": "收集箱", "permission": "write"]]),
            response(["tasks": [existingTask]]),
            response(createdTask),
        ])
        let tokens = FixtureDidaOpenAPITokenStore()
        let gateway = DidaOpenAPITaskGateway(tokenStore: tokens, transport: transport)
        let suite = "TickTickCreateTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TickTickStore(
            fetcher: gateway,
            tokenStore: tokens,
            preferences: UserDefaultsTickTickDefaultProjectStore(defaults: defaults)
        )
        _ = await store.refreshIfStale(now: now, calendar: calendar)

        let state = await store.add(title: "新任务", now: now, calendar: calendar)

        TestCase.expectEqual(state.snapshot?.tasks.map(\.id), ["existing", "created"])
        TestCase.expectEqual((await store.snapshot())?.tasks.map(\.id), ["existing", "created"])
        TestCase.expectEqual(state.canWriteTasks, true)
        TestCase.expectEqual((await transport.requests).map(\.httpMethod), ["GET", "GET", "POST"])
    }

    private static func keepsCreatedTaskWhenOlderRefreshFinishes() async throws {
        let projects = response([["id": "inbox", "name": "收集箱", "permission": "write"]])
        let emptyTasks = response(["tasks": []])
        let createdTask = response([
            "id": "created", "projectId": "inbox", "title": "新任务",
        ])
        let transport = RecordingDidaOpenAPITransport(
            responses: [projects, emptyTasks, projects, emptyTasks, createdTask],
            suspendRequestNumber: 4
        )
        let tokens = FixtureDidaOpenAPITokenStore()
        let gateway = DidaOpenAPITaskGateway(tokenStore: tokens, transport: transport)
        let suite = "TickTickCreateRefreshTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let store = TickTickStore(
            fetcher: gateway,
            tokenStore: tokens,
            preferences: UserDefaultsTickTickDefaultProjectStore(defaults: defaults)
        )
        _ = await store.refreshIfStale(now: now, calendar: calendar)
        let refresh = Task { await store.refreshIfStale(now: now.addingTimeInterval(1), maxAge: 0, calendar: calendar) }
        await transport.waitForSuspendedRequest()

        let added = await store.add(title: "新任务", now: now, calendar: calendar)
        await transport.resumeRequest()

        let visibleTasks = TickTickNotchPresentation.visibleTasks(
            for: added, range: .today, includesOverdue: true, now: now, calendar: calendar
        )
        TestCase.expectEqual(visibleTasks.map(\.id), ["created"])
        TestCase.expectEqual((await refresh.value).snapshot?.tasks.map(\.id), ["created"])
        TestCase.expectEqual((await store.snapshot())?.tasks.map(\.id), ["created"])
    }

    private static func response(_ object: Any) -> MCPHTTPResponse {
        MCPHTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "application/json"],
            data: try! JSONSerialization.data(withJSONObject: object)
        )
    }

    private static func requestPath(_ request: URLRequest) -> String? {
        request.url?.path
    }

    private static func requestJSON(_ request: URLRequest) throws -> [String: Any] {
        guard let body = request.httpBody,
              let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw DidaOpenAPITestError.invalidRequestBody
        }
        return object
    }

    private static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }()
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 29, hour: 12))!
}

private final class FixtureDidaOpenAPITokenStore: DidaMCPTokenStoring, @unchecked Sendable {
    func loadToken() throws -> String? { "fixture-open-api-token" }
    func saveToken(_ token: String) throws {}
    func clearToken() throws {}
    func clearLegacyOAuthCredentials() throws {}
}

private actor RecordingDidaOpenAPITransport: MCPHTTPTransport {
    private var responses: [MCPHTTPResponse]
    private let suspendRequestNumber: Int?
    private var suspendedRequest: CheckedContinuation<Void, Never>?
    private(set) var requests: [URLRequest] = []

    init(responses: [MCPHTTPResponse], suspendRequestNumber: Int? = nil) {
        self.responses = responses
        self.suspendRequestNumber = suspendRequestNumber
    }

    func execute(_ request: URLRequest) async throws -> MCPHTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else { throw DidaOpenAPITestError.responseMissing }
        let response = responses.removeFirst()
        if requests.count == suspendRequestNumber {
            await withCheckedContinuation { suspendedRequest = $0 }
        }
        return response
    }

    func waitForSuspendedRequest() async {
        while suspendedRequest == nil { await Task.yield() }
    }

    func resumeRequest() {
        suspendedRequest?.resume()
        suspendedRequest = nil
    }
}

private enum DidaOpenAPITestError: Error {
    case invalidRequestBody
    case responseMissing
}
