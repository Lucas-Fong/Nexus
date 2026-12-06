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

/// Discovers any shared data source with a title field. Meeting records need no link or URL
/// property, unlike web collection records.
public struct NotionMeetingNotesDatabaseDiscoverer: NotionMeetingNotesDatabaseDiscovering, Sendable {
    private static let apiURL = URL(string: "https://api.notion.com/v1/search")!
    private static let version = "2026-03-11"

    private let transport: any NotionHTTPTransport

    public init(transport: any NotionHTTPTransport = URLSessionNotionHTTPTransport()) {
        self.transport = transport
    }

    public func discover(accessToken: String) async throws -> [NotionMeetingNotesDatabaseChoice] {
        let token = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw NotionDataSourceDiscoveryError.missingAuthorization }

        var request = URLRequest(url: Self.apiURL)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.version, forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try? JSONSerialization.data(withJSONObject: [
            "page_size": 100,
            "filter": ["property": "object", "value": "data_source"]
        ])
        guard request.httpBody != nil else { throw NotionDataSourceDiscoveryError.invalidResponse }

        let response: NotionHTTPResponse
        do {
            response = try await transport.send(request)
        } catch {
            throw NotionDataSourceDiscoveryError.transportFailed
        }
        guard (200..<300).contains(response.statusCode) else {
            switch response.statusCode {
            case 401: throw NotionDataSourceDiscoveryError.unauthorized
            case 403: throw NotionDataSourceDiscoveryError.forbidden
            case 429: throw NotionDataSourceDiscoveryError.rateLimited
            default: throw NotionDataSourceDiscoveryError.requestFailed
            }
        }
        guard let responseObject = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
              let results = responseObject["results"] as? [[String: Any]] else {
            throw NotionDataSourceDiscoveryError.invalidResponse
        }
        return results.compactMap(choice(from:)).sorted {
            $0.title.localizedStandardCompare($1.title) == .orderedAscending
        }
    }

    private func choice(from result: [String: Any]) -> NotionMeetingNotesDatabaseChoice? {
        guard result["object"] as? String == "data_source",
              let rawID = result["id"] as? String,
              let dataSourceID = NotionCollectionConfiguration.dataSourceID(from: rawID),
              let properties = result["properties"] as? [String: Any],
              let titleProperty = properties.first(where: { propertyType($0.value) == "title" })?.key else {
            return nil
        }
        let title = ((result["title"] as? [[String: Any]]) ?? [])
            .compactMap { $0["plain_text"] as? String }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        return .init(dataSourceID: dataSourceID, title: title, titleProperty: titleProperty)
    }

    private func propertyType(_ value: Any?) -> String? {
        (value as? [String: Any])?["type"] as? String
    }
}
