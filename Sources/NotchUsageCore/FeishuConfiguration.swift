import Foundation

public enum WorkspaceNotesProvider: String, Codable, CaseIterable, Sendable {
    case notion
    case feishu

    public var title: String { self == .notion ? "Notion" : "飞书" }
}

public struct FeishuTableLink: Sendable {
    let token: String
    public let tableID: String
    public let isWiki: Bool

    public init?(_ text: String) {
        guard let url = FeishuResourceLink(text) else { return nil }
        let parts = url.path
        let tableIDs = url.components.queryItems?.filter { $0.name == "table" } ?? []
        guard parts.count == 2, ["base", "wiki"].contains(parts[0]),
              FeishuResourceLink.isToken(parts[1]), tableIDs.count == 1,
              let tableID = tableIDs.first?.value, FeishuResourceLink.isToken(tableID),
              tableID.hasPrefix("tbl"), tableID.count > 3 else { return nil }
        token = parts[1]
        self.tableID = tableID
        isWiki = parts[0] == "wiki"
    }
}

public struct FeishuFolderLink: Sendable {
    public let token: String
    let host: String

    public init?(_ text: String) {
        guard let url = FeishuResourceLink(text), url.path.count == 3,
              url.path[0] == "drive", url.path[1] == "folder",
              FeishuResourceLink.isToken(url.path[2]) else { return nil }
        token = url.path[2]
        host = url.host
    }
}

struct FeishuResourceLink {
    let components: URLComponents
    let host: String
    let path: [String]

    init?(_ text: String) {
        guard let components = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
              components.scheme?.lowercased() == "https",
              components.port == nil, components.user == nil, components.password == nil,
              let host = components.host?.lowercased(),
              host == "feishu.cn" || host.hasSuffix(".feishu.cn") else { return nil }
        self.components = components
        self.host = host
        self.path = components.percentEncodedPath.split(separator: "/").map(String.init)
    }

    static func isToken(_ token: String) -> Bool {
        (1...128).contains(token.utf8.count) && token.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 95 || $0 == 45
        }
    }
}

public struct FeishuConfiguration: Codable, Equatable, Sendable {
    public let appID: String
    public let appSecret: String
    public let tableURL: String
    public let folderURL: String

    public init(appID: String, appSecret: String, tableURL: String, folderURL: String) {
        self.appID = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        self.appSecret = appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        self.tableURL = tableURL.trimmingCharacters(in: .whitespacesAndNewlines)
        self.folderURL = folderURL.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    public var hasCredentials: Bool {
        appID.hasPrefix("cli_") && FeishuResourceLink.isToken(appID) && !appSecret.isEmpty
    }

    public var collectionEnabled: Bool { hasCredentials && FeishuTableLink(tableURL) != nil }
    public var notesEnabled: Bool { hasCredentials && FeishuFolderLink(folderURL) != nil }
}

public struct FileFeishuConfigurationStore: Sendable {
    private let file: NexusPrivateJSONFile

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    ) {
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: "feishu.json", expectedUserID: getuid())
    }

    public func load() throws -> FeishuConfiguration? {
        guard let data = try file.load() else { return nil }
        return try JSONDecoder().decode(FeishuConfiguration.self, from: data)
    }

    public func save(_ configuration: FeishuConfiguration) throws {
        try file.save(JSONEncoder().encode(configuration))
    }

    public func clear() throws { try file.clear() }
}
