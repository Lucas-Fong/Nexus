import Foundation

public struct NotionDataSourceChoice: Identifiable, Equatable, Sendable {
    public let dataSourceID: String
    public let title: String
    public let titleProperty: String
    public let linkProperty: String
    public let originalLinkProperty: String

    public var id: String { dataSourceID }

    public init(
        dataSourceID: String,
        title: String,
        titleProperty: String,
        linkProperty: String,
        originalLinkProperty: String
    ) {
        self.dataSourceID = dataSourceID
        self.title = title
        self.titleProperty = titleProperty
        self.linkProperty = linkProperty
        self.originalLinkProperty = originalLinkProperty
    }
}

public enum NotionDataSourceDiscoveryError: Error, Equatable, Sendable {
    case missingAuthorization
    case unauthorized
    case forbidden
    case rateLimited
    case requestFailed
    case invalidResponse
    case transportFailed
}

public protocol NotionDataSourceDiscovering: Sendable {
    func discover(accessToken: String) async throws -> [NotionDataSourceChoice]
}

/// Narrows the shared database catalog to sources that can store collected links.
public struct NotionDataSourceDiscoverer: NotionDataSourceDiscovering, Sendable {
    private let catalog: NotionDatabaseCatalog

    public init(transport: any NotionHTTPTransport = URLSessionNotionHTTPTransport()) {
        catalog = .init(transport: transport)
    }

    public func discover(accessToken: String) async throws -> [NotionDataSourceChoice] {
        try await catalog.load(accessToken: accessToken).compactMap(\.collectionChoice)
    }
}
