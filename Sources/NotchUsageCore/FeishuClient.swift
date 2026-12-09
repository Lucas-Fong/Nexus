import Foundation

public enum FeishuError: LocalizedError, Equatable, Sendable {
    case credentials
    case tableLink
    case folderLink
    case tableFields
    case api(Int)
    case http(Int)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .credentials: "请检查企业自建应用的 App ID 和 App Secret。"
        case .tableLink: "请使用飞书多维表格链接，并选择其中的数据表。知识库页面需指向多维表格。"
        case .folderLink: "请粘贴飞书云空间文件夹的链接。"
        case .tableFields: "请重新读取数据表并映射标题与原文链接。每个项目需选择类型匹配且不同的列。"
        case .api(let code): "飞书接口返回错误 \(code)。请检查应用权限和目标资源的协作权限。"
        case .http(let status): "飞书连接失败（HTTP \(status)）。"
        case .invalidResponse: "飞书返回了无法确认的响应。"
        }
    }
}

public struct FeishuDocument: Equatable, Sendable {
    public let url: URL
    public let contentAdded: Bool
}

public struct FeishuTableChoice: Decodable, Identifiable, Sendable {
    private let table_id: String
    public let name: String
    public var id: String { table_id }
}

public struct FeishuDriveChoice: Identifiable, Sendable {
    public let id: String
    public let name: String
    public let url: String
    public let isFolder: Bool
}

public struct FeishuClient: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)

    private let send: Transport

    public init(send: @escaping Transport = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw FeishuError.invalidResponse }
        return (data, response.statusCode)
    }) {
        self.send = send
    }

    public func listDrive(
        _ configuration: FeishuConfiguration, in folderURL: String? = nil
    ) async throws -> [FeishuDriveChoice] {
        let folder = folderURL.flatMap(FeishuFolderLink.init)
        if folderURL != nil && folder == nil { throw FeishuError.folderLink }
        let token = try await accessToken(configuration)
        let query = folder.map { [URLQueryItem(name: "folder_token", value: $0.token)] } ?? []
        let entries: [DriveEntry] = try await listItems("/drive/v1/files", token: token, parameters: query)
        let folderHost = folder?.host ?? "feishu.cn"
        return entries.compactMap { item in
            guard FeishuResourceLink.isToken(item.token) else { return nil }
            let folder = item.type == "folder"
            guard folder || item.type == "bitable" else { return nil }
            let suffix = folder ? "drive/folder" : "base"
            let fallback = "https://\(folderHost)/\(suffix)/\(item.token)"
            let link = item.url ?? fallback
            let valid = folder ? FeishuFolderLink(link) != nil : FeishuBaseLink(link) != nil
            return .init(id: item.token, name: item.name, url: valid ? link : fallback, isFolder: folder)
        }
    }

    public func listTables(
        _ baseURL: String, configuration: FeishuConfiguration
    ) async throws -> [FeishuTableChoice] {
        guard let base = FeishuBaseLink(baseURL) else { throw FeishuError.tableLink }
        let token = try await accessToken(configuration)
        let appToken = try await resolveBase(base, token: token)
        let result: [FeishuTableChoice] = try await listItems("/bitable/v1/apps/\(appToken)/tables", token: token)
        return result.filter { FeishuBaseLink.isTableID($0.id) }
    }

    public func readFields(_ configuration: FeishuConfiguration) async throws -> [FeishuTableField] {
        guard let table = FeishuTableLink(configuration.tableURL) else { throw FeishuError.tableLink }
        let token = try await accessToken(configuration)
        return try await collectionFields(for: table, token: token).fields
    }

    /// Checks credentials and reads configured destinations without creating any content.
    public func validate(_ configuration: FeishuConfiguration) async throws {
        let table = FeishuTableLink(configuration.tableURL)
        let folder = FeishuFolderLink(configuration.folderURL)
        if !configuration.tableURL.isEmpty && table == nil { throw FeishuError.tableLink }
        if !configuration.folderURL.isEmpty && folder == nil { throw FeishuError.folderLink }

        let token = try await accessToken(configuration)
        if let table {
            let fields = try await collectionFields(for: table, token: token).fields
            _ = try Self.resolvedMapping(configuration.fieldMapping, fields: fields)
        }
        if let folder {
            let _: FolderContents = try await request(
                "/drive/v1/files", token: token,
                query: [.init(name: "folder_token", value: folder.token), .init(name: "page_size", value: "1")]
            )
        }
    }

    public func saveCollection(
        source: URL, article: WebArticle?, configuration: FeishuConfiguration
    ) async throws -> CollectionSubmissionResult {
        guard let table = FeishuTableLink(configuration.tableURL) else { throw FeishuError.tableLink }
        let token = try await accessToken(configuration)
        let schema = try await collectionFields(for: table, token: token)
        let mapping = try Self.resolvedMapping(configuration.fieldMapping, fields: schema.fields)
        var values: [String: Any] = [:]
        var savedBody = false
        for field in FeishuArticleField.allCases {
            guard let column = schema.fields.first(where: { $0.id == mapping[field] }) else { continue }
            if let value = Self.value(for: field, column: column, source: source, article: article,
                                      legacy: configuration.fieldMapping == nil) {
                values[column.name] = value
                if field == .body { savedBody = true }
            }
        }

        let record: RecordResult
        do {
            record = try await request(
                schema.path + "/records", token: token, body: ["fields": values],
                query: [.init(name: "client_token", value: UUID().uuidString.lowercased())]
            )
        } catch is URLError {
            return .unconfirmed
        } catch FeishuError.invalidResponse {
            return .unconfirmed
        }
        return record.record.record_id.isEmpty ? .unconfirmed : .savedToFeishu(linkOnly: !savedBody)
    }

    public func createDocument(
        _ kind: NotionQuickActionShortcutTarget, calendarContext: NotionCalendarPageContext? = nil,
        configuration: FeishuConfiguration, now: Date = .now
    ) async throws -> FeishuDocument {
        guard let folder = FeishuFolderLink(configuration.folderURL) else { throw FeishuError.folderLink }
        let token = try await accessToken(configuration)
        let title = Self.documentTitle(kind, calendarContext: calendarContext, now: now)
        let result: DocumentResult = try await request(
            "/docx/v1/documents", token: token, body: ["folder_token": folder.token, "title": title]
        )
        let id = result.document.document_id
        guard FeishuResourceLink.isToken(id),
              let url = URL(string: "https://\(folder.host)/docx/\(id)") else { throw FeishuError.invalidResponse }

        let template: [NotionPageBlock] = switch kind {
        case .meetingRecord:
            [.heading(level: 2, text: "议题"), .heading(level: 2, text: "讨论记录"),
             .heading(level: 2, text: "会议结论"), .heading(level: 2, text: "行动项")]
        case .note:
            [.heading(level: 2, text: "笔记")]
        }
        let blocks = ((calendarContext?.blocks ?? []) + template).compactMap(Self.documentBlock)
        do {
            // The children API accepts up to 50 blocks per call. Inserting by index keeps the order.
            for offset in stride(from: 0, to: blocks.count, by: 50) {
                let batch = Array(blocks[offset..<min(offset + 50, blocks.count)])
                let response: BlockResult = try await request(
                    "/docx/v1/documents/\(id)/blocks/\(id)/children",
                    token: token,
                    body: ["children": batch, "index": offset]
                )
                guard response.children.count == batch.count else {
                    return .init(url: url, contentAdded: false)
                }
            }
            return .init(url: url, contentAdded: true)
        } catch {
            // The document already exists. Preserve its URL so the user can recover it.
            return .init(url: url, contentAdded: false)
        }
    }

    private func accessToken(_ configuration: FeishuConfiguration) async throws -> String {
        guard configuration.hasCredentials else { throw FeishuError.credentials }
        let data = try await responseData(
            "/auth/v3/tenant_access_token/internal",
            body: ["app_id": configuration.appID, "app_secret": configuration.appSecret]
        )
        let result = try decode(TokenResult.self, from: data)
        guard result.code == 0 else { throw FeishuError.api(result.code) }
        guard let token = result.tenant_access_token, !token.isEmpty else { throw FeishuError.invalidResponse }
        return token
    }

    private func resolveBase(_ base: FeishuBaseLink, token: String) async throws -> String {
        guard base.isWiki else { return base.token }
        let response: WikiNodeResult = try await request(
            "/wiki/v2/spaces/get_node", token: token, query: [.init(name: "token", value: base.token)]
        )
        guard response.node.obj_type == "bitable", FeishuResourceLink.isToken(response.node.obj_token) else {
            throw FeishuError.tableLink
        }
        return response.node.obj_token
    }

    private func collectionFields(
        for table: FeishuTableLink, token: String
    ) async throws -> (path: String, fields: [FeishuTableField]) {
        let appToken = try await resolveBase(table.base, token: token)
        let path = "/bitable/v1/apps/\(appToken)/tables/\(table.tableID)"
        return (path, try await listItems(path + "/fields", token: token))
    }

    private func listItems<T: Decodable>(
        _ path: String, token: String, parameters: [URLQueryItem] = []
    ) async throws -> [T] {
        var items: [T] = []
        var pageToken: String?
        var visited = Set<String>()
        repeat {
            var query = parameters + [URLQueryItem(name: "page_size", value: "100")]
            if let pageToken { query.append(.init(name: "page_token", value: pageToken)) }
            let page: Page<T> = try await request(path, token: token, query: query)
            items.append(contentsOf: page.items ?? page.files ?? [])
            pageToken = nil
            if page.has_more {
                guard let next = page.page_token, !next.isEmpty, visited.insert(next).inserted else {
                    throw FeishuError.invalidResponse
                }
                pageToken = next
            }
        } while pageToken != nil
        return items
    }

    private static func resolvedMapping(
        _ configured: FeishuFieldMapping?, fields: [FeishuTableField]
    ) throws -> FeishuFieldMapping {
        if let configured {
            guard configured.isValid(for: fields) else { throw FeishuError.tableFields }
            return configured
        }
        // Keep the destinations of configurations saved before field mapping was added.
        var legacy = FeishuFieldMapping()
        legacy[.title] = fields.first { $0.isPrimary && $0.type == 1 }?.id
        legacy[.link] = fields.first { $0.name == "来源链接" && FeishuArticleField.link.accepts($0) }?.id
        legacy[.body] = fields.first { $0.name == "正文" && $0.type == 1 && $0.id != legacy[.title] }?.id
        guard legacy.isValid(for: fields) else { throw FeishuError.tableFields }
        return legacy
    }

    private static func value(
        for field: FeishuArticleField, column: FeishuTableField, source: URL, article: WebArticle?, legacy: Bool
    ) -> Any? {
        switch field {
        case .title:
            return article?.metadata.title ?? source.host ?? source.absoluteString
        case .link:
            if column.type == 15 { return ["text": "查看原文", "link": source.absoluteString] }
            return source.absoluteString
        case .body:
            return article.flatMap { articleText($0, includesMetadata: legacy) }
        case .author:
            return article?.metadata.author
        case .site:
            return article?.metadata.siteName ?? source.host
        case .summary:
            return article?.metadata.summary
        case .publishedAt:
            guard let published = article?.metadata.publishedAt else { return nil }
            if column.type == 1 { return published }
            let formatter = DateFormatter()
            formatter.locale = Locale(identifier: "en_US_POSIX")
            formatter.timeZone = TimeZone(identifier: "Asia/Shanghai")
            formatter.dateFormat = "yyyy-MM-dd"
            let date = ISO8601DateFormatter().date(from: published) ?? formatter.date(from: published)
            return date.map { Int64($0.timeIntervalSince1970 * 1_000) }
        }
    }

    private func responseData(
        _ path: String, token: String? = nil, body: [String: Any]? = nil, query: [URLQueryItem] = []
    ) async throws -> Data {
        try Task.checkCancellation()
        var url = URLComponents()
        url.scheme = "https"
        url.host = "open.feishu.cn"
        url.path = "/open-apis" + path
        url.queryItems = query.isEmpty ? nil : query
        guard let endpoint = url.url else { throw FeishuError.invalidResponse }
        var request = URLRequest(url: endpoint, timeoutInterval: 20)
        if let token { request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization") }
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.withoutEscapingSlashes])
        }
        let (data, status) = try await send(request)
        if !(200..<300).contains(status) {
            if let error = try? decode(APIStatus.self, from: data), error.code != 0 { throw FeishuError.api(error.code) }
            throw FeishuError.http(status)
        }
        return data
    }

    private func request<T: Decodable>(
        _ path: String, token: String, body: [String: Any]? = nil, query: [URLQueryItem] = []
    ) async throws -> T {
        let data = try await responseData(path, token: token, body: body, query: query)
        // Some API errors include a differently shaped "data" field. Check code first.
        let status = try decode(APIStatus.self, from: data)
        guard status.code == 0 else { throw FeishuError.api(status.code) }
        return try decode(APIResult<T>.self, from: data).data
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data) throws -> T {
        guard let value = try? JSONDecoder().decode(type, from: data) else { throw FeishuError.invalidResponse }
        return value
    }

    private static func articleText(_ article: WebArticle, includesMetadata: Bool) -> String? {
        let paragraphs: [String] = article.nodes.compactMap { node in
            switch node {
            case let .heading(_, text), let .paragraph(text), let .quote(text), let .code(_, text): text
            case let .listItem(text): "• \(text)"
            case let .richText(_, runs): runs.map(\.text).joined()
            case .image, .canvasPage, .video: nil
            }
        }
        guard !paragraphs.isEmpty else { return nil }
        let metadata = includesMetadata ? [article.metadata.author, article.metadata.publishedAt, article.metadata.summary].compactMap { $0 } : []
        let content = (metadata + paragraphs).joined(separator: "\n\n")
        guard content.utf8.count > 98_000 else { return content }
        let prefix = String(decoding: content.utf8.prefix(98_000), as: UTF8.self)
        return prefix + "\n\n（部分正文已省略，可打开原文继续阅读。）"
    }

    private static func documentTitle(
        _ kind: NotionQuickActionShortcutTarget, calendarContext: NotionCalendarPageContext?, now: Date
    ) -> String {
        let prefix = kind == .meetingRecord ? "会议纪要" : "笔记"
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US_POSIX")
        date.dateFormat = "yyyy-MM-dd HH:mm"
        return String("\(prefix) · \(calendarContext?.title ?? date.string(from: now))".prefix(200))
    }

    private static func documentBlock(_ block: NotionPageBlock) -> [String: Any]? {
        let kind: WebArticleRichTextBlockKind
        let runs: [WebArticleTextRun]
        switch block {
        case let .heading(level, text): (kind, runs) = (.heading(level: level), [.init(text: text)])
        case let .paragraph(text): (kind, runs) = (.paragraph, [.init(text: text)])
        case let .listItem(text): (kind, runs) = (.listItem, [.init(text: text)])
        case let .richText(blockKind, textRuns): (kind, runs) = (blockKind, textRuns)
        case .quote, .code, .image, .link: return nil
        }

        let (type, key): (Int, String) = switch kind {
        case let .heading(level):
            (min(9, max(1, level)) + 2, "heading\(min(9, max(1, level)))")
        case .listItem: (12, "bullet")
        case .paragraph, .quote: (2, "text")
        }
        let elements: [[String: Any]] = runs.map { run in
            var text: [String: Any] = ["content": run.text]
            if let link = run.linkURL {
                text["text_element_style"] = ["link": ["url": link.absoluteString]]
            }
            return ["text_run": text]
        }
        return ["block_type": type, key: ["elements": elements]]
    }

    private struct APIStatus: Decodable { let code: Int }
    private struct APIResult<T: Decodable>: Decodable { let data: T }
    private struct TokenResult: Decodable {
        let code: Int
        let tenant_access_token: String?
    }
    private struct WikiNodeResult: Decodable {
        struct Node: Decodable { let obj_type: String; let obj_token: String }
        let node: Node
    }
    private struct Page<T: Decodable>: Decodable {
        let items: [T]?
        let files: [T]?
        let has_more: Bool
        let page_token: String?
    }
    private struct DriveEntry: Decodable {
        let token: String
        let name: String
        let type: String
        let url: String?
    }
    private struct FolderContents: Decodable {
        let has_more: Bool
    }
    private struct RecordResult: Decodable {
        struct Record: Decodable { let record_id: String }
        let record: Record
    }
    private struct DocumentResult: Decodable {
        struct Document: Decodable { let document_id: String }
        let document: Document
    }
    private struct BlockResult: Decodable {
        struct Child: Decodable { let block_id: String }
        let children: [Child]
    }
}
