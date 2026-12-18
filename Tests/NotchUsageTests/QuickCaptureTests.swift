import AppKit
import Foundation
import NotchUsageCore

@MainActor
enum QuickCaptureTests {
    static func run() async {
        TestCase.run("快速记录保留多行正文、标签和中文") {
            let note = try QuickCaptureNote("  第一行\r\n\r\n第二行 😀 #灵感  ")
            TestCase.expectEqual(note.title, "第一行")
            TestCase.expectEqual(note.text, "  第一行\n\n第二行 😀 #灵感  ")
        }

        TestCase.run("速记允许纯图片，并校验图片格式及张数") {
            let image = try QuickCaptureImage(data: png)
            let note = try QuickCaptureNote("", images: [image])
            TestCase.expectEqual(note.title, "图片速记")
            TestCase.expectEqual(note.images.first?.mimeType, "image/png")
            do {
                _ = try QuickCaptureImage(data: Data("not an image".utf8))
                TestCase.expectEqual("拒绝", "非图片被接收")
            } catch QuickCaptureImage.ValidationError.unsupportedFormat {}
            do {
                _ = try QuickCaptureNote("正文", images: Array(repeating: image, count: QuickCaptureNote.maximumImages + 1))
                TestCase.expectEqual("拒绝", "超出张数仍被接收")
            } catch QuickCaptureNote.ValidationError.tooManyImages {}
        }

        await TestCase.run("速记服务显示 Obsidian 独立目录，图文按顺序引用本地附件，打开链接指向实际文件") {
            let f = try ObsidianFixture()
            defer { f.clean() }
            TestCase.expectEqual(QuickCaptureDestination(rawValue: "Obsidian")?.settings, .obsidian)
            TestCase.expectEqual(QuickCaptureDestination.allCases.map(\.settings), [.flomo, .notion, .feishu, .obsidian])
            TestCase.expectNil(f.service.targets()[.obsidian])
            let config = ObsidianCollectionConfiguration(vaultPath: f.vault.path, quickCaptureFolder: "灵感/素材 & C++")
            try f.store.save(config)
            TestCase.expectEqual(f.service.targets()[.obsidian], "本地仓库 / 灵感/素材 & C++")
            let image = try QuickCaptureImage(data: png)
            let note = try QuickCaptureNote("配图\n\n#素材", images: [image, image])
            let file = try savedObsidianFile(try await f.service.save(note, to: .obsidian))
            let folder = f.vault.appendingPathComponent(config.quickCaptureFolder)
            TestCase.expectEqual(file.path, folder.appendingPathComponent("配图.md").path)
            let attachments = folder.appendingPathComponent("附件")
            let names = try FileManager.default.contentsOfDirectory(atPath: attachments.path).sorted()
            TestCase.expectEqual(names.count, 2)
            var expected = note.text
            for (index, name) in names.enumerated() {
                TestCase.expectEqual(name.hasSuffix("-\(index + 1).png"), true)
                TestCase.expectEqual(try Data(contentsOf: attachments.appendingPathComponent(name)), png)
                expected += "\n\n![图片 \(index + 1)](<附件/\(name)>)"
            }
            TestCase.expectEqual(try String(contentsOf: file, encoding: .utf8), expected)
        }

        await TestCase.run("Obsidian 速记断开或附件目录异常时不生成空笔记，恢复后可用原图片重试") {
            let f = try ObsidianFixture()
            defer { f.clean() }
            let config = ObsidianCollectionConfiguration(vaultPath: f.vault.path, quickCaptureFolder: "")
            let note = try QuickCaptureNote("", images: [QuickCaptureImage(data: png)])
            try f.store.save(config)
            TestCase.expectEqual(f.service.targets()[.obsidian], "本地仓库")
            try f.store.clear()
            TestCase.expectNil(f.service.targets()[.obsidian])
            do {
                _ = try await f.service.save(note, to: .obsidian)
                TestCase.expectEqual("拒绝", "断开后仍返回成功")
            } catch {
                TestCase.expectEqual(error.localizedDescription, QuickCaptureService.obsidianSetupMessage)
            }
            try f.store.save(config)
            let attachments = f.vault.appendingPathComponent("附件")
            try FileManager.default.createSymbolicLink(at: attachments, withDestinationURL: f.root)
            do {
                _ = try await f.service.save(note, to: .obsidian)
                TestCase.expectEqual("拒绝", "通过链接写入了附件")
            } catch ObsidianCollectionError.invalidFolder {}
            TestCase.expectEqual(try FileManager.default.contentsOfDirectory(atPath: f.vault.path).sorted(), [".obsidian", "附件"])
            TestCase.expectEqual(try FileManager.default.contentsOfDirectory(atPath: f.root.path).count, 2)
            try FileManager.default.removeItem(at: attachments)
            let first = try savedObsidianFile(try await f.service.save(note, to: .obsidian))
            let next = try savedObsidianFile(try await f.service.save(note, to: .obsidian))
            TestCase.expectEqual(first.path, f.vault.path + "/图片速记.md")
            TestCase.expectEqual(next.path, f.vault.path + "/图片速记 (2).md")
            let bodies = try [first, next].map { try String(contentsOf: $0, encoding: .utf8) }
            let names = try FileManager.default.contentsOfDirectory(atPath: attachments.path)
            TestCase.expectEqual(names.count, 2)
            for name in names {
                TestCase.expectEqual(bodies.filter { $0 == "![图片 1](<附件/\(name)>)" }.count, 1)
                TestCase.expectEqual(try Data(contentsOf: attachments.appendingPathComponent(name)), png)
            }
        }

        await TestCase.run("Obsidian 写完速记图片后断开连接，只清理本次附件并保留原文件") {
            let f = try ObsidianFixture()
            defer { f.clean() }
            let config = ObsidianCollectionConfiguration(vaultPath: f.vault.path, quickCaptureFolder: "")
            try f.store.save(config)
            let attachments = f.vault.appendingPathComponent("附件")
            try FileManager.default.createDirectory(at: attachments, withIntermediateDirectories: false)
            let existing = attachments.appendingPathComponent("原图.png")
            try png.write(to: existing)
            let store = DisconnectAfterAttachment(store: f.store, attachments: attachments)
            let note = try QuickCaptureNote("临时速记", images: [QuickCaptureImage(data: png)])
            do {
                _ = try await ObsidianNoteWriter(store: store).createQuickCapture(note, configuration: config)
                TestCase.expectEqual("拒绝", "断开后仍写入笔记")
            } catch ObsidianCollectionError.configurationChanged {}
            TestCase.expectNil(try f.store.load())
            TestCase.expectEqual(try FileManager.default.contentsOfDirectory(atPath: f.vault.path).sorted(), [".obsidian", "附件"])
            TestCase.expectEqual(try FileManager.default.contentsOfDirectory(atPath: attachments.path), ["原图.png"])
            TestCase.expectEqual(try Data(contentsOf: existing), png)
            try f.store.save(config)
            let file = try savedObsidianFile(try await f.service.save(note, to: .obsidian))
            TestCase.expectEqual(file.lastPathComponent, "临时速记.md")
            TestCase.expectEqual(try FileManager.default.contentsOfDirectory(atPath: attachments.path).count, 2)
        }

        await TestCase.run("Flomo 仅向官方记录地址提交正文，并检查业务状态") {
            let note = try QuickCaptureNote("中文\n#灵感")
            let transport = QuickCaptureFixture([(#"{"code":0}"#, 200), (#"{"code":1,"message":"private"}"#, 200)])
            let client = FlomoQuickCaptureClient { request in
                try await transport.sendResponse(request)
            }
            let endpoint = URL(string: "https://flomoapp.com/iwh/M0000/example/")!
            do {
                try await client.save(QuickCaptureNote("中文", images: [QuickCaptureImage(data: png)]), to: endpoint)
                TestCase.expectEqual("拒绝", "图片被静默丢弃")
            } catch FlomoQuickCaptureError.imagesUnsupported {}
            try await client.save(note, to: endpoint)
            do {
                try await client.save(note, to: endpoint)
                TestCase.expectEqual("拒绝", "被当成成功")
            } catch FlomoQuickCaptureError.serviceRejected(let code) {
                TestCase.expectEqual(code, 1)
            }
            do {
                try await client.save(note, to: URL(string: "https://flomoapp.com.example.org/iwh/M0000/example/")!)
                TestCase.expectEqual("拒绝", "发送到了其他域名")
            } catch FlomoQuickCaptureError.invalidWebhook {}
            let requests = await transport.requests
            TestCase.expectEqual(requests.count, 2)
            guard let request = requests.first else { return }
            TestCase.expectEqual(request.url, endpoint)
            TestCase.expectEqual(request.httpMethod, "POST")
            TestCase.expectEqual(try body(request) as? [String: String], ["content": "中文\n#灵感"])
        }

        await TestCase.run("Flomo 的会员限制与记录 API 验证失败显示不同的操作说明") {
            let fixture = QuickCaptureFixture([
                (#"{"code":-1,"message":"API 为 PRO 用户限定功能"}"#, 200),
                (#"{"code":-1,"message":"API 地址验证失败"}"#, 200)
            ])
            let client = FlomoQuickCaptureClient { request in try await fixture.sendResponse(request) }
            let note = try QuickCaptureNote("测试")
            let endpoint = URL(string: "https://flomoapp.com/iwh/M0000/example/")!
            for expected in ["PRO 或 MAX", "重新复制"] {
                do {
                    try await client.save(note, to: endpoint)
                    TestCase.expectEqual("拒绝", "被当成成功")
                } catch let error as FlomoQuickCaptureError {
                    TestCase.expectEqual(error.localizedDescription.contains(expected), true)
                    TestCase.expectEqual(error.localizedDescription.contains(endpoint.absoluteString), false)
                }
            }
            TestCase.expectEqual(await fixture.requests.count, 2)
        }

        TestCase.run("Flomo 接受只有 URL 格式的剪贴板内容") {
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let endpoint = "https://inbox.flomoapp.com/api/v1/memo/M0000/example/"
            pasteboard.declareTypes([.URL], owner: nil)
            pasteboard.setString(endpoint, forType: .URL)
            TestCase.expectEqual(FlomoWebhookPasteboard.read(from: pasteboard)?.absoluteString, endpoint)
        }

        TestCase.run("Flomo 接受文本链接，忽略网页标题并拒绝普通网页") {
            let pasteboard = NSPasteboard.withUniqueName()
            defer { pasteboard.releaseGlobally() }
            let endpoint = "https://flomoapp.com/iwh/M0000/example/"
            TestCase.expectEqual(FlomoWebhookPasteboard.read(from: pasteboard), nil)
            pasteboard.declareTypes([.string], owner: nil)
            pasteboard.setString(" \(endpoint)\n", forType: .string)
            TestCase.expectEqual(FlomoWebhookPasteboard.read(from: pasteboard)?.absoluteString, endpoint)

            pasteboard.declareTypes([.string, .URL], owner: nil)
            pasteboard.setString("Flomo 记录 API", forType: .string)
            pasteboard.setString(endpoint, forType: .URL)
            TestCase.expectEqual(FlomoWebhookPasteboard.read(from: pasteboard)?.absoluteString, endpoint)

            pasteboard.setString("https://flomoapp.com/mine?source=incoming_webhook", forType: .URL)
            TestCase.expectEqual(FlomoWebhookPasteboard.read(from: pasteboard), nil)
        }

        TestCase.run("Flomo 配置可移除，错误链接不会覆盖本机已保存的配置") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = FileFlomoConfigurationStore(applicationSupportRoot: root)
            let endpoint = "https://flomoapp.com/iwh/M0000/example/"
            try store.save(endpoint)
            let path = root.appendingPathComponent("Nexus/flomo.json").path
            let attributes = try FileManager.default.attributesOfItem(atPath: path)
            TestCase.expectEqual((attributes[.posixPermissions] as? NSNumber)?.intValue, 0o600)
            do {
                try store.save("https://flomoapp.com/mine?source=incoming_webhook")
                TestCase.expectEqual("拒绝", "错误链接覆盖了配置")
            } catch FlomoQuickCaptureError.invalidWebhook {}
            TestCase.expectEqual(try store.load()?.absoluteString, endpoint)
            try store.clear()
            TestCase.expectEqual(try store.load(), nil)
        }

        await TestCase.run("旧版飞书笔记文件夹不会接收速记请求") {
            let fixture = QuickCaptureFixture([])
            let client = FeishuClient { request in try await fixture.sendResponse(request) }
            let configuration = FeishuConfiguration(
                appID: "cli_example", appSecret: "test-secret", tableURL: "",
                folderURL: "https://team.feishu.cn/drive/folder/fldNotes",
                collectionFolderURL: "https://team.feishu.cn/drive/folder/fldCollection"
            )
            do {
                _ = try await client.createQuickCaptureDocument(QuickCaptureNote("速记"), configuration: configuration)
                TestCase.expectEqual("拒绝", "未选择速记文件夹却发出写入")
            } catch FeishuError.folderLink {}
            TestCase.expectEqual(await fixture.requests.count, 0)
        }

        await TestCase.run("Notion 在配置的速记数据库一次创建带正文的页面") {
            let note = try QuickCaptureNote("第一行\n第二行")
            let transport = QuickCaptureFixture([
                (#"{"object":"page","url":"https://www.notion.so/4a51685d39204318b4d02078e937add1"}"#, 200)
            ])
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: root) }
            let notes = FileNotionMeetingNotesConfigurationStore(applicationSupportRoot: root)
            let captures = FileNotionMeetingNotesConfigurationStore(applicationSupportRoot: root, destination: .quickCapture)
            let notesConfiguration = NotionMeetingNotesConfiguration(
                token: "test-token", dataSourceID: "9d5ae2ee-da98-4066-8bd2-5b78127436b7",
                dataSourceTitle: "笔记库", titleProperty: "标题"
            )
            try notes.save(notesConfiguration)
            TestCase.expectEqual(try captures.load().isReady, false)
            let configuration = NotionMeetingNotesConfiguration(
                token: "test-token", dataSourceID: "0e1f5c13-8b6b-4d43-8059-0f6ebf92228e",
                dataSourceTitle: "速记库", titleProperty: "名称"
            )
            try captures.save(configuration)
            let result = try await NotionNotePageCreator(transport: transport).createQuickCapturePage(
                note, configuration: captures.load()
            )
            try captures.clear()
            TestCase.expectEqual(try captures.load().isReady, false)
            TestCase.expectEqual(try notes.load(), notesConfiguration)
            TestCase.expectEqual(result.host, "www.notion.so")
            let requests = await transport.requests
            TestCase.expectEqual(requests.map(\.httpMethod), ["POST"])
            guard let request = requests.first else { return }
            let payload = try body(request)
            let fields = payload["properties"] as? [String: [String: [[String: Any]]]]
            let title = fields?["名称"]?["title"]?.first?["text"] as? [String: String]
            let children = payload["children"] as? [[String: Any]]
            let paragraph = children?.first?["paragraph"] as? [String: [[String: Any]]]
            let contents = paragraph?["rich_text"]?.first?["text"] as? [String: String]
            TestCase.expectEqual(title?["content"], "第一行")
            TestCase.expectEqual(contents?["content"], "第一行\n第二行")
            TestCase.expectEqual((payload["parent"] as? [String: String])?["data_source_id"], configuration.dataSourceID)
            TestCase.expectEqual(payload["template"] == nil, true)
        }

        await TestCase.run("飞书速记写入独立文件夹，正文写入失败返回原文档链接") {
            let transport = QuickCaptureFixture([
                (#"{"code":0,"tenant_access_token":"test-token"}"#, 200),
                (#"{"code":0,"data":{"document":{"document_id":"docTest"}}}"#, 200),
                (#"{"code":99991672}"#, 403)
            ])
            let configuration = FeishuConfiguration(
                appID: "cli_example", appSecret: "test-secret", tableURL: "",
                folderURL: "https://team.feishu.cn/drive/folder/fldNotes",
                collectionFolderURL: "https://team.feishu.cn/drive/folder/fldCollection",
                quickCaptureFolderURL: "https://capture.feishu.cn/drive/folder/fldCapture"
            )
            let client = FeishuClient { request in try await transport.sendResponse(request) }
            let result = try await client.createQuickCaptureDocument(
                QuickCaptureNote("灵感\n第二段"), configuration: configuration
            )
            TestCase.expectEqual(result.contentAdded, false)
            TestCase.expectEqual(result.url.absoluteString, "https://capture.feishu.cn/docx/docTest")
            let requests = await transport.requests
            TestCase.expectEqual(requests.count, 3)
            guard requests.count == 3 else { return }
            TestCase.expectEqual(try body(requests[1]) as? [String: String], ["folder_token": "fldCapture", "title": "灵感"])
            let children = try body(requests[2])["children"] as? [[String: Any]]
            let elements = (children?.first?["text"] as? [String: [[String: Any]]])?["elements"]
            TestCase.expectEqual(elements?.first?["text_run"] as? [String: String], ["content": "灵感\n第二段"])
        }

        await TestCase.run("Notion 速记上传图片原始数据并把图片块随正文写入页面") {
            let id = "b1db1f57-62b5-47d7-99e7-e2a4a954cec2"
            let pending = #"{"object":"file_upload","id":"\#(id)","status":"pending"}"#
            let configuration = NotionMeetingNotesConfiguration(
                token: "test-token", dataSourceID: "0e1f5c13-8b6b-4d43-8059-0f6ebf92228e",
                dataSourceTitle: "笔记库", titleProperty: "名称"
            )
            let note = try QuickCaptureNote("配图笔记", images: [QuickCaptureImage(data: png)])
            let transport = QuickCaptureFixture([
                (pending, 200),
                (#"{"object":"file_upload","id":"\#(id)","status":"uploaded"}"#, 200),
                (#"{"object":"page","url":"https://www.notion.so/4a51685d39204318b4d02078e937add1"}"#, 200)
            ])
            _ = try await NotionNotePageCreator(transport: transport).createQuickCapturePage(note, configuration: configuration)
            let requests = await transport.requests
            TestCase.expectEqual(requests.map { $0.url?.path }, ["/v1/file_uploads", "/v1/file_uploads/\(id)/send", "/v1/pages"])
            guard requests.count == 3 else { return }
            TestCase.expectEqual(try body(requests[0])["content_type"] as? String, "image/png")
            TestCase.expectEqual(requests[1].httpBody?.range(of: png) != nil, true)
            let children = try body(requests[2])["children"] as? [[String: Any]]
            TestCase.expectEqual(children?.compactMap { $0["type"] as? String }, ["paragraph", "image"])
            let image = children?.last?["image"] as? [String: Any]
            TestCase.expectEqual(image?["file_upload"] as? [String: String], ["id": id])

            let failed = QuickCaptureFixture([(pending, 200), (pending, 200)])
            do {
                _ = try await NotionNotePageCreator(transport: failed).createQuickCapturePage(note, configuration: configuration)
                TestCase.expectEqual("拒绝", "上传未完成却创建页面")
            } catch NotionMeetingNotesPageCreationError.malformedResponse {}
            TestCase.expectEqual(await failed.requests.count, 2)
        }

        await TestCase.run("飞书纯图片速记上传数据到对应图片块并写入素材 token") {
            let transport = QuickCaptureFixture([
                (#"{"code":0,"tenant_access_token":"test-token"}"#, 200),
                (#"{"code":0,"data":{"document":{"document_id":"docTest"}}}"#, 200),
                (#"{"code":0,"data":{"children":[{"block_id":"blockImage"}]}}"#, 200),
                (#"{"code":0,"data":{"file_token":"imageToken"}}"#, 200),
                (#"{"code":0,"data":{"block":{"block_id":"blockImage"}}}"#, 200)
            ])
            let configuration = FeishuConfiguration(
                appID: "cli_example", appSecret: "test-secret", tableURL: "",
                folderURL: "", quickCaptureFolderURL: "https://team.feishu.cn/drive/folder/fldCapture"
            )
            let client = FeishuClient { request in try await transport.sendResponse(request) }
            let result = try await client.createQuickCaptureDocument(
                QuickCaptureNote("", images: [QuickCaptureImage(data: png)]), configuration: configuration
            )
            TestCase.expectEqual(result.contentAdded, true)
            let requests = await transport.requests
            TestCase.expectEqual(requests.count, 5)
            guard requests.count == 5 else { return }
            let children = try body(requests[2])["children"] as? [[String: Any]]
            TestCase.expectEqual(children?.compactMap { $0["block_type"] as? Int }, [27])
            TestCase.expectEqual(requests[3].url?.path, "/open-apis/drive/v1/medias/upload_all")
            TestCase.expectEqual(requests[3].httpBody?.range(of: png) != nil, true)
            TestCase.expectEqual(requests[4].httpMethod, "PATCH")
            TestCase.expectEqual(requests[4].url?.lastPathComponent, "blockImage")
            TestCase.expectEqual(try body(requests[4])["replace_image"] as? [String: String], ["token": "imageToken"])
        }
    }

    private static let png = Data(base64Encoded:
        "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVQIHWP4z8DwHwAFgAI/ScLttAAAAABJRU5ErkJggg=="
    )!

    private struct ObsidianFixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        var vault: URL { root.appendingPathComponent("本地仓库") }
        var store: FileObsidianCollectionStore { .init(applicationSupportRoot: root) }
        let service: QuickCaptureService

        init() throws {
            service = QuickCaptureService(
                flomoStore: .init(applicationSupportRoot: root),
                notionQuickCaptureStore: FileNotionMeetingNotesConfigurationStore(applicationSupportRoot: root, destination: .quickCapture),
                feishuStore: .init(applicationSupportRoot: root),
                feishuClient: FeishuClient { _ in throw URLError(.badServerResponse) },
                obsidianStore: .init(applicationSupportRoot: root)
            )
            try FileManager.default.createDirectory(at: vault.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        }

        func clean() { try? FileManager.default.removeItem(at: root) }
    }

    private struct DisconnectAfterAttachment: ObsidianConfigurationReading {
        let store: FileObsidianCollectionStore
        let attachments: URL

        func load() throws -> ObsidianCollectionConfiguration? {
            if try FileManager.default.contentsOfDirectory(atPath: attachments.path).count > 1 {
                try store.clear()
            }
            return try store.load()
        }
    }

    private static func savedObsidianFile(_ result: QuickCaptureResult) throws -> URL {
        guard case let .saved(url?) = result, url.scheme == "obsidian", url.host == "open",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let path = parts.queryItems?.first(where: { $0.name == "path" })?.value else {
            throw URLError(.badURL)
        }
        TestCase.expectEqual(parts.queryItems?.first(where: { $0.name == "paneType" })?.value, "tab")
        return URL(fileURLWithPath: path)
    }

    private static func body(_ request: URLRequest) throws -> [String: Any] {
        guard let data = request.httpBody,
              let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw URLError(.cannotParseResponse)
        }
        return json
    }
}

private actor QuickCaptureFixture: NotionHTTPTransport {
    private var responses: [(String, Int)]
    private(set) var requests: [URLRequest] = []

    init(_ responses: [(String, Int)]) {
        self.responses = responses
    }

    func send(_ request: URLRequest) async throws -> NotionHTTPResponse {
        let (body, status) = try sendResponse(request)
        return .init(statusCode: status, body: body)
    }

    func sendResponse(_ request: URLRequest) throws -> (Data, Int) {
        requests.append(request)
        guard !responses.isEmpty else { throw URLError(.badServerResponse) }
        let (body, status) = responses.removeFirst()
        return (Data(body.utf8), status)
    }
}
