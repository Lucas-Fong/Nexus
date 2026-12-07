import Foundation
import NotchUsageCore

@MainActor
enum NotionNotePageCreatorTests {
    static func run() async {
        await TestCase.run("Notion 笔记：校验标题字段后用 New task 模板创建页面") {
            let transport = QuickNotePageTransport(responses: [
                .json(["properties": ["会议名称": ["type": "title"]]]),
                .json([
                    "templates": [
                        [
                            "id": "40bafc71-c84a-801d-b37f-d65a63f0da60",
                            "name": "会议记录 @Now",
                            "is_default": false
                        ],
                        [
                            "id": "0e1f5c13-8b6b-4d43-8059-0f6ebf92228e",
                            "name": "New task",
                            "is_default": true
                        ]
                    ],
                    "has_more": false
                ]),
                .json([
                    "object": "page",
                    "url": "https://www.notion.so/Quick-Note-3d21ae8d910d425ea983d8ee152c283a"
                ])
            ])
            let creator = NotionNotePageCreator(transport: transport)

            let pageURL = try await creator.createPage(
                configuration: noteConfiguration(),
                title: "笔记 · 2026-11-01 14:42"
            )

            TestCase.expectEqual(pageURL.absoluteString, "https://www.notion.so/Quick-Note-3d21ae8d910d425ea983d8ee152c283a")
            let requests = await transport.requests
            TestCase.expectEqual(requests.map(\.httpMethod), ["GET", "GET", "POST"])
            TestCase.expectEqual(requests.map(\.url?.path), [
                "/v1/data_sources/3d21ae8d-910d-425e-a983-d8ee152c283a",
                "/v1/data_sources/3d21ae8d-910d-425e-a983-d8ee152c283a/templates",
                "/v1/pages"
            ])

            let create = try requestBody(requests[2])
            let parent = create["parent"] as? [String: Any]
            TestCase.expectEqual(parent?["type"] as? String, "data_source_id")
            TestCase.expectEqual(parent?["data_source_id"] as? String, "3d21ae8d-910d-425e-a983-d8ee152c283a")
            let template = create["template"] as? [String: Any]
            TestCase.expectEqual(template?["type"] as? String, "template_id")
            TestCase.expectEqual(template?["template_id"] as? String, "0e1f5c13-8b6b-4d43-8059-0f6ebf92228e")
            TestCase.expectEqual(create["children"] == nil, true)

            let properties = create["properties"] as? [String: Any]
            TestCase.expectEqual(properties?.keys.sorted(), ["会议名称"])
            let titleItems = (properties?["会议名称"] as? [String: Any])?["title"] as? [[String: Any]]
            let titleText = titleItems?.first?["text"] as? [String: Any]
            TestCase.expectEqual(titleText?["content"] as? String, "笔记 · 2026-11-01 14:42")
        }

        await TestCase.run("日程笔记先写入会议信息，再把 New task 模板合并到同一页") {
            let pageID = "1cf4241b-56e9-40fc-9d14-b0ee46c22120"
            let pageURL = "https://www.notion.so/\(pageID.replacingOccurrences(of: "-", with: ""))"
            let link = "https://work.weixin.qq.com/webapp/tm/Example?mc=123456789"
            let iso = ISO8601DateFormatter()
            let event = WorkspaceCalendarEvent(
                title: "排期评审", start: iso.date(from: "2026-12-07T08:00:00Z")!,
                end: iso.date(from: "2026-12-07T09:00:00Z")!, isAllDay: false, url: URL(string: link),
                location: "协作厅", notes: "先准备材料。", attendees: ["测试甲", "测试乙"]
            )
            let context = NotionCalendarPageContext(event: event, provider: .weCom, timeZone: TimeZone(identifier: "Asia/Shanghai")!)
            let transport = QuickNotePageTransport(responses: [
                .json(["properties": ["会议名称": ["type": "title"]]]),
                .json(["templates": [["id": "0e1f5c13-8b6b-4d43-8059-0f6ebf92228e", "name": "New task", "is_default": true]],
                       "has_more": false]),
                .json(["object": "page", "id": pageID, "url": pageURL]),
                .json(["object": "page", "id": pageID, "url": pageURL])
            ])
            var opened: [URL] = []
            let launcher = NotionNoteLauncher(
                store: CalendarPageTestStore(configuration: noteConfiguration()),
                pageCreator: NotionNotePageCreator(transport: transport),
                opener: { opened.append($0); return true }
            )
            TestCase.expectEqual(await launcher.createAndOpenNote(calendarContext: context), .opened)
            TestCase.expectEqual(opened.map(\.absoluteString), [pageURL])
            let requests = await transport.requests
            TestCase.expectEqual(requests.map(\.httpMethod), ["GET", "GET", "POST", "PATCH"])
            guard requests.count == 4 else { return }
            let create = try requestBody(requests[2])
            let patch = try requestBody(requests[3])
            TestCase.expectEqual(create["template"] == nil, true)
            let body = String(data: requests[2].httpBody ?? Data(), encoding: .utf8) ?? ""
            for word in ["排期评审", "2026-12-07 16:00", "17:00", "协作厅", "参会人：测试甲、测试乙", "企业微信", "先准备材料。", "123456789"] {
                TestCase.expectEqual(body.contains(word), true)
            }
            let children = create["children"] as? [[String: Any]] ?? []
            let runs = children.flatMap { block in
                (block[block["type"] as? String ?? ""] as? [String: Any])?["rich_text"] as? [[String: Any]] ?? []
            }
            TestCase.expectEqual(runs.contains { run in
                ((run["text"] as? [String: Any])?["link"] as? [String: String])?["url"] == link
            }, true)
            TestCase.expectEqual(requests[3].url?.path, "/v1/pages/\(pageID)")
            TestCase.expectEqual(patch["erase_content"] as? Bool, false)
            TestCase.expectEqual((patch["template"] as? [String: String])?["template_id"], "0e1f5c13-8b6b-4d43-8059-0f6ebf92228e")
        }

        await TestCase.run("日程会议纪要：模板更新失败仍打开已保存日程信息的页面") {
            let pageID = "1cf4241b-56e9-40fc-9d14-b0ee46c22120"
            let pageURL = "https://www.notion.so/\(pageID.replacingOccurrences(of: "-", with: ""))"
            let templateID = "40bafc71-c84a-801d-b37f-d65a63f0da60"
            let transport = QuickNotePageTransport(responses: [
                .json(["properties": ["会议名称": ["type": "title"]]]),
                .json(["templates": [["id": templateID, "name": "会议记录 @Now", "is_default": false]], "has_more": false]),
                .json(["object": "page", "id": pageID, "url": pageURL]),
                .empty(statusCode: 403)
            ])
            let now = Date(timeIntervalSince1970: 1_797_000_000)
            let event = WorkspaceCalendarEvent(title: "排期评审", start: now, end: now, isAllDay: false, url: nil)
            let context = NotionCalendarPageContext(event: event, provider: .local)
            var opened: [URL] = []
            let launcher = NotionMeetingNotesLauncher(
                store: CalendarPageTestStore(configuration: noteConfiguration()),
                pageCreator: NotionMeetingNotesPageCreator(transport: transport, timeZoneIdentifier: { "Asia/Shanghai" }),
                opener: { opened.append($0); return true }
            )
            TestCase.expectEqual(await launcher.createAndOpenMeeting(calendarContext: context), .templateFailed)
            TestCase.expectEqual(opened.map(\.absoluteString), [pageURL])
            let requests = await transport.requests
            TestCase.expectEqual(requests.map(\.httpMethod), ["GET", "GET", "POST", "PATCH"])
            guard requests.count == 4 else { return }
            let create = try requestBody(requests[2])
            let properties = create["properties"] as? [String: [String: [[String: Any]]]]
            let title = properties?["会议名称"]?["title"]?.first?["text"] as? [String: String]
            TestCase.expectEqual(title?["content"], event.title)
            let patch = try requestBody(requests[3])
            TestCase.expectEqual((patch["template"] as? [String: String])?["template_id"], templateID)
            TestCase.expectEqual((patch["template"] as? [String: String])?["timezone"], "Asia/Shanghai")
        }
    }

    private static func noteConfiguration() -> NotionMeetingNotesConfiguration {
        .init(
            token: "meeting-token-for-test",
            dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
            dataSourceTitle: "会议记录",
            titleProperty: "会议名称"
        )
    }

    private static func requestBody(_ request: URLRequest) throws -> [String: Any] {
        guard let body = request.httpBody,
              let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return object
    }
}

private struct CalendarPageTestStore: NotionMeetingNotesConfigurationStoring {
    let configuration: NotionMeetingNotesConfiguration

    func load() throws -> NotionMeetingNotesConfiguration { configuration }
    func save(_ configuration: NotionMeetingNotesConfiguration) throws { throw CocoaError(.featureUnsupported) }
    func clear() throws { throw CocoaError(.featureUnsupported) }
}

private actor QuickNotePageTransport: NotionHTTPTransport {
    enum Response: Sendable {
        case json([String: QuickNotePageTestValue])
        case empty(statusCode: Int)
    }

    private var remaining: [Response]
    private(set) var requests: [URLRequest] = []

    init(responses: [Response]) {
        remaining = responses
    }

    func send(_ request: URLRequest) async throws -> NotionHTTPResponse {
        requests.append(request)
        guard !remaining.isEmpty else { throw NotionMeetingNotesPageCreationError.transportFailed }
        switch remaining.removeFirst() {
        case let .json(object):
            return .init(statusCode: 200, body: try JSONSerialization.data(withJSONObject: object.mapValues(\.value)))
        case let .empty(statusCode):
            return .init(statusCode: statusCode, body: Data())
        }
    }
}

private enum QuickNotePageTestValue: Sendable {
    case string(String)
    case bool(Bool)
    case dictionary([String: QuickNotePageTestValue])
    case array([QuickNotePageTestValue])

    var value: Any {
        switch self {
        case let .string(value): value
        case let .bool(value): value
        case let .dictionary(value): value.mapValues(\.value)
        case let .array(value): value.map(\.value)
        }
    }

    static func make(_ value: Any) -> QuickNotePageTestValue {
        if let text = value as? String { return .string(text) }
        if let flag = value as? Bool { return .bool(flag) }
        if let dictionary = value as? [String: Any] { return .dictionary(dictionary.mapValues(make)) }
        if let array = value as? [Any] { return .array(array.map(make)) }
        return .string("")
    }
}

private extension QuickNotePageTransport.Response {
    static func json(_ object: [String: Any]) -> Self {
        .json(object.mapValues(QuickNotePageTestValue.make))
    }
}
