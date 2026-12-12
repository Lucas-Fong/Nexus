import Foundation

public struct NotionHTTPResponse: Sendable {
    public let statusCode: Int
    public let body: Data

    public init(statusCode: Int, body: Data) {
        self.statusCode = statusCode
        self.body = body
    }
}

public protocol NotionHTTPTransport: Sendable {
    func send(_ request: URLRequest) async throws -> NotionHTTPResponse
}

public struct URLSessionNotionHTTPTransport: NotionHTTPTransport, Sendable {
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    public func send(_ request: URLRequest) async throws -> NotionHTTPResponse {
        let (body, response) = try await session.data(for: request)
        guard let response = response as? HTTPURLResponse else {
            throw NotionPageWriterError.transportFailed
        }
        return .init(statusCode: response.statusCode, body: body)
    }
}

public enum NotionPageWriterError: Error, Equatable, Sendable {
    case invalidConfiguration
    case unauthorized
    case forbidden
    case rateLimited
    case requestFailed
    case transportFailed
    case requestTimedOut
    case secureConnectionFailed
    case invalidSchema
    case malformedResponse
    case verificationFailed
    case videoCreateUnconfirmed
}

public enum NotionWriteOutcome: Equatable, Sendable {
    case fullSaved
    case minimumLinkSaved
}

/// Identifies the Notion page verified by a full write.
public struct NotionPageWriteReceipt: Equatable, Sendable {
    public let pageID: String

    public init(pageID: String) {
        self.pageID = pageID
    }
}

public protocol NotionPageWriting: Sendable {
    func writeFull(_ article: WebArticle) async throws -> NotionWriteOutcome
    func writeMinimumLink(article: WebArticle) async throws -> NotionWriteOutcome
}

public protocol NotionSchemaClient: Sendable {
    func validateSchema() async throws
}

/// A small Notion API writer. All outbound requests carry the configured token in-memory only;
/// failures are reduced to `NotionPageWriterError` and never include tokens, URL bodies or text.
public struct NotionPageWriter: NotionPageWriting, NotionSchemaClient, Sendable {
    private static let apiBaseURL = URL(string: "https://api.notion.com")!
    private static let version = "2026-03-11"

    private let configuration: NotionCollectionConfiguration
    private let transport: any NotionHTTPTransport

    public init(
        configuration: NotionCollectionConfiguration,
        transport: any NotionHTTPTransport = URLSessionNotionHTTPTransport()
    ) {
        self.configuration = configuration
        self.transport = transport
    }

    public func validateSchema() async throws {
        _ = try await schema()
    }

    public func writeFull(_ article: WebArticle) async throws -> NotionWriteOutcome {
        _ = try await writeFullWithReceipt(article)
        return .fullSaved
    }

    public func writeFullWithReceipt(_ article: WebArticle) async throws -> NotionPageWriteReceipt {
        let schema = try await schema()
        let pageID = try await createPage(
            article: article,
            schema: schema,
            initialChildren: nil
        )
        do {
            for batch in article.notionBlockBatches() {
                try await append(batch, to: pageID)
            }
            try await verify(pageID: pageID, article: article, schema: schema)
            guard try await matchesSavedContent(pageID: pageID, article: article) else {
                throw NotionPageWriterError.verificationFailed
            }
            return .init(pageID: pageID)
        } catch {
            try? await archivePage(pageID: pageID)
            throw error
        }
    }

    public func writeDouyinVideo(_ note: DouyinVideoNote) async throws -> NotionPageWriteReceipt {
        let article = note.sourceURL.flatMap {
            WebArticle.validated(metadata: .init(title: note.title, sourceURL: $0), nodes: [.paragraph("完整转录")])
        }
        guard !note.title.isEmpty, !note.transcript.isEmpty, note.sourceURL == nil || article != nil else {
            throw NotionPageWriterError.invalidConfiguration
        }
        let schema = try await schema()
        let expected = note.notionBlocks()
        let properties = article.map { self.properties(for: $0, schema: schema) }
            ?? [schema.titleProperty: ["title": Self.richText(note.title)]]

        let coverUploadID: UUID?
        if let coverJPEG = note.coverJPEG {
            coverUploadID = try await uploadJPEG(coverJPEG, filename: "douyin-cover.jpg")
        } else {
            coverUploadID = nil
        }
        var uploads: [UUID] = []
        for (index, frame) in note.frames.enumerated() {
            uploads.append(try await uploadJPEG(frame.jpeg, filename: "douyin-frame-\(index + 1).jpg"))
        }
        let blocks = note.notionBlocks(uploadIDs: uploads, coverUploadID: coverUploadID)
        let batches = stride(from: 0, to: blocks.count, by: 80).map { start in
            Array(blocks[start..<min(start + 80, blocks.count)])
        }
        let pageID: String
        do {
            pageID = try await createPage(
                properties: properties, initialChildren: batches[0].map(Self.blockPayload), coverUploadID: coverUploadID
            )
        } catch let error as NotionPageWriterError
            where error == .malformedResponse || error == .requestTimedOut || error == .transportFailed {
            throw NotionPageWriterError.videoCreateUnconfirmed
        }
        do {
            for batch in batches.dropFirst() {
                try await append(batch, to: pageID)
            }
            let page = try await verifyPage(
                pageID: pageID, title: article?.metadata.title ?? note.title,
                sourceURL: article?.metadata.sourceURL, schema: schema
            )
            if coverUploadID != nil {
                let cover = page.object["cover"] as? [String: Any]
                let file = cover?["file"] as? [String: Any]
                guard cover?["type"] as? String == "file", let url = file?["url"] as? String,
                      CollectionURLValidation.isPublicHTTPSLink(url) else {
                    throw NotionPageWriterError.verificationFailed
                }
            }
            guard try await readBlocks(pageID: pageID).map(canonicalReadbackBlock) == expected else {
                throw NotionPageWriterError.verificationFailed
            }
            return .init(pageID: pageID)
        } catch {
            try? await archivePage(pageID: pageID)
            throw error
        }
    }

    private func uploadJPEG(_ jpeg: Data, filename: String) async throws -> UUID {
        let created = try await send(
            method: "POST", path: "/v1/file_uploads",
            body: ["mode": "single_part", "filename": filename, "content_type": "image/jpeg"]
        )
        let upload = try object(from: created.body)
        guard let identifier = upload["id"] as? String, let id = UUID(uuidString: identifier) else {
            throw NotionPageWriterError.malformedResponse
        }

        let boundary = UUID().uuidString
        var payload = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: image/jpeg\r\n\r\n".utf8)
        payload.append(jpeg)
        payload.append(Data("\r\n--\(boundary)--\r\n".utf8))
        let sent = try await send(
            method: "POST", path: "/v1/file_uploads/\(id.uuidString.lowercased())/send",
            multipart: (boundary, payload)
        )
        let result = try object(from: sent.body)
        guard result["status"] as? String == "uploaded",
              let sentID = result["id"] as? String, UUID(uuidString: sentID) == id else {
            throw NotionPageWriterError.verificationFailed
        }
        return id
    }

    /// Reads back every direct child block and compares its text, media URL and order with the
    /// article that Nexus submitted. This is deliberately stricter than the normal title/link
    /// verification so an end-to-end collection check cannot report a partial article as saved.
    public func matchesSavedContent(pageID: String, article: WebArticle) async throws -> Bool {
        guard isSafeNotionID(pageID) else { throw NotionPageWriterError.malformedResponse }
        let expected = article.notionBlockBatches()
            .flatMap { $0 }
            .map(canonicalReadbackBlock)
        let saved = try await readBlocks(pageID: pageID)
        return saved.map(canonicalReadbackBlock) == expected
    }

    /// Removes only a page whose identifier came from this writer's just-completed create call.
    /// Nexus uses this for a failed quality-assurance attempt before retrying, so incomplete test
    /// entries do not remain in the collection.
    public func archivePage(pageID: String) async throws {
        guard isSafeNotionID(pageID) else { throw NotionPageWriterError.malformedResponse }
        _ = try await send(method: "PATCH", path: "/v1/pages/\(pageID)", body: ["in_trash": true])
    }

    public func writeMinimumLink(article: WebArticle) async throws -> NotionWriteOutcome {
        let schema = try await schema()
        let pageID = try await createPage(
            article: article,
            schema: schema,
            initialChildren: [minimumLinkBlock(for: article)]
        )
        try await verify(pageID: pageID, article: article, schema: schema)
        return .minimumLinkSaved
    }

    private func schema() async throws -> NotionSchema {
        guard configuration.isValid else { throw NotionPageWriterError.invalidConfiguration }
        let path = "/v1/data_sources/\(configuration.dataSourceID)"
        let response: NotionHTTPResponse
        do {
            response = try await send(method: "GET", path: path)
        } catch let error as NotionPageWriterError
            where error == .secureConnectionFailed || error == .requestTimedOut {
            try await Task.sleep(for: .milliseconds(350))
            response = try await send(method: "GET", path: path)
        }
        let object = try object(from: response.body)
        guard let properties = object["properties"] as? [String: Any],
              propertyType(configuration.titleProperty, in: properties) == "title" else {
            throw NotionPageWriterError.invalidSchema
        }
        let configuredLinkIsAvailable = propertyType(configuration.linkProperty, in: properties) == "url"
        let configuredOriginalIsAvailable = !configuration.originalLinkProperty.isEmpty &&
            propertyType(configuration.originalLinkProperty, in: properties) == "url"
        guard configuredLinkIsAvailable || configuredOriginalIsAvailable else {
            throw NotionPageWriterError.invalidSchema
        }
        if configuredLinkIsAvailable,
           !configuration.originalLinkProperty.isEmpty,
           !configuredOriginalIsAvailable {
            throw NotionPageWriterError.invalidSchema
        }
        let linkProperty = configuredLinkIsAvailable
            ? configuration.linkProperty
            : configuration.originalLinkProperty
        return .init(
            titleProperty: configuration.titleProperty,
            linkProperty: linkProperty,
            originalLinkProperty: configuredOriginalIsAvailable && configuration.originalLinkProperty != linkProperty
                ? configuration.originalLinkProperty
                : nil,
            publicationDateProperty: propertyType("发布日期", in: properties) == "date" ? "发布日期" : nil
        )
    }

    private func createPage(
        article: WebArticle,
        schema: NotionSchema,
        initialChildren: [[String: Any]]?
    ) async throws -> String {
        try await createPage(
            properties: properties(for: article, schema: schema), initialChildren: initialChildren,
            iconURL: article.metadata.iconURL, coverURL: article.metadata.coverURL
        )
    }

    private func createPage(
        properties: [String: Any],
        initialChildren: [[String: Any]]?,
        iconURL: URL? = nil,
        coverURL: URL? = nil,
        coverUploadID: UUID? = nil
    ) async throws -> String {
        var body: [String: Any] = [
            "parent": ["type": "data_source_id", "data_source_id": configuration.dataSourceID],
            "properties": properties
        ]
        if let iconURL {
            body["icon"] = ["type": "external", "external": ["url": iconURL.absoluteString]]
        }
        if let coverUploadID {
            body["cover"] = ["type": "file_upload", "file_upload": ["id": coverUploadID.uuidString.lowercased()]]
        } else if let coverURL {
            body["cover"] = ["type": "external", "external": ["url": coverURL.absoluteString]]
        }
        if let initialChildren {
            body["children"] = initialChildren
        }
        let response = try await send(method: "POST", path: "/v1/pages", body: body)
        let object = try object(from: response.body)
        guard let pageID = object["id"] as? String,
              isSafeNotionID(pageID) else {
            throw NotionPageWriterError.malformedResponse
        }
        return pageID
    }

    private func append(_ blocks: [NotionPageBlock], to pageID: String) async throws {
        guard isSafeNotionID(pageID) else { throw NotionPageWriterError.malformedResponse }
        _ = try await send(
            method: "PATCH", path: "/v1/blocks/\(pageID)/children",
            body: ["children": blocks.map(Self.blockPayload(for:))]
        )
    }

    private func verify(pageID: String, article: WebArticle, schema: NotionSchema) async throws {
        let page = try await verifyPage(
            pageID: pageID, title: article.metadata.title, sourceURL: article.metadata.sourceURL, schema: schema
        )
        if let field = schema.publicationDateProperty, let expected = article.metadata.publishedAt {
            let property = page.properties[field] as? [String: Any]
            let date = property?["date"] as? [String: Any]
            let saved = WebPublicationDate.normalized(date?["start"] as? String, sourceURL: article.metadata.sourceURL)
            guard saved == Self.notionPublicationDate(expected) else { throw NotionPageWriterError.verificationFailed }
        }
        if let coverURL = article.metadata.coverURL,
           coverURLValue(page.object["cover"]) != coverURL.absoluteString {
            throw NotionPageWriterError.verificationFailed
        }
    }

    private func verifyPage(
        pageID: String, title: String, sourceURL: URL?, schema: NotionSchema
    ) async throws -> (object: [String: Any], properties: [String: Any]) {
        guard isSafeNotionID(pageID) else { throw NotionPageWriterError.malformedResponse }
        let response = try await send(method: "GET", path: "/v1/pages/\(pageID)")
        let object = try object(from: response.body)
        guard let properties = object["properties"] as? [String: Any],
              titleValue(properties[schema.titleProperty]) == title,
              urlValue(properties[schema.linkProperty]) == sourceURL?.absoluteString else {
            throw NotionPageWriterError.verificationFailed
        }
        return (object, properties)
    }

    private func send(
        method: String,
        path: String,
        queryItems: [URLQueryItem] = [],
        body: [String: Any]? = nil,
        multipart: (boundary: String, payload: Data)? = nil
    ) async throws -> NotionHTTPResponse {
        var components = URLComponents(url: Self.apiBaseURL, resolvingAgainstBaseURL: false)!
        components.path = path
        components.queryItems = queryItems.isEmpty ? nil : queryItems
        guard let url = components.url else { throw NotionPageWriterError.invalidConfiguration }
        var request = URLRequest(url: url)
        request.httpMethod = method
        request.timeoutInterval = 30
        request.setValue("Bearer \(configuration.token)", forHTTPHeaderField: "Authorization")
        request.setValue(Self.version, forHTTPHeaderField: "Notion-Version")
        if let body {
            do {
                request.httpBody = try JSONSerialization.data(withJSONObject: body)
            } catch {
                throw NotionPageWriterError.invalidConfiguration
            }
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        if let multipart {
            request.httpBody = multipart.payload
            request.setValue("multipart/form-data; boundary=\(multipart.boundary)", forHTTPHeaderField: "Content-Type")
        }

        let response: NotionHTTPResponse
        do {
            response = try await transport.send(request)
        } catch let error as NotionPageWriterError {
            throw error
        } catch let error as URLError where error.code == .secureConnectionFailed {
            throw NotionPageWriterError.secureConnectionFailed
        } catch let error as URLError where error.code == .timedOut {
            throw NotionPageWriterError.requestTimedOut
        } catch {
            throw NotionPageWriterError.transportFailed
        }
        guard (200..<300).contains(response.statusCode) else {
            switch response.statusCode {
            case 401: throw NotionPageWriterError.unauthorized
            case 403: throw NotionPageWriterError.forbidden
            case 429: throw NotionPageWriterError.rateLimited
            default: throw NotionPageWriterError.requestFailed
            }
        }
        return response
    }

    private func properties(for article: WebArticle, schema: NotionSchema) -> [String: Any] {
        var properties: [String: Any] = [
            schema.titleProperty: ["title": Self.richText(article.metadata.title)],
            schema.linkProperty: ["url": article.metadata.sourceURL.absoluteString]
        ]
        if let originalLinkProperty = schema.originalLinkProperty,
           originalLinkProperty != schema.linkProperty {
            properties[originalLinkProperty] = ["url": article.metadata.sourceURL.absoluteString]
        }
        if let field = schema.publicationDateProperty, let publishedAt = article.metadata.publishedAt {
            properties[field] = ["date": ["start": Self.notionPublicationDate(publishedAt)]]
        }
        return properties
    }

    private static func notionPublicationDate(_ value: String) -> String {
        // Notion stores date-times at minute precision. Date-only values stay date-only.
        let formatter = ISO8601DateFormatter()
        guard let date = formatter.date(from: value) else { return value }
        let startOfMinute = floor(date.timeIntervalSince1970 / 60) * 60
        return formatter.string(from: Date(timeIntervalSince1970: startOfMinute))
    }

    static func blockPayload(for block: NotionPageBlock) -> [String: Any] {
        switch block {
        case let .heading(level, text):
            let type = "heading_\(min(max(level, 1), 3))"
            return ["object": "block", "type": type, type: ["rich_text": richText(text)]]
        case let .paragraph(text):
            return ["object": "block", "type": "paragraph", "paragraph": ["rich_text": richText(text)]]
        case let .listItem(text):
            return ["object": "block", "type": "bulleted_list_item", "bulleted_list_item": ["rich_text": richText(text)]]
        case let .quote(text):
            return ["object": "block", "type": "quote", "quote": ["rich_text": richText(text)]]
        case let .richText(kind, runs):
            let (type, payloadKey): (String, String)
            switch kind {
            case let .heading(level):
                type = "heading_\(min(max(level, 1), 3))"
                payloadKey = type
            case .paragraph:
                type = "paragraph"
                payloadKey = "paragraph"
            case .listItem:
                type = "bulleted_list_item"
                payloadKey = "bulleted_list_item"
            case .quote:
                type = "quote"
                payloadKey = "quote"
            }
            return ["object": "block", "type": type, payloadKey: ["rich_text": richText(runs)]]
        case let .code(language, text):
            let content: [String: Any] = [
                "rich_text": richText(text),
                "language": notionCodeLanguage(language)
            ]
            return ["object": "block", "type": "code", "code": content]
        case let .image(externalURL, caption):
            var image: [String: Any] = [
                "type": "external",
                "external": ["url": externalURL.absoluteString]
            ]
            if let caption, !caption.isEmpty { image["caption"] = richText(caption) }
            return ["object": "block", "type": "image", "image": image]
        case let .notionHostedImage(uploadID, caption):
            let image: [String: Any] = [
                "type": "file_upload",
                "file_upload": ["id": uploadID?.uuidString.lowercased() ?? ""],
                "caption": richText(caption)
            ]
            return ["object": "block", "type": "image", "image": image]
        case let .link(text, externalURL):
            return [
                "object": "block",
                "type": "paragraph",
                "paragraph": ["rich_text": richText(text, linkURL: externalURL)]
            ]
        }
    }

    private func canonicalReadbackBlock(_ block: NotionPageBlock) -> NotionPageBlock {
        switch block {
        case let .code(language, text):
            return .code(language: Self.notionCodeLanguage(language), text: text)
        case let .richText(kind, runs):
            let canonicalRuns = runs.map { run in
                WebArticleTextRun(text: run.text, linkURL: run.linkURL.map(canonicalReadbackLink))
            }
            return plainOrRichTextBlock(kind: kind, runs: canonicalRuns)
        case let .link(text, externalURL):
            return .link(text: text, externalURL: canonicalReadbackLink(externalURL))
        default:
            return block
        }
    }

    private func canonicalReadbackLink(_ url: URL) -> URL {
        guard var components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let query = components.percentEncodedQuery else { return url }
        // Notion can escape literal equals signs within parameter values. Preserve the
        // separators and all other encoded characters so different destinations still fail.
        let canonicalQuery = query.split(separator: "&", omittingEmptySubsequences: false).map { item in
            guard let separator = item.firstIndex(of: "=") else { return String(item) }
            let value = item[item.index(after: separator)...]
                .replacingOccurrences(of: "%3d", with: "%3D")
                .replacingOccurrences(of: "=", with: "%3D")
            return String(item[...separator]) + value
        }.joined(separator: "&")
        guard canonicalQuery != query else { return url }
        components.percentEncodedQuery = canonicalQuery
        return components.url ?? url
    }

    private func minimumLinkBlock(for article: WebArticle) -> [String: Any] {
        let hasCanvasPages = article.nodes.contains { node in
            if case .canvasPage = node { return true }
            return false
        }
        let note = hasCanvasPages
            ? "PicGo 转存已关闭，已保存原始链接。"
            : "正文未能解析，已保存原始链接。"
        return [
            "object": "block",
            "type": "paragraph",
            "paragraph": ["rich_text": Self.richText(note)]
        ]
    }

    private static func notionCodeLanguage(_ language: String?) -> String {
        let raw = language?
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased() ?? ""
        let stripped = raw
            .replacingOccurrences(of: "language-", with: "")
            .replacingOccurrences(of: "lang-", with: "")
        let aliases = [
            "": "plain text",
            "text": "plain text",
            "txt": "plain text",
            "js": "javascript",
            "ts": "typescript",
            "py": "python",
            "yml": "yaml",
            "sh": "shell",
            "zsh": "shell",
            "fish": "shell",
            "csharp": "c#",
            "cs": "c#",
            "cpp": "c++",
            "cxx": "c++"
        ]
        let normalized = aliases[stripped] ?? stripped
        return Self.notionCodeLanguages.contains(normalized) ? normalized : "plain text"
    }

    private static let notionCodeLanguages: Set<String> = [
        "abap", "agda", "arduino", "assembly", "bash", "basic", "c", "c#", "c++", "clojure",
        "coffeescript", "coq", "css", "dart", "diff", "docker", "ebnf", "elixir", "elm", "erlang",
        "flow", "fortran", "f#", "gherkin", "glsl", "go", "graphql", "groovy", "haskell", "hcl",
        "html", "ida", "java", "javascript", "json", "julia", "kotlin", "latex", "less", "lisp",
        "livescript", "llvm ir", "lua", "makefile", "markdown", "markup", "matlab", "mermaid", "nix",
        "notion formula", "objective-c", "ocaml", "pascal", "perl", "php", "plain text", "powershell",
        "prolog", "protobuf", "pug", "python", "r", "racket", "reason", "ruby", "rust", "sas", "sass",
        "scala", "scheme", "scss", "shell", "smalltalk", "solidity", "sql", "swift", "toml", "typescript",
        "vb.net", "verilog", "vhdl", "visual basic", "wasm", "xml", "yaml", "java/c/c++/c#"
    ]

    private static func richText(_ text: String, linkURL: URL? = nil) -> [[String: Any]] {
        richText([.init(text: text, linkURL: linkURL)])
    }

    private static func richText(_ runs: [WebArticleTextRun]) -> [[String: Any]] {
        runs.map { run in
            var textPayload: [String: Any] = ["content": run.text]
            if let linkURL = run.linkURL {
                textPayload["link"] = ["url": linkURL.absoluteString]
            }
            return ["type": "text", "text": textPayload]
        }
    }

    private func object(from data: Data) throws -> [String: Any] {
        guard let object = try? JSONSerialization.jsonObject(with: data),
              let dictionary = object as? [String: Any] else {
            throw NotionPageWriterError.malformedResponse
        }
        return dictionary
    }

    private func propertyType(_ name: String, in properties: [String: Any]) -> String? {
        (properties[name] as? [String: Any])?["type"] as? String
    }

    private func titleValue(_ property: Any?) -> String? {
        let property = property as? [String: Any]
        let title = property?["title"] as? [[String: Any]]
        return title?.compactMap { $0["plain_text"] as? String }.joined()
    }

    private func urlValue(_ property: Any?) -> String? {
        (property as? [String: Any])?["url"] as? String
    }

    private func coverURLValue(_ value: Any?) -> String? {
        let cover = value as? [String: Any]
        let external = cover?["external"] as? [String: Any]
        return cover?["type"] as? String == "external" ? external?["url"] as? String : nil
    }

    private func readBlocks(pageID: String) async throws -> [NotionPageBlock] {
        let raw = try await readRawBlocks(pageID: pageID)
        let parsed = raw.compactMap(block(fromReadback:))
        guard parsed.count == raw.count else { throw NotionPageWriterError.malformedResponse }
        return parsed
    }

    private func readRawBlocks(pageID: String) async throws -> [[String: Any]] {
        var blocks: [[String: Any]] = []
        var cursor: String?
        var seenCursors = Set<String>()
        repeat {
            var queryItems = [URLQueryItem(name: "page_size", value: "100")]
            if let cursor { queryItems.append(.init(name: "start_cursor", value: cursor)) }
            let response = try await send(
                method: "GET", path: "/v1/blocks/\(pageID)/children", queryItems: queryItems
            )
            let object = try object(from: response.body)
            guard let results = object["results"] as? [[String: Any]] else {
                throw NotionPageWriterError.malformedResponse
            }
            blocks.append(contentsOf: results)
            cursor = object["next_cursor"] as? String
            if let cursor {
                guard seenCursors.insert(cursor).inserted else { throw NotionPageWriterError.malformedResponse }
            } else if object["has_more"] as? Bool == true {
                throw NotionPageWriterError.malformedResponse
            }
        } while cursor != nil
        return blocks
    }

    private func block(fromReadback rawBlock: [String: Any]) -> NotionPageBlock? {
        guard let type = rawBlock["type"] as? String,
              let payload = rawBlock[type] as? [String: Any] else {
            return nil
        }

        let runs = richTextRuns(payload["rich_text"])
        switch type {
        case "heading_1", "heading_2", "heading_3":
            guard let runs, let level = Int(type.suffix(1)) else { return nil }
            return plainOrRichTextBlock(kind: .heading(level: level), runs: runs)
        case "paragraph":
            guard let runs else { return nil }
            return plainOrRichTextBlock(kind: .paragraph, runs: runs)
        case "bulleted_list_item":
            guard let runs else { return nil }
            return plainOrRichTextBlock(kind: .listItem, runs: runs)
        case "quote":
            guard let runs else { return nil }
            return plainOrRichTextBlock(kind: .quote, runs: runs)
        case "code":
            guard let runs,
                  runs.count == 1,
                  runs[0].linkURL == nil,
                  let language = payload["language"] as? String else { return nil }
            return .code(language: language, text: runs[0].text)
        case "image":
            if payload["type"] as? String == "file",
               let file = payload["file"] as? [String: Any],
               let value = file["url"] as? String, let url = URL(string: value),
               url.scheme == "https", url.host != nil,
               let caption = richTextRuns(payload["caption"])?.map(\.text).joined(), !caption.isEmpty {
                return .notionHostedImage(uploadID: nil, caption: caption)
            }
            guard let external = payload["external"] as? [String: Any],
                  let rawURL = external["url"] as? String,
                  let imageURL = URL(string: rawURL),
                  imageURL.scheme?.lowercased() == "https" else { return nil }
            return .image(
                externalURL: imageURL,
                caption: richTextRuns(payload["caption"])?.map(\.text).joined()
            )
        default:
            return nil
        }
    }

    private func plainOrRichTextBlock(
        kind: WebArticleRichTextBlockKind,
        runs: [WebArticleTextRun]
    ) -> NotionPageBlock {
        guard runs.count == 1 else { return .richText(kind: kind, runs: runs) }
        let run = runs[0]
        switch kind {
        case let .heading(level):
            return run.linkURL == nil ? .heading(level: level, text: run.text) : .richText(kind: kind, runs: runs)
        case .paragraph:
            if let linkURL = run.linkURL { return .link(text: run.text, externalURL: linkURL) }
            return .paragraph(run.text)
        case .listItem:
            return run.linkURL == nil ? .listItem(run.text) : .richText(kind: kind, runs: runs)
        case .quote:
            return run.linkURL == nil ? .quote(run.text) : .richText(kind: kind, runs: runs)
        }
    }

    private func richTextRuns(_ rawValue: Any?) -> [WebArticleTextRun]? {
        guard let values = rawValue as? [[String: Any]] else { return nil }
        let runs = values.compactMap { value -> WebArticleTextRun? in
            guard let text = value["plain_text"] as? String, !text.isEmpty else { return nil }
            let textPayload = value["text"] as? [String: Any]
            let link = textPayload?["link"] as? [String: Any]
            if let rawURL = link?["url"] as? String {
                guard let url = CollectionURLValidator.source(from: rawURL)?.url else { return nil }
                return .init(text: text, linkURL: url)
            }
            return .init(text: text)
        }
        return runs.count == values.count && !runs.isEmpty ? runs : nil
    }

    private func isSafeNotionID(_ value: String) -> Bool {
        !value.isEmpty && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }
}

private struct NotionSchema: Sendable {
    let titleProperty: String
    let linkProperty: String
    let originalLinkProperty: String?
    let publicationDateProperty: String?
}
