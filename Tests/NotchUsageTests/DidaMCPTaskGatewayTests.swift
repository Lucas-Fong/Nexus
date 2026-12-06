import Foundation
import NotchUsageCore

@MainActor
enum DidaMCPTaskGatewayTests {
    static func run() async {
        await TestCase.run("Dida MCP gateway maps structured and text JSON task responses") {
            try await mapsTasksAndProjects()
        }
        await TestCase.run("Dida MCP gateway combines multiple task text blocks") {
            try await combinesMultipleTaskTextBlocks()
        }
        await TestCase.run("Dida MCP gateway rejects malformed task content") {
            try await rejectsMalformedTaskContent()
        }
        await TestCase.run("Dida MCP gateway completes and creates task with validated bindings") {
            try await completesAndCreates()
        }
        await TestCase.run("Dida MCP gateway revalidates its manifest after connection invalidation") {
            try await revalidatesAfterConnectionInvalidation()
        }
    }

    private static func mapsTasksAndProjects() async throws {
        let client = StubMCPToolClient(
            tools: DidaMCPManifestTests.validTools(),
            results: [
                .init(content: [], structuredContent: .object(["projects": .array([
                    .object(["id": .string("inbox"), "name": .string("收集箱")]),
                ])])),
                .init(content: [.object([
                    "type": .string("text"),
                    "text": .string(#"[{"id":"today","projectId":"inbox","title":"今天任务","dueDate":"2026-09-29T20:00:00+0800"},{"id":"old","projectId":"inbox","title":"逾期任务","dueDate":"2026-09-28T20:00:00+0800"},{"id":"future","projectId":"inbox","title":"明天任务","dueDate":"2026-09-30T09:00:00+0800"}]"#),
                ])]),
            ]
        )
        let gateway = DidaMCPTaskGateway(client: client)

        let snapshot = try await gateway.fetchSnapshot(now: now, calendar: calendar)
        let calls = await client.calls

        TestCase.expectEqual(snapshot.tasks.map(\.id), ["old", "today"])
        TestCase.expectEqual(snapshot.projects.first?.isWritable, true)
        TestCase.expectEqual(snapshot.defaultProjectID, "inbox")
        TestCase.expectEqual(calls.map(\.name), ["list_projects", "filter_tasks"])
        TestCase.expectEqual(calls[1].arguments["filter"]?.objectValue?["status"], .array([.number(0)]))
        TestCase.expectEqual(calls[1].arguments["filter"]?.objectValue?["endDate"]?.stringValue != nil, true)
    }

    private static func combinesMultipleTaskTextBlocks() async throws {
        let client = StubMCPToolClient(
            tools: DidaMCPManifestTests.validTools(),
            results: [
                .init(content: [], structuredContent: .array([
                    .object(["id": .string("inbox"), "name": .string("收集箱")]),
                ])),
                .init(content: [
                    .object([
                        "type": .string("text"),
                        "text": .string(#"{"tasks":[{"id":"today","projectId":"inbox","title":"今天任务","dueDate":"2026-09-29T20:00:00+0800"}]}"#),
                    ]),
                    .object([
                        "type": .string("text"),
                        "text": .string(#"{"tasks":[{"id":"old","projectId":"inbox","title":"逾期任务","dueDate":"2026-09-28T20:00:00+0800"}]}"#),
                    ]),
                ]),
            ]
        )
        let gateway = DidaMCPTaskGateway(client: client)

        let snapshot = try await gateway.fetchSnapshot(now: now, calendar: calendar)

        TestCase.expectEqual(snapshot.tasks.map(\.id), ["old", "today"])
    }

    private static func rejectsMalformedTaskContent() async throws {
        let client = StubMCPToolClient(
            tools: DidaMCPManifestTests.validTools(),
            results: [
                .init(content: [], structuredContent: .array([])),
                .init(content: [.object(["type": .string("text"), "text": .string("not json")])]),
            ]
        )
        let gateway = DidaMCPTaskGateway(client: client)

        do {
            _ = try await gateway.fetchSnapshot(now: now, calendar: calendar)
            throw GatewayTestError.expectedFailure
        } catch let error as MCPClientError {
            TestCase.expectEqual(error, .invalidResponse)
        }
    }

    private static func completesAndCreates() async throws {
        let client = StubMCPToolClient(
            tools: DidaMCPManifestTests.validTools(),
            results: [.init(content: []), .init(content: [])]
        )
        let gateway = DidaMCPTaskGateway(client: client)
        let task = TickTickTask(id: "task-1", projectID: "inbox", title: "任务")

        try await gateway.complete(task: task)
        try await gateway.create(title: "新增任务", projectID: "inbox", today: now, calendar: calendar)
        let calls = await client.calls

        TestCase.expectEqual(calls[0].name, "complete_task")
        TestCase.expectEqual(calls[0].arguments["project_id"], .string("inbox"))
        TestCase.expectEqual(calls[0].arguments["task_id"], .string("task-1"))
        TestCase.expectEqual(calls[1].name, "create_task")
        TestCase.expectEqual(calls[1].arguments["task"]?.objectValue?["title"], .string("新增任务"))
        TestCase.expectEqual(calls[1].arguments["task"]?.objectValue?["isAllDay"], .bool(true))
    }

    private static func revalidatesAfterConnectionInvalidation() async throws {
        let projectResult = MCPToolCallResponse(content: [], structuredContent: .array([]))
        let taskResult = MCPToolCallResponse(content: [], structuredContent: .array([]))
        let client = StubMCPToolClient(
            tools: DidaMCPManifestTests.validTools(),
            results: [projectResult, taskResult, projectResult, taskResult]
        )
        let gateway = DidaMCPTaskGateway(client: client)

        _ = try await gateway.fetchSnapshot(now: now, calendar: calendar)
        await gateway.invalidateConnection()
        _ = try await gateway.fetchSnapshot(now: now, calendar: calendar)

        TestCase.expectEqual(await client.connectCallCount, 2)
    }

    private static let calendar: Calendar = {
        var value = Calendar(identifier: .gregorian)
        value.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        return value
    }()
    private static let now = calendar.date(from: DateComponents(year: 2026, month: 9, day: 29, hour: 12))!
}

private actor StubMCPToolClient: DidaMCPToolCalling {
    struct Call: Equatable, Sendable {
        let name: String
        let arguments: [String: JSONValue]
    }

    private let tools: [MCPToolDefinition]
    private var results: [MCPToolCallResponse]
    private(set) var calls: [Call] = []
    private(set) var connectCallCount = 0

    init(tools: [MCPToolDefinition], results: [MCPToolCallResponse]) {
        self.tools = tools
        self.results = results
    }

    func connect() async throws -> MCPToolListResponse {
        connectCallCount += 1
        return MCPToolListResponse(tools: tools)
    }

    func callTool(name: String, arguments: [String: JSONValue]) async throws -> MCPToolCallResponse {
        calls.append(Call(name: name, arguments: arguments))
        guard !results.isEmpty else { throw GatewayTestError.resultMissing }
        return results.removeFirst()
    }
}

private enum GatewayTestError: Error {
    case expectedFailure
    case resultMissing
}
