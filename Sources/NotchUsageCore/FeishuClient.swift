import Foundation
import ImageIO
import UniformTypeIdentifiers

public enum FeishuError: LocalizedError, Equatable, Sendable {
    case credentials
    case tableLink
    case folderLink
    case personalFolderForbidden
    case tableFields
    case articleBodyUnavailable
    case articleImageUnavailable
    case noteFields
    case api(Int)
    case missingScopes(operation: String, scopes: [String], suggested: String?)
    case resourceForbidden(operation: String, resource: String, writes: Bool, code: Int)
    case http(Int)
    case invalidResponse

    public var errorDescription: String? {
        switch self {
        case .credentials: "请检查企业自建应用的 App ID 和 App Secret。"
        case .tableLink: "请使用飞书多维表格链接，并选择其中的数据表。知识库页面需指向多维表格。"
        case .folderLink: "请在「工具 → 飞书」选择云空间文件夹。"
        case .personalFolderForbidden: "飞书账号无法编辑所选文件夹。请在「工具 → 飞书」选择有编辑权限的文件夹。"
        case .tableFields: "请重新读取数据表并映射标题与原文链接。每个项目需选择类型匹配且不同的列。"
        case .articleImageUnavailable: "公众号或网页原图无法读取，或超过飞书图片上传大小限制。"
        case .articleBodyUnavailable: "未能获取公众号正文，本次未向飞书新增收藏。若出现微信验证，请完成后重试。"
        case .noteFields: "请在笔记数据表中分别映射标题和正文两个文本字段，也可以套用笔记模板。"
        case let .missingScopes(operation, scopes, suggested):
            Self.permissionMessage(operation: operation, scopes: scopes, suggested: suggested)
        case let .resourceForbidden(operation, resource, writes, code):
            "「\(operation)」被飞书拒绝（\(code)）。请由\(resource)的所有者添加当前飞书自建应用，并授予\(writes ? "编辑" : "阅读")权限。"
        case .api(let code): "飞书接口返回错误 \(code)。请检查应用权限和目标资源的协作权限。"
        case .http(let status): "飞书连接失败（HTTP \(status)）。"
        case .invalidResponse: "飞书返回了无法确认的响应。"
        }
    }

    private static func permissionMessage(operation: String, scopes: [String], suggested: String?) -> String {
        var message = "「\(operation)」缺少飞书 API 权限（99991672）。"
        if let suggested { message += "\n建议开通：\(suggested)。" }
        if scopes.count > 1 {
            message += "\n飞书返回的可用权限：\(scopes.joined(separator: "、"))。"
        }
        message += "\n在应用权限管理中开通后，创建并发布新版本，再重试。"
        return message
    }
}

public struct FeishuDocument: Equatable, Sendable {
    public let url: URL
    public let contentAdded: Bool
    public let contentIssue: FeishuError?

    init(url: URL, contentAdded: Bool, contentIssue: FeishuError? = nil) {
        self.url = url
        self.contentAdded = contentAdded
        self.contentIssue = contentIssue
    }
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

public struct FeishuNoteRecord: Equatable, Sendable {
    public let url: URL
    public let opensRecord: Bool
}

public struct FeishuPersonalFolder: Identifiable, Equatable, Sendable {
    public let id: String
    public let name: String
    public let path: String
    public let url: String
}

public struct FeishuPersonalFolderListing: Equatable, Sendable {
    public let folders: [FeishuPersonalFolder]
    public let inaccessibleBranches: Int
}

public struct FeishuArticleTemplateResult: Sendable {
    public let fields: [FeishuTableField]
    public let mapping: FeishuFieldMapping
    public let addedCount: Int
}

public struct FeishuClient: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, Int)

    private let send: Transport
    private let userAuthorization: FeishuUserAuthorization

    public init(userAuthorization: FeishuUserAuthorization = .shared, send: @escaping Transport = { request in
        let (data, response) = try await URLSession.shared.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw FeishuError.invalidResponse }
        return (data, response.statusCode)
    }) {
        self.send = send
        self.userAuthorization = userAuthorization
    }

    public func listDrive(
        _ configuration: FeishuConfiguration, in folderURL: String? = nil
    ) async throws -> [FeishuDriveChoice] {
        try await listDrive(token: accessToken(configuration), in: folderURL)
    }

    private func listDrive(token: String, in folderURL: String? = nil) async throws -> [FeishuDriveChoice] {
        let folder = folderURL.flatMap(FeishuFolderLink.init)
        if folderURL != nil && folder == nil { throw FeishuError.folderLink }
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
            let valid = folder ? FeishuFolderLink(link)?.token == item.token : FeishuBaseLink(link) != nil
            return .init(id: item.token, name: item.name, url: valid ? link : fallback, isFolder: folder)
        }
    }

    public func listPersonalFolders(_ configuration: FeishuConfiguration) async throws -> FeishuPersonalFolderListing {
        let token = try await userAuthorization.accessToken(for: configuration)
        let root = try await listDrive(token: token)
        var seen = Set<String>()
        var folders = Self.personalFolders(in: root, parent: nil, seen: &seen)
        var index = 0
        var inaccessibleBranches = 0
        while index < folders.count {
            let parent = folders[index]
            index += 1
            do {
                let children = try await listDrive(token: token, in: parent.url)
                folders.append(contentsOf: Self.personalFolders(in: children, parent: parent, seen: &seen))
            } catch FeishuError.resourceForbidden {
                inaccessibleBranches += 1
            }
        }
        folders.sort { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
        return .init(folders: folders, inaccessibleBranches: inaccessibleBranches)
    }

    private static func personalFolders(
        in entries: [FeishuDriveChoice], parent: FeishuPersonalFolder?, seen: inout Set<String>
    ) -> [FeishuPersonalFolder] {
        entries.compactMap { item in
            guard item.isFolder, seen.insert(item.id).inserted else { return nil }
            let name = item.name.isEmpty ? "未命名文件夹" : item.name
            let path = parent.map { "\($0.path) / \(name)" } ?? name
            return .init(id: item.id, name: name, path: path, url: item.url)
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

    public func readFields(
        _ configuration: FeishuConfiguration, purpose: FeishuTablePurpose = .collection
    ) async throws -> [FeishuTableField] {
        guard let table = FeishuTableLink(configuration.tableURL(for: purpose)) else { throw FeishuError.tableLink }
        let token = try await accessToken(configuration)
        return try await collectionFields(for: table, token: token).fields
    }

    public func applyArticleTemplate(_ configuration: FeishuConfiguration) async throws -> FeishuArticleTemplateResult {
        try await applyFieldTemplate(configuration, purpose: .collection)
    }

    public func applyFieldTemplate(
        _ configuration: FeishuConfiguration, purpose: FeishuTablePurpose
    ) async throws -> FeishuArticleTemplateResult {
        guard let table = FeishuTableLink(configuration.tableURL(for: purpose)) else { throw FeishuError.tableLink }
        let token = try await accessToken(configuration)
        var schema = try await collectionFields(for: table, token: token)
        var mapping = FeishuFieldMapping(
            suggesting: schema.fields, preserving: configuration.fieldMapping(for: purpose), for: purpose
        )
        var occupiedNames = Set(schema.fields.map(\.name))
        var addedCount = 0

        for field in purpose.fields where mapping[field] == nil {
            let name = field.templateName(avoiding: occupiedNames)
            let result: FieldCreationResult = try await request(
                schema.path + "/fields", token: token,
                body: ["field_name": name, "type": field.templateType]
            )
            guard field.accepts(result.field), occupiedNames.insert(result.field.name).inserted,
                  !schema.fields.contains(where: { $0.id == result.field.id }) else {
                throw FeishuError.invalidResponse
            }
            schema.fields.append(result.field)
            mapping[field] = result.field.id
            addedCount += 1
        }
        return .init(fields: schema.fields, mapping: mapping, addedCount: addedCount)
    }

    /// Checks credentials and reads configured destinations without creating any content.
    public func validate(_ configuration: FeishuConfiguration) async throws {
        let table = FeishuTableLink(configuration.tableURL)
        let notesTable = configuration.noteTableURL.flatMap(FeishuTableLink.init)
        let folder = FeishuFolderLink(configuration.folderURL)
        if !configuration.tableURL.isEmpty && table == nil { throw FeishuError.tableLink }
        if !configuration.folderURL.isEmpty && folder == nil { throw FeishuError.folderLink }
        if configuration.noteTableURL?.isEmpty == false && notesTable == nil { throw FeishuError.tableLink }

        let token = try await accessToken(configuration)
        if let table {
            let fields = try await collectionFields(for: table, token: token).fields
            _ = try Self.resolvedMapping(configuration.fieldMapping, fields: fields)
        }
        if let notesTable {
            let schema = try await collectionFields(for: notesTable, token: token)
            let mapping = configuration.noteFieldMapping ?? .init(suggesting: schema.fields, for: .note)
            guard mapping.isValid(for: schema.fields, purpose: .note) else { throw FeishuError.noteFields }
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

        if WebCaptureUserAgentPolicy.isPublicWeChatArticleURL(source),
           mapping[.body] != nil,
           !savedBody {
            throw FeishuError.articleBodyUnavailable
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

    public func createNote(
        configuration: FeishuConfiguration, calendarContext: NotionCalendarPageContext? = nil, now: Date = .now
    ) async throws -> FeishuNoteRecord {
        guard let target = configuration.noteTableURL, let table = FeishuTableLink(target),
              let tableURL = table.base.url(selecting: table.tableID).flatMap(URL.init(string:)) else {
            throw FeishuError.tableLink
        }
        let token = try await accessToken(configuration)
        let schema = try await collectionFields(for: table, token: token)
        let mapping = configuration.noteFieldMapping ?? .init(suggesting: schema.fields, for: .note)
        guard mapping.isValid(for: schema.fields, purpose: .note),
              let title = schema.fields.first(where: { $0.id == mapping[.title] }),
              let body = schema.fields.first(where: { $0.id == mapping[.body] }) else {
            throw FeishuError.noteFields
        }

        var values = [title.name: Self.documentTitle(.note, calendarContext: calendarContext, now: now)]
        if let calendarContext { values[body.name] = Self.noteBody(calendarContext) }
        let path = schema.path + "/records"
        let created: RecordResult = try await request(
            path, token: token, body: ["fields": values],
            query: [.init(name: "client_token", value: UUID().uuidString.lowercased())]
        )
        let recordID = created.record.record_id
        guard FeishuResourceLink.isToken(recordID) else { throw FeishuError.invalidResponse }

        // The write already succeeded. A missing record link must not trigger another write.
        let details: RecordResult? = try? await request(
            path + "/" + recordID, token: token, query: [.init(name: "with_shared_url", value: "true")]
        )
        if let link = details?.record.record_url,
           let resource = FeishuResourceLink(link), resource.path.first == "record",
           let url = resource.components.url {
            return .init(url: url, opensRecord: true)
        }
        return .init(url: tableURL, opensRecord: false)
    }

    private static func noteBody(_ context: NotionCalendarPageContext) -> String {
        let lines: [String] = context.blocks.compactMap { block in
            switch block {
            case let .heading(_, text), let .paragraph(text), let .listItem(text): text
            case let .richText(_, runs):
                runs.map { run in run.linkURL.map { "\(run.text) \($0.absoluteString)" } ?? run.text }.joined()
            default: nil
            }
        }
        return String(decoding: lines.joined(separator: "\n").utf8.prefix(98_000), as: UTF8.self)
    }

    public func validateDocuments(_ configuration: FeishuConfiguration) async throws {
        let locations = FeishuDocumentDestination.allCases.compactMap { destination -> (FeishuDocumentDestination, String)? in
            guard let url = configuration.documentFolderURL(for: destination), !url.isEmpty else { return nil }
            return (destination, url)
        }
        let folders = locations.compactMap { destination, url in FeishuFolderLink(url).map { (destination, $0) } }
        guard !folders.isEmpty, folders.count == locations.count else { throw FeishuError.folderLink }
        var tokens: [Bool: String] = [:]
        var verified: [Bool: Set<String>] = [:]
        for (destination, folder) in folders {
            let personal = configuration.personalFolderName(for: destination) != nil
            guard verified[personal, default: []].insert(folder.token).inserted else { continue }
            let token: String
            if let existing = tokens[personal] {
                token = existing
            } else {
                token = try await documentToken(configuration, destination: destination)
                tokens[personal] = token
            }
            let _: FolderContents = try await request("/drive/v1/files", token: token, query: [
                .init(name: "folder_token", value: folder.token), .init(name: "page_size", value: "1")
            ])
        }
    }

    public func createDocument(
        _ kind: NotionQuickActionShortcutTarget, calendarContext: NotionCalendarPageContext? = nil,
        configuration: FeishuConfiguration, now: Date = .now
    ) async throws -> FeishuDocument {
        let title = Self.documentTitle(kind, calendarContext: calendarContext, now: now)
        let template: [NotionPageBlock] = switch kind {
        case .meetingRecord:
            [.heading(level: 2, text: "议题"), .heading(level: 2, text: "讨论记录"),
             .heading(level: 2, text: "会议结论"), .heading(level: 2, text: "行动项")]
        case .note:
            [.heading(level: 2, text: "笔记")]
        }
        let blocks = ((calendarContext?.blocks ?? []) + template).compactMap(Self.documentBlock)
        return try await writeDocument(
            title: title, blocks: blocks, configuration: configuration, destination: .init(notesAction: kind)
        )
    }

    public func createQuickCaptureDocument(
        _ note: QuickCaptureNote, configuration: FeishuConfiguration
    ) async throws -> FeishuDocument {
        let textBlock = note.bodyBlock.flatMap(Self.documentBlock).map { [$0] } ?? []
        let images = note.images.map { DocumentBlock.image(.attachment($0)) }
        return try await writeDocument(
            title: note.title, blocks: textBlock + images, configuration: configuration, destination: .quickCapture
        )
    }

    public func createArticleDocument(
        _ article: WebArticle, configuration: FeishuConfiguration
    ) async throws -> FeishuDocument {
        let assets = article.nodes.compactMap { node -> CanvasCaptureAsset? in
            guard case let .canvasPage(asset) = node else { return nil }
            return asset
        }
        defer { CanvasCaptureAsset.removeBatch(containing: assets) }

        let metadata = article.metadata
        let header: [NotionPageBlock] = [.link(text: "查看原文", externalURL: metadata.sourceURL)] +
            [metadata.author, metadata.publishedAt].compactMap { value in value.map(NotionPageBlock.paragraph) }
        var blocks = header.compactMap(Self.documentBlock)
        if let cover = metadata.coverURL, !article.nodes.contains(where: {
            guard case let .image(sourceURL, _) = $0 else { return false }
            return sourceURL == cover
        }) {
            blocks.append(.image(cover))
        }
        for node in article.nodes {
            if case let .canvasPage(asset) = node {
                blocks.append(.image(asset.fileURL))
            } else {
                blocks.append(contentsOf: article.blocks(for: node, maximumCharacters: 1_500)
                    .compactMap(Self.documentBlock))
            }
        }
        return try await writeDocument(
            title: String(metadata.title.prefix(200)), blocks: blocks,
            referrer: metadata.sourceURL, configuration: configuration, destination: .collection
        )
    }

    private struct DocumentBlock {
        let payload: [String: Any]
        var imageSource: DocumentImageSource?

        static func image(_ url: URL) -> Self {
            image(.url(url))
        }

        static func image(_ source: DocumentImageSource) -> Self {
            .init(payload: ["block_type": 27, "image": [String: String]()], imageSource: source)
        }
    }

    private enum DocumentImageSource {
        case url(URL)
        case attachment(QuickCaptureImage)
    }

    private func writeDocument(
        title: String, blocks: [DocumentBlock], referrer: URL? = nil,
        configuration: FeishuConfiguration, destination: FeishuDocumentDestination
    ) async throws -> FeishuDocument {
        guard let folderURL = configuration.documentFolderURL(for: destination),
              let folder = FeishuFolderLink(folderURL) else { throw FeishuError.folderLink }
        let token = try await documentToken(configuration, destination: destination)
        let result: DocumentResult
        do {
            result = try await request(
                "/docx/v1/documents", token: token, body: ["folder_token": folder.token, "title": title]
            )
        } catch FeishuError.resourceForbidden where configuration.personalFolderName(for: destination) != nil {
            throw FeishuError.personalFolderForbidden
        }
        let id = result.document.document_id
        guard FeishuResourceLink.isToken(id),
              let url = URL(string: "https://\(folder.host)/docx/\(id)") else { throw FeishuError.invalidResponse }

        let blocksPath = "/docx/v1/documents/\(id)/blocks"
        var images: [(blockID: String, source: DocumentImageSource)] = []
        do {
            for offset in stride(from: 0, to: blocks.count, by: 50) {
                let batch = blocks[offset..<min(offset + 50, blocks.count)]
                let response: BlockResult = try await request(
                    blocksPath + "/\(id)/children", token: token,
                    body: ["children": batch.map(\.payload), "index": offset]
                )
                guard response.children.count == batch.count else { throw FeishuError.invalidResponse }
                for (block, child) in zip(batch, response.children) {
                    if let source = block.imageSource {
                        guard FeishuResourceLink.isToken(child.block_id) else { throw FeishuError.invalidResponse }
                        images.append((child.block_id, source))
                    }
                }
            }
        } catch {
            // Keep the original document link when a write failed after creation.
            return .init(url: url, contentAdded: false, contentIssue: error as? FeishuError ?? .invalidResponse)
        }

        var imageIssue: FeishuError?
        for image in images {
            do {
                let mediaToken = try await uploadDocumentImage(
                    from: image.source, referrer: referrer, documentID: id, blockID: image.blockID, token: token
                )
                let _: UpdatedBlock = try await request(
                    blocksPath + "/\(image.blockID)", token: token,
                    body: ["replace_image": ["token": mediaToken]], method: "PATCH"
                )
            } catch {
                if imageIssue == nil { imageIssue = error as? FeishuError ?? .articleImageUnavailable }
                if Task.isCancelled { break }
            }
        }
        return .init(url: url, contentAdded: imageIssue == nil, contentIssue: imageIssue)
    }

    private func uploadDocumentImage(
        from source: DocumentImageSource, referrer: URL?, documentID: String, blockID: String, token: String
    ) async throws -> String {
        try Task.checkCancellation()
        let image = try await documentImage(from: source, referrer: referrer)
        let data = image.data
        let fileName = image.filename
        let boundary = UUID().uuidString
        let route = "{\"drive_route_token\":\"\(documentID)\"}"
        let fields = [
            ("file_name", fileName), ("parent_type", "docx_image"), ("parent_node", blockID),
            ("size", String(data.count)), ("extra", route)
        ]
        var body = Data()
        for (name, value) in fields {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(name)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(fileName)\"\r\nContent-Type: \(image.mimeType)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))

        let path = "/drive/v1/medias/upload_all"
        var upload = URLRequest(url: URL(string: "https://open.feishu.cn/open-apis" + path)!, timeoutInterval: 45)
        upload.httpMethod = "POST"
        upload.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        upload.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        upload.httpBody = body
        let (response, status) = try await send(upload)
        let result = try decode(APIStatus.self, from: response)
        guard result.code == 0 else { throw Self.apiError(result, path: path, writes: true) }
        guard (200..<300).contains(status) else { throw FeishuError.http(status) }
        let mediaToken = try decode(APIResult<UploadedMedia>.self, from: response).data.file_token
        guard FeishuResourceLink.isToken(mediaToken) else { throw FeishuError.invalidResponse }
        return mediaToken
    }

    private func documentImage(
        from source: DocumentImageSource, referrer: URL?
    ) async throws -> (data: Data, filename: String, mimeType: String) {
        let url: URL
        switch source {
        case let .attachment(image): return (image.data, image.filename, image.mimeType)
        case let .url(imageURL): url = imageURL
        }
        let data: Data
        if url.isFileURL {
            data = try Data(contentsOf: url, options: .mappedIfSafe)
        } else {
            guard CollectionURLValidation.isPublicHTTPSLink(url.absoluteString) else {
                throw FeishuError.articleImageUnavailable
            }
            var download = URLRequest(url: url, timeoutInterval: 25)
            download.setValue(referrer?.absoluteString, forHTTPHeaderField: "Referer")
            let (imageData, status) = try await send(download)
            guard (200..<300).contains(status) else { throw FeishuError.articleImageUnavailable }
            data = imageData
        }
        guard data.count <= 20 * 1_024 * 1_024,
              let image = CGImageSourceCreateWithData(data as CFData, nil),
              let format = CGImageSourceGetType(image),
              let fileType = UTType(format as String),
              let fileExtension = fileType.preferredFilenameExtension else {
            throw FeishuError.articleImageUnavailable
        }

        return (data, "image.\(fileExtension)", fileType.preferredMIMEType ?? "application/octet-stream")
    }

    private func documentToken(_ configuration: FeishuConfiguration, destination: FeishuDocumentDestination) async throws -> String {
        if configuration.personalFolderName(for: destination) != nil {
            return try await userAuthorization.accessToken(for: configuration)
        }
        return try await accessToken(configuration)
    }

    private func accessToken(_ configuration: FeishuConfiguration) async throws -> String {
        guard configuration.hasCredentials else { throw FeishuError.credentials }
        let data = try await responseData(
            "/auth/v3/tenant_access_token/internal",
            body: ["app_id": configuration.appID, "app_secret": configuration.appSecret]
        )
        let result = try decode(TokenResult.self, from: data)
        if result.code != 0 {
            let status = try decode(APIStatus.self, from: data)
            throw Self.apiError(status, path: "/auth/v3/tenant_access_token/internal")
        }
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
                guard let next = page.next_page_token ?? page.page_token, !next.isEmpty, visited.insert(next).inserted else {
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
        _ path: String, token: String? = nil, body: [String: Any]? = nil, query: [URLQueryItem] = [],
        method: String? = nil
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
            request.httpMethod = method ?? "POST"
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.withoutEscapingSlashes])
        }
        let (data, status) = try await send(request)
        if !(200..<300).contains(status) {
            if let error = try? decode(APIStatus.self, from: data), error.code != 0 {
                throw Self.apiError(error, path: path, writes: body != nil, query: query)
            }
            throw FeishuError.http(status)
        }
        return data
    }

    private func request<T: Decodable>(
        _ path: String, token: String, body: [String: Any]? = nil, query: [URLQueryItem] = [],
        method: String? = nil
    ) async throws -> T {
        let data = try await responseData(path, token: token, body: body, query: query, method: method)
        // Some API errors include a differently shaped "data" field. Check code first.
        let status = try decode(APIStatus.self, from: data)
        guard status.code == 0 else { throw Self.apiError(status, path: path, writes: body != nil, query: query) }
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

    private static func documentBlock(_ block: NotionPageBlock) -> DocumentBlock? {
        let kind: WebArticleRichTextBlockKind
        let runs: [WebArticleTextRun]
        switch block {
        case let .heading(level, text): (kind, runs) = (.heading(level: level), [.init(text: text)])
        case let .paragraph(text): (kind, runs) = (.paragraph, [.init(text: text)])
        case let .listItem(text): (kind, runs) = (.listItem, [.init(text: text)])
        case let .richText(blockKind, textRuns): (kind, runs) = (blockKind, textRuns)
        case let .quote(text), let .code(_, text): (kind, runs) = (.paragraph, [.init(text: text)])
        case let .link(text, url): (kind, runs) = (.paragraph, [.init(text: text, linkURL: url)])
        case let .image(url, _): return .image(url)
        case .notionHostedImage: return nil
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
        return .init(payload: ["block_type": type, key: ["elements": elements]])
    }

    private static func apiError(
        _ status: APIStatus, path: String, writes: Bool = false, query: [URLQueryItem] = []
    ) -> FeishuError {
        let (operation, recommended, resource) = permissionContext(
            for: path, writes: writes, hasFolder: query.contains { $0.name == "folder_token" }
        )
        if status.code == 91403 || status.code == 1061004 {
            return .resourceForbidden(operation: operation, resource: resource, writes: writes, code: status.code)
        }
        guard status.code == 99991672 else { return .api(status.code) }
        var seen = Set<String>()
        let scopes = (status.error?.permission_violations ?? []).compactMap { violation -> String? in
            guard violation.type == "action_scope_required", let name = violation.subject,
                  name.range(of: #"^[a-zA-Z0-9_.-]+(?::[a-zA-Z0-9_.-]+)+$"#, options: .regularExpression) != nil,
                  name.count <= 128, seen.insert(name).inserted else { return nil }
            return name
        }
        let suggested = if let recommended, scopes.isEmpty || scopes.contains(recommended) {
            recommended
        } else {
            scopes.first
        }
        return .missingScopes(operation: operation, scopes: scopes, suggested: suggested)
    }

    private static func permissionContext(
        for path: String, writes: Bool, hasFolder: Bool
    ) -> (operation: String, recommended: String?, resource: String) {
        switch path {
        case "/wiki/v2/spaces/get_node": return ("读取知识库节点", "wiki:node:read", "目标知识库节点")
        case "/drive/v1/medias/upload_all":
            return ("上传文档图片", FeishuPermissionSetup.uploadDocumentMediaScope, "目标文档")
        case "/drive/v1/files":
            return hasFolder
                ? ("读取文件夹", FeishuPermissionSetup.listFolderScope, "目标文件夹")
                : ("读取应用云空间", FeishuPermissionSetup.listFolderScope, "相关云空间资源")
        case "/docx/v1/documents":
            return ("创建飞书文档", FeishuPermissionSetup.createDocumentScope, "目标文件夹")
        case "/auth/v3/tenant_access_token/internal": return ("获取应用访问凭证", nil, "目标资源")
        default: break
        }

        if path.hasSuffix("/tables") { return ("列出多维表格中的数据表", "base:table:read", "目标多维表格") }
        if path.hasSuffix("/fields") {
            return writes
                ? ("新增数据表字段", "base:field:create", "目标多维表格")
                : ("读取数据表字段", "base:field:read", "目标多维表格")
        }
        if path.hasSuffix("/records") { return ("写入数据表记录", "base:record:create", "目标多维表格") }
        if path.hasSuffix("/children") || path.contains("/blocks/") {
            return ("写入飞书文档正文", FeishuPermissionSetup.writeDocumentScope, "目标文档")
        }
        return ("调用飞书接口", nil, "目标资源")
    }

    private struct APIStatus: Decodable {
        struct Detail: Decodable {
            struct PermissionViolation: Decodable {
                let type: String?
                let subject: String?
            }
            let permission_violations: [PermissionViolation]?
        }

        let code: Int
        let error: Detail?
    }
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
        let next_page_token: String?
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
    private struct FieldCreationResult: Decodable {
        let field: FeishuTableField
    }
    private struct RecordResult: Decodable {
        struct Record: Decodable {
            let record_id: String
            let record_url: String?
        }
        let record: Record
    }
    private struct UploadedMedia: Decodable { let file_token: String }
    private struct UpdatedBlock: Decodable {
        let block: BlockResult.Child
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
