import Foundation

public protocol NotionNotePageCreating: Sendable {
    func createPage(configuration: NotionMeetingNotesConfiguration, title: String) async throws -> URL
}

/// Creates a page from the configured New task template in the existing Notion data source.
public struct NotionNotePageCreator: NotionNotePageCreating, Sendable {
    private static let apiBaseURL = URL(string: "https://api.notion.com")!
    private static let version = "2026-03-11"

    private let transport: any NotionHTTPTransport
    private let metadataCache: any NotionPageCreationMetadataCaching

    public init(
        transport: any NotionHTTPTransport = URLSessionNotionHTTPTransport(),
        templateResolver: (any NotionDataSourceTemplateResolving)? = nil,
        metadataCache: (any NotionPageCreationMetadataCaching)? = nil
    ) {
        self.transport = transport
        let resolvedTemplateResolver = templateResolver ?? NotionDataSourceTemplateResolver(transport: transport)
        self.metadataCache = metadataCache ?? NotionPageCreationMetadataCache(
            transport: transport,
            templateResolver: resolvedTemplateResolver
        )
    }

    public func createPage(configuration: NotionMeetingNotesConfiguration, title: String) async throws -> URL {
        guard configuration.isReady,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NotionMeetingNotesPageCreationError.invalidConfiguration
        }
        let templateID = try await metadataCache.templateID(
            for: .newTask,
            configuration: configuration
        )
        let response = try await send(
            method: "POST",
            path: "/v1/pages",
            configuration: configuration,
            body: [
                "parent": [
                    "type": "data_source_id",
                    "data_source_id": configuration.dataSourceID
                ],
                "template": [
                    "type": "template_id",
                    "template_id": templateID
                ],
                "properties": [
                    configuration.titleProperty: [
                        "title": [[
                            "type": "text",
                            "text": ["content": title]
                        ]]
                    ]
                ]
            ]
        )
        guard let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
              object["object"] as? String == "page",
              let rawURL = object["url"] as? String,
              let pageURL = NotionMeetingNotesURLValidator.pageURL(from: rawURL) else {
            throw NotionMeetingNotesPageCreationError.malformedResponse
        }
        return pageURL
    }

    private func send(
        method: String,
        path: String,
        configuration: NotionMeetingNotesConfiguration,
        body: [String: Any]? = nil
    ) async throws -> NotionHTTPResponse {
        var components = URLComponents(url: Self.apiBaseURL, resolvingAgainstBaseURL: false)!
        components.path = path
        guard let url = components.url else { throw NotionMeetingNotesPageCreationError.invalidConfiguration }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("Bearer \(configuration.token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.version, forHTTPHeaderField: "Notion-Version")
        if let body {
            do {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            } catch {
                throw NotionMeetingNotesPageCreationError.invalidConfiguration
            }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }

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
}
