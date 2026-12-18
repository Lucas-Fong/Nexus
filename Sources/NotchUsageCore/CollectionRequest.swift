import Darwin
import Foundation

public enum CollectionSubmissionResult: Equatable, Sendable {
    case submitted(domain: String)
    case savedToNotion
    case savedToObsidian(externalImageCount: Int)
    case savedToFeishu(linkOnly: Bool)
    case savedLinkOnly
    case notConfigured
    case invalidLink
    case inProgress
    case unconfirmed
    case failed
    case failedWithMessage(String)
}

public struct CollectionSubmission: Sendable {
    public enum Target: Equatable, Sendable {
        case unconfigured
        case cubox(CollectionConfiguration)
        case notion(NotionCollectionConfiguration)
        case feishu(FeishuConfiguration)
        case obsidian(ObsidianCollectionConfiguration)
    }

    public let sourceText: String
    public let target: Target

    public init(sourceText: String, target: Target) {
        self.sourceText = sourceText
        self.target = target
    }

    public var queueURLKey: String? {
        guard var components = URLComponents(string: sourceText.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased() else { return nil }

        components.scheme = scheme
        components.host = host
        if scheme == "https", components.port == 443 {
            components.port = nil
        }
        if components.percentEncodedPath.isEmpty {
            components.percentEncodedPath = "/"
        }
        return components.string
    }
}

public struct CollectionHTTPResponse: Sendable {
    public let statusCode: Int

    public init(statusCode: Int) {
        self.statusCode = statusCode
    }
}

public enum CollectionHTTPTransportError: Error, Sendable {
    case invalidResponse
}

public protocol CollectionHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> CollectionHTTPResponse
}

public struct URLSessionCollectionHTTPTransport: CollectionHTTPTransport, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> CollectionHTTPResponse {
        let (_, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw CollectionHTTPTransportError.invalidResponse
        }
        return .init(statusCode: httpResponse.statusCode)
    }
}

public actor CollectionSubmissionService {
    private let configurationStore: any CollectionConfigurationStoring
    private let transport: any CollectionHTTPTransport
    private var isSubmitting = false

    public init(
        configurationStore: any CollectionConfigurationStoring = FileCollectionConfigurationStore(),
        transport: any CollectionHTTPTransport = URLSessionCollectionHTTPTransport()
    ) {
        self.configurationStore = configurationStore
        self.transport = transport
    }

    public func submit(sourceText: String) async -> CollectionSubmissionResult {
        await submit(sourceText: sourceText, configuration: try? configurationStore.load())
    }

    public func submit(sourceText: String, configuration: CollectionConfiguration?) async -> CollectionSubmissionResult {
        guard !Task.isCancelled else { return .unconfirmed }
        guard !isSubmitting else { return .inProgress }
        guard let source = CollectionURLValidator.source(from: sourceText) else { return .invalidLink }
        guard let configuration,
              let endpoint = CollectionURLValidator.endpoint(from: configuration.apiURL) else {
            return .notConfigured
        }

        let request: URLRequest
        do {
            request = try Self.makeRequest(endpoint: endpoint, sourceURL: source.url, folder: configuration.folder)
        } catch {
            return .notConfigured
        }

        isSubmitting = true
        defer { isSubmitting = false }
        do {
            let response = try await transport.send(request)
            guard !Task.isCancelled else { return .unconfirmed }
            return (200..<300).contains(response.statusCode) ? .submitted(domain: source.domain) : .failed
        } catch is CancellationError {
            return .unconfirmed
        } catch {
            return .unconfirmed
        }
    }

    private static func makeRequest(endpoint: URL, sourceURL: URL, folder: String?) throws -> URLRequest {
        let payload = CollectionRequestPayload(
            type: "url",
            content: sourceURL.absoluteString,
            folder: folder?.trimmingCharacters(in: .whitespacesAndNewlines)
        )
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(payload)
        request.timeoutInterval = 30
        return request
    }
}

private struct CollectionRequestPayload: Encodable {
    let type: String
    let content: String
    let folder: String?

    init(type: String, content: String, folder: String?) {
        self.type = type
        self.content = content
        self.folder = folder?.isEmpty == false ? folder : nil
    }
}

enum CollectionURLValidator {
    struct Source {
        let url: URL
        let domain: String
    }

    static func endpoint(from text: String) -> URL? {
        parseAbsoluteHTTPSURL(text, requirePublicHost: true)?.url
    }

    static func source(from text: String) -> Source? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              let parsed = parseAbsoluteHTTPSURL(trimmed, requirePublicHost: true) else {
            return nil
        }
        return .init(url: parsed.url, domain: parsed.host)
    }

    private static func parseAbsoluteHTTPSURL(_ text: String, requirePublicHost: Bool) -> (url: URL, host: String)? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "https",
              components.user == nil,
              components.password == nil,
              let host = components.host?.lowercased(),
              !host.isEmpty,
              let url = components.url,
              url.isFileURL == false else {
            return nil
        }
        guard !requirePublicHost || isPublicHost(host) else { return nil }
        return (url, host)
    }

    private static func isPublicHost(_ host: String) -> Bool {
        let normalized = host.trimmingCharacters(in: CharacterSet(charactersIn: "[]")).trimmingCharacters(in: CharacterSet(charactersIn: "."))
        guard !normalized.isEmpty,
              normalized != "localhost",
              !normalized.hasSuffix(".localhost") else {
            return false
        }
        if let ipv4 = ipv4Address(normalized) {
            return !isPrivate(ipv4: ipv4)
        }
        if let ipv6 = ipv6Address(normalized) {
            return !isPrivate(ipv6: ipv6)
        }
        return true
    }

    private static func ipv4Address(_ host: String) -> UInt32? {
        var address = in_addr()
        guard inet_pton(AF_INET, host, &address) == 1 else { return nil }
        return UInt32(bigEndian: address.s_addr)
    }

    private static func ipv6Address(_ host: String) -> [UInt8]? {
        var address = in6_addr()
        guard inet_pton(AF_INET6, host, &address) == 1 else { return nil }
        return withUnsafeBytes(of: &address) { Array($0) }
    }

    private static func isPrivate(ipv4 value: UInt32) -> Bool {
        let first = UInt8((value >> 24) & 0xff)
        let second = UInt8((value >> 16) & 0xff)
        return first == 0 || first == 10 || first == 127 ||
            (first == 169 && second == 254) ||
            (first == 172 && (16...31).contains(second)) ||
            (first == 192 && second == 168)
    }

    private static func isPrivate(ipv6 bytes: [UInt8]) -> Bool {
        guard bytes.count == 16 else { return true }
        let isLoopback = bytes.dropLast().allSatisfy { $0 == 0 } && bytes.last == 1
        let isUniqueLocal = (bytes[0] & 0xfe) == 0xfc
        let isLinkLocal = bytes[0] == 0xfe && (bytes[1] & 0xc0) == 0x80
        let isIPv4Mapped = bytes.prefix(10).allSatisfy { $0 == 0 } && bytes[10] == 0xff && bytes[11] == 0xff
        if isIPv4Mapped {
            let mapped = bytes[12...15].reduce(UInt32(0)) { ($0 << 8) | UInt32($1) }
            return isPrivate(ipv4: mapped)
        }
        return isLoopback || isUniqueLocal || isLinkLocal
    }
}

public enum CollectionURLValidation {
    /// WeChat still shares some article links with an HTTP scheme. Upgrade them before capture.
    public static func webCollectionInputURL(_ text: String) -> URL? {
        if let source = CollectionURLValidator.source(from: text) { return source.url }

        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.rangeOfCharacter(from: .whitespacesAndNewlines) == nil,
              var components = URLComponents(string: trimmed),
              components.scheme?.lowercased() == "http",
              components.host?.lowercased() == "mp.weixin.qq.com",
              components.port == nil || components.port == 80,
              components.percentEncodedPath.range(of: #"^/s(?:/[A-Za-z0-9_-]+)?/?$"#, options: .regularExpression) != nil else {
            return nil
        }

        components.scheme = "https"
        components.port = nil
        guard let upgraded = components.string else { return nil }
        return CollectionURLValidator.source(from: upgraded)?.url
    }

    public static func isPublicHTTPSLink(_ text: String) -> Bool {
        CollectionURLValidator.source(from: text) != nil
    }
}
