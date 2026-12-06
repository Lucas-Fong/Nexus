import Foundation

public enum DidaOpenAPIError: Error, Equatable, Sendable {
    case notConnected
    case unauthorized
    case unavailable
    case invalidResponse
    case rejectedRequest
}

public actor DidaOpenAPITaskGateway: DidaMCPTaskFetching {
    private let tokenStore: any DidaMCPTokenStoring
    private let transport: any MCPHTTPTransport
    private let endpoint: URL
    private let includeAllTasksInSnapshot: Bool

    public init(
        tokenStore: any DidaMCPTokenStoring,
        transport: any MCPHTTPTransport = URLSessionMCPHTTPTransport(),
        endpoint: URL = URL(string: "https://api.dida365.com/open/v1")!,
        includeAllTasksInSnapshot: Bool = false
    ) {
        self.tokenStore = tokenStore
        self.transport = transport
        self.endpoint = endpoint
        self.includeAllTasksInSnapshot = includeAllTasksInSnapshot
    }

    public func fetchSnapshot(now: Date, calendar: Calendar) async throws -> TickTickTaskSnapshot {
        var projects = try await fetchProjects()
        if !projects.contains(where: { $0.id == "inbox" }) {
            projects.append(TickTickProject(id: "inbox", name: "收集箱", permission: "write"))
        }

        var tasks: [TickTickTask] = []
        var hasPartialFailure = false
        for project in projects where project.isReadable {
            do {
                tasks += try await fetchProjectTasks(projectID: project.id)
            } catch DidaOpenAPIError.unauthorized {
                throw DidaOpenAPIError.unauthorized
            } catch {
                hasPartialFailure = true
            }
        }

        return TickTickTaskSnapshot(
            tasks: includeAllTasksInSnapshot ? tasks : TickTickTaskSelection.select(tasks, now: now, calendar: calendar),
            projects: projects,
            defaultProjectID: projects.first(where: \.isWritable)?.id,
            fetchedAt: now,
            hasPartialFailure: hasPartialFailure
        )
    }

    public func complete(task: TickTickTask) async throws {
        _ = try await send(
            pathComponents: ["project", task.projectID, "task", task.id, "complete"],
            method: "POST"
        )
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
        _ = try await createReturningTask(title: title, content: content, projectID: projectID, today: today, calendar: calendar)
    }

    public func createReturningTask(
        title: String,
        content: String?,
        projectID: String,
        today: Date,
        calendar: Calendar
    ) async throws -> TickTickTask? {
        let startOfDay = calendar.startOfDay(for: today)
        let request = CreateTaskRequest(
            title: title,
            content: content,
            projectID: projectID,
            startDate: apiDate(startOfDay, calendar: calendar),
            isAllDay: true
        )
        let response = try await send(
            pathComponents: ["task"],
            method: "POST",
            body: try JSONEncoder().encode(request)
        )
        // A successful response without a usable task body can still be reconciled by fetching the list.
        guard let task = try? decode(TickTickTask.self, from: response),
              !task.id.isEmpty, !task.projectID.isEmpty else { return nil }
        if task.startDate != nil || task.dueDate != nil { return task }
        return TickTickTask(
            id: task.id, projectID: task.projectID, title: task.title,
            startDate: startOfDay, isAllDay: true, status: task.status, sortOrder: task.sortOrder
        )
    }

    public func invalidateConnection() async {}

    private func fetchProjects() async throws -> [TickTickProject] {
        let response = try await send(pathComponents: ["project"], method: "GET")
        let payload = try decode([OpenAPIProject].self, from: response)
        return payload.map(\.tickTickProject)
    }

    private func fetchProjectTasks(projectID: String) async throws -> [TickTickTask] {
        let response = try await send(pathComponents: ["project", projectID, "data"], method: "GET")
        return try decode(OpenAPIProjectData.self, from: response).tasks
    }

    private func send(
        pathComponents: [String],
        method: String,
        body: Data? = nil
    ) async throws -> MCPHTTPResponse {
        let token: String
        do {
            guard let storedToken = try tokenStore.loadToken(), !storedToken.isEmpty else {
                throw DidaOpenAPIError.notConnected
            }
            token = storedToken
        } catch let error as DidaOpenAPIError {
            throw error
        } catch {
            throw DidaOpenAPIError.unavailable
        }

        let url = pathComponents.reduce(endpoint) { partialURL, component in
            partialURL.appendingPathComponent(component)
        }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if body != nil {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

        let response: MCPHTTPResponse
        do {
            response = try await transport.execute(request)
        } catch {
            throw DidaOpenAPIError.unavailable
        }
        guard (200 ... 299).contains(response.statusCode) else {
            throw error(for: response)
        }
        return response
    }

    private func decode<T: Decodable>(_ type: T.Type, from response: MCPHTTPResponse) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: response.data)
        } catch {
            throw DidaOpenAPIError.invalidResponse
        }
    }

    private func error(for response: MCPHTTPResponse) -> DidaOpenAPIError {
        if response.statusCode == 401 || response.statusCode == 403 { return .unauthorized }
        if (500 ... 599).contains(response.statusCode) { return .unavailable }
        return .rejectedRequest
    }

    private func apiDate(_ date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return formatter.string(from: date)
    }
}

private struct OpenAPIProject: Decodable {
    let id: String
    let name: String
    let closed: Bool
    let permission: String
    let sortOrder: Int64

    private enum CodingKeys: String, CodingKey {
        case id, name, closed, permission, sortOrder
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        name = try container.decode(String.self, forKey: .name)
        closed = try container.decodeIfPresent(Bool.self, forKey: .closed) ?? false
        permission = try container.decodeIfPresent(String.self, forKey: .permission) ?? "write"
        sortOrder = try container.decodeIfPresent(Int64.self, forKey: .sortOrder) ?? 0
    }

    var tickTickProject: TickTickProject {
        TickTickProject(id: id, name: name, closed: closed, permission: permission, sortOrder: sortOrder)
    }
}

private struct OpenAPIProjectData: Decodable {
    let tasks: [TickTickTask]

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        tasks = try container.decodeIfPresent([TickTickTask].self, forKey: .tasks) ?? []
    }

    private enum CodingKeys: String, CodingKey {
        case tasks
    }
}

private struct CreateTaskRequest: Encodable {
    let title: String
    let content: String?
    let projectID: String
    let startDate: String
    let isAllDay: Bool

    private enum CodingKeys: String, CodingKey {
        case title
        case content
        case projectID = "projectId"
        case startDate
        case isAllDay
    }
}
