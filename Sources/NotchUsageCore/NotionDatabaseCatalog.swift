import Foundation

public struct NotionDatabaseChoice: Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let titleProperty: String
    private let urlProperties: [String]

    fileprivate init(id: String, title: String, titleProperty: String, urlProperties: [String]) {
        self.id = id
        self.title = title
        self.titleProperty = titleProperty
        self.urlProperties = urlProperties
    }

    public var collectionChoice: NotionDataSourceChoice? {
        let preferred = ["原链接", "Link", "链接", "URL", "url"]
        guard let link = preferred.first(where: urlProperties.contains) ?? urlProperties.first else { return nil }
        return .init(
            dataSourceID: id,
            title: title,
            titleProperty: titleProperty,
            linkProperty: link,
            originalLinkProperty: urlProperties.contains("原链接") ? "原链接" : ""
        )
    }
}

/// Reads the databases shared with a Notion connection, across every page of search results.
public struct NotionDatabaseCatalog: Sendable {
    private static let endpoint = URL(string: "https://api.notion.com/v1/search")!
    private let transport: any NotionHTTPTransport

    public init(transport: any NotionHTTPTransport = URLSessionNotionHTTPTransport()) {
        self.transport = transport
    }

    public func load(accessToken: String) async throws -> [NotionDatabaseChoice] {
        let token = accessToken.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !token.isEmpty else { throw NotionDataSourceDiscoveryError.missingAuthorization }

        var cursor: String?
        var seenCursors: Set<String> = []
        var choices: [String: NotionDatabaseChoice] = [:]
        repeat {
            try Task.checkCancellation()
            let page = try await fetchPage(token: token, cursor: cursor)
            for choice in page.choices { choices[choice.id] = choice }
            cursor = page.nextCursor
            if let cursor, !seenCursors.insert(cursor).inserted {
                throw NotionDataSourceDiscoveryError.invalidResponse
            }
        } while cursor != nil
        return choices.values.sorted {
            let order = $0.title.localizedStandardCompare($1.title)
            return order == .orderedSame ? $0.id < $1.id : order == .orderedAscending
        }
    }

    private func fetchPage(token: String, cursor: String?) async throws -> (choices: [NotionDatabaseChoice], nextCursor: String?) {
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        request.setValue("2026-03-11", forHTTPHeaderField: "Notion-Version")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        var parameters: [String: Any] = ["page_size": 100, "filter": ["property": "object", "value": "data_source"]]
        if let cursor { parameters["start_cursor"] = cursor }
        request.httpBody = try JSONSerialization.data(withJSONObject: parameters)

        let response: NotionHTTPResponse
        do {
            response = try await transport.send(request)
        } catch {
            throw NotionDataSourceDiscoveryError.transportFailed
        }
        switch response.statusCode {
        case 200..<300: break
        case 401: throw NotionDataSourceDiscoveryError.unauthorized
        case 403: throw NotionDataSourceDiscoveryError.forbidden
        case 429: throw NotionDataSourceDiscoveryError.rateLimited
        default: throw NotionDataSourceDiscoveryError.requestFailed
        }

        guard let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
              let results = object["results"] as? [[String: Any]] else {
            throw NotionDataSourceDiscoveryError.invalidResponse
        }
        let databases = results.compactMap(choice(from:))
        guard object["has_more"] as? Bool == true else { return (databases, nil) }
        guard let next = object["next_cursor"] as? String, !next.isEmpty else {
            throw NotionDataSourceDiscoveryError.invalidResponse
        }
        return (databases, next)
    }

    private func choice(from result: [String: Any]) -> NotionDatabaseChoice? {
        guard result["object"] as? String == "data_source", result["in_trash"] as? Bool != true,
              let rawID = result["id"] as? String,
              let id = NotionCollectionConfiguration.dataSourceID(from: rawID),
              let properties = result["properties"] as? [String: Any] else { return nil }
        let types = properties.compactMapValues { ($0 as? [String: Any])?["type"] as? String }
        guard let titleProperty = types.first(where: { $0.value == "title" })?.key else { return nil }
        let title = ((result["title"] as? [[String: Any]]) ?? [])
            .compactMap { $0["plain_text"] as? String }
            .joined()
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty else { return nil }
        let urlProperties = types.filter { $0.value == "url" }.keys.sorted()
        return .init(id: id, title: title, titleProperty: titleProperty, urlProperties: urlProperties)
    }
}
