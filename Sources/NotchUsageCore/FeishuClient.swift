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
        case .tableLink: "请从目标数据表复制包含 table 参数的飞书多维表格链接。"
        case .folderLink: "请粘贴飞书云空间文件夹的链接。"
        case .tableFields: "请准备文本类型的索引列，以及名为「来源链接」的文本或超链接列。"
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

    /// Checks credentials and reads configured destinations without creating any content.
    public func validate(_ configuration: FeishuConfiguration) async throws {
        let table = FeishuTableLink(configuration.tableURL)
        let folder = FeishuFolderLink(configuration.folderURL)
        if !configuration.tableURL.isEmpty && table == nil { throw FeishuError.tableLink }
        if !configuration.folderURL.isEmpty && folder == nil { throw FeishuError.folderLink }

        let token = try await accessToken(configuration)
        if let table { _ = try await collectionFields(for: table, token: token) }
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
        let fields = try await collectionFields(for: table, token: token)
        let sourceURL = source.absoluteString
        let title = article?.metadata.title ?? source.host ?? sourceURL
        var values: [String: Any] = [fields.title.name: title]
        values[fields.link.name] = fields.link.type == 15 ? ["text": "查看原文", "link": sourceURL] : sourceURL

        var savedBody = false
        if let bodyField = fields.body, let article, let text = Self.articleText(article) {
            values[bodyField.name] = text
            savedBody = true
        }

        let record: RecordResult
        do {
            record = try await request(
                fields.path + "/records", token: token, body: ["fields": values],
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

    private func collectionFields(for table: FeishuTableLink, token: String) async throws -> TableFields {
        var appToken = table.token
        if table.isWiki {
            let response: WikiNodeResult = try await request(
                "/wiki/v2/spaces/get_node", token: token, query: [.init(name: "token", value: table.token)]
            )
            guard response.node.obj_type == "bitable", FeishuResourceLink.isToken(response.node.obj_token) else {
                throw FeishuError.tableLink
            }
            appToken = response.node.obj_token
        }

        let path = "/bitable/v1/apps/\(appToken)/tables/\(table.tableID)"
        var fields: [TableField] = []
        var pageToken: String?
        var visited = Set<String>()
        repeat {
            var query = [URLQueryItem(name: "page_size", value: "100")]
            if let pageToken { query.append(.init(name: "page_token", value: pageToken)) }
            let page: FieldList = try await request(path + "/fields", token: token, query: query)
            fields.append(contentsOf: page.items)
            pageToken = nil
            if page.has_more {
                guard let next = page.page_token, !next.isEmpty, visited.insert(next).inserted else {
                    throw FeishuError.invalidResponse
                }
                pageToken = next
            }
        } while pageToken != nil

        guard let title = fields.first(where: { $0.is_primary == true && $0.type == 1 }),
              let link = fields.first(where: { $0.name == "来源链接" && [1, 15].contains($0.type) && $0.name != title.name }) else {
            throw FeishuError.tableFields
        }
        let body = fields.first { $0.name == "正文" && $0.type == 1 && $0.name != title.name }
        return .init(path: path, title: title, link: link, body: body)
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

    private static func articleText(_ article: WebArticle) -> String? {
        let paragraphs: [String] = article.nodes.compactMap { node in
            switch node {
            case let .heading(_, text), let .paragraph(text), let .quote(text), let .code(_, text): text
            case let .listItem(text): "• \(text)"
            case let .richText(_, runs): runs.map(\.text).joined()
            case .image, .canvasPage, .video: nil
            }
        }
        guard !paragraphs.isEmpty else { return nil }
        let metadata = [article.metadata.author, article.metadata.publishedAt, article.metadata.summary].compactMap { $0 }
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
    private struct TableField: Decodable {
        let field_name: String
        let type: Int
        let is_primary: Bool?
        var name: String { field_name }
    }
    private struct FieldList: Decodable {
        let items: [TableField]
        let has_more: Bool
        let page_token: String?
    }
    private struct TableFields {
        let path: String
        let title: TableField
        let link: TableField
        let body: TableField?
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
