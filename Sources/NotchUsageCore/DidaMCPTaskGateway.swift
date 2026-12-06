import Foundation

public actor DidaMCPTaskGateway: DidaMCPTaskFetching {
    private let client: any DidaMCPToolCalling
    private var bindings: DidaMCPTaskBindings?

    public init(client: any DidaMCPToolCalling) {
        self.client = client
    }

    public func fetchSnapshot(now: Date, calendar: Calendar) async throws -> TickTickTaskSnapshot {
        let bindings = try await validatedBindings()
        let projects = try parseProjects(try await callTool(bindings.listProjects, arguments: [:]))
        let tomorrow = try tomorrowStart(after: now, calendar: calendar)
        let tasks = try parseTasks(try await callTool(
            bindings.filterTasks,
            arguments: [
                "filter": .object([
                    "status": .array([.number(0)]),
                    "endDate": .string(apiDate(tomorrow, calendar: calendar)),
                ]),
            ]
        ))
        let readableProjects = projects.filter(\.isReadable)
        return TickTickTaskSnapshot(
            tasks: TickTickTaskSelection.select(tasks, now: now, calendar: calendar),
            projects: projects,
            defaultProjectID: readableProjects.first(where: \.isWritable)?.id,
            fetchedAt: now
        )
    }

    public func complete(task: TickTickTask) async throws {
        let bindings = try await validatedBindings()
        _ = try await callTool(bindings.completeTask, arguments: [
            "project_id": .string(task.projectID),
            "task_id": .string(task.id),
        ])
    }

    public func create(title: String, projectID: String, today: Date, calendar: Calendar) async throws {
        try await create(title: title, content: nil, projectID: projectID, today: today, calendar: calendar)
    }

    public func create(
        title: String,
        content: String?,
        projectID: String,
        today: Date,
        calendar: Calendar
    ) async throws {
        let bindings = try await validatedBindings()
        let startDate = calendar.startOfDay(for: today)
        var task: [String: JSONValue] = [
            "title": .string(title),
            "projectId": .string(projectID),
            "startDate": .string(apiDate(startDate, calendar: calendar)),
            "isAllDay": .bool(true),
        ]
        if let content, !content.isEmpty {
            task["content"] = .string(content)
        }
        _ = try await callTool(bindings.createTask, arguments: [
            "task": .object(task),
        ])
    }

    public func invalidateConnection() async {
        bindings = nil
        await client.invalidateConnection()
    }

    private func validatedBindings() async throws -> DidaMCPTaskBindings {
        if let bindings { return bindings }
        let loadedBindings = try DidaMCPToolManifest(tools: await client.connect().tools).validatedBindings()
        bindings = loadedBindings
        return loadedBindings
    }

    private func callTool(_ name: String, arguments: [String: JSONValue]) async throws -> MCPToolCallResponse {
        let result = try await client.callTool(name: name, arguments: arguments)
        guard !result.isError else { throw MCPClientError.protocolError }
        return result
    }

    private func parseProjects(_ result: MCPToolCallResponse) throws -> [TickTickProject] {
        try arrayPayload(from: result, keys: ["projects", "data"]).map { value in
            guard let object = value.objectValue,
                  let id = object["id"]?.stringValue,
                  let name = object["name"]?.stringValue else {
                throw MCPClientError.invalidResponse
            }
            let closed = boolValue(object["closed"]) ?? false
            let permission = object["permission"]?.stringValue ?? "write"
            let sortOrder = integerValue(object["sortOrder"]) ?? 0
            return TickTickProject(id: id, name: name, closed: closed, permission: permission, sortOrder: Int64(sortOrder))
        }
    }

    private func parseTasks(_ result: MCPToolCallResponse) throws -> [TickTickTask] {
        try arrayPayload(from: result, keys: ["tasks", "data"]).map { value in
            guard let object = value.objectValue,
                  let id = object["id"]?.stringValue,
                  let projectID = object["projectId"]?.stringValue,
                  let title = object["title"]?.stringValue else {
                throw MCPClientError.invalidResponse
            }
            return TickTickTask(
                id: id,
                projectID: projectID,
                title: title,
                startDate: TickTickDateParser.parse(object["startDate"]?.stringValue),
                dueDate: TickTickDateParser.parse(object["dueDate"]?.stringValue),
                isAllDay: boolValue(object["isAllDay"]) ?? false,
                status: integerValue(object["status"]) ?? 0,
                sortOrder: Int64(integerValue(object["sortOrder"]) ?? 0)
            )
        }
    }

    private func arrayPayload(from result: MCPToolCallResponse, keys: [String]) throws -> [JSONValue] {
        var values = result.structuredContent.map { [$0] } ?? []
        for text in result.content.compactMap({ $0.objectValue?["type"]?.stringValue == "text" ? $0.objectValue?["text"]?.stringValue : nil }) {
            guard let data = text.data(using: .utf8),
                  let value = try? JSONDecoder().decode(JSONValue.self, from: data) else {
                continue
            }
            values.append(value)
        }

        var payload: [JSONValue] = []
        var foundArray = false
        for value in values {
            if case let .array(array) = value {
                foundArray = true
                payload += array
                continue
            }
            guard let object = value.objectValue else { continue }
            for key in keys where object[key] != nil {
                guard case let .array(array)? = object[key] else { continue }
                foundArray = true
                payload += array
            }
        }
        guard foundArray else { throw MCPClientError.invalidResponse }
        return payload
    }

    private func tomorrowStart(after now: Date, calendar: Calendar) throws -> Date {
        guard let tomorrow = calendar.date(byAdding: .day, value: 1, to: calendar.startOfDay(for: now)) else {
            throw MCPClientError.invalidResponse
        }
        return tomorrow
    }

    private func apiDate(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return formatter.string(from: date)
    }

    private func boolValue(_ value: JSONValue?) -> Bool? {
        guard case let .bool(value)? = value else { return nil }
        return value
    }

    private func integerValue(_ value: JSONValue?) -> Int? {
        guard case let .number(value)? = value, value.rounded() == value else { return nil }
        return Int(value)
    }
}
