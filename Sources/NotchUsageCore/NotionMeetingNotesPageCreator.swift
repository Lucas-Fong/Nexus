import Foundation

public enum NotionMeetingNotesPageCreationError: Error, Equatable, Sendable {
    case invalidConfiguration
    case unauthorized
    case forbidden
    case rateLimited
    case requestFailed
    case transportFailed
    case invalidSchema
    case templateNotFound
    case malformedResponse
    case templateApplicationFailed(pageURL: URL)
}

public protocol NotionMeetingNotesPageCreating: Sendable {
    func createPage(
        configuration: NotionMeetingNotesConfiguration, title: String, calendarContext: NotionCalendarPageContext?
    ) async throws -> URL
}

/// Creates exactly one Notion page when the user invokes the meeting action. The selected data
/// source's explicitly selected Meeting Record template owns the native Meeting Notes block;
/// recording/transcription remains an explicit consent action in Notion itself.
public struct NotionMeetingNotesPageCreator: NotionMeetingNotesPageCreating, Sendable {
    private let creator: NotionTemplatedPageCreator
    private let timeZoneIdentifier: @Sendable () -> String

    public init(
        transport: any NotionHTTPTransport = URLSessionNotionHTTPTransport(),
        templateResolver: (any NotionDataSourceTemplateResolving)? = nil,
        metadataCache: (any NotionPageCreationMetadataCaching)? = nil,
        timeZoneIdentifier: @escaping @Sendable () -> String = { TimeZone.autoupdatingCurrent.identifier }
    ) {
        creator = NotionTemplatedPageCreator(transport: transport, templateResolver: templateResolver, metadataCache: metadataCache)
        self.timeZoneIdentifier = timeZoneIdentifier
    }

    public func createPage(
        configuration: NotionMeetingNotesConfiguration, title: String, calendarContext: NotionCalendarPageContext? = nil
    ) async throws -> URL {
        try await creator.createPage(configuration: configuration, title: title, purpose: .meetingRecord,
                                     timeZone: timeZoneIdentifier(), calendarContext: calendarContext)
    }
}

struct NotionTemplatedPageCreator: Sendable {
    private static let apiBaseURL = URL(string: "https://api.notion.com")!
    private static let version = "2026-03-11"

    private let transport: any NotionHTTPTransport
    private let metadataCache: any NotionPageCreationMetadataCaching

    init(
        transport: any NotionHTTPTransport,
        templateResolver: (any NotionDataSourceTemplateResolving)?,
        metadataCache: (any NotionPageCreationMetadataCaching)?
    ) {
        self.transport = transport
        let resolvedTemplateResolver = templateResolver ?? NotionDataSourceTemplateResolver(transport: transport)
        self.metadataCache = metadataCache ?? NotionPageCreationMetadataCache(
            transport: transport,
            templateResolver: resolvedTemplateResolver
        )
    }

    func createPage(
        configuration: NotionMeetingNotesConfiguration, title: String, purpose: NotionDataSourceTemplatePurpose,
        timeZone: String? = nil, calendarContext: NotionCalendarPageContext?
    ) async throws -> URL {
        guard configuration.isReady,
              !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw NotionMeetingNotesPageCreationError.invalidConfiguration
        }
        let templateID = try await metadataCache.templateID(for: purpose, configuration: configuration)
        var template = ["type": "template_id", "template_id": templateID]
        template["timezone"] = timeZone
        let properties = Self.titleProperties(title, configuration: configuration)
        var body = Self.pageBody(properties: properties, configuration: configuration)
        if let calendarContext {
            // Notion does not accept children and a template in the same create request.
            body["children"] = calendarContext.blocks.map(NotionPageWriter.blockPayload(for:))
        } else {
            body["template"] = template
        }
        let response = try await send(method: "POST", path: "/v1/pages", configuration: configuration, body: body)
        let (pageURL, object) = try Self.page(from: response)
        if calendarContext != nil {
            guard let pageID = object["id"] as? String, UUID(uuidString: pageID) != nil else {
                throw NotionMeetingNotesPageCreationError.templateApplicationFailed(pageURL: pageURL)
            }
            do {
                // Applying the template here appends its blocks to the calendar details already on the page.
                _ = try await send(method: "PATCH", path: "/v1/pages/\(pageID)", configuration: configuration,
                                   body: ["template": template, "erase_content": false, "properties": properties])
            } catch {
                throw NotionMeetingNotesPageCreationError.templateApplicationFailed(pageURL: pageURL)
            }
        }
        return pageURL
    }

    func createQuickCapturePage(
        _ note: QuickCaptureNote, configuration: NotionMeetingNotesConfiguration
    ) async throws -> URL {
        guard configuration.isReady else { throw NotionMeetingNotesPageCreationError.invalidConfiguration }
        let properties = Self.titleProperties(note.title, configuration: configuration)
        var body = Self.pageBody(properties: properties, configuration: configuration)
        var children = note.bodyBlock.map { [NotionPageWriter.blockPayload(for: $0)] } ?? []
        for image in note.images {
            let id = try await uploadQuickCaptureImage(image, configuration: configuration)
            children.append([
                "object": "block",
                "type": "image",
                "image": ["type": "file_upload", "file_upload": ["id": id]]
            ])
        }
        body["children"] = children
        let response = try await send(method: "POST", path: "/v1/pages", configuration: configuration, body: body)
        return try Self.page(from: response).url
    }

    private func uploadQuickCaptureImage(
        _ image: QuickCaptureImage, configuration: NotionMeetingNotesConfiguration
    ) async throws -> String {
        let created = try await send(method: "POST", path: "/v1/file_uploads", configuration: configuration, body: [
            "mode": "single_part", "filename": image.filename, "content_type": image.mimeType
        ])
        guard let pending = try? JSONSerialization.jsonObject(with: created.body) as? [String: Any],
              pending["object"] as? String == "file_upload", pending["status"] as? String == "pending",
              let id = pending["id"] as? String, UUID(uuidString: id) != nil else {
            throw NotionMeetingNotesPageCreationError.malformedResponse
        }
        let boundary = UUID().uuidString
        var data = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(image.filename)\"\r\nContent-Type: \(image.mimeType)\r\n\r\n".utf8)
        data.append(image.data)
        data.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var request = try makeRequest(method: "POST", path: "/v1/file_uploads/\(id)/send", configuration: configuration)
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        let sent = try await send(request)
        guard let uploaded = try? JSONSerialization.jsonObject(with: sent.body) as? [String: Any],
              uploaded["object"] as? String == "file_upload", uploaded["id"] as? String == id,
              uploaded["status"] as? String == "uploaded" else {
            throw NotionMeetingNotesPageCreationError.malformedResponse
        }
        return id
    }

    private static func titleProperties(_ title: String, configuration: NotionMeetingNotesConfiguration) -> [String: Any] {
        let titleRun: [String: Any] = ["type": "text", "text": ["content": title]]
        return [configuration.titleProperty: ["title": [titleRun]]]
    }

    private static func pageBody(
        properties: [String: Any], configuration: NotionMeetingNotesConfiguration
    ) -> [String: Any] {
        [
            "parent": ["type": "data_source_id", "data_source_id": configuration.dataSourceID],
            "properties": properties
        ]
    }

    private static func page(from response: NotionHTTPResponse) throws -> (url: URL, payload: [String: Any]) {
        guard let object = try? JSONSerialization.jsonObject(with: response.body) as? [String: Any],
              object["object"] as? String == "page",
              let rawURL = object["url"] as? String,
              let pageURL = NotionMeetingNotesURLValidator.pageURL(from: rawURL) else {
            throw NotionMeetingNotesPageCreationError.malformedResponse
        }
        return (pageURL, object)
    }

    private func send(
        method: String,
        path: String,
        configuration: NotionMeetingNotesConfiguration,
        body: [String: Any]? = nil
    ) async throws -> NotionHTTPResponse {
        var request = try makeRequest(method: method, path: path, configuration: configuration)
        if let body {
            do {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            } catch {
                throw NotionMeetingNotesPageCreationError.invalidConfiguration
            }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        return try await send(request)
    }

    private func makeRequest(
        method: String, path: String, configuration: NotionMeetingNotesConfiguration
    ) throws -> URLRequest {
        var components = URLComponents(url: Self.apiBaseURL, resolvingAgainstBaseURL: false)!
        components.path = path
        guard let url = components.url else { throw NotionMeetingNotesPageCreationError.invalidConfiguration }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("Bearer \(configuration.token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.version, forHTTPHeaderField: "Notion-Version")
        return request
    }

    private func send(_ request: URLRequest) async throws -> NotionHTTPResponse {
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
