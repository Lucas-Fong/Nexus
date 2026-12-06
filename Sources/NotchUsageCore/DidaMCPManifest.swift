import Foundation

public struct DidaMCPTaskBindings: Equatable, Sendable {
    public let listProjects: String
    public let filterTasks: String
    public let createTask: String
    public let completeTask: String

    public init(listProjects: String, filterTasks: String, createTask: String, completeTask: String) {
        self.listProjects = listProjects
        self.filterTasks = filterTasks
        self.createTask = createTask
        self.completeTask = completeTask
    }
}

public struct DidaMCPToolManifest: Sendable {
    private let toolsByName: [String: MCPToolDefinition]

    public init(tools: [MCPToolDefinition]) {
        self.toolsByName = Dictionary(uniqueKeysWithValues: tools.map { ($0.name, $0) })
    }

    public func validatedBindings() throws -> DidaMCPTaskBindings {
        try requireTool("list_projects")
        try requireTool("filter_tasks", fields: ["filter"], nestedFields: ["filter": ["status", "endDate"]])
        try requireTool("create_task", fields: ["task"], nestedFields: ["task": ["title", "projectId", "startDate", "isAllDay"]])
        try requireTool("complete_task", fields: ["project_id", "task_id"])
        return DidaMCPTaskBindings(
            listProjects: "list_projects",
            filterTasks: "filter_tasks",
            createTask: "create_task",
            completeTask: "complete_task"
        )
    }

    private func requireTool(
        _ name: String,
        fields: Set<String> = [],
        nestedFields: [String: Set<String>] = [:]
    ) throws {
        guard let tool = toolsByName[name] else {
            throw MCPClientError.incompatibleTools
        }
        let schema = tool.inputSchema
        let properties = properties(in: schema, root: schema)
        guard fields.isSubset(of: Set(properties.keys)) else {
            throw MCPClientError.incompatibleTools
        }
        for (parent, requiredFields) in nestedFields {
            guard let childSchema = properties[parent],
                  let childProperties = optionalProperties(in: childSchema, root: schema),
                  requiredFields.isSubset(of: Set(childProperties.keys)) else {
                throw MCPClientError.incompatibleTools
            }
        }
    }

    private func optionalProperties(in schema: JSONValue, root: JSONValue) -> [String: JSONValue]? {
        let values = properties(in: schema, root: root)
        return values.isEmpty ? nil : values
    }

    private func properties(in schema: JSONValue, root: JSONValue) -> [String: JSONValue] {
        resolvedSchemas(from: schema, root: root).reduce(into: [:]) { properties, candidate in
            guard let values = candidate.objectValue?["properties"]?.objectValue else { return }
            for (name, value) in values where properties[name] == nil {
                properties[name] = value
            }
        }
    }

    private func resolvedSchemas(
        from schema: JSONValue,
        root: JSONValue,
        resolving references: Set<String> = []
    ) -> [JSONValue] {
        guard let object = schema.objectValue else { return [] }
        var values: [JSONValue] = [schema]

        if let reference = object["$ref"]?.stringValue,
           !references.contains(reference),
           let resolved = resolveLocalReference(reference, from: root) {
            values = resolvedSchemas(from: resolved, root: root, resolving: references.union([reference]))
        }

        if case let .array(components)? = object["allOf"] {
            values += components.flatMap { resolvedSchemas(from: $0, root: root, resolving: references) }
        }
        return values
    }

    private func resolveLocalReference(_ reference: String, from root: JSONValue) -> JSONValue? {
        guard reference.hasPrefix("#/") else { return nil }
        let components = reference.dropFirst(2).split(separator: "/").map {
            $0.replacing("~1", with: "/").replacing("~0", with: "~")
        }
        var value: JSONValue? = root
        for component in components {
            value = value?.objectValue?[String(component)]
        }
        return value
    }
}

public protocol DidaMCPToolCalling: Sendable {
    func connect() async throws -> MCPToolListResponse
    func callTool(name: String, arguments: [String: JSONValue]) async throws -> MCPToolCallResponse
    func invalidateConnection() async
}

public extension DidaMCPToolCalling {
    func invalidateConnection() async {}
}

extension MCPStreamableHTTPClient: DidaMCPToolCalling {}

public protocol DidaMCPTaskFetching: Sendable {
    func fetchSnapshot(now: Date, calendar: Calendar) async throws -> TickTickTaskSnapshot
    func complete(task: TickTickTask) async throws
    func create(title: String, projectID: String, today: Date, calendar: Calendar) async throws
    func create(title: String, content: String?, projectID: String, today: Date, calendar: Calendar) async throws
    func createReturningTask(title: String, content: String?, projectID: String, today: Date, calendar: Calendar) async throws -> TickTickTask?
    func invalidateConnection() async
}

public extension DidaMCPTaskFetching {
    func create(title: String, content: String?, projectID: String, today: Date, calendar: Calendar) async throws {
        try await create(title: title, projectID: projectID, today: today, calendar: calendar)
    }

    func createReturningTask(title: String, content: String?, projectID: String, today: Date, calendar: Calendar) async throws -> TickTickTask? {
        try await create(title: title, content: content, projectID: projectID, today: today, calendar: calendar)
        return nil
    }

    func invalidateConnection() async {}
}
