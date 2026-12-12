import Foundation
import NotchUsageCore

@MainActor
enum NotionPageWriterTests {
    static func run() async {
        await TestCase.run("本地音频：没有公开链接和截图也能保存完整转录") {
            let note = DouyinVideoNote(
                title: "本地录音", sourceURL: nil, duration: 5,
                transcript: [.init(seconds: 0, endSeconds: 5, text: "这是一段录音。")],
                frames: []
            )
            let children: [[String: Any]] = [
                ["type": "paragraph", "paragraph": ["rich_text": [["plain_text": "音频时长 00:05 · 本机自动语音转录"]]]],
                ["type": "heading_2", "heading_2": ["rich_text": [["plain_text": "完整转录"]]]],
                ["type": "paragraph", "paragraph": ["rich_text": [["plain_text": "[00:00] 这是一段录音。"]]]]
            ]
            let transport = RecordingNotionTransport(responses: [
                .json(schemaJSON()), .json(["id": "page-audio"]),
                .json(["properties": ["Name": ["title": [["plain_text": note.title]]]]]),
                .json(["results": children])
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)
            let receipt = try await writer.writeDouyinVideo(note)
            TestCase.expectEqual(receipt.pageID, "page-audio")
            let requests = await transport.requests
            TestCase.expectEqual(requests.map { $0.httpMethod }, ["GET", "POST", "GET", "GET"])
            let created = try requestBody(requests[1])
            let properties = created["properties"] as? [String: Any]
            TestCase.expectNil(properties?["Link"])
            TestCase.expectNil(properties?["原文链接"])
        }

        await TestCase.run("抖音收藏：原始头图同时保存为页面封面和正文头图") {
            let id = UUID(uuidString: "28728a16-d330-4d8b-80b1-81b813fd7148")!
            let coverID = UUID(uuidString: "1ada77a4-959b-4845-b96d-945e8dfd9d65")!
            let coverJPEG = Data([0xff, 0xd8, 0xff, 0xfe, 0, 3, 0x41, 0xff, 0xd9])
            let hostedCover: [String: Any] = [
                "type": "file", "file": ["url": "https://files.example.com/cover.jpg?signature=x"]
            ]
            let source = URL(string: "https://www.douyin.com/video/1234567890")!
            let note = DouyinVideoNote(
                title: "抖音原文", sourceURL: source, duration: 23,
                transcript: [
                    .init(seconds: 0, endSeconds: 14, text: "这段对应截图。"),
                    .init(seconds: 14, endSeconds: 23, text: "这是后面的原文。")
                ],
                frames: [.init(seconds: 8, jpeg: Data([0xff, 0xd8, 0xff, 0xd9]))],
                coverJPEG: coverJPEG
            )
            func text(_ value: String) -> [[String: Any]] { [["plain_text": value]] }
            let children: [[String: Any]] = [
                ["type": "image", "image": hostedCover.merging(["caption": text("抖音原视频封面")]) { _, new in new }],
                ["type": "paragraph", "paragraph": ["rich_text": [["plain_text": "观看抖音原视频", "text": ["link": ["url": source.absoluteString]]]]]],
                ["type": "paragraph", "paragraph": ["rich_text": text("视频时长 00:23 · 本机自动语音转录")]],
                ["type": "heading_2", "heading_2": ["rich_text": text("完整转录")]],
                ["type": "paragraph", "paragraph": ["rich_text": text("[00:00] 这段对应截图。")]],
                ["type": "image", "image": [
                    "type": "file", "file": ["url": "https://files.example.com/frame.jpg?signature=x"],
                    "caption": text("视频画面 · 00:08")
                ]],
                ["type": "paragraph", "paragraph": ["rich_text": text("[00:14] 这是后面的原文。")]]
            ]
            let pageIDs = ["page-123", "page-456"]
            let transport = RecordingNotionTransport(responses: pageIDs.flatMap { pageID -> [RecordingNotionTransport.Response] in
                [
                    .json(schemaJSON()),
                    .json(["id": coverID.uuidString, "status": "pending"]),
                    .json(["id": coverID.uuidString, "status": "uploaded"]),
                    .json(["id": id.uuidString, "status": "pending"]),
                    .json(["id": id.uuidString, "status": "uploaded"]),
                    .json(["id": pageID]),
                    .json(readbackJSON(title: note.title, sourceURL: source.absoluteString).merging(["cover": hostedCover]) { _, new in new }),
                    .json(["results": children])
                ]
            })
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)
            let first = try await writer.writeDouyinVideo(note)
            let second = try await writer.writeDouyinVideo(note)
            TestCase.expectEqual([first.pageID, second.pageID], pageIDs)
            let requests = await transport.requests
            TestCase.expectEqual(requests.filter { $0.url?.path.hasSuffix("/query") == true }.count, 0)
            TestCase.expectEqual(requests.filter { $0.url?.path == "/v1/pages" && $0.httpMethod == "POST" }.count, 2)
            TestCase.expectEqual(requests.filter { $0.httpMethod == "PATCH" || $0.httpMethod == "DELETE" }.count, 0)
            TestCase.expectEqual(requests[1].url?.path, "/v1/file_uploads")
            TestCase.expectEqual(requests[2].url?.path, "/v1/file_uploads/\(coverID.uuidString.lowercased())/send")
            TestCase.expectEqual(requests[2].value(forHTTPHeaderField: "Content-Type")?.hasPrefix("multipart/form-data; boundary="), true)
            TestCase.expectEqual(requests[2].httpBody?.range(of: coverJPEG) != nil, true)
            let created = try requestBody(requests[5])
            TestCase.expectNil((created["properties"] as? [String: Any])?["AI 总结"])
            let blocks = created["children"] as? [[String: Any]]
            TestCase.expectEqual(blocks?.map { $0["type"] as? String }, ["image", "paragraph", "paragraph", "heading_2", "paragraph", "image", "paragraph"])
            let pageCover = created["cover"] as? [String: Any]
            TestCase.expectEqual(pageCover?["type"] as? String, "file_upload")
            TestCase.expectEqual((pageCover?["file_upload"] as? [String: String])?["id"], coverID.uuidString.lowercased())
            let inlineCover = blocks?.first?["image"] as? [String: Any]
            TestCase.expectEqual((inlineCover?["file_upload"] as? [String: String])?["id"], coverID.uuidString.lowercased())
            let image = blocks?[5]["image"] as? [String: Any]
            let upload = image?["file_upload"] as? [String: String]
            TestCase.expectEqual(upload?["id"], id.uuidString.lowercased())
        }

        await TestCase.run("抖音收藏：缺少已上传的页面封面时不报告保存成功") {
            let id = UUID(uuidString: "1ada77a4-959b-4845-b96d-945e8dfd9d65")!
            let source = URL(string: "https://www.douyin.com/video/1234567890")!
            let note = DouyinVideoNote(
                title: "抖音原文", sourceURL: source, duration: 5,
                transcript: [.init(seconds: 0, endSeconds: 5, text: "原文。")], frames: [],
                coverJPEG: Data([0xff, 0xd8, 0xff, 0xd9])
            )
            let transport = RecordingNotionTransport(responses: [
                .json(schemaJSON()),
                .json(["id": id.uuidString, "status": "pending"]),
                .json(["id": id.uuidString, "status": "uploaded"]),
                .json(["id": "page-missing-cover"]),
                .json(readbackJSON(title: note.title, sourceURL: source.absoluteString)),
                .empty(statusCode: 200)
            ])
            do {
                _ = try await NotionPageWriter(configuration: configuration(), transport: transport).writeDouyinVideo(note)
                TestCase.expectEqual(true, false)
            } catch let error as NotionPageWriterError {
                TestCase.expectEqual(error, .verificationFailed)
            }
            let requests = await transport.requests
            TestCase.expectEqual(requests.last?.httpMethod, "PATCH")
            TestCase.expectEqual(requests.last?.url?.path, "/v1/pages/page-missing-cover")
        }

        await TestCase.run("抖音转录：创建超时时不重发写入或把历史页面当成本次结果") {
            let id = UUID(uuidString: "28728a16-d330-4d8b-80b1-81b813fd7148")!
            let note = DouyinVideoNote(
                title: "抖音原文", sourceURL: URL(string: "https://www.douyin.com/video/1234567890")!, duration: 23,
                transcript: [.init(seconds: 0, endSeconds: 23, text: "原文。")],
                frames: [.init(seconds: 8, jpeg: Data([0xff, 0xd8, 0xff, 0xd9]))]
            )
            let transport = RecordingNotionTransport(responses: [
                .json(schemaJSON()),
                .json(["id": id.uuidString, "status": "pending"]),
                .json(["id": id.uuidString, "status": "uploaded"]),
                .urlError(.timedOut)
            ])
            do {
                _ = try await NotionPageWriter(configuration: configuration(), transport: transport).writeDouyinVideo(note)
                TestCase.expectEqual(true, false)
            } catch let error as NotionPageWriterError {
                TestCase.expectEqual(error, .videoCreateUnconfirmed)
            }
            let requests = await transport.requests
            TestCase.expectEqual(requests.map { $0.url?.path }, [
                "/v1/data_sources/\(configuration().dataSourceID)",
                "/v1/file_uploads",
                "/v1/file_uploads/\(id.uuidString.lowercased())/send",
                "/v1/pages"
            ])
        }

        await TestCase.run("Notion 写入：按日期字段的分钟精度保存并回读发布时间") {
            let start = "2026-11-30T10:00:42Z"
            let savedArticle = article(publishedAt: start)
            var schema = schemaJSON()
            var fields = schema["properties"] as! [String: Any]
            fields["发布日期"] = ["type": "date"]
            schema["properties"] = fields
            var readback = readbackJSON(title: "文章标题", sourceURL: "https://example.com/article")
            var values = readback["properties"] as! [String: Any]
            values["发布日期"] = ["type": "date", "date": ["start": "2026-11-30T18:00:00.000+08:00"]]
            readback["properties"] = values
            let transport = RecordingNotionTransport(responses: [
                .json(schema), .json(["id": "published-page"]), .empty(statusCode: 200),
                .json(readback), .json(childrenReadbackJSON())
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)

            _ = try await writer.writeFull(savedArticle)

            let requests = await transport.requests
            let create = try requestBody(requests[1])
            let properties = create["properties"] as? [String: Any]
            let dateProperty = properties?["发布日期"] as? [String: [String: String]]
            TestCase.expectEqual(dateProperty?["date"]?["start"], "2026-11-30T10:00:00Z")
            TestCase.expectNil(properties?["State"])
        }

        await TestCase.run("Notion 收藏：字段检查遇到 TLS 握手错误后可重试成功") {
            let transport = RecordingNotionTransport(responses: [
                .urlError(.secureConnectionFailed),
                .json(schemaJSON())
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)

            try await writer.validateSchema()

            let requests = await transport.requests
            TestCase.expectEqual(requests.map(\.httpMethod), ["GET", "GET"])
            TestCase.expectEqual(requests.first?.url, requests.last?.url)
        }

        await TestCase.run("Notion 收藏：字段读取超时后可重试成功") {
            let transport = RecordingNotionTransport(responses: [
                .urlError(.timedOut),
                .json(schemaJSON())
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)

            try await writer.validateSchema()

            let requests = await transport.requests
            TestCase.expectEqual(requests.map(\.httpMethod), ["GET", "GET"])
            TestCase.expectEqual(requests.first?.url, requests.last?.url)
        }

        await TestCase.run("Notion 收藏：字段检查仅重试一次 TLS 握手错误") {
            let transport = RecordingNotionTransport(responses: [
                .urlError(.secureConnectionFailed),
                .urlError(.secureConnectionFailed),
                .json(schemaJSON())
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)

            do {
                try await writer.validateSchema()
                TestCase.expectEqual(true, false)
            } catch is NotionPageWriterError {
                let requests = await transport.requests
                TestCase.expectEqual(requests.map(\.httpMethod), ["GET", "GET"])
            }
        }

        await TestCase.run("Notion 收藏：建页遇到 TLS 握手错误只发送一次写入请求") {
            let transport = RecordingNotionTransport(responses: [
                .json(schemaJSON()),
                .urlError(.secureConnectionFailed)
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)

            do {
                _ = try await writer.writeFull(article())
                TestCase.expectEqual(true, false)
            } catch is NotionPageWriterError {
                let requests = await transport.requests
                TestCase.expectEqual(requests.map(\.httpMethod), ["GET", "POST"])
            }
        }

        await TestCase.run("Notion 写入：先校验数据源，再建页、按顺序追加并回读") {
            let configuration = configuration()
            let transport = RecordingNotionTransport(responses: [
                .json(schemaJSON()),
                .json(["id": "page-123"]),
                .empty(statusCode: 200),
                .json(readbackJSON(title: "文章标题", sourceURL: "https://example.com/article")),
                .json(childrenReadbackJSON())
            ])
            let writer = NotionPageWriter(configuration: configuration, transport: transport)
            let outcome = try await writer.writeFull(article())
            TestCase.expectEqual(outcome, .fullSaved)

            let requests = await transport.requests
            TestCase.expectEqual(requests.map(\.httpMethod), ["GET", "POST", "PATCH", "GET", "GET"])
            TestCase.expectEqual(requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer test-token" }, true)
            TestCase.expectEqual(requests.allSatisfy { $0.value(forHTTPHeaderField: "Notion-Version") == "2026-03-11" }, true)
            TestCase.expectEqual(requests[0].url?.path, "/v1/data_sources/3d21ae8d-910d-425e-a983-d8ee152c283a")
            TestCase.expectEqual(requests[2].url?.path, "/v1/blocks/page-123/children")
            TestCase.expectEqual(requests[4].url?.path, "/v1/blocks/page-123/children")

            let create = try requestBody(requests[1])
            let parent = create["parent"] as? [String: Any]
            TestCase.expectEqual(parent?["type"] as? String, "data_source_id")
            TestCase.expectEqual(parent?["data_source_id"] as? String, "3d21ae8d-910d-425e-a983-d8ee152c283a")
            let icon = create["icon"] as? [String: Any]
            let externalIcon = icon?["external"] as? [String: Any]
            TestCase.expectEqual(icon?["type"] as? String, "external")
            TestCase.expectEqual(externalIcon?["url"] as? String, "https://example.com/favicon.ico")

            let append = try requestBody(requests[2])
            let children = append["children"] as? [[String: Any]] ?? []
            TestCase.expectEqual(children.map { $0["type"] as? String }, ["heading_2", "paragraph", "image", "paragraph", "paragraph"])
            let image = children[2]["image"] as? [String: Any]
            let external = image?["external"] as? [String: Any]
            TestCase.expectEqual(external?["url"] as? String, "https://images.example.net/one.jpg")
            let video = children[4]["paragraph"] as? [String: Any]
            let videoText = video?["rich_text"] as? [[String: Any]]
            let videoPayload = videoText?.first?["text"] as? [String: Any]
            let videoLink = videoPayload?["link"] as? [String: Any]
            TestCase.expectEqual(videoPayload?["content"] as? String, "视频：https://media.example.net/clip.mp4")
            TestCase.expectEqual(videoLink?["url"] as? String, "https://media.example.net/clip.mp4")
        }

        await TestCase.run("Notion 写入：验收回读逐块核对图文与链接顺序") {
            let transport = RecordingNotionTransport(responses: [
                .json(schemaJSON()),
                .json(["id": "verified-page"]),
                .empty(statusCode: 200),
                .json(readbackJSON(title: "文章标题", sourceURL: "https://example.com/article")),
                .json(childrenReadbackJSON())
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)

            let receipt = try await writer.writeFullWithReceipt(article())
            TestCase.expectEqual(receipt.pageID, "verified-page")

            let requests = await transport.requests
            TestCase.expectEqual(
                requests.map(\.url?.path),
                [
                    "/v1/data_sources/3d21ae8d-910d-425e-a983-d8ee152c283a",
                    "/v1/pages",
                    "/v1/blocks/verified-page/children",
                    "/v1/pages/verified-page",
                    "/v1/blocks/verified-page/children"
                ]
            )
        }

        await TestCase.run("Notion 写入：页面封面与正文内多个链接均须回读一致") {
            let coverURL = URL(string: "https://images.example.net/cover.jpg")!
            let citedSource = URL(string: "https://sources.example.net/interview")!
            let transport = RecordingNotionTransport(responses: [
                .json(schemaJSON()),
                .json(["id": "rich-page"]),
                .empty(statusCode: 200),
                .json(readbackJSON(
                    title: "带来源的文章",
                    sourceURL: "https://example.com/article",
                    coverURL: coverURL.absoluteString
                )),
                .json(richTextChildrenReadbackJSON(citedSource: citedSource))
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)

            let outcome = try await writer.writeFull(articleWithCoverAndInlineLinks())
            TestCase.expectEqual(outcome, .fullSaved)

            let requests = await transport.requests
            let create = try requestBody(requests[1])
            let cover = create["cover"] as? [String: Any]
            let externalCover = cover?["external"] as? [String: Any]
            TestCase.expectEqual(cover?["type"] as? String, "external")
            TestCase.expectEqual(externalCover?["url"] as? String, coverURL.absoluteString)

            let append = try requestBody(requests[2])
            let children = append["children"] as? [[String: Any]] ?? []
            let paragraph = children[1]["paragraph"] as? [String: Any]
            let runs = paragraph?["rich_text"] as? [[String: Any]] ?? []
            TestCase.expectEqual(runs.count, 3)
            TestCase.expectEqual((runs[1]["text"] as? [String: Any])?["content"] as? String, "原始访谈")
            let secondLink = (runs[1]["text"] as? [String: Any])?["link"] as? [String: Any]
            TestCase.expectEqual(secondLink?["url"] as? String, citedSource.absoluteString)
        }

        await TestCase.run("Notion 写入：整段为单个链接时按回读的链接段落校验") {
            let source = URL(string: "https://example.com/article")!
            let link = URL(string: "https://example.com/reference")!
            let article = WebArticle.validated(
                metadata: .init(title: "带链接的文章", sourceURL: source),
                nodes: [.richText(kind: .paragraph, runs: [.init(text: "查看原文", linkURL: link)])]
            )!
            let transport = RecordingNotionTransport(responses: [
                .json(schemaJSON()),
                .json(["id": "linked-paragraph-page"]),
                .empty(statusCode: 200),
                .json(readbackJSON(title: article.metadata.title, sourceURL: source.absoluteString)),
                .json(["results": [[
                    "type": "paragraph",
                    "paragraph": ["rich_text": [[
                        "plain_text": "查看原文",
                        "text": ["content": "查看原文", "link": ["url": link.absoluteString]]
                    ]]]
                ]], "has_more": false])
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)

            let outcome = try await writer.writeFull(article)
            TestCase.expectEqual(outcome, .fullSaved)
        }

        await TestCase.run("Notion 写入：允许正文链接参数中等号的等价编码") {
            let link = URL(string: "https://mp.weixin.qq.com/s?__biz=abc==&idx=1#wechat_redirect")!
            let runs: [WebArticleTextRun] = [.init(text: "更多内容："), .init(text: "了解详情", linkURL: link)]
            let article = WebArticle.validated(
                metadata: .init(title: "公众号文章", sourceURL: link),
                nodes: [.richText(kind: .paragraph, runs: runs)]
            )!
            let equivalent = "https://mp.weixin.qq.com/s?__biz=abc%3D%3D&idx=1#wechat_redirect"
            let different = "https://mp.weixin.qq.com/s?__biz=abc%3D%3D%26idx%3D1#wechat_redirect"
            let readbacks = [equivalent, different].map { url in
                RecordingNotionTransport.Response.json(["results": [[
                    "type": "paragraph",
                    "paragraph": ["rich_text": [
                        ["plain_text": "更多内容："],
                        ["plain_text": "了解详情", "text": ["link": ["url": url]]]
                    ]]
                ]], "has_more": false])
            }
            let transport = RecordingNotionTransport(responses: readbacks)
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)

            let matchesEquivalent = try await writer.matchesSavedContent(pageID: "inline-links", article: article)
            let matchesDifferent = try await writer.matchesSavedContent(pageID: "inline-links", article: article)
            TestCase.expectEqual(matchesEquivalent, true)
            TestCase.expectEqual(matchesDifferent, false)
        }

        await TestCase.run("Notion 写入：正文回读缺块时归档页面且不报告完整保存") {
            let transport = RecordingNotionTransport(responses: [
                .json(schemaJSON()),
                .json(["id": "mismatched-page"]),
                .empty(statusCode: 200),
                .json(readbackJSON(title: "文章标题", sourceURL: "https://example.com/article")),
                .json(["results": [], "has_more": false]),
                .empty(statusCode: 200)
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)

            do {
                _ = try await writer.writeFullWithReceipt(article())
                TestCase.expectEqual(true, false)
            } catch let error as NotionPageWriterError {
                TestCase.expectEqual(error, .verificationFailed)
            }

            let requests = await transport.requests
            TestCase.expectEqual(requests.map(\.url?.path), [
                "/v1/data_sources/3d21ae8d-910d-425e-a983-d8ee152c283a",
                "/v1/pages",
                "/v1/blocks/mismatched-page/children",
                "/v1/pages/mismatched-page",
                "/v1/blocks/mismatched-page/children",
                "/v1/pages/mismatched-page"
            ])
            let archive = try requestBody(requests[5])
            TestCase.expectEqual(archive["in_trash"] as? Bool, true)
        }

        await TestCase.run("Notion 写入：验收不一致页只归档本次创建的页面") {
            let transport = RecordingNotionTransport(responses: [.empty(statusCode: 200)])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)

            try await writer.archivePage(pageID: "failed-qa-page")

            let requests = await transport.requests
            TestCase.expectEqual(requests.count, 1)
            TestCase.expectEqual(requests.first?.httpMethod, "PATCH")
            TestCase.expectEqual(requests.first?.url?.path, "/v1/pages/failed-qa-page")
            let body = try requestBody(requests[0])
            TestCase.expectEqual(body["in_trash"] as? Bool, true)
        }

        await TestCase.run("Notion 写入：正文追加失败时归档本次测试页") {
            let transport = RecordingNotionTransport(responses: [
                .json(schemaJSON()),
                .json(["id": "partial-qa-page"]),
                .empty(statusCode: 500),
                .empty(statusCode: 200)
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)

            do {
                _ = try await writer.writeFullWithReceipt(article())
                TestCase.expectEqual(true, false)
            } catch let error as NotionPageWriterError {
                TestCase.expectEqual(error, .requestFailed)
            }

            let requests = await transport.requests
            TestCase.expectEqual(requests.map(\.url?.path), [
                "/v1/data_sources/3d21ae8d-910d-425e-a983-d8ee152c283a",
                "/v1/pages",
                "/v1/blocks/partial-qa-page/children",
                "/v1/pages/partial-qa-page"
            ])
            if requests.count == 4 {
                let archive = try requestBody(requests[3])
                TestCase.expectEqual(archive["in_trash"] as? Bool, true)
            }
        }

        await TestCase.run("Notion 写入：拒绝不匹配的数据源和认证类响应，错误不含机密") {
            let secret = "token-must-not-leak"
            let invalidSchemaTransport = RecordingNotionTransport(responses: [
                .json(["properties": ["Name": ["type": "rich_text"]]])
            ])
            let writer = NotionPageWriter(configuration: configuration(token: secret), transport: invalidSchemaTransport)
            do {
                _ = try await writer.writeFull(article())
                TestCase.expectEqual(true, false)
            } catch let error as NotionPageWriterError {
                TestCase.expectEqual(error, .invalidSchema)
                TestCase.expectEqual(String(describing: error).contains(secret), false)
            }

            let unauthorizedTransport = RecordingNotionTransport(responses: [.empty(statusCode: 401)])
            let unauthorizedWriter = NotionPageWriter(configuration: configuration(token: secret), transport: unauthorizedTransport)
            do {
                _ = try await unauthorizedWriter.writeFull(article())
                TestCase.expectEqual(true, false)
            } catch let error as NotionPageWriterError {
                TestCase.expectEqual(error, .unauthorized)
                TestCase.expectEqual(String(describing: error).contains(secret), false)
            }
        }

        await TestCase.run("Notion 写入：最小链接页只在内容失败降级时使用且仍须回读") {
            let transport = RecordingNotionTransport(responses: [
                .json(schemaJSON()),
                .json(["id": "fallback-page"]),
                .json(readbackJSON(title: "文章标题", sourceURL: "https://example.com/article"))
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)
            let outcome = try await writer.writeMinimumLink(article: article())
            TestCase.expectEqual(outcome, .minimumLinkSaved)
            let requests = await transport.requests
            TestCase.expectEqual(requests.map(\.httpMethod), ["GET", "POST", "GET"])
            let create = try requestBody(requests[1])
            let children = create["children"] as? [[String: Any]] ?? []
            TestCase.expectEqual(children.count, 1)
            TestCase.expectEqual(children.first?["type"] as? String, "paragraph")
        }

        await TestCase.run("Notion 写入：主链接字段失效时回退至已配置的原链接字段") {
            let transport = RecordingNotionTransport(responses: [
                .json([
                    "properties": [
                        "Name": ["type": "title"],
                        "原链接": ["type": "url"]
                    ]
                ]),
                .json(["id": "fallback-link-page"]),
                .json([
                    "properties": [
                        "Name": ["type": "title", "title": [["plain_text": "文章标题"]]],
                        "原链接": ["type": "url", "url": "https://example.com/article"]
                    ]
                ])
            ])
            let writer = NotionPageWriter(
                configuration: configuration(linkProperty: "已改名的 Link", originalLinkProperty: "原链接"),
                transport: transport
            )

            let outcome = try await writer.writeMinimumLink(article: article())

            TestCase.expectEqual(outcome, .minimumLinkSaved)
            let requests = await transport.requests
            let create = try requestBody(requests[1])
            let properties = create["properties"] as? [String: Any]
            TestCase.expectEqual((properties?["原链接"] as? [String: Any])?["url"] as? String, "https://example.com/article")
            TestCase.expectNil(properties?["已改名的 Link"])
        }

        await TestCase.run("Notion 写入：未标注语言的代码块默认使用 plain text") {
            let transport = RecordingNotionTransport(responses: [
                .json(schemaJSON()),
                .json(["id": "code-page"]),
                .empty(statusCode: 200),
                .json(readbackJSON(title: "代码文章", sourceURL: "https://example.com/code")),
                .json(codeChildrenReadbackJSON())
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)
            let outcome = try await writer.writeFull(codeArticle())
            TestCase.expectEqual(outcome, .fullSaved)

            let requests = await transport.requests
            let append = try requestBody(requests[2])
            let children = append["children"] as? [[String: Any]] ?? []
            let code = children.first?["code"] as? [String: Any]
            TestCase.expectEqual(code?["language"] as? String, "plain text")
        }

        await TestCase.run("Notion 写入：站点私有代码语言降级为 plain text") {
            let transport = RecordingNotionTransport(responses: [
                .json(schemaJSON()),
                .json(["id": "unknown-code-page"]),
                .empty(statusCode: 200),
                .json(readbackJSON(title: "代码文章", sourceURL: "https://example.com/code")),
                .json(codeChildrenReadbackJSON())
            ])
            let writer = NotionPageWriter(configuration: configuration(), transport: transport)
            let outcome = try await writer.writeFull(codeArticle(language: "language-template-x"))
            TestCase.expectEqual(outcome, .fullSaved)

            let requests = await transport.requests
            let append = try requestBody(requests[2])
            let children = append["children"] as? [[String: Any]] ?? []
            let code = children.first?["code"] as? [String: Any]
            TestCase.expectEqual(code?["language"] as? String, "plain text")
        }
    }

    private static func configuration(
        token: String = "test-token",
        linkProperty: String = "Link",
        originalLinkProperty: String = "原链接"
    ) -> NotionCollectionConfiguration {
        .init(
            token: token,
            dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
            titleProperty: "Name",
            linkProperty: linkProperty,
            originalLinkProperty: originalLinkProperty
        )
    }

    private static func article(publishedAt: String? = nil) -> WebArticle {
        WebArticle.validated(
            metadata: .init(
                title: "文章标题",
                sourceURL: URL(string: "https://example.com/article")!,
                publishedAt: publishedAt,
                iconURL: URL(string: "https://example.com/favicon.ico")!
            ),
            nodes: [
                .heading(level: 2, text: "开场"),
                .paragraph("第一段"),
                .image(sourceURL: URL(string: "https://images.example.net/one.jpg")!, alt: "图一"),
                .paragraph("第二段"),
                .video(sourceURL: URL(string: "https://media.example.net/clip.mp4")!, title: nil)
            ]
        )!
    }

    private static func codeArticle(language: String? = nil) -> WebArticle {
        WebArticle.validated(
            metadata: .init(title: "代码文章", sourceURL: URL(string: "https://example.com/code")!),
            nodes: [.code(language: language, text: "threshold = 1")]
        )!
    }

    private static func articleWithCoverAndInlineLinks() -> WebArticle {
        let coverURL = URL(string: "https://images.example.net/cover.jpg")!
        let citedSource = URL(string: "https://sources.example.net/interview")!
        return WebArticle.validated(
            metadata: .init(
                title: "带来源的文章",
                sourceURL: URL(string: "https://example.com/article")!,
                coverURL: coverURL
            ),
            nodes: [
                .image(sourceURL: coverURL, alt: "文章头图"),
                .richText(
                    kind: .paragraph,
                    runs: [
                        .init(text: "来自", linkURL: nil),
                        .init(text: "原始访谈", linkURL: citedSource),
                        .init(text: "的完整方法论。", linkURL: nil)
                    ]
                )
            ]
        )!
    }

    private static func schemaJSON() -> [String: Any] {
        [
            "properties": [
                "Name": ["type": "title"],
                "Link": ["type": "url"],
                "原链接": ["type": "url"],
                "Ignore": ["type": "formula"]
            ]
        ]
    }

    private static func readbackJSON(title: String, sourceURL: String, coverURL: String? = nil) -> [String: Any] {
        var page: [String: Any] = [
            "properties": [
                "Name": ["type": "title", "title": [["plain_text": title]]],
                "Link": ["type": "url", "url": sourceURL]
            ]
        ]
        if let coverURL {
            page["cover"] = ["type": "external", "external": ["url": coverURL]]
        }
        return page
    }

    private static func childrenReadbackJSON() -> [String: Any] {
        [
            "results": [
                [
                    "type": "heading_2",
                    "heading_2": ["rich_text": [["plain_text": "开场"]]]
                ],
                [
                    "type": "paragraph",
                    "paragraph": ["rich_text": [["plain_text": "第一段"]]]
                ],
                [
                    "type": "image",
                    "image": [
                        "type": "external",
                        "external": ["url": "https://images.example.net/one.jpg"],
                        "caption": [["plain_text": "图一"]]
                    ]
                ],
                [
                    "type": "paragraph",
                    "paragraph": ["rich_text": [["plain_text": "第二段"]]]
                ],
                [
                    "type": "paragraph",
                    "paragraph": [
                        "rich_text": [[
                            "plain_text": "视频：https://media.example.net/clip.mp4",
                            "text": ["link": ["url": "https://media.example.net/clip.mp4"]]
                        ]]
                    ]
                ]
            ],
            "has_more": false
        ]
    }

    private static func richTextChildrenReadbackJSON(citedSource: URL) -> [String: Any] {
        [
            "results": [
                [
                    "type": "image",
                    "image": [
                        "type": "external",
                        "external": ["url": "https://images.example.net/cover.jpg"],
                        "caption": [["plain_text": "文章头图"]]
                    ]
                ],
                [
                    "type": "paragraph",
                    "paragraph": [
                        "rich_text": [
                            ["plain_text": "来自", "text": ["content": "来自"]],
                            [
                                "plain_text": "原始访谈",
                                "text": ["content": "原始访谈", "link": ["url": citedSource.absoluteString]]
                            ],
                            ["plain_text": "的完整方法论。", "text": ["content": "的完整方法论。"]]
                        ]
                    ]
                ]
            ],
            "has_more": false
        ]
    }

    private static func codeChildrenReadbackJSON() -> [String: Any] {
        [
            "results": [[
                "type": "code",
                "code": [
                    "rich_text": [["plain_text": "threshold = 1"]],
                    "language": "plain text"
                ]
            ]],
            "has_more": false
        ]
    }

    private static func requestBody(_ request: URLRequest) throws -> [String: Any] {
        guard let body = request.httpBody,
              let value = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return value
    }
}

private actor RecordingNotionTransport: NotionHTTPTransport {
    enum Response: Sendable {
        case json([String: AnySendable])
        case empty(statusCode: Int)
        case urlError(URLError.Code)
    }

    private var remaining: [Response]
    private(set) var requests: [URLRequest] = []

    init(responses: [Response]) {
        remaining = responses
    }

    func send(_ request: URLRequest) async throws -> NotionHTTPResponse {
        requests.append(request)
        guard !remaining.isEmpty else { throw NotionPageWriterError.transportFailed }
        let response = remaining.removeFirst()
        switch response {
        case let .json(object):
            let nativeObject = object.mapValues(\.value)
            return .init(statusCode: 200, body: try JSONSerialization.data(withJSONObject: nativeObject))
        case let .empty(statusCode):
            return .init(statusCode: statusCode, body: Data())
        case let .urlError(code):
            throw URLError(code)
        }
    }
}

private enum AnySendable: Sendable {
    case string(String)
    case dictionary([String: AnySendable])
    case array([AnySendable])

    var value: Any {
        switch self {
        case let .string(value): value
        case let .dictionary(value): value.mapValues(\.value)
        case let .array(value): value.map(\.value)
        }
    }
}

private extension RecordingNotionTransport.Response {
    static func json(_ object: [String: Any]) -> Self {
        .json(object.mapValues(AnySendable.make))
    }
}

private extension AnySendable {
    static func make(_ value: Any) -> AnySendable {
        if let text = value as? String { return .string(text) }
        if let dictionary = value as? [String: Any] { return .dictionary(dictionary.mapValues(make)) }
        if let array = value as? [Any] { return .array(array.map(make)) }
        return .string("")
    }
}
