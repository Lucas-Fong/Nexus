import Foundation
import NotchUsageCore

@MainActor
enum NotionDataSourceTemplateResolverTests {
    static func run() async {
        TestCase.run("Notion 模板路由：按钮图标与模板语义一致") {
            TestCase.expectEqual(
                NotionDataSourceTemplatePurpose.meetingRecord.cardSymbolName,
                "person.2.badge.plus"
            )
            TestCase.expectEqual(
                NotionDataSourceTemplatePurpose.newTask.cardSymbolName,
                "checkmark.square"
            )
        }
        await TestCase.run("Notion 模板路由：会议纪要和笔记分别解析为指定模板") {
            let transport = TemplateResolverTransport(responses: [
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
                    "templates": [
                        [
                            "id": "0e1f5c13-8b6b-4d43-8059-0f6ebf92228e",
                            "name": "新任务",
                            "is_default": true
                        ],
                        [
                            "id": "40bafc71-c84a-801d-b37f-d65a63f0da60",
                            "name": "会议记录 @现在",
                            "is_default": false
                        ]
                    ],
                    "has_more": false
                ])
            ])
            let resolver = NotionDataSourceTemplateResolver(transport: transport)

            let meetingTemplateID = try await resolver.templateID(
                for: .meetingRecord,
                configuration: templateConfiguration()
            )
            let noteTemplateID = try await resolver.templateID(
                for: .newTask,
                configuration: templateConfiguration()
            )

            TestCase.expectEqual(meetingTemplateID, "40bafc71-c84a-801d-b37f-d65a63f0da60")
            TestCase.expectEqual(noteTemplateID, "0e1f5c13-8b6b-4d43-8059-0f6ebf92228e")
            let requests = await transport.requests
            TestCase.expectEqual(requests.map(\.url?.path), [
                "/v1/data_sources/3d21ae8d-910d-425e-a983-d8ee152c283a/templates",
                "/v1/data_sources/3d21ae8d-910d-425e-a983-d8ee152c283a/templates"
            ])
            TestCase.expectEqual(
                requests.first?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first(where: { $0.name == "page_size" })?.value,
                "100"
            )
        }

        await TestCase.run("Notion 模板路由：分页继续查找且绝不以默认模板替代缺失目标") {
            let paginatedTransport = TemplateResolverTransport(responses: [
                .json([
                    "templates": [[
                        "id": "11111111-1111-4111-8111-111111111111",
                        "name": "日记：",
                        "is_default": true
                    ]],
                    "has_more": true,
                    "next_cursor": "template-page-2"
                ]),
                .json([
                    "templates": [[
                        "id": "40bafc71-c84a-801d-b37f-d65a63f0da60",
                        "name": "会议记录 @Now",
                        "is_default": false
                    ]],
                    "has_more": false
                ])
            ])
            let paginatedResolver = NotionDataSourceTemplateResolver(transport: paginatedTransport)

            let templateID = try await paginatedResolver.templateID(
                for: .meetingRecord,
                configuration: templateConfiguration()
            )

            TestCase.expectEqual(templateID, "40bafc71-c84a-801d-b37f-d65a63f0da60")
            let requests = await paginatedTransport.requests
            TestCase.expectEqual(
                requests.last?.url.flatMap { URLComponents(url: $0, resolvingAgainstBaseURL: false) }?.queryItems?.first(where: { $0.name == "start_cursor" })?.value,
                "template-page-2"
            )

            let missingTransport = TemplateResolverTransport(responses: [
                .json([
                    "templates": [[
                        "id": "0e1f5c13-8b6b-4d43-8059-0f6ebf92228e",
                        "name": "New task",
                        "is_default": true
                    ]],
                    "has_more": false
                ])
            ])
            let missingResolver = NotionDataSourceTemplateResolver(transport: missingTransport)
            do {
                _ = try await missingResolver.templateID(
                    for: .meetingRecord,
                    configuration: templateConfiguration()
                )
                TestCase.expectEqual(true, false)
            } catch let error as NotionMeetingNotesPageCreationError {
                TestCase.expectEqual(error, .templateNotFound)
            }
        }
    }

    private static func templateConfiguration() -> NotionMeetingNotesConfiguration {
        .init(
            token: "template-token-for-test",
            dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
            dataSourceTitle: "Todo List",
            titleProperty: "Title"
        )
    }
}

private actor TemplateResolverTransport: NotionHTTPTransport {
    enum Response: Sendable {
        case json([String: TemplateResolverTestValue])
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
        }
    }
}

private enum TemplateResolverTestValue: Sendable {
    case string(String)
    case bool(Bool)
    case dictionary([String: TemplateResolverTestValue])
    case array([TemplateResolverTestValue])

    var value: Any {
        switch self {
        case let .string(value): value
        case let .bool(value): value
        case let .dictionary(value): value.mapValues(\.value)
        case let .array(value): value.map(\.value)
        }
    }

    static func make(_ value: Any) -> TemplateResolverTestValue {
        if let text = value as? String { return .string(text) }
        if let flag = value as? Bool { return .bool(flag) }
        if let dictionary = value as? [String: Any] { return .dictionary(dictionary.mapValues(make)) }
        if let array = value as? [Any] { return .array(array.map(make)) }
        return .string("")
    }
}

private extension TemplateResolverTransport.Response {
    static func json(_ object: [String: Any]) -> Self {
        .json(object.mapValues(TemplateResolverTestValue.make))
    }
}
