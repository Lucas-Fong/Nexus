import Foundation

public enum JSONValue: Codable, Equatable, Sendable {
    case string(String)
    case number(Double)
    case bool(Bool)
    case object([String: JSONValue])
    case array([JSONValue])
    case null

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if container.decodeNil() {
            self = .null
        } else if let value = try? container.decode(Bool.self) {
            self = .bool(value)
        } else if let value = try? container.decode(Double.self) {
            self = .number(value)
        } else if let value = try? container.decode(String.self) {
            self = .string(value)
        } else if let value = try? container.decode([String: JSONValue].self) {
            self = .object(value)
        } else if let value = try? container.decode([JSONValue].self) {
            self = .array(value)
        } else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Unsupported JSON value")
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        switch self {
        case let .string(value): try container.encode(value)
        case let .number(value): try container.encode(value)
        case let .bool(value): try container.encode(value)
        case let .object(value): try container.encode(value)
        case let .array(value): try container.encode(value)
        case .null: try container.encodeNil()
        }
    }

    public var objectValue: [String: JSONValue]? {
        guard case let .object(value) = self else { return nil }
        return value
    }

    public var stringValue: String? {
        guard case let .string(value) = self else { return nil }
        return value
    }
}

public struct MCPHTTPResponse: Sendable {
    public let statusCode: Int
    public let headers: [String: String]
    public let data: Data

    public init(statusCode: Int, headers: [String: String], data: Data) {
        self.statusCode = statusCode
        self.headers = headers
        self.data = data
    }

    func value(forHeaderField name: String) -> String? {
        headers.first { $0.key.caseInsensitiveCompare(name) == .orderedSame }?.value
    }
}

public protocol MCPHTTPTransport: Sendable {
    func execute(_ request: URLRequest) async throws -> MCPHTTPResponse
}

public struct URLSessionMCPHTTPTransport: MCPHTTPTransport {
    public init() {}

    public func execute(_ request: URLRequest) async throws -> MCPHTTPResponse {
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw MCPClientError.invalidResponse
        }
        return MCPHTTPResponse(
            statusCode: httpResponse.statusCode,
            headers: httpResponse.allHeaderFields.reduce(into: [:]) { result, entry in
                guard let key = entry.key as? String, let value = entry.value as? String else { return }
                result[key] = value
            },
            data: data
        )
    }
}

public struct MCPToolDefinition: Codable, Equatable, Sendable {
    public let name: String
    public let description: String?
    public let inputSchema: JSONValue

    public init(name: String, description: String?, inputSchema: JSONValue) {
        self.name = name
        self.description = description
        self.inputSchema = inputSchema
    }
}

public struct MCPToolListResponse: Codable, Equatable, Sendable {
    public let tools: [MCPToolDefinition]

    public init(tools: [MCPToolDefinition]) {
        self.tools = tools
    }
}

public struct MCPToolCallResponse: Codable, Equatable, Sendable {
    public let content: [JSONValue]
    public let structuredContent: JSONValue?
    public let isError: Bool

    private enum CodingKeys: String, CodingKey {
        case content
        case structuredContent
        case isError
    }

    public init(content: [JSONValue], structuredContent: JSONValue? = nil, isError: Bool = false) {
        self.content = content
        self.structuredContent = structuredContent
        self.isError = isError
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        content = try container.decode([JSONValue].self, forKey: .content)
        structuredContent = try container.decodeIfPresent(JSONValue.self, forKey: .structuredContent)
        isError = try container.decodeIfPresent(Bool.self, forKey: .isError) ?? false
    }
}

public enum MCPClientError: Error, Equatable, Sendable {
    case notConnected
    case unauthorized
    case unavailable
    case unsupportedProtocolVersion
    case protocolError
    case invalidResponse
    case incompatibleTools
}

public actor MCPStreamableHTTPClient {
    private enum ConnectionMode {
        case stateless
        case initialized(sessionID: String)

        var protocolVersion: String {
            switch self {
            case .stateless: "2026-07-28"
            case .initialized: "2025-11-25"
            }
        }

        var sessionID: String? {
            guard case let .initialized(sessionID) = self else { return nil }
            return sessionID
        }
    }

    private let tokenStore: any DidaMCPTokenStoring
    private let transport: any MCPHTTPTransport
    private let endpoint: URL
    private var connectionMode: ConnectionMode?
    private var nextRequestID = 1

    public init(
        tokenStore: any DidaMCPTokenStoring,
        transport: any MCPHTTPTransport = URLSessionMCPHTTPTransport(),
        endpoint: URL = URL(string: "https://mcp.dida365.com")!
    ) {
        self.tokenStore = tokenStore
        self.transport = transport
        self.endpoint = endpoint
    }

    public func connect() async throws -> MCPToolListResponse {
        if let connectionMode {
            return try await listTools(using: connectionMode)
        }

        do {
            let toolList = try await listTools(using: .stateless)
            connectionMode = .stateless
            return toolList
        } catch MCPClientError.unsupportedProtocolVersion {
            return try await initializeLegacySession()
        }
    }

    public func callTool(name: String, arguments: [String: JSONValue]) async throws -> MCPToolCallResponse {
        if connectionMode == nil {
            _ = try await connect()
        }
        guard let connectionMode else { throw MCPClientError.notConnected }
        let result = try await request(
            method: "tools/call",
            parameters: [
                "name": .string(name),
                "arguments": .object(arguments),
                "_meta": clientMetadata(for: connectionMode),
            ],
            mode: connectionMode,
            toolName: name
        )
        return try decode(MCPToolCallResponse.self, from: result)
    }

    public func invalidateConnection() {
        connectionMode = nil
        lastResponseSessionID = nil
    }

    private func initializeLegacySession() async throws -> MCPToolListResponse {
        let result = try await request(
            method: "initialize",
            parameters: [
                "protocolVersion": .string("2025-11-25"),
                "capabilities": .object([:]),
                "clientInfo": .object([
                    "name": .string("CodexNotch"),
                    "version": .string("1.0"),
                ]),
            ],
            mode: .initialized(sessionID: ""),
            includeSessionID: false
        )
        _ = result

        guard let sessionID = lastResponseSessionID, !sessionID.isEmpty else {
            throw MCPClientError.protocolError
        }
        let mode = ConnectionMode.initialized(sessionID: sessionID)
        try await notifyInitialized(using: mode)
        let toolList = try await listTools(using: mode)
        connectionMode = mode
        return toolList
    }

    private var lastResponseSessionID: String?

    private func notifyInitialized(using mode: ConnectionMode) async throws {
        let response = try await send(
            method: "notifications/initialized",
            parameters: [:],
            mode: mode,
            toolName: nil,
            requestID: nil
        )
        guard (200 ... 299).contains(response.statusCode) else {
            throw clientError(for: response)
        }
    }

    private func listTools(using mode: ConnectionMode) async throws -> MCPToolListResponse {
        let result = try await request(
            method: "tools/list",
            parameters: ["_meta": clientMetadata(for: mode)],
            mode: mode
        )
        return try decode(MCPToolListResponse.self, from: result)
    }

    private func clientMetadata(for mode: ConnectionMode) -> JSONValue {
        switch mode {
        case .stateless:
            .object([
                "io.modelcontextprotocol/protocolVersion": .string("2026-07-28"),
                "io.modelcontextprotocol/clientCapabilities": .object([:]),
                "io.modelcontextprotocol/clientInfo": .object([
                    "name": .string("CodexNotch"),
                    "version": .string("1.0"),
                ]),
            ])
        case .initialized:
            .object([
                "io.modelcontextprotocol/clientInfo": .object([
                    "name": .string("CodexNotch"),
                    "version": .string("1.0"),
                ]),
            ])
        }
    }

    private func request(
        method: String,
        parameters: [String: JSONValue],
        mode: ConnectionMode,
        toolName: String? = nil,
        includeSessionID: Bool = true
    ) async throws -> JSONValue {
        let requestID = nextRequestID
        nextRequestID += 1
        let response = try await send(
            method: method,
            parameters: parameters,
            mode: mode,
            toolName: toolName,
            requestID: requestID,
            includeSessionID: includeSessionID
        )
        lastResponseSessionID = response.value(forHeaderField: "Mcp-Session-Id")
        return try parseJSONRPCResponse(response, expectedRequestID: requestID)
    }

    private func send(
        method: String,
        parameters: [String: JSONValue],
        mode: ConnectionMode,
        toolName: String?,
        requestID: Int?,
        includeSessionID: Bool = true
    ) async throws -> MCPHTTPResponse {
        let token: String
        do {
            guard let storedToken = try tokenStore.loadToken(), !storedToken.isEmpty else {
                throw MCPClientError.notConnected
            }
            token = storedToken
        } catch let error as MCPClientError {
            throw error
        } catch {
            throw MCPClientError.unavailable
        }

        var body: [String: JSONValue] = [
            "jsonrpc": .string("2.0"),
            "method": .string(method),
            "params": .object(parameters),
        ]
        if let requestID {
            body["id"] = .number(Double(requestID))
        }

        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.httpBody = try JSONEncoder().encode(JSONValue.object(body))
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json, text/event-stream", forHTTPHeaderField: "Accept")
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(mode.protocolVersion, forHTTPHeaderField: "MCP-Protocol-Version")
        request.setValue(method, forHTTPHeaderField: "Mcp-Method")
        if let toolName {
            request.setValue(toolName, forHTTPHeaderField: "Mcp-Name")
        }
        if includeSessionID, let sessionID = mode.sessionID, !sessionID.isEmpty {
            request.setValue(sessionID, forHTTPHeaderField: "Mcp-Session-Id")
        }

        do {
            return try await transport.execute(request)
        } catch {
            throw MCPClientError.unavailable
        }
    }

    private func parseJSONRPCResponse(_ response: MCPHTTPResponse, expectedRequestID: Int) throws -> JSONValue {
        if response.statusCode == 401 || response.statusCode == 403 {
            throw MCPClientError.unauthorized
        }
        let payload = try responsePayload(from: response)
        guard let envelope = payload.objectValue else {
            throw MCPClientError.invalidResponse
        }
        guard requestID(envelope["id"]) == expectedRequestID else {
            throw MCPClientError.invalidResponse
        }
        if let error = envelope["error"] {
            if isUnsupportedProtocol(error) {
                throw MCPClientError.unsupportedProtocolVersion
            }
            throw MCPClientError.protocolError
        }
        guard (200 ... 299).contains(response.statusCode), let result = envelope["result"] else {
            throw clientError(for: response)
        }
        return result
    }

    private func responsePayload(from response: MCPHTTPResponse) throws -> JSONValue {
        let data: Data
        if response.value(forHeaderField: "Content-Type")?.lowercased().contains("text/event-stream") == true {
            data = try firstSSEMessageData(from: response.data)
        } else {
            data = response.data
        }
        guard !data.isEmpty else { throw MCPClientError.invalidResponse }
        do {
            return try JSONDecoder().decode(JSONValue.self, from: data)
        } catch {
            throw MCPClientError.invalidResponse
        }
    }

    private func firstSSEMessageData(from data: Data) throws -> Data {
        guard let text = String(data: data, encoding: .utf8) else {
            throw MCPClientError.invalidResponse
        }
        for event in text.components(separatedBy: "\n\n") {
            let lines = event.components(separatedBy: .newlines)
            let eventName = lines.first { $0.hasPrefix("event:") }?.dropFirst("event:".count).trimmingCharacters(in: .whitespaces)
            guard eventName == nil || eventName == "message" else { continue }
            let payload = lines
                .filter { $0.hasPrefix("data:") }
                .map { String($0.dropFirst("data:".count)).trimmingCharacters(in: .whitespaces) }
                .joined(separator: "\n")
            if !payload.isEmpty {
                return Data(payload.utf8)
            }
        }
        throw MCPClientError.invalidResponse
    }

    private func requestID(_ value: JSONValue?) -> Int? {
        guard case let .number(number)? = value, number.rounded() == number else { return nil }
        return Int(number)
    }

    private func isUnsupportedProtocol(_ value: JSONValue) -> Bool {
        guard let error = value.objectValue,
              case let .number(code)? = error["code"],
              case let .string(message)? = error["message"] else {
            return false
        }
        return Int(code) == -32022 && message == "UnsupportedProtocolVersion"
    }

    private func clientError(for response: MCPHTTPResponse) -> MCPClientError {
        if response.statusCode == 401 || response.statusCode == 403 { return .unauthorized }
        if (500 ... 599).contains(response.statusCode) { return .unavailable }
        return .protocolError
    }

    private func decode<T: Decodable>(_ type: T.Type, from value: JSONValue) throws -> T {
        do {
            return try JSONDecoder().decode(type, from: JSONEncoder().encode(value))
        } catch {
            throw MCPClientError.invalidResponse
        }
    }
}
