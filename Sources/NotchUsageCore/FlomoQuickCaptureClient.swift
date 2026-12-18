import AppKit
import Foundation

public enum FlomoQuickCaptureError: LocalizedError, Equatable, Sendable {
    case invalidWebhook
    case webhookRejected
    case membershipRequired
    case http(Int)
    case serviceRejected(Int)
    case unconfirmed
    case imagesUnsupported

    public var errorDescription: String? {
        switch self {
        case .invalidWebhook:
            "请在「工具 → Flomo」配置完整的记录 API 链接。"
        case .webhookRejected:
            "Flomo 未能验证记录 API。请从 Flomo 网页版重新复制专属链接。"
        case .membershipRequired:
            "这个 Flomo 账号暂无记录 API 权限。此功能需要 PRO 或 MAX 会员。"
        case .imagesUnsupported:
            "Flomo 记录 API 仅支持文字。要保存图片，请在「\(PopupWorkspaceSettingsSection.notes.rawValue)」中将速记改存到 Notion、飞书或 Obsidian。"
        case let .http(status) where (400..<500).contains(status):
            "Flomo 拒绝了请求（HTTP \(status)）。请在「工具 → Flomo」检查记录 API。"
        case let .serviceRejected(code):
            "Flomo 拒绝了请求（\(code)）。"
        case .http, .unconfirmed:
            "Flomo 保存状态未确认。请先检查 Flomo 笔记后再重试。"
        }
    }
}

@MainActor
public enum FlomoWebhookPasteboard {
    public static func read(from pasteboard: NSPasteboard) -> URL? {
        for type: NSPasteboard.PasteboardType in [.string, .URL] {
            if let value = pasteboard.string(forType: type),
               let url = FlomoQuickCaptureClient.webhookURL(from: value) {
                return url
            }
        }
        return nil
    }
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
        guard note.images.isEmpty else { throw FlomoQuickCaptureError.imagesUnsupported }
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
        guard result.code == 0 else {
            switch result.message?.trimmingCharacters(in: .whitespacesAndNewlines) {
            case "API 地址验证失败": throw FlomoQuickCaptureError.webhookRejected
            case "API 为 PRO 用户限定功能": throw FlomoQuickCaptureError.membershipRequired
            default: throw FlomoQuickCaptureError.serviceRejected(result.code)
            }
        }
    }

    private struct Response: Decodable {
        let code: Int
        let message: String?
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
