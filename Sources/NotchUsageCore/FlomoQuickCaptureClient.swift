import Foundation

public enum FlomoQuickCaptureError: Error, Equatable, Sendable {
    case invalidWebhook
    case http(Int)
    case serviceRejected(Int)
    case unconfirmed
}

public struct FileFlomoConfigurationStore: Sendable {
    private let file: NexusPrivateJSONFile

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    ) {
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: "flomo.json", expectedUserID: getuid())
    }

    public func load() throws -> URL? {
        guard let data = try file.load() else { return nil }
        let saved = try JSONDecoder().decode(Settings.self, from: data)
        guard let url = FlomoQuickCaptureClient.webhookURL(from: saved.webhook) else {
            throw FlomoQuickCaptureError.invalidWebhook
        }
        return url
    }

    public func save(_ webhook: String) throws {
        guard let url = FlomoQuickCaptureClient.webhookURL(from: webhook) else {
            throw FlomoQuickCaptureError.invalidWebhook
        }
        try file.save(JSONEncoder().encode(Settings(webhook: url.absoluteString)))
    }

    public func clear() throws {
        try file.clear()
    }

    private struct Settings: Codable {
        let webhook: String
    }
}

public struct FlomoQuickCaptureClient: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)
    private let send: Transport

    public init() {
        self.init { request in
            let (body, response) = try await URLSession.shared.data(for: request, delegate: FlomoRedirectPolicy())
            guard let response = response as? HTTPURLResponse else { throw FlomoQuickCaptureError.unconfirmed }
            return (body, response.statusCode)
        }
    }

    public init(send: @escaping Transport) {
        self.send = send
    }

    public static func webhookURL(from rawValue: String) -> URL? {
        let value = rawValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let parts = URLComponents(string: value),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.port == nil, parts.query == nil, parts.fragment == nil else { return nil }
        let prefix: String
        switch parts.host?.lowercased() {
        case "flomoapp.com": prefix = "/iwh/"
        case "inbox.flomoapp.com": prefix = "/api/v1/memo/"
        default: return nil
        }
        let pattern = "^" + prefix + "[a-zA-Z0-9_-]+/[a-zA-Z0-9_-]+/?$"
        guard parts.percentEncodedPath.range(of: pattern, options: .regularExpression) != nil else { return nil }
        return parts.url
    }

    public func save(_ note: QuickCaptureNote, to webhook: URL) async throws {
        guard let url = Self.webhookURL(from: webhook.absoluteString) else { throw FlomoQuickCaptureError.invalidWebhook }
        var request = URLRequest(url: url, timeoutInterval: 20)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(["content": note.text])
        let (body, status) = try await send(request)
        guard (200..<300).contains(status) else { throw FlomoQuickCaptureError.http(status) }
        guard let result = try? JSONDecoder().decode(Response.self, from: body) else {
            throw FlomoQuickCaptureError.unconfirmed
        }
        guard result.code == 0 else { throw FlomoQuickCaptureError.serviceRejected(result.code) }
    }

    private struct Response: Decodable {
        let code: Int
    }
}

private final class FlomoRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}
