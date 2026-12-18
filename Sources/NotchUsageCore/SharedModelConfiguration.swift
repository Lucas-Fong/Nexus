import Foundation

public enum SharedModelProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case deepSeek
    case openAI
    case custom

    public var id: Self { self }

    public var title: String {
        switch self {
        case .deepSeek: "DeepSeek"
        case .openAI: "OpenAI（GPT）"
        case .custom: "自定义兼容接口"
        }
    }

    fileprivate var presetBaseURL: String? {
        switch self {
        case .deepSeek: "https://api.deepseek.com"
        case .openAI: "https://api.openai.com/v1"
        case .custom: nil
        }
    }
}

public struct SharedModelConnection: Equatable, Sendable {
    public let provider: SharedModelProvider
    public let baseURL: String
    public let endpoint: URL
    public let apiKey: String?

    public var modelsEndpoint: URL {
        endpoint.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("models")
    }

    public init(
        provider: SharedModelProvider,
        baseURL: String,
        apiKey: String,
        reusing previous: Self? = nil
    ) throws {
        let address = provider.presetBaseURL ?? baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        let endpoint = try Self.completionEndpoint(for: address)
        let enteredKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        let savedKey = previous?.endpoint == endpoint ? previous?.apiKey : nil
        let key = enteredKey.isEmpty ? savedKey : enteredKey
        if let key, key.rangeOfCharacter(from: .controlCharacters) != nil {
            throw SharedModelError.invalidKey
        }
        if provider != .custom, key == nil {
            throw SharedModelError.missingKey
        }
        self.provider = provider
        self.baseURL = address
        self.endpoint = endpoint
        self.apiKey = key
    }

    private static func completionEndpoint(for address: String) throws -> URL {
        guard var components = URLComponents(string: address),
              let scheme = components.scheme?.lowercased(),
              let host = components.host?.lowercased(), !host.isEmpty,
              components.user == nil, components.password == nil,
              components.query == nil, components.fragment == nil,
              (1...65535).contains(components.port ?? 443)
        else { throw SharedModelError.invalidAddress }

        let loopback = ["localhost", "127.0.0.1", "::1", "[::1]"].contains(host)
        guard scheme == "https" || (scheme == "http" && loopback) else {
            throw SharedModelError.invalidAddress
        }
        components.scheme = scheme
        components.host = host
        var path = components.percentEncodedPath
        while path.hasSuffix("/") { path.removeLast() }
        if !path.hasSuffix("/chat/completions") { path += "/chat/completions" }
        components.percentEncodedPath = path
        guard let endpoint = components.url else { throw SharedModelError.invalidAddress }
        return endpoint
    }
}

public struct SharedModelConfiguration: Equatable, Sendable {
    public let connection: SharedModelConnection
    public let model: String

    public var provider: SharedModelProvider { connection.provider }
    public var baseURL: String { connection.baseURL }
    public var endpoint: URL { connection.endpoint }
    public var apiKey: String? { connection.apiKey }

    public init(connection: SharedModelConnection, model: String) throws {
        let model = model.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !model.isEmpty else { throw SharedModelError.missingModel }
        self.connection = connection
        self.model = model
    }

    public init(
        provider: SharedModelProvider,
        baseURL: String,
        model: String,
        apiKey: String,
        reusing previous: Self? = nil
    ) throws {
        let connection = try SharedModelConnection(
            provider: provider, baseURL: baseURL, apiKey: apiKey, reusing: previous?.connection
        )
        try self.init(connection: connection, model: model)
    }
}

public struct SharedModelConfigurationStore: Sendable {
    public let fileURL: URL

    public init(directory: URL? = nil) {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // Reuse the existing file so upgrades keep credentials without copying them.
        let directory = directory ?? NexusEdition.current.dataDirectory(in: support)
            .appendingPathComponent("ChatModel", isDirectory: true)
        fileURL = directory.appendingPathComponent("configuration.json")
    }

    public func load() -> SharedModelConfiguration? {
        guard let data = try? Data(contentsOf: fileURL),
              let saved = try? JSONDecoder().decode(StoredConfiguration.self, from: data)
        else { return nil }
        return try? SharedModelConfiguration(
            provider: saved.provider, baseURL: saved.baseURL, model: saved.model, apiKey: saved.apiKey ?? ""
        )
    }

    public func save(_ configuration: SharedModelConfiguration) throws {
        let directory = fileURL.deletingLastPathComponent()
        let manager = FileManager.default
        try manager.createDirectory(at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        try manager.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path)
        let saved = StoredConfiguration(
            provider: configuration.provider, baseURL: configuration.baseURL,
            model: configuration.model, apiKey: configuration.apiKey
        )
        try JSONEncoder().encode(saved).write(to: fileURL, options: .atomic)
        try manager.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
    }

    public func remove() throws {
        do {
            try FileManager.default.removeItem(at: fileURL)
        } catch let error as CocoaError where error.code == .fileNoSuchFile {
            return
        }
    }

    private struct StoredConfiguration: Codable {
        let provider: SharedModelProvider
        let baseURL: String
        let model: String
        let apiKey: String?
    }
}
