import Foundation
import NotchUsageCore

@MainActor
enum NotionMeetingNotesPageCreatorTests {
    static func run() async {
        await TestCase.run("Notion 会议纪要：校验标题字段后只创建一条会议记录") {
            let transport = MeetingNotesPageTransport(responses: [
                .json(["properties": ["会议名称": ["type": "title"]]]),
                .json([
                    "templates": [
                        [
                            "id": "0e1f5c13-8b6b-4d43-8059-0f6ebf92228e",
                            "name": "New task",
                            "is_default": true
                        ],
                        [
                            "id": "40bafc71-c84a-801d-b37f-d65a63f0da60",
                            "name": "会议记录 @Now ",
                            "is_default": false
                        ]
                    ],
                    "has_more": false
                ]),
                .json([
                    "object": "page",
                    "url": "https://www.notion.so/Meeting-Record-3d21ae8d910d425ea983d8ee152c283a"
                ])
            ])
            let creator = NotionMeetingNotesPageCreator(
                transport: transport,
                timeZoneIdentifier: { "Asia/Shanghai" }
            )

            let pageURL = try await creator.createPage(
                configuration: meetingConfiguration(),
                title: "会议记录 · 2026-10-31 10:30"
            )

            TestCase.expectEqual(pageURL.absoluteString, "https://www.notion.so/Meeting-Record-3d21ae8d910d425ea983d8ee152c283a")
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
            TestCase.expectEqual(template?["template_id"] as? String, "40bafc71-c84a-801d-b37f-d65a63f0da60")
            TestCase.expectEqual(template?["timezone"] as? String, "Asia/Shanghai")
            TestCase.expectEqual(create["children"] == nil, true)
            let properties = create["properties"] as? [String: Any]
            TestCase.expectEqual(properties?.keys.sorted(), ["会议名称"])
            let titleItems = (properties?["会议名称"] as? [String: Any])?["title"] as? [[String: Any]]
            let titleText = titleItems?.first?["text"] as? [String: Any]
            TestCase.expectEqual(titleText?["content"] as? String, "会议记录 · 2026-10-31 10:30")
        }

        await TestCase.run("Notion 会议纪要：异常模式、非 Notion 页面与非成功响应都不会被接受") {
            let invalidSchema = NotionMeetingNotesPageCreator(
                transport: MeetingNotesPageTransport(responses: [.json(["properties": ["会议名称": ["type": "rich_text"]]])])
            )
            do {
                _ = try await invalidSchema.createPage(configuration: meetingConfiguration(), title: "会议记录")
                TestCase.expectEqual(true, false)
            } catch let error as NotionMeetingNotesPageCreationError {
                TestCase.expectEqual(error, .invalidSchema)
            }

            let invalidURL = NotionMeetingNotesPageCreator(transport: MeetingNotesPageTransport(responses: [
                .json(["properties": ["会议名称": ["type": "title"]]]),
                .json([
                    "templates": [[
                        "id": "40bafc71-c84a-801d-b37f-d65a63f0da60",
                        "name": "会议记录 @Now",
                        "is_default": false
                    ]],
                    "has_more": false
                ]),
                .json(["object": "page", "url": "https://example.com/not-notion"])
            ]))
            do {
                _ = try await invalidURL.createPage(configuration: meetingConfiguration(), title: "会议记录")
                TestCase.expectEqual(true, false)
            } catch let error as NotionMeetingNotesPageCreationError {
                TestCase.expectEqual(error, .malformedResponse)
            }

            let failedCreate = NotionMeetingNotesPageCreator(transport: MeetingNotesPageTransport(responses: [
                .json(["properties": ["会议名称": ["type": "title"]]]),
                .json([
                    "templates": [[
                        "id": "40bafc71-c84a-801d-b37f-d65a63f0da60",
                        "name": "会议记录 @Now",
                        "is_default": false
                    ]],
                    "has_more": false
                ]),
                .empty(statusCode: 500)
            ]))
            do {
                _ = try await failedCreate.createPage(configuration: meetingConfiguration(), title: "会议记录")
                TestCase.expectEqual(true, false)
            } catch let error as NotionMeetingNotesPageCreationError {
                TestCase.expectEqual(error, .requestFailed)
            }
        }
    }

    private static func meetingConfiguration() -> NotionMeetingNotesConfiguration {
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

private actor MeetingNotesPageTransport: NotionHTTPTransport {
    enum Response: Sendable {
        case json([String: MeetingNotesPageTestValue])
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

private enum MeetingNotesPageTestValue: Sendable {
    case string(String)
    case bool(Bool)
    case dictionary([String: MeetingNotesPageTestValue])
    case array([MeetingNotesPageTestValue])

    var value: Any {
        switch self {
        case let .string(value): value
        case let .bool(value): value
        case let .dictionary(value): value.mapValues(\.value)
        case let .array(value): value.map(\.value)
        }
    }

    static func make(_ value: Any) -> MeetingNotesPageTestValue {
        if let text = value as? String { return .string(text) }
        if let flag = value as? Bool { return .bool(flag) }
        if let dictionary = value as? [String: Any] { return .dictionary(dictionary.mapValues(make)) }
        if let array = value as? [Any] { return .array(array.map(make)) }
        return .string("")
    }
}

private extension MeetingNotesPageTransport.Response {
    static func json(_ object: [String: Any]) -> Self {
        .json(object.mapValues(MeetingNotesPageTestValue.make))
    }
}
