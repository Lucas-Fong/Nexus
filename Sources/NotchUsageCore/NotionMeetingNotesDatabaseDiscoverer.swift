import Foundation

public struct NotionMeetingNotesDatabaseChoice: Identifiable, Equatable, Sendable {
    public let dataSourceID: String
    public let title: String
    public let titleProperty: String

    public var id: String { dataSourceID }

    public init(dataSourceID: String, title: String, titleProperty: String) {
        self.dataSourceID = dataSourceID
        self.title = title
        self.titleProperty = titleProperty
    }
}

public protocol NotionMeetingNotesDatabaseDiscovering: Sendable {
    func discover(accessToken: String) async throws -> [NotionMeetingNotesDatabaseChoice]
}

/// Notes and meeting records only require a title property.
public struct NotionMeetingNotesDatabaseDiscoverer: NotionMeetingNotesDatabaseDiscovering, Sendable {
    private let catalog: NotionDatabaseCatalog

    public init(transport: any NotionHTTPTransport = URLSessionNotionHTTPTransport()) {
        catalog = .init(transport: transport)
    }

    public func discover(accessToken: String) async throws -> [NotionMeetingNotesDatabaseChoice] {
        try await catalog.load(accessToken: accessToken).map {
            .init(dataSourceID: $0.id, title: $0.title, titleProperty: $0.titleProperty)
        }
    }
}
