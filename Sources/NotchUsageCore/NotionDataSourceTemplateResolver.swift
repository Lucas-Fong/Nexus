import Foundation

public enum NotionDataSourceTemplatePurpose: Sendable {
    case meetingRecord
    case newTask

    /// The card uses the same visual language as the selected Notion template without
    /// overriding the page icon that Notion applies from that template.
    public var cardSymbolName: String {
        switch self {
        case .meetingRecord: "person.2.badge.plus"
        case .newTask: "checkmark.square"
        }
    }
}

public protocol NotionDataSourceTemplateResolving: Sendable {
    func templateID(
        for purpose: NotionDataSourceTemplatePurpose,
        configuration: NotionMeetingNotesConfiguration
    ) async throws -> String

    func templateIDs(
        configuration: NotionMeetingNotesConfiguration
    ) async throws -> NotionDataSourceTemplateIDs
}

public struct NotionDataSourceTemplateIDs: Equatable, Sendable {
    public let meetingRecord: String?
    public let newTask: String?

    public init(meetingRecord: String?, newTask: String?) {
        self.meetingRecord = meetingRecord
        self.newTask = newTask
    }

    public func templateID(for purpose: NotionDataSourceTemplatePurpose) -> String? {
        switch purpose {
        case .meetingRecord: meetingRecord
        case .newTask: newTask
        }
    }
}

/// Resolves the two Nexus creation actions to their deliberately named templates. This avoids
/// treating the data source's one mutable default template as the routing mechanism.
public struct NotionDataSourceTemplateResolver: NotionDataSourceTemplateResolving, Sendable {
    private static let apiBaseURL = URL(string: "https://api.notion.com")!
    private static let version = "2026-03-11"
    private static let pageSize = 100

    private let transport: any NotionHTTPTransport

    public init(transport: any NotionHTTPTransport = URLSessionNotionHTTPTransport()) {
        self.transport = transport
    }

    public func templateID(
        for purpose: NotionDataSourceTemplatePurpose,
        configuration: NotionMeetingNotesConfiguration
    ) async throws -> String {
        guard configuration.isReady else {
            throw NotionMeetingNotesPageCreationError.invalidConfiguration
        }
        let templates = try await listTemplates(configuration: configuration)
        guard let template = templates.first(where: { matches($0, purpose: purpose) }) else {
            throw NotionMeetingNotesPageCreationError.templateNotFound
        }
        return template.id
    }

    /// Resolves both creation templates with one template-list request. The result deliberately
    /// keeps each ID optional so a missing unrelated template does not prevent the valid action
    /// from reporting its own targeted `templateNotFound` error.
    public func templateIDs(
        configuration: NotionMeetingNotesConfiguration
    ) async throws -> NotionDataSourceTemplateIDs {
        guard configuration.isReady else {
            throw NotionMeetingNotesPageCreationError.invalidConfiguration
        }
        let templates = try await listTemplates(configuration: configuration)
        return .init(
            meetingRecord: templates.first(where: { matches($0, purpose: .meetingRecord) })?.id,
            newTask: templates.first(where: { matches($0, purpose: .newTask) })?.id
        )
    }

    private func listTemplates(
        configuration: NotionMeetingNotesConfiguration
    ) async throws -> [NotionDataSourceTemplate] {
        var cursor: String?
        var seenCursors = Set<String>()
        var templates: [NotionDataSourceTemplate] = []

        while true {
            var components = URLComponents(url: Self.apiBaseURL, resolvingAgainstBaseURL: false)!
            components.path = "/v1/data_sources/\(configuration.dataSourceID)/templates"
            var queryItems = [URLQueryItem(name: "page_size", value: "\(Self.pageSize)")]
            if let cursor {
                queryItems.append(URLQueryItem(name: "start_cursor", value: cursor))
            }
            components.queryItems = queryItems
            guard let url = components.url else {
                throw NotionMeetingNotesPageCreationError.invalidConfiguration
            }

            let response = try await send(url: url, configuration: configuration)
            let page = try templatePage(from: response.body)
            templates += page.templates
            guard page.hasMore else { return templates }
            guard let nextCursor = page.nextCursor,
                  seenCursors.insert(nextCursor).inserted else {
                throw NotionMeetingNotesPageCreationError.malformedResponse
            }
            cursor = nextCursor
        }
    }

    private func send(
        url: URL,
        configuration: NotionMeetingNotesConfiguration
    ) async throws -> NotionHTTPResponse {
        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue("Bearer \(configuration.token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.version, forHTTPHeaderField: "Notion-Version")

        let response: NotionHTTPResponse
        do {
            response = try await transport.send(request)
        } catch {
            throw NotionMeetingNotesPageCreationError.transportFailed
        }
        guard (200..<300).contains(response.statusCode) else {
            switch response.statusCode {
            case 401: throw NotionMeetingNotesPageCreationError.unauthorized
            case 403: throw NotionMeetingNotesPageCreationError.forbidden
            case 429: throw NotionMeetingNotesPageCreationError.rateLimited
            default: throw NotionMeetingNotesPageCreationError.requestFailed
            }
        }
        return response
    }

    private func templatePage(from data: Data) throws -> NotionDataSourceTemplatePage {
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTemplates = object["templates"] as? [[String: Any]],
              let hasMore = object["has_more"] as? Bool else {
            throw NotionMeetingNotesPageCreationError.malformedResponse
        }

        let templates = try rawTemplates.map { item -> NotionDataSourceTemplate in
            guard let rawID = item["id"] as? String,
                  let id = NotionCollectionConfiguration.dataSourceID(from: rawID),
                  let name = item["name"] as? String,
                  let isDefault = item["is_default"] as? Bool else {
                throw NotionMeetingNotesPageCreationError.malformedResponse
            }
            return .init(id: id, name: name, isDefault: isDefault)
        }

        let nextCursor = object["next_cursor"] as? String
        if hasMore, nextCursor?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty != false {
            throw NotionMeetingNotesPageCreationError.malformedResponse
        }
        return .init(templates: templates, hasMore: hasMore, nextCursor: nextCursor)
    }

    private func matches(
        _ template: NotionDataSourceTemplate,
        purpose: NotionDataSourceTemplatePurpose
    ) -> Bool {
        switch purpose {
        case .meetingRecord:
            ["会议记录 @now", "会议记录 @现在"].contains(normalizedName(template.name))
        case .newTask:
            ["new task", "新任务"].contains(normalizedName(template.name))
        }
    }

    private func normalizedName(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .diacriticInsensitive], locale: Locale(identifier: "en_US_POSIX"))
    }
}

private struct NotionDataSourceTemplate: Sendable {
    let id: String
    let name: String
    let isDefault: Bool
}

private struct NotionDataSourceTemplatePage: Sendable {
    let templates: [NotionDataSourceTemplate]
    let hasMore: Bool
    let nextCursor: String?
}
