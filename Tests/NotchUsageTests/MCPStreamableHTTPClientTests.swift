import Foundation
import NotchUsageCore

@MainActor
enum MCPStreamableHTTPClientTests {
    static func run() async {
        await TestCase.run("MCP client uses Bearer authorization and the stateless protocol") {
            try await usesBearerAuthorizationAndStatelessProtocol()
        }
        await TestCase.run("MCP client accepts a successful tool result without isError") {
            try await acceptsToolResultWithoutIsError()
        }
        await TestCase.run("MCP client falls back to an initialized session only for unsupported protocol") {
            try await fallsBackToInitializedSession()
        }
        await TestCase.run("MCP client accepts matching SSE results and rejects a mismatched response ID") {
            try await handlesServerSentEventsSafely()
        }
        await TestCase.run("MCP client redacts its Bearer token from authorization errors") {
            try await redactsBearerTokenFromAuthorizationErrors()
        }
    }

    private static func usesBearerAuthorizationAndStatelessProtocol() async throws {
        let transport = RecordingMCPHTTPTransport(responses: [toolListResponse(requestID: 1), toolCallResponse(requestID: 2)])
        let client = MCPStreamableHTTPClient(tokenStore: FixtureMCPTokenStore(), transport: transport)

        let toolList = try await client.connect()
        let toolResult = try await client.callTool(name: "complete_task", arguments: ["task_id": .string("task-1")])
        let requests = await transport.requests

        TestCase.expectEqual(toolList.tools.map(\.name), ["list_projects"])
        TestCase.expectEqual(toolResult.isError, false)
        TestCase.expectEqual(requests.count, 2)
        TestCase.expectEqual(requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer fixture-token")
        TestCase.expectEqual(requests[0].value(forHTTPHeaderField: "MCP-Protocol-Version"), "2026-07-28")
        TestCase.expectEqual(requests[0].value(forHTTPHeaderField: "Mcp-Method"), "tools/list")
        TestCase.expectEqual(requests[1].value(forHTTPHeaderField: "Mcp-Method"), "tools/call")
        TestCase.expectEqual(requests[1].value(forHTTPHeaderField: "Mcp-Name"), "complete_task")
        let metadata = parameters(in: requests[0])?["_meta"] as? [String: Any]
        TestCase.expectEqual(metadata?["io.modelcontextprotocol/protocolVersion"] as? String, "2026-07-28")
        TestCase.expectEqual(metadata?["io.modelcontextprotocol/clientCapabilities"] is [String: Any], true)
    }

    private static func acceptsToolResultWithoutIsError() async throws {
        let response = MCPHTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "application/json"],
            data: jsonData([
                "jsonrpc": "2.0",
                "id": 2,
                "result": ["content": [["type": "text", "text": "[]"]]],
            ])
        )
        let transport = RecordingMCPHTTPTransport(responses: [toolListResponse(requestID: 1), response])
        let client = MCPStreamableHTTPClient(tokenStore: FixtureMCPTokenStore(), transport: transport)

        _ = try await client.connect()
        let result = try await client.callTool(name: "filter_tasks", arguments: [:])

        TestCase.expectEqual(result.isError, false)
        TestCase.expectEqual(result.content.count, 1)
    }

    private static func fallsBackToInitializedSession() async throws {
        let unsupportedProtocol = MCPHTTPResponse(
            statusCode: 400,
            headers: [:],
            data: jsonData(["jsonrpc": "2.0", "id": 1, "error": ["code": -32022, "message": "UnsupportedProtocolVersion"]])
        )
        let initialize = MCPHTTPResponse(
            statusCode: 200,
            headers: ["Mcp-Session-Id": "session-1"],
            data: jsonData(["jsonrpc": "2.0", "id": 2, "result": ["protocolVersion": "2025-11-25", "capabilities": [:], "serverInfo": ["name": "dida", "version": "1"]]])
        )
        let initialized = MCPHTTPResponse(statusCode: 202, headers: [:], data: Data())
        let toolList = toolListResponse(requestID: 3)
        let transport = RecordingMCPHTTPTransport(responses: [unsupportedProtocol, initialize, initialized, toolList])
        let client = MCPStreamableHTTPClient(tokenStore: FixtureMCPTokenStore(), transport: transport)

        _ = try await client.connect()
        let requests = await transport.requests

        TestCase.expectEqual(requests.map(\.httpMethod), ["POST", "POST", "POST", "POST"])
        TestCase.expectEqual(method(in: requests[1]), "initialize")
        TestCase.expectEqual(method(in: requests[2]), "notifications/initialized")
        TestCase.expectEqual(requests[3].value(forHTTPHeaderField: "Mcp-Session-Id"), "session-1")
        TestCase.expectEqual(requests[3].value(forHTTPHeaderField: "MCP-Protocol-Version"), "2025-11-25")
    }

    private static func handlesServerSentEventsSafely() async throws {
        let matchingSSE = MCPHTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "text/event-stream"],
            data: Data("event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":1,\"result\":{\"tools\":[]}}\n\n".utf8)
        )
        let matchingTransport = RecordingMCPHTTPTransport(responses: [matchingSSE])
        let matchingClient = MCPStreamableHTTPClient(tokenStore: FixtureMCPTokenStore(), transport: matchingTransport)
        let matchingList = try await matchingClient.connect()
        TestCase.expectEqual(matchingList.tools, [])

        let mismatchedSSE = MCPHTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "text/event-stream"],
            data: Data("event: message\ndata: {\"jsonrpc\":\"2.0\",\"id\":99,\"result\":{\"tools\":[]}}\n\n".utf8)
        )
        let mismatchedTransport = RecordingMCPHTTPTransport(responses: [mismatchedSSE])
        let mismatchedClient = MCPStreamableHTTPClient(tokenStore: FixtureMCPTokenStore(), transport: mismatchedTransport)
        let didThrow: Bool
        do {
            _ = try await mismatchedClient.connect()
            didThrow = false
        } catch {
            didThrow = true
        }
        TestCase.expectEqual(didThrow, true)
    }

    private static func redactsBearerTokenFromAuthorizationErrors() async throws {
        let transport = RecordingMCPHTTPTransport(responses: [MCPHTTPResponse(statusCode: 401, headers: [:], data: Data())])
        let client = MCPStreamableHTTPClient(tokenStore: FixtureMCPTokenStore(), transport: transport)

        do {
            _ = try await client.connect()
            throw MCPTestError.expectedAuthorizationFailure
        } catch {
            TestCase.expectEqual(String(describing: error).contains("fixture-token"), false)
        }
    }

    private static func toolListResponse(requestID: Int) -> MCPHTTPResponse {
        MCPHTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "application/json"],
            data: jsonData(["jsonrpc": "2.0", "id": requestID, "result": ["tools": [["name": "list_projects", "description": "", "inputSchema": ["type": "object", "properties": [:]]]]]])
        )
    }

    private static func toolCallResponse(requestID: Int) -> MCPHTTPResponse {
        MCPHTTPResponse(
            statusCode: 200,
            headers: ["Content-Type": "application/json"],
            data: jsonData(["jsonrpc": "2.0", "id": requestID, "result": ["content": [], "isError": false]])
        )
    }

    private static func method(in request: URLRequest) -> String? {
        parameters(in: request)?["_method"] as? String
    }

    private static func parameters(in request: URLRequest) -> [String: Any]? {
        guard let body = request.httpBody,
              let object = try? JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            return nil
        }
        var parameters = object["params"] as? [String: Any] ?? [:]
        parameters["_method"] = object["method"]
        return parameters
    }

    private static func jsonData(_ object: Any) -> Data {
        try! JSONSerialization.data(withJSONObject: object)
    }
}

private final class FixtureMCPTokenStore: DidaMCPTokenStoring, @unchecked Sendable {
    func loadToken() throws -> String? { "fixture-token" }
    func saveToken(_ token: String) throws {}
    func clearToken() throws {}
    func clearLegacyOAuthCredentials() throws {}
}

private actor RecordingMCPHTTPTransport: MCPHTTPTransport {
    private var responses: [MCPHTTPResponse]
    private(set) var requests: [URLRequest] = []

    init(responses: [MCPHTTPResponse]) {
        self.responses = responses
    }

    func execute(_ request: URLRequest) async throws -> MCPHTTPResponse {
        requests.append(request)
        guard !responses.isEmpty else { throw MCPTestError.responseMissing }
        return responses.removeFirst()
    }
}

private enum MCPTestError: Error {
    case expectedAuthorizationFailure
    case responseMissing
}
