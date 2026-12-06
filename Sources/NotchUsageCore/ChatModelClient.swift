import Foundation

public enum ChatModelError: LocalizedError, Equatable {
    case invalidAddress
    case missingModel
    case missingKey
    case invalidKey
    case httpStatus(Int)
    case invalidResponse
    case modelListUnavailable
    case invalidModelList
    case emptyResponse
    case interrupted
    case outputLimit
    case network
    case timeout

    public var errorDescription: String? {
        switch self {
        case .invalidAddress: "请输入有效的 HTTPS API 地址。本机接口也支持 HTTP。"
        case .missingModel: "请从列表选择模型。"
        case .missingKey: "请输入该服务的 API Key 或访问令牌。"
        case .invalidKey: "API Key 含有无效字符。"
        case .httpStatus(401), .httpStatus(403): "鉴权失败，请检查 API Key 和模型权限。"
        case .httpStatus(402): "模型账户余额不足。"
        case .httpStatus(404): "找不到模型或接口，请检查 API 地址与模型名称。"
        case .httpStatus(429): "模型请求过于频繁或已达到额度限制。"
        case .httpStatus(let code): "模型服务拒绝请求（HTTP \(code)）。"
        case .invalidResponse: "模型返回了无法识别的响应。"
        case .modelListUnavailable: "此接口没有提供模型列表，请检查 API 地址或确认服务支持 /models。"
        case .invalidModelList: "无法读取服务返回的模型列表。"
        case .emptyResponse: "模型没有返回文字。"
        case .interrupted: "模型回复中断，可以重试。"
        case .outputLimit: "回复已达到模型输出上限。"
        case .network: "无法连接模型服务，请检查网络和 API 地址。"
        case .timeout: "模型长时间未响应，可以重试。"
        }
    }
}

public struct ChatModelMessage: Codable, Equatable, Sendable {
    public enum Role: String, Codable, Sendable {
        case user
        case assistant
    }

    public let role: Role
    public let content: String

    public init(role: Role, content: String) {
        self.role = role
        self.content = content
    }
}

public struct ChatModelCatalogEntry: Decodable, Identifiable, Sendable {
    public let id: String
    public let name: String?

    public init(id: String, name: String? = nil) {
        self.id = id
        self.name = name
    }

    public var title: String {
        guard let name, !name.isEmpty, name != id else { return id }
        return "\(name)（\(id)）"
    }
}

public struct ChatModelClient: Sendable {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 300
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    public init() {}

    public func listModels(connection: ChatModelConnection) async throws -> [ChatModelCatalogEntry] {
        do {
            let (data, response) = try await Self.session.data(for: Self.modelListRequest(connection: connection))
            try Self.check(response)
            guard let catalog = try? JSONDecoder().decode(ModelList.self, from: data) else {
                throw ChatModelError.invalidModelList
            }
            var seen = Set<String>()
            return catalog.data.filter {
                !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0.id).inserted
            }
        } catch ChatModelError.httpStatus(let status) where [404, 405, 501].contains(status) {
            throw ChatModelError.modelListUnavailable
        } catch let error as URLError {
            throw Self.networkError(error)
        }
    }

    public static func modelListRequest(connection: ChatModelConnection) -> URLRequest {
        var request = authorizedRequest(url: connection.modelsEndpoint, apiKey: connection.apiKey)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public func complete(
        configuration: ChatModelConfiguration,
        messages: [ChatModelMessage],
        maxTokens: Int? = nil
    ) async throws -> String {
        let request = try Self.request(
            configuration: configuration, messages: messages, streaming: false, maxTokens: maxTokens
        )
        do {
            let (data, response) = try await Self.session.data(for: request)
            try Self.check(response)
            return try Self.reply(from: data)
        } catch let error as URLError {
            throw Self.networkError(error)
        }
    }

    public func stream(
        configuration: ChatModelConfiguration,
        messages: [ChatModelMessage],
        onDelta: @Sendable (String) async -> Void
    ) async throws -> String {
        let request = try Self.request(configuration: configuration, messages: messages, streaming: true)
        do {
            let (bytes, response) = try await Self.session.bytes(for: request)
            try Self.check(response)
            if response.mimeType == "application/json" {
                var data = Data()
                for try await byte in bytes { data.append(byte) }
                let reply = try Self.reply(from: data)
                await onDelta(reply)
                return reply
            }

            var stream = ChatModelStream()
            for try await line in bytes.lines {
                try Task.checkCancellation()
                if let delta = try stream.consume(line) { await onDelta(delta) }
                if stream.isDone { break }
            }
            return try stream.result()
        } catch let error as URLError {
            throw Self.networkError(error)
        }
    }

    public static func request(
        configuration: ChatModelConfiguration,
        messages: [ChatModelMessage],
        streaming: Bool,
        maxTokens: Int? = nil
    ) throws -> URLRequest {
        var request = authorizedRequest(url: configuration.endpoint, apiKey: configuration.apiKey)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(streaming ? "text/event-stream, application/json" : "application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(RequestBody(
            model: configuration.model, messages: messages, stream: streaming,
            max_tokens: configuration.provider == .deepSeek ? maxTokens : nil,
            max_completion_tokens: configuration.provider == .openAI ? maxTokens : nil,
            thinking: configuration.provider == .deepSeek ? ["type": "disabled"] : nil
        ))
        return request
    }

    private static func authorizedRequest(url: URL, apiKey: String?) -> URLRequest {
        var request = URLRequest(url: url)
        if let apiKey {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        return request
    }

    private struct ModelList: Decodable {
        let data: [ChatModelCatalogEntry]
    }

    private struct RequestBody: Encodable {
        let model: String
        let messages: [ChatModelMessage]
        let stream: Bool
        let max_tokens: Int?
        let max_completion_tokens: Int?
        let thinking: [String: String]?
    }

    private static func check(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { throw ChatModelError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw ChatModelError.httpStatus(response.statusCode) }
    }

    private static func reply(from data: Data) throws -> String {
        guard let response = try? JSONDecoder().decode(ChatModelResponse.self, from: data) else {
            throw ChatModelError.invalidResponse
        }
        let choice = response.choices.first
        let content = choice?.message?.content ?? ""
        guard choice?.finish_reason != "length" else { throw ChatModelError.outputLimit }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ChatModelError.emptyResponse
        }
        return content
    }

    private static func networkError(_ error: URLError) -> any Error {
        switch error.code {
        case .cancelled: CancellationError()
        case .timedOut: ChatModelError.timeout
        default: ChatModelError.network
        }
    }

    private final class NoRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest request: URLRequest,
            completionHandler: @escaping @Sendable (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }
}

private struct ChatModelResponse: Decodable {
    struct Choice: Decodable {
        struct Text: Decodable {
            let content: String?
        }

        let delta: Text?
        let message: Text?
        let finish_reason: String?
    }

    let choices: [Choice]
}

public struct ChatModelStream {
    public private(set) var isDone = false
    private var receivedTerminalEvent = false
    private var finishReason: String?
    private var reply = ""

    public init() {}

    public mutating func consume(_ line: String) throws -> String? {
        guard !isDone, line.hasPrefix("data:") else { return nil }
        let data = line.dropFirst(5).trimmingCharacters(in: .whitespacesAndNewlines)
        if data == "[DONE]" {
            isDone = true
            return nil
        }
        guard !data.isEmpty else { return nil }
        guard let event = try? JSONDecoder().decode(ChatModelResponse.self, from: Data(data.utf8)) else {
            throw ChatModelError.invalidResponse
        }
        let choice = event.choices.first
        if let reason = choice?.finish_reason {
            receivedTerminalEvent = true
            finishReason = reason
        }
        guard let content = choice?.delta?.content, !content.isEmpty else { return nil }
        reply += content
        return content
    }

    public func result() throws -> String {
        guard isDone || receivedTerminalEvent else { throw ChatModelError.interrupted }
        switch finishReason {
        case "length": throw ChatModelError.outputLimit
        case "insufficient_system_resource", "aborted": throw ChatModelError.interrupted
        default: break
        }
        guard !reply.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw ChatModelError.emptyResponse
        }
        return reply
    }
}
