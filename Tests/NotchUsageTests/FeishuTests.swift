import Foundation
import NotchUsageCore

@MainActor
enum FeishuTests {
    static func run() async {
        await TestCase.run("飞书账号一次授权请求包含四项功能权限和持续访问权限") {
            let directory = FileManager.default.temporaryDirectory
            let server = FeishuFixture([
                #"{"device_code":"test-device","verification_uri_complete":"https://accounts.feishu.cn/oauth/v1/device/verify","expires_in":240,"interval":5}"#
            ])
            let config = configuration()
            let authorization = FeishuUserAuthorization(applicationSupportRoot: directory, send: server.send)
            _ = try await authorization.begin(for: config)
            let requests = await server.requests
            TestCase.expectEqual(requests.count, 1)
            guard let request = requests.first, let body = request.httpBody else { throw FeishuError.invalidResponse }
            let scopes = [
                "docx:document:create", "docx:document:write_only",
                "docs:document.media:upload", "space:document:retrieve", "offline_access"
            ]
            var form = URLComponents()
            form.percentEncodedQuery = String(decoding: body, as: UTF8.self)
            TestCase.expectEqual(request.url?.host, "accounts.feishu.cn")
            TestCase.expectEqual(form.queryItems, [
                .init(name: "client_id", value: config.appID),
                .init(name: "scope", value: scopes.joined(separator: " "))
            ])
        }

        await TestCase.run("飞书网页完成授权但没有授予所需权限时提示确认账号权限") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let server = FeishuFixture([
                #"{"device_code":"test-device","verification_uri_complete":"https://accounts.feishu.cn/oauth/v1/device/verify","expires_in":240,"interval":5}"#,
                #"{"code":0,"access_token":"partial-token","refresh_token":"partial-refresh","expires_in":7200,"scope":"offline_access auth:user.id:read"}"#,
                #"{"code":20068,"error":"invalid_scope"}"#
            ], statuses: [200, 200, 400])
            let authorization = FeishuUserAuthorization(applicationSupportRoot: directory, send: server.send, pause: { _ in })
            let config = configuration()
            let flow = try await authorization.begin(for: config)
            do {
                try await authorization.complete(flow, for: config)
                TestCase.expectEqual("accepted", "incomplete consent")
            } catch let error as FeishuUserAuthorizationError {
                TestCase.expectEqual(error, .incompleteConsent)
            }
            TestCase.expectEqual(await authorization.hasSession(for: config.appID), false)
            TestCase.expectEqual(await server.requests.count, 3)
        }

        await TestCase.run("飞书更换应用授权后，重开设置即加载新连接") {
            try await verifyApplicationSwitch(blockConfigurationWrite: false)
        }

        await TestCase.run("飞书新应用配置写入失败时保留原连接的授权") {
            try await verifyApplicationSwitch(blockConfigurationWrite: true)
        }

        await TestCase.run("飞书缺少持续访问授权时不保存短期连接") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let server = FeishuFixture([
                #"{"device_code":"test-device","verification_uri_complete":"https://accounts.feishu.cn/oauth/v1/device/verify"}"#,
                #"{"code":0,"access_token":"short-lived","expires_in":7200,"scope":"docx:document:create docx:document:write_only docs:document.media:upload space:document:retrieve"}"#
            ])
            let authorization = FeishuUserAuthorization(applicationSupportRoot: directory, send: server.send, pause: { _ in })
            let config = configuration()
            let flow = try await authorization.begin(for: config)
            do {
                try await authorization.complete(flow, for: config)
                TestCase.expectEqual("accepted", "incomplete consent")
            } catch let error as FeishuUserAuthorizationError {
                TestCase.expectEqual(error, .incompleteConsent)
            }
            TestCase.expectEqual(await authorization.hasSession(for: config.appID), false)
            TestCase.expectNil(try FileFeishuConfigurationStore(applicationSupportRoot: directory).load())
        }

        await TestCase.run("飞书持续访问已撤销时提示重新授权") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let server = FeishuFixture([
                #"{"device_code":"test-device","verification_uri_complete":"https://accounts.feishu.cn/oauth/v1/device/verify"}"#,
                #"{"code":0,"access_token":"test-user","refresh_token":"test-refresh","expires_in":10,"refresh_token_expires_in":604800,"scope":"docx:document:create docx:document:write_only docs:document.media:upload space:document:retrieve"}"#,
                #"{"code":20064,"error":"invalid_request"}"#
            ], statuses: [200, 200, 400])
            let authorization = FeishuUserAuthorization(applicationSupportRoot: directory, send: server.send, pause: { _ in })
            let config = configuration()
            let flow = try await authorization.begin(for: config)
            try await authorization.complete(flow, for: config)
            do {
                _ = try await FeishuClient(userAuthorization: authorization, send: server.send).listPersonalFolders(config)
                TestCase.expectEqual("accepted", "authorization expired")
            } catch let error as FeishuUserAuthorizationError {
                TestCase.expectEqual(error, .expired)
            }
        }

        await TestCase.run("飞书回传的权限范围不一致时在同一次授权换取限定凭证") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let server = FeishuFixture([
                #"{"device_code":"test-device","verification_uri_complete":"https://accounts.feishu.cn/oauth/v1/device/verify","expires_in":240,"interval":5}"#,
                #"{"code":0,"access_token":"broad-token","refresh_token":"initial-refresh","expires_in":7200,"scope":"offline_access auth:user.id:read docx:document:create docx:document:write_only docs:document.media:upload base:record:update"}"#,
                #"{"code":0,"access_token":"limited-token","refresh_token":"limited-refresh","expires_in":7200,"refresh_token_expires_in":604800,"scope":"offline_access docx:document:create docx:document:write_only docs:document.media:upload space:document:retrieve"}"#,
                #"{"code":0,"data":{"files":[],"has_more":false}}"#
            ])
            let authorization = FeishuUserAuthorization(applicationSupportRoot: directory, send: server.send, pause: { _ in })
            let client = FeishuClient(userAuthorization: authorization, send: server.send)
            let config = configuration()
            let pending = try await authorization.begin(for: config)
            try await authorization.complete(pending, for: config)
            _ = try await client.listPersonalFolders(config)
            let requests = await server.requests
            let refresh = try JSONDecoder().decode([String: String].self, from: requests[2].httpBody ?? Data())
            TestCase.expectEqual(refresh["refresh_token"], "initial-refresh")
            TestCase.expectEqual(refresh["scope"], "docx:document:create docx:document:write_only docs:document.media:upload space:document:retrieve offline_access")
            TestCase.expectEqual(requests[3].value(forHTTPHeaderField: "Authorization"), "Bearer limited-token")
            let receipt = directory.appendingPathComponent("Nexus/feishu-user.json")
            let stored = try JSONSerialization.jsonObject(with: Data(contentsOf: receipt)) as? [String: Any]
            TestCase.expectEqual(stored?["accessToken"] as? String, "limited-token")
            TestCase.expectEqual(stored?["refreshToken"] as? String, "limited-refresh")
        }

        await TestCase.run("无法缩小范围时飞书额外权限不会写入本机授权文件") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let server = FeishuFixture([
                #"{"device_code":"test-device","verification_uri_complete":"https://accounts.feishu.cn/oauth/v1/device/verify","expires_in":240,"interval":5}"#,
                #"{"code":0,"access_token":"overbroad-test-token","refresh_token":"test-refresh","expires_in":7200,"scope":"offline_access auth:user.id:read docx:document:create docx:document:write_only docs:document.media:upload space:document:retrieve base:record:update"}"#,
                #"{"code":0,"access_token":"still-overbroad","expires_in":7200,"scope":"offline_access docx:document:create docx:document:write_only docs:document.media:upload space:document:retrieve base:record:update"}"#
            ])
            let authorization = FeishuUserAuthorization(applicationSupportRoot: directory, send: server.send, pause: { _ in })
            let config = configuration()
            let pending = try await authorization.begin(for: config)
            do {
                try await authorization.complete(pending, for: config)
                TestCase.expectEqual("accepted", "rejected")
            } catch let error as FeishuUserAuthorizationError {
                TestCase.expectEqual(error, .extraScopes)
            }
            TestCase.expectEqual(await authorization.hasSession(for: config.appID), false)
            TestCase.expectEqual(FileManager.default.fileExists(atPath: directory.appendingPathComponent("Nexus/feishu-user.json").path), false)
        }

        await TestCase.run("飞书个人授权列出各层文件夹并只把选中的去向改为个人保存") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let server = FeishuFixture([
                #"{"device_code":"test-device","user_code":"TEST","verification_uri_complete":"https://accounts.feishu.cn/oauth/v1/device/verify?user_code=TEST","expires_in":240,"interval":5}"#,
                #"{"error":"authorization_pending"}"#,
                #"{"code":0,"access_token":"first-user","refresh_token":"first-refresh","expires_in":10,"refresh_token_expires_in":604800,"scope":"offline_access docx:document:create docx:document:write_only docs:document.media:upload space:document:retrieve"}"#,
                #"{"code":0,"access_token":"test-user","refresh_token":"test-refresh","expires_in":7200,"refresh_token_expires_in":604800,"scope":"offline_access docx:document:create docx:document:write_only docs:document.media:upload space:document:retrieve"}"#,
                #"{"code":0,"data":{"files":[{"token":"root1","name":"工作","type":"folder","url":"https://team.feishu.cn/drive/folder/root1"},{"token":"doc1","name":"文档","type":"docx"}],"has_more":false}}"#,
                #"{"code":0,"data":{"files":[{"token":"child1","name":"笔记","type":"folder"}],"has_more":true,"next_page_token":"page2"}}"#,
                #"{"code":0,"data":{"files":[],"has_more":false}}"#,
                #"{"code":0,"data":{"files":[],"has_more":false}}"#,
                #"{"code":0,"data":{"document":{"document_id":"personalNote"}}}"#,
                #"{"code":0,"data":{"children":[{"block_id":"heading1"}]}}"#,
                #"{"code":0,"data":{"document":{"document_id":"personalCapture"}}}"#,
                #"{"code":0,"data":{"children":[{"block_id":"body1"}]}}"#,
                #"{"code":0,"data":{"document":{"document_id":"personalMeeting"}}}"#,
                #"{"code":0,"data":{"children":[{"block_id":"m1"},{"block_id":"m2"},{"block_id":"m3"},{"block_id":"m4"}]}}"#
            ], statuses: [200, 400])
            let authorization = FeishuUserAuthorization(applicationSupportRoot: directory, send: server.send, pause: { _ in })
            let client = FeishuClient(userAuthorization: authorization, send: server.send)
            let existing = FeishuConfiguration(
                appID: "cli_example", appSecret: "test-secret", tableURL: "", folderURL: "",
                collectionFolderURL: "https://team.feishu.cn/drive/folder/legacy1"
            )
            let pending = try await authorization.begin(for: existing)
            TestCase.expectEqual(pending.verificationURL.host, "accounts.feishu.cn")
            try await authorization.complete(pending, for: existing)
            let listing = try await client.listPersonalFolders(existing)
            TestCase.expectEqual(listing.folders.map(\.path), ["工作", "工作 / 笔记"])
            guard let choice = listing.folders.last else { throw FeishuError.invalidResponse }
            let notes = existing.selectingPersonalFolder(choice, for: .note)
            guard let captureFolder = listing.folders.first else { throw FeishuError.invalidResponse }
            let selected = notes.selectingPersonalFolder(captureFolder, for: .quickCapture)
            let store = FileFeishuConfigurationStore(applicationSupportRoot: directory)
            try store.save(selected)
            guard let restored = try store.load() else { throw FeishuError.invalidResponse }
            TestCase.expectEqual(restored.folderURL, "https://team.feishu.cn/drive/folder/child1")
            TestCase.expectEqual(restored.collectionFolderURL, existing.collectionFolderURL)
            TestCase.expectEqual(restored.personalFolderName(for: .note), "笔记")
            TestCase.expectEqual(restored.personalFolderName(for: .collection), nil)
            TestCase.expectEqual(restored.personalFolderName(for: .quickCapture), "工作")
            TestCase.expectEqual(restored.quickCaptureDocumentsEnabled, true)
            TestCase.expectEqual(restored.meetingNotesEnabled, false)

            let legacySettings = Data(#"{"appID":"cli_example","appSecret":"test-secret","tableURL":"","folderURL":"https://team.feishu.cn/drive/folder/oldShared","personalNoteFolderName":"旧文档"}"#.utf8)
            let legacy = try JSONDecoder().decode(FeishuConfiguration.self, from: legacySettings)
            TestCase.expectEqual(legacy.documentFolderURL(for: .meetingRecord), legacy.folderURL)
            let splitNotes = legacy.selectingPersonalFolder(choice, for: .note).updatingAppSecret("rotated-secret")
            TestCase.expectEqual(splitNotes.documentFolderURL(for: .note), choice.url)
            TestCase.expectEqual(splitNotes.documentFolderURL(for: .meetingRecord), legacy.folderURL)
            TestCase.expectEqual(splitNotes.personalFolderName(for: .meetingRecord), "旧文档")

            try store.save(restored.selectingPersonalFolder(captureFolder, for: .meetingRecord))
            guard let separate = try store.load() else { throw FeishuError.invalidResponse }
            TestCase.expectEqual(separate.documentFolderURL(for: .note), choice.url)
            TestCase.expectEqual(separate.documentFolderURL(for: .meetingRecord), captureFolder.url)
            TestCase.expectEqual(separate.personalFolderName(for: .meetingRecord), "工作")
            TestCase.expectEqual(separate.meetingNotesEnabled, true)
            let note = try await client.createDocument(.note, configuration: separate)
            TestCase.expectEqual(note.url.absoluteString, "https://team.feishu.cn/docx/personalNote")
            let capture = try await client.createQuickCaptureDocument(QuickCaptureNote("灵感"), configuration: separate)
            TestCase.expectEqual(capture.url.absoluteString, "https://team.feishu.cn/docx/personalCapture")
            TestCase.expectEqual(capture.contentAdded, true)
            let meeting = try await client.createDocument(.meetingRecord, configuration: separate)
            TestCase.expectEqual(meeting.url.absoluteString, "https://team.feishu.cn/docx/personalMeeting")
            TestCase.expectEqual(meeting.contentAdded, true)
            let requests = await server.requests
            let creates = requests.filter { $0.url?.path == "/open-apis/docx/v1/documents" }
            let folders = try creates.map { request in
                try JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data())["folder_token"]
            }
            TestCase.expectEqual(folders, [choice.id, captureFolder.id, captureFolder.id])
            TestCase.expectEqual(requests[0].url?.path, "/oauth/v1/device_authorization")
            TestCase.expectEqual(requests[1].url?.path, "/oauth/v3/token")
            let refresh = try JSONDecoder().decode([String: String].self, from: requests[3].httpBody ?? Data())
            TestCase.expectEqual(refresh["grant_type"], "refresh_token")
            TestCase.expectEqual(refresh["refresh_token"], "first-refresh")
            TestCase.expectEqual(refresh["scope"], "docx:document:create docx:document:write_only docs:document.media:upload space:document:retrieve offline_access")
            TestCase.expectEqual(URLComponents(url: requests[6].url!, resolvingAgainstBaseURL: false)?.queryItems?
                .first(where: { $0.name == "page_token" })?.value, "page2")
            TestCase.expectEqual(requests.dropFirst(4).allSatisfy {
                $0.value(forHTTPHeaderField: "Authorization") == "Bearer test-user"
            }, true)
        }

        TestCase.run("飞书链接只接受飞书的多维表格、知识库表格和文件夹") {
            TestCase.expectEqual(FeishuTableLink("https://team.feishu.cn/base/base123?table=tbl1")?.tableID, "tbl1")
            TestCase.expectEqual(FeishuTableLink("https://team.feishu.cn/wiki/wiki123?table=tbl1")?.isWiki, true)
            for link in [
                "https://team.feishu.cn/base/base123",
                "https://team.feishu.cn.evil.test/base/base123?table=tbl1",
                "https://team.feishu.cn/base/base%2F123?table=tbl1",
                "https://team.feishu.cn/base/base123?table=tbl1&table=tbl2",
                "http://team.feishu.cn/base/base123?table=tbl1"
            ] {
                TestCase.expectEqual(FeishuTableLink(link) == nil, true)
            }
            TestCase.expectEqual(FeishuFolderLink("https://team.feishu.cn/drive/folder/fld123")?.token, "fld123")
        }

        TestCase.run("飞书设置保存、读回和断开，旧工作台默认继续使用 Notion") {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: directory) }
            let store = FileFeishuConfigurationStore(applicationSupportRoot: directory)
            try store.save(configuration())
            TestCase.expectEqual(try store.load(), configuration())
            let settings = directory.appendingPathComponent("Nexus/feishu.json")
            let info = try FileManager.default.attributesOfItem(atPath: settings.path)
            TestCase.expectEqual(info[.posixPermissions] as? Int, 0o600)
            try store.clear()
            TestCase.expectEqual(try store.load(), nil)
            let old = try JSONEncoder().encode(PopupWorkspacePreferences())
            var json = try JSONSerialization.jsonObject(with: old) as? [String: Any] ?? [:]
            json.removeValue(forKey: "notesProvider")
            let legacy = try JSONSerialization.data(withJSONObject: json)
            var preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: legacy)
            TestCase.expectEqual(preferences.notesProvider, .notion)
            preferences.notesProvider = .feishu
            preferences.codexUsageEnabled = false
            let roundTrip = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: JSONEncoder().encode(preferences))
            TestCase.expectEqual(roundTrip.notesProvider, .feishu)
            TestCase.expectEqual(roundTrip.showsWorkspaceNoteActions, true)
        }

        await TestCase.run("飞书验证连接只读目标文件夹，创建云文档后返回可打开的链接") {
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"files":[],"has_more":false}}"#,
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"document":{"document_id":"note123"}}}"#,
                #"{"code":0,"data":{"children":[{"block_id":"block1"}]}}"#
            ])
            let client = FeishuClient(send: server.send)
            let config = FeishuConfiguration(
                appID: "cli_example", appSecret: "test-secret", tableURL: "",
                folderURL: "https://team.feishu.cn/drive/folder/fld123"
            )
            try await client.validate(config)
            let result = try await client.createDocument(.note, configuration: config)
            TestCase.expectEqual(result.url.absoluteString, "https://team.feishu.cn/docx/note123")
            TestCase.expectEqual(result.contentAdded, true)
            let requests = await server.requests
            TestCase.expectEqual(requests.map(\.httpMethod), ["POST", "GET", "POST", "POST", "POST"])
            TestCase.expectEqual(requests.dropFirst().first?.url?.path, "/open-apis/drive/v1/files")
        }

        await TestCase.run("飞书网页收藏和笔记分别在配置的文件夹创建文档") {
            let source = URL(string: "https://example.com/article")!
            let article = WebArticle.validated(
                metadata: .init(title: "文章标题", sourceURL: source),
                nodes: [
                    .heading(level: 2, text: "小标题"),
                    .paragraph("文章正文"),
                    .image(sourceURL: URL(string: "https://images.example.com/photo.png")!, alt: nil)
                ]
            )!
            let image = Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAQAAAC1HAwCAAAAC0lEQVR42mP8/x8AAwMCAO+/sskAAAAASUVORK5CYII=")!
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"document":{"document_id":"articleDoc"}}}"#,
                #"{"code":0,"data":{"children":[{"block_id":"sourceBlock"},{"block_id":"titleBlock"},{"block_id":"bodyBlock"},{"block_id":"imageBlock"}]}}"#,
                #"{"code":0,"data":{"file_token":"media123"}}"#,
                #"{"code":0,"data":{"block":{"block_id":"imageBlock"}}}"#,
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"document":{"document_id":"noteDoc"}}}"#,
                #"{"code":0,"data":{"children":[{"block_id":"noteBody"}]}}"#
            ], image: image)
            let configuration = FeishuConfiguration(
                appID: "cli_example", appSecret: "test-secret", tableURL: "",
                folderURL: "https://team.feishu.cn/drive/folder/notesFolder",
                collectionFolderURL: "https://team.feishu.cn/drive/folder/articlesFolder"
            )
            let client = FeishuClient(send: server.send)
            let savedArticle = try await client.createArticleDocument(article, configuration: configuration)
            let note = try await client.createDocument(.note, configuration: configuration)
            TestCase.expectEqual(savedArticle.url.absoluteString, "https://team.feishu.cn/docx/articleDoc")
            TestCase.expectEqual(savedArticle.contentAdded, true)
            TestCase.expectEqual(note.url.absoluteString, "https://team.feishu.cn/docx/noteDoc")
            TestCase.expectEqual(note.contentAdded, true)
            let requests = await server.requests
            let creates = requests.filter { $0.url?.path == "/open-apis/docx/v1/documents" }
            let createdFolders = try creates.map {
                let payload = try JSONSerialization.jsonObject(with: $0.httpBody ?? Data()) as? [String: String]
                return payload?["folder_token"]
            }
            TestCase.expectEqual(createdFolders, ["articlesFolder", "notesFolder"])
            let articleBlocks = requests.first { $0.url?.path.hasSuffix("/articleDoc/children") == true }
            let blockJSON = String(decoding: articleBlocks?.httpBody ?? Data(), as: UTF8.self)
            for part in [source.absoluteString, "小标题", "文章正文", "heading2"] {
                TestCase.expectEqual(blockJSON.contains(part), true)
            }
            let upload = requests.first { $0.url?.path.hasSuffix("/medias/upload_all") == true }
            TestCase.expectEqual(upload?.httpBody?.range(of: image) != nil, true)
            TestCase.expectEqual(String(decoding: upload?.httpBody ?? Data(), as: UTF8.self).contains("imageBlock"), true)
            let patch = requests.first { $0.httpMethod == "PATCH" }
            TestCase.expectEqual(patch?.url?.path.hasSuffix("/articleDoc/blocks/imageBlock"), true)
            TestCase.expectEqual(String(decoding: patch?.httpBody ?? Data(), as: UTF8.self).contains("media123"), true)
            TestCase.expectEqual(requests.contains { $0.url?.path.contains("/bitable/") == true }, false)
        }

        await TestCase.run("飞书笔记和会议纪要各自使用选中的文档文件夹") {
            let settings = Data(#"{"appID":"cli_example","appSecret":"test-secret","tableURL":"","folderURL":"https://team.feishu.cn/drive/folder/notesFolder","meetingRecordFolderURL":"https://team.feishu.cn/drive/folder/meetingFolder"}"#.utf8)
            let configuration = try JSONDecoder().decode(FeishuConfiguration.self, from: settings)
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"document":{"document_id":"noteDoc"}}}"#,
                #"{"code":0,"data":{"children":[{"block_id":"note1"}]}}"#,
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"document":{"document_id":"meetingDoc"}}}"#,
                #"{"code":0,"data":{"children":[{"block_id":"m1"},{"block_id":"m2"},{"block_id":"m3"},{"block_id":"m4"}]}}"#
            ])
            let client = FeishuClient(send: server.send)
            let note = try await client.createDocument(.note, configuration: configuration)
            let meeting = try await client.createDocument(.meetingRecord, configuration: configuration)
            TestCase.expectEqual(note.contentAdded, true)
            TestCase.expectEqual(meeting.contentAdded, true)
            let requests = await server.requests
            let creates = requests.filter { $0.url?.path == "/open-apis/docx/v1/documents" }
            let folders = try creates.map { request in
                try JSONDecoder().decode([String: String].self, from: request.httpBody ?? Data())["folder_token"]
            }
            TestCase.expectEqual(folders, ["notesFolder", "meetingFolder"])
        }

        TestCase.run("旧会议纪要文件夹用作笔记目标，网页收藏另行配置") {
            let oldSettings = Data(#"{"appID":"cli_example","appSecret":"test-secret","tableURL":"https://team.feishu.cn/base/oldBase?table=tbl1","folderURL":"https://team.feishu.cn/drive/folder/notesFolder"}"#.utf8)
            let saved = try JSONDecoder().decode(FeishuConfiguration.self, from: oldSettings)
            TestCase.expectEqual(saved.noteDocumentsEnabled, true)
            TestCase.expectEqual(saved.meetingNotesEnabled, true)
            TestCase.expectEqual(saved.documentFolderURL(for: .meetingRecord), saved.folderURL)
            TestCase.expectEqual(saved.collectionDocumentsEnabled, false)
        }

        await TestCase.run("飞书新建笔记写到独立笔记数据表，并打开飞书返回的记录") {
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"items":[{"field_id":"fldTitle","field_name":"标题","type":1,"is_primary":true},{"field_id":"fldBody","field_name":"笔记内容","type":1}],"has_more":false}}"#,
                #"{"code":0,"data":{"record":{"record_id":"recNote"}}}"#,
                #"{"code":0,"data":{"record":{"record_id":"recNote","record_url":"https://team.feishu.cn/record/notelink"}}}"#
            ])
            let client = FeishuClient(send: server.send)
            let config = FeishuConfiguration(
                appID: "cli_example", appSecret: "test-secret",
                tableURL: "https://team.feishu.cn/base/articleBase?table=tblArticle",
                folderURL: "https://team.feishu.cn/drive/folder/fldMeeting",
                noteTableURL: "https://team.feishu.cn/base/noteBase?table=tblNote"
            )
            let context = NotionCalendarPageContext(
                event: WorkspaceCalendarEvent(
                    title: "选题会", start: Date(timeIntervalSince1970: 1_780_000_000),
                    end: Date(timeIntervalSince1970: 1_780_003_600), isAllDay: false, url: nil, notes: "确认本周选题"
                ),
                provider: .local
            )
            let result = try await client.createNote(configuration: config, calendarContext: context)
            TestCase.expectEqual(result.url.absoluteString, "https://team.feishu.cn/record/notelink")
            TestCase.expectEqual(result.opensRecord, true)
            let requests = await server.requests
            TestCase.expectEqual(requests[2].url?.path, "/open-apis/bitable/v1/apps/noteBase/tables/tblNote/records")
            TestCase.expectEqual(requests[3].url?.path, "/open-apis/bitable/v1/apps/noteBase/tables/tblNote/records/recNote")
            let payload = try JSONSerialization.jsonObject(with: requests[2].httpBody ?? Data()) as? [String: Any]
            let fields = payload?["fields"] as? [String: String]
            TestCase.expectEqual(fields?["标题"], "笔记 · 选题会")
            TestCase.expectEqual(fields?["笔记内容"]?.contains("确认本周选题"), true)
        }

        await TestCase.run("笔记已经写入但无法读取记录链接时打开目标表，不重复写入") {
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"items":[{"field_name":"标题","type":1,"is_primary":true},{"field_name":"正文","type":1}],"has_more":false}}"#,
                #"{"code":0,"data":{"record":{"record_id":"recNote"}}}"#,
                #"{"code":99991672}"#
            ])
            let config = FeishuConfiguration(
                appID: "cli_example", appSecret: "test-secret", tableURL: "",
                folderURL: "", noteTableURL: "https://team.feishu.cn/base/noteBase?table=tblNote"
            )
            let result = try await FeishuClient(send: server.send).createNote(configuration: config)
            TestCase.expectEqual(result.url.absoluteString, "https://team.feishu.cn/base/noteBase?table=tblNote")
            TestCase.expectEqual(result.opensRecord, false)
            let requests = await server.requests
            TestCase.expectEqual(requests.filter { $0.httpMethod == "POST" && $0.url?.path.hasSuffix("/records") == true }.count, 1)
        }

        await TestCase.run("飞书收藏解析知识库链接和分页字段后写入标题、来源、正文") {
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"node":{"obj_type":"bitable","obj_token":"base123"}}}"#,
                #"{"code":0,"data":{"items":[{"type":1,"field_name":"名称","is_primary":true}],"has_more":true,"page_token":"next"}} "#,
                #"{"code":0,"data":{"items":[{"type":15,"field_name":"来源链接"},{"type":1,"field_name":"正文"}],"has_more":false}}"#,
                #"{"code":0,"data":{"record":{"record_id":"rec1"}}}"#
            ])
            let client = FeishuClient(send: server.send)
            let source = URL(string: "https://example.com/read")!
            let article = WebArticle.validated(
                metadata: .init(title: "文章标题", sourceURL: source, author: "作者甲"),
                nodes: [.paragraph("文章正文")]
            )
            let result = try await client.saveCollection(source: source, article: article, configuration: configuration())
            TestCase.expectEqual(result, .savedToFeishu(linkOnly: false))
            let requests = await server.requests
            TestCase.expectEqual(requests.map { $0.url?.path }, [
                "/open-apis/auth/v3/tenant_access_token/internal", "/open-apis/wiki/v2/spaces/get_node",
                "/open-apis/bitable/v1/apps/base123/tables/tbl1/fields",
                "/open-apis/bitable/v1/apps/base123/tables/tbl1/fields",
                "/open-apis/bitable/v1/apps/base123/tables/tbl1/records"
            ])
            guard let request = requests.last else { return }
            TestCase.expectEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer test-token")
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            let fields = body?["fields"] as? [String: Any]
            TestCase.expectEqual(fields?["名称"] as? String, "文章标题")
            TestCase.expectEqual((fields?["来源链接"] as? [String: String])?["link"], source.absoluteString)
            TestCase.expectEqual(fields?["正文"] as? String, "作者甲\n\n文章正文")
        }

        await TestCase.run("从无 table 参数的知识库链接读取数据表并按字段 ID 写入用户选择的列") {
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"node":{"obj_type":"bitable","obj_token":"base123"}}}"#,
                #"{"code":0,"data":{"items":[{"table_id":"tbl1","name":"阅读清单"}],"has_more":false}}"#,
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"node":{"obj_type":"bitable","obj_token":"base123"}}}"#,
                #"{"code":0,"data":{"items":[{"field_id":"fld1","field_name":"主题","type":1},{"field_id":"fld2","field_name":"原文地址","type":15},{"field_id":"fld3","field_name":"全文","type":1},{"field_id":"fld4","field_name":"撰稿人","type":1}],"has_more":false}}"#,
                #"{"code":0,"data":{"record":{"record_id":"rec1"}}}"#
            ])
            let client = FeishuClient(send: server.send)
            let baseURL = "https://team.feishu.cn/wiki/wiki123?from=copy"
            let tables = try await client.listTables(baseURL, configuration: configuration())
            TestCase.expectEqual(tables.map(\.name), ["阅读清单"])
            let tableURL = FeishuBaseLink(baseURL)?.url(selecting: tables.first?.id ?? "") ?? ""
            var mapping = FeishuFieldMapping()
            mapping[.title] = "fld1"
            mapping[.link] = "fld2"
            mapping[.body] = "fld3"
            mapping[.author] = "fld4"
            let config = FeishuConfiguration(
                appID: "cli_example", appSecret: "test-secret", tableURL: tableURL,
                folderURL: "", fieldMapping: mapping
            )
            let url = URL(string: "https://example.com/essay")!
            let article = WebArticle.validated(
                metadata: .init(title: "一篇文章", sourceURL: url, author: "测试作者"),
                nodes: [.paragraph("文章具体内容")]
            )
            TestCase.expectEqual(try await client.saveCollection(source: url, article: article, configuration: config), .savedToFeishu(linkOnly: false))
            let requests = await server.requests
            TestCase.expectEqual(requests.dropFirst(2).first?.url?.path, "/open-apis/bitable/v1/apps/base123/tables")
            let payload = try JSONSerialization.jsonObject(with: requests.last?.httpBody ?? Data()) as? [String: Any]
            let fields = payload?["fields"] as? [String: Any]
            TestCase.expectEqual(fields?["主题"] as? String, "一篇文章")
            TestCase.expectEqual(fields?["撰稿人"] as? String, "测试作者")
            TestCase.expectEqual(fields?["全文"] as? String, "文章具体内容")
            TestCase.expectEqual((fields?["原文地址"] as? [String: String])?["link"], url.absoluteString)
        }

        await TestCase.run("读取云空间时只列出多维表格与文件夹并保留所属域名") {
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"files":[{"token":"base1","name":"资料库","type":"bitable","url":"https://team.feishu.cn/base/base1"},{"token":"fld1","name":"会议","type":"folder","url":"https://team.feishu.cn/drive/folder/fld1"},{"token":"doc1","name":"已有笔记","type":"docx"}],"has_more":false}}"#
            ])
            let client = FeishuClient(send: server.send)
            let choices = try await client.listDrive(configuration())
            TestCase.expectEqual(choices.map(\.name), ["资料库", "会议"])
            TestCase.expectEqual(choices.last?.url, "https://team.feishu.cn/drive/folder/fld1")
        }

        await TestCase.run("收藏模板复用原列，补齐缺少的链接和日期列，重试不会重复新增") {
            let existing = [
                #"{"field_id":"fld1","field_name":"名称","type":1,"is_primary":true}"#,
                #"{"field_id":"fld2","field_name":"原文链接","type":2}"#,
                #"{"field_id":"fld3","field_name":"正文","type":1}"#,
                #"{"field_id":"fld4","field_name":"作者","type":1}"#,
                #"{"field_id":"fld5","field_name":"频道","type":1}"#,
                #"{"field_id":"fld7","field_name":"摘要","type":1}"#
            ]
            let link = #"{"field_id":"fld8","field_name":"原文链接（收藏）","type":15}"#
            let date = #"{"field_id":"fld9","field_name":"发布时间","type":5}"#
            func fields(_ values: [String]) -> String {
                #"{"code":0,"data":{"items":["# + values.joined(separator: ",") + #"],"has_more":false}}"#
            }
            let token = #"{"code":0,"tenant_access_token":"test-token"}"#
            let server = FeishuFixture([
                token, fields(existing),
                #"{"code":0,"data":{"field":"# + link + "}}",
                #"{"code":0,"data":{"field":"# + date + "}}",
                token, fields(existing + [link, date])
            ])
            let client = FeishuClient(send: server.send)
            var chosen = FeishuFieldMapping()
            chosen[.site] = "fld5"
            let config = FeishuConfiguration(
                appID: "cli_example", appSecret: "test-secret", tableURL: "https://team.feishu.cn/base/base123?table=tbl1",
                folderURL: "", fieldMapping: chosen
            )
            let result = try await client.applyArticleTemplate(config)
            TestCase.expectEqual(result.addedCount, 2)
            TestCase.expectEqual(result.mapping[.title], "fld1")
            TestCase.expectEqual(result.mapping[.site], "fld5")
            TestCase.expectEqual(result.mapping[.link], "fld8")
            TestCase.expectEqual(result.mapping[.publishedAt], "fld9")
            TestCase.expectEqual(result.mapping.isValid(for: result.fields), true)

            let repeated = try await client.applyArticleTemplate(config)
            TestCase.expectEqual(repeated.addedCount, 0)
            TestCase.expectEqual(repeated.mapping, result.mapping)
            let writes = await server.requests.filter { $0.httpMethod == "POST" && $0.url?.path.hasSuffix("/fields") == true }
            let payloads = try writes.map { try JSONSerialization.jsonObject(with: $0.httpBody ?? Data()) as? [String: Any] }
            TestCase.expectEqual(payloads.compactMap { $0?["field_name"] as? String }, ["原文链接（收藏）", "发布时间"])
            TestCase.expectEqual(payloads.compactMap { $0?["type"] as? Int }, [15, 5])
        }

        await TestCase.run("模板新增失败时提示新增字段权限，并保留之前成功创建的列供重试") {
            let token = #"{"code":0,"tenant_access_token":"test-token"}"#
            let title = #"{"field_id":"fld1","field_name":"名称","type":1,"is_primary":true}"#
            let link = #"{"field_id":"fld2","field_name":"原文链接","type":15}"#
            let server = FeishuFixture([
                token,
                #"{"code":0,"data":{"items":["# + title + #"],"has_more":false}}"#,
                #"{"code":0,"data":{"field":"# + link + "}}",
                #"{"code":99991672}"#,
                token,
                #"{"code":0,"data":{"items":["# + title + "," + link + #"],"has_more":false}}"#
            ])
            let client = FeishuClient(send: server.send)
            let config = FeishuConfiguration(
                appID: "cli_example", appSecret: "test-secret", tableURL: "https://team.feishu.cn/base/base123?table=tbl1",
                folderURL: ""
            )
            do {
                _ = try await client.applyArticleTemplate(config)
                TestCase.expectEqual("成功", "权限不足")
            } catch let error as FeishuError {
                TestCase.expectEqual(error, .missingScopes(operation: "新增数据表字段", scopes: [], suggested: "base:field:create"))
            }
            let fields = try await client.readFields(config)
            TestCase.expectEqual(FeishuFieldMapping(suggesting: fields)[.link], "fld2")
        }

        await TestCase.run("飞书返回 99991672 时提示失败步骤和实际缺失权限") {
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":99991672,"error":{"permission_violations":[{"type":"action_scope_required","subject":"wiki:wiki:readonly"},{"type":"action_scope_required","subject":"wiki:node:read"},{"type":"action_scope_required","subject":"wiki:node:read"}]}}"#
            ], statuses: [200, 403])
            let client = FeishuClient(send: server.send)
            do {
                _ = try await client.listTables("https://team.feishu.cn/wiki/wiki123?from=copy", configuration: configuration())
                TestCase.expectEqual("成功", "权限不足")
            } catch let error as FeishuError {
                let message = error.localizedDescription
                TestCase.expectEqual(message.contains("读取知识库节点"), true)
                TestCase.expectEqual(message.contains("wiki:node:read"), true)
                TestCase.expectEqual(message.contains("wiki:wiki:readonly"), true)
                TestCase.expectEqual(message.contains("发布"), true)
            }
        }

        await TestCase.run("飞书云空间权限错误没有明细时提示文件清单权限") {
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":99991672}"#
            ])
            let client = FeishuClient(send: server.send)
            do {
                _ = try await client.listDrive(configuration(), in: "https://team.feishu.cn/drive/folder/fld123")
                TestCase.expectEqual("成功", "权限不足")
            } catch let error as FeishuError {
                let message = error.localizedDescription
                TestCase.expectEqual(message.contains("读取文件夹"), true)
                TestCase.expectEqual(message.contains("space:document:retrieve"), true)
            }
        }

        await TestCase.run("飞书模板写入返回 91403 时指出目标表的编辑权限") {
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"items":[{"field_id":"fld1","field_name":"标题","type":1,"is_primary":true}],"has_more":false}}"#,
                #"{"code":91403,"msg":"FORBIDDEN"}"#
            ])
            let config = FeishuConfiguration(
                appID: "cli_example", appSecret: "test-secret",
                tableURL: "https://team.feishu.cn/base/base123?table=tbl1", folderURL: ""
            )
            do {
                _ = try await FeishuClient(send: server.send).applyArticleTemplate(config)
                TestCase.expectEqual("成功", "资源访问受限")
            } catch let error as FeishuError {
                let message = error.localizedDescription
                TestCase.expectEqual(message.contains("新增数据表字段"), true)
                TestCase.expectEqual(message.contains("多维表格"), true)
                TestCase.expectEqual(message.contains("编辑"), true)
            }
        }

        await TestCase.run("读取指定文件夹返回 1061004 时指出文件夹阅读权限") {
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":1061004,"msg":"forbidden"}"#
            ], statuses: [200, 403])
            do {
                _ = try await FeishuClient(send: server.send).listDrive(configuration(), in: "https://team.feishu.cn/drive/folder/fld123")
                TestCase.expectEqual("成功", "资源访问受限")
            } catch let error as FeishuError {
                let message = error.localizedDescription
                TestCase.expectEqual(message.contains("读取文件夹"), true)
                TestCase.expectEqual(message.contains("阅读权限"), true)
                TestCase.expectEqual(message.contains("1061004"), true)
            }
        }

        await TestCase.run("飞书公众号收藏：已映射正文但抓取失败时不新增空记录") {
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"node":{"obj_type":"bitable","obj_token":"base123"}}}"#,
                #"{"code":0,"data":{"items":[{"field_id":"fld1","type":1,"field_name":"名称","is_primary":true},{"field_id":"fld2","type":1,"field_name":"来源链接"},{"field_id":"fld3","type":1,"field_name":"正文"}],"has_more":false}}"#,
                #"{"code":0,"data":{"record":{"record_id":"rec123"}}}"#
            ])
            let client = FeishuClient(send: server.send)
            do {
                _ = try await client.saveCollection(
                    source: URL(string: "https://mp.weixin.qq.com/s/article")!,
                    article: nil,
                    configuration: configuration()
                )
                TestCase.expectEqual("成功", "正文缺失")
            } catch let error as FeishuError {
                TestCase.expectEqual(error, .articleBodyUnavailable)
            }
            let requests = await server.requests
            TestCase.expectEqual(requests.contains { $0.url?.path.hasSuffix("/records") == true }, false)
        }

        await TestCase.run("飞书不把 HTTP 200 的业务错误当作收藏成功") {
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"node":{"obj_type":"bitable","obj_token":"base123"}}}"#,
                #"{"code":0,"data":{"items":[{"type":1,"field_name":"名称","is_primary":true},{"type":1,"field_name":"来源链接"}],"has_more":false}}"#,
                #"{"code":1254302,"msg":"forbidden"}"#
            ])
            let client = FeishuClient(send: server.send)
            do {
                _ = try await client.saveCollection(source: URL(string: "https://example.com/read")!, article: nil, configuration: configuration())
                TestCase.expectEqual("成功", "业务错误")
            } catch let error as FeishuError {
                TestCase.expectEqual(error, .api(1254302))
            }
        }

        await TestCase.run("用飞书从日程创建会议纪要，正文写入失败仍返回已建文档") {
            let server = FeishuFixture([
                #"{"code":0,"tenant_access_token":"test-token"}"#,
                #"{"code":0,"data":{"document":{"document_id":"doc123"}}}"#,
                #"{"code":1770032,"msg":"forbidden"}"#
            ])
            let client = FeishuClient(send: server.send)
            let start = Date(timeIntervalSince1970: 0)
            let context = NotionCalendarPageContext(
                event: .init(title: "项目评审", start: start, end: start.addingTimeInterval(3600), isAllDay: false,
                             url: URL(string: "https://meeting.example.com/invite"), location: "会议室", attendees: ["同事甲"]),
                provider: .local,
                timeZone: TimeZone(secondsFromGMT: 28_800)!
            )
            let document = try await client.createDocument(.meetingRecord, calendarContext: context, configuration: configuration())
            TestCase.expectEqual(document.url.absoluteString, "https://team.feishu.cn/docx/doc123")
            TestCase.expectEqual(document.contentAdded, false)
            let requests = await server.requests
            TestCase.expectEqual(requests.last?.url?.path, "/open-apis/docx/v1/documents/doc123/blocks/doc123/children")
            let payload = String(decoding: requests.last?.httpBody ?? Data(), as: UTF8.self)
            for part in ["会议室", "参会人", "1970-01-01 08:00", "讨论记录", "行动项"] {
                TestCase.expectEqual(payload.contains(part), true)
            }
        }

        TestCase.run("飞书收藏反馈与已有收藏结果一致地显示在工作台底部") {
            let machine = CollectionDropMachine()
            machine.finished(.savedToFeishu(linkOnly: true))
            TestCase.expectEqual(machine.state.showsBottomStatus, true)
            TestCase.expectEqual(machine.state.showsDragOverlay, false)
            TestCase.expectEqual(CollectionDropPresentation(machine.state).title, "已保存原链接到飞书")
        }
    }

    private static func configuration() -> FeishuConfiguration {
        .init(appID: "cli_example", appSecret: "test-secret", tableURL: "https://team.feishu.cn/wiki/wiki123?table=tbl1",
              folderURL: "https://team.feishu.cn/drive/folder/fld123")
    }

    private static func verifyApplicationSwitch(blockConfigurationWrite: Bool) async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let device = #"{"device_code":"test-device","verification_uri_complete":"https://accounts.feishu.cn/oauth/v1/device/verify"}"#
        let token = #"{"code":0,"access_token":"test-user","refresh_token":"test-refresh","expires_in":7200,"refresh_token_expires_in":604800,"scope":"docx:document:create docx:document:write_only docs:document.media:upload space:document:retrieve"}"#
        let server = FeishuFixture([device, token, device, token])
        let authorizer = FeishuUserAuthorization(applicationSupportRoot: directory, send: server.send, pause: { _ in })
        let store = FileFeishuConfigurationStore(applicationSupportRoot: directory)
        let previous = configuration()
        try store.save(previous)
        let initial = try await authorizer.begin(for: previous)
        try await authorizer.complete(initial, for: previous)

        let configURL = directory.appendingPathComponent("Nexus/feishu.json")
        let originalURL = directory.appendingPathComponent("original.json")
        if blockConfigurationWrite {
            try FileManager.default.moveItem(at: configURL, to: originalURL)
            try FileManager.default.createSymbolicLink(at: configURL, withDestinationURL: originalURL)
        }
        let replacement = FeishuConfiguration(appID: "cli_newapp", appSecret: "new-secret", tableURL: "", folderURL: "")
        let pending = try await authorizer.begin(for: replacement)
        do {
            try await authorizer.complete(pending, for: replacement)
            TestCase.expectEqual(blockConfigurationWrite, false)
        } catch {
            guard blockConfigurationWrite else { throw error }
        }
        if blockConfigurationWrite {
            try FileManager.default.removeItem(at: configURL)
            try FileManager.default.moveItem(at: originalURL, to: configURL)
        }

        let reopened = FeishuUserAuthorization(applicationSupportRoot: directory)
        TestCase.expectEqual(try store.load(), blockConfigurationWrite ? previous : replacement)
        TestCase.expectEqual(await reopened.hasSession(for: previous.appID), blockConfigurationWrite)
        TestCase.expectEqual(await reopened.hasSession(for: replacement.appID), !blockConfigurationWrite)
    }
}

private actor FeishuFixture {
    private var responses: [String]
    private let statuses: [Int]
    private let image: Data?
    private(set) var requests: [URLRequest] = []

    init(_ responses: [String], statuses: [Int] = [], image: Data? = nil) {
        self.responses = responses
        self.statuses = statuses
        self.image = image
    }

    func send(_ request: URLRequest) async throws -> (Data, Int) {
        requests.append(request)
        if request.url?.host == "images.example.com", let image { return (image, 200) }
        guard !responses.isEmpty else { throw URLError(.badServerResponse) }
        let index = requests.count - 1
        let status = statuses.indices.contains(index) ? statuses[index] : 200
        return (Data(responses.removeFirst().utf8), status)
    }
}
