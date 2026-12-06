import Foundation

/// Caches the read-only metadata required by both Notion creation actions for the active app
/// session. The cache is keyed by the complete configuration, so a changed token, data source,
/// or title property must be prepared again before Nexus sends a create-page request.
public protocol NotionPageCreationMetadataCaching: Sendable {
    func prewarm(configuration: NotionMeetingNotesConfiguration) async
    func templateID(
        for purpose: NotionDataSourceTemplatePurpose,
        configuration: NotionMeetingNotesConfiguration
    ) async throws -> String
}

public actor NotionPageCreationMetadataCache: NotionPageCreationMetadataCaching {
    private let transport: any NotionHTTPTransport
    private let templateResolver: any NotionDataSourceTemplateResolving
    private var cachedMetadata: [ConfigurationKey: Metadata] = [:]
    private var inFlightMetadata: [ConfigurationKey: Task<Metadata, Error>] = [:]

    public init(
        transport: any NotionHTTPTransport = URLSessionNotionHTTPTransport(),
        templateResolver: (any NotionDataSourceTemplateResolving)? = nil
    ) {
        self.transport = transport
        self.templateResolver = templateResolver ?? NotionDataSourceTemplateResolver(transport: transport)
    }

    public func prewarm(configuration: NotionMeetingNotesConfiguration) async {
        _ = try? await metadata(for: configuration)
    }

    public func templateID(
        for purpose: NotionDataSourceTemplatePurpose,
        configuration: NotionMeetingNotesConfiguration
    ) async throws -> String {
        let metadata = try await metadata(for: configuration)
        guard let templateID = metadata.templateIDs.templateID(for: purpose) else {
            throw NotionMeetingNotesPageCreationError.templateNotFound
        }
        return templateID
    }

    private func metadata(for configuration: NotionMeetingNotesConfiguration) async throws -> Metadata {
        guard configuration.isReady else {
            throw NotionMeetingNotesPageCreationError.invalidConfiguration
        }
        let key = ConfigurationKey(configuration: configuration)
        if let metadata = cachedMetadata[key] {
            return metadata
        }
        if let task = inFlightMetadata[key] {
            return try await task.value
        }

        let transport = transport
        let templateResolver = templateResolver
        let task = Task.detached(priority: .utility) {
            try await Self.loadMetadata(
                configuration: configuration,
                transport: transport,
                templateResolver: templateResolver
            )
        }
        inFlightMetadata[key] = task
        do {
            let metadata = try await task.value
            inFlightMetadata[key] = nil
            cachedMetadata[key] = metadata
            return metadata
        } catch {
            inFlightMetadata[key] = nil
            throw error
        }
    }

    private static func loadMetadata(
        configuration: NotionMeetingNotesConfiguration,
        transport: any NotionHTTPTransport,
        templateResolver: any NotionDataSourceTemplateResolving
    ) async throws -> Metadata {
        try await validateTitleProperty(in: configuration, transport: transport)
        let templateIDs = try await templateResolver.templateIDs(configuration: configuration)
        return .init(templateIDs: templateIDs)
    }

    private static func validateTitleProperty(
        in configuration: NotionMeetingNotesConfiguration,
        transport: any NotionHTTPTransport
    ) async throws {
        var components = URLComponents(string: "https://api.notion.com")!
        components.path = "/v1/data_sources/\(configuration.dataSourceID)"
        guard let url = components.url else {
            throw NotionMeetingNotesPageCreationError.invalidConfiguration
        }

        var request = URLRequest(url: url)
        request.httpMethod = "GET"
        request.timeoutInterval = 30
        request.setValue("Bearer \(configuration.token)", forHTTPHeaderField: "Authorization")
        request.setValue("2026-03-11", forHTTPHeaderField: "Notion-Version")
        let response = try await send(request, transport: transport)
        guard let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
              let properties = object["properties"] as? [String: Any],
              (properties[configuration.titleProperty] as? [String: Any])?["type"] as? String == "title" else {
            throw NotionMeetingNotesPageCreationError.invalidSchema
        }
    }

    private static func send(
        _ request: URLRequest,
        transport: any NotionHTTPTransport
    ) async throws -> NotionHTTPResponse {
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

private struct Metadata: Sendable {
    let templateIDs: NotionDataSourceTemplateIDs
}

private struct ConfigurationKey: Hashable, Sendable {
    let token: String
    let dataSourceID: String
    let titleProperty: String

    init(configuration: NotionMeetingNotesConfiguration) {
        token = configuration.token
        dataSourceID = configuration.dataSourceID
        titleProperty = configuration.titleProperty
    }
}
