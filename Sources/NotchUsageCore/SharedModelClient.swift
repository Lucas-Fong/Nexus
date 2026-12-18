import Foundation

public enum SharedModelError: LocalizedError, Equatable {
    case invalidAddress
    case missingModel
    case missingKey
    case invalidKey
    case httpStatus(Int)
    case invalidResponse
    case modelListUnavailable
    case invalidModelList
    case emptyResponse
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
        case .outputLimit: "回复已达到模型输出上限。"
        case .network: "无法连接模型服务，请检查网络和 API 地址。"
        case .timeout: "模型长时间未响应，可以重试。"
        }
    }
}

public struct SharedModelCatalogEntry: Decodable, Identifiable, Sendable {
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

public struct SharedModelClient: Sendable {
    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.timeoutIntervalForRequest = 90
        configuration.timeoutIntervalForResource = 300
        return URLSession(configuration: configuration, delegate: NoRedirects(), delegateQueue: nil)
    }()

    public init() {}

    public func listModels(connection: SharedModelConnection) async throws -> [SharedModelCatalogEntry] {
        do {
            let (data, response) = try await Self.session.data(for: Self.modelListRequest(connection: connection))
            try Self.check(response)
            guard let catalog = try? JSONDecoder().decode(ModelList.self, from: data) else {
                throw SharedModelError.invalidModelList
            }
            var seen = Set<String>()
            return catalog.data.filter {
                !$0.id.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && seen.insert($0.id).inserted
            }
        } catch SharedModelError.httpStatus(let status) where [404, 405, 501].contains(status) {
            throw SharedModelError.modelListUnavailable
        } catch let error as URLError {
            throw Self.networkError(error)
        }
    }

    public static func modelListRequest(connection: SharedModelConnection) -> URLRequest {
        var request = authorizedRequest(url: connection.modelsEndpoint, apiKey: connection.apiKey)
        request.httpMethod = "GET"
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        return request
    }

    public func complete(
        configuration: SharedModelConfiguration,
        prompt: String,
        maxTokens: Int? = nil
    ) async throws -> String {
        let request = try Self.request(
            configuration: configuration, prompt: prompt, maxTokens: maxTokens
        )
        do {
            let (data, response) = try await Self.session.data(for: request)
            try Self.check(response)
            return try Self.reply(from: data)
        } catch let error as URLError {
            throw Self.networkError(error)
        }
    }

    public static func request(
        configuration: SharedModelConfiguration,
        prompt: String,
        maxTokens: Int? = nil
    ) throws -> URLRequest {
        var request = authorizedRequest(url: configuration.endpoint, apiKey: configuration.apiKey)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.httpBody = try JSONEncoder().encode(RequestBody(
            model: configuration.model, messages: [["role": "user", "content": prompt]],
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
        let data: [SharedModelCatalogEntry]
    }

    private struct RequestBody: Encodable {
        let model: String
        let messages: [[String: String]]
        let stream = false
        let max_tokens: Int?
        let max_completion_tokens: Int?
        let thinking: [String: String]?
    }

    private static func check(_ response: URLResponse) throws {
        guard let response = response as? HTTPURLResponse else { throw SharedModelError.invalidResponse }
        guard (200..<300).contains(response.statusCode) else { throw SharedModelError.httpStatus(response.statusCode) }
    }

    private static func reply(from data: Data) throws -> String {
        guard let response = try? JSONDecoder().decode(SharedModelResponse.self, from: data) else {
            throw SharedModelError.invalidResponse
        }
        let choice = response.choices.first
        let content = choice?.message?.content ?? ""
        guard choice?.finish_reason != "length" else { throw SharedModelError.outputLimit }
        guard !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw SharedModelError.emptyResponse
        }
        return content
    }

    private static func networkError(_ error: URLError) -> any Error {
        switch error.code {
        case .cancelled: CancellationError()
        case .timedOut: SharedModelError.timeout
        default: SharedModelError.network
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

private struct SharedModelResponse: Decodable {
    struct Choice: Decodable {
        struct Text: Decodable {
            let content: String?
        }

        let message: Text?
        let finish_reason: String?
    }

    let choices: [Choice]
}
