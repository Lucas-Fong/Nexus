import Darwin
import Foundation

/// Default authorization for choosing destinations. Existing workflows keep the authorization
/// saved with their own destination, so reconnecting cannot reroute a subsequent write.
public struct FileNotionAuthorizationStore: Sendable {
    private let file: NexusPrivateJSONFile

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
    ) {
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: "notion-authorization.json", expectedUserID: getuid())
    }

    public func load() throws -> String {
        guard let data = try file.load() else { return "" }
        return try JSONDecoder().decode(String.self, from: data)
    }

    public func save(_ token: String) throws {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw NotionCollectionConfigurationStoreError.invalidConfiguration }
        try file.save(JSONEncoder().encode(trimmed))
    }

    public func clear() throws {
        try file.clear()
    }
}
