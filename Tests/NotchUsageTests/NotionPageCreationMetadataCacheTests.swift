import Foundation
import NotchUsageCore

@MainActor
enum NotionPageCreationMetadataCacheTests {
    static func run() async {
        await TestCase.run("Notion 创建：预热后点击只发送一次建页请求") {
            let transport = PrewarmedNotionCreationTransport()
            let cache = NotionPageCreationMetadataCache(transport: transport)
            let configuration = testConfiguration()
            let meetingCreator = NotionMeetingNotesPageCreator(
                transport: transport,
                metadataCache: cache,
                timeZoneIdentifier: { "Asia/Shanghai" }
            )
            let noteCreator = NotionNotePageCreator(
                transport: transport,
                metadataCache: cache
            )

            await cache.prewarm(configuration: configuration)
            let prewarmRequests = await transport.requests
            TestCase.expectEqual(prewarmRequests.compactMap { $0.url?.path }.sorted(), [
                "/v1/data_sources/3d21ae8d-910d-425e-a983-d8ee152c283a",
                "/v1/data_sources/3d21ae8d-910d-425e-a983-d8ee152c283a/templates"
            ])

            _ = try await meetingCreator.createPage(
                configuration: configuration,
                title: "会议记录 · 2026-11-02 10:30"
            )
            _ = try await noteCreator.createPage(
                configuration: configuration,
                title: "笔记 · 2026-11-02 10:30"
            )

            let clickRequests = Array((await transport.requests).dropFirst(prewarmRequests.count))
            TestCase.expectEqual(clickRequests.map(\.httpMethod), ["POST", "POST"])
            TestCase.expectEqual(clickRequests.map(\.url?.path), ["/v1/pages", "/v1/pages"])

            let meetingBody = try requestBody(clickRequests[0])
            let meetingTemplate = meetingBody["template"] as? [String: Any]
            TestCase.expectEqual(meetingTemplate?["template_id"] as? String, "40bafc71-c84a-801d-b37f-d65a63f0da60")

            let noteBody = try requestBody(clickRequests[1])
            let noteTemplate = noteBody["template"] as? [String: Any]
            TestCase.expectEqual(noteTemplate?["template_id"] as? String, "0e1f5c13-8b6b-4d43-8059-0f6ebf92228e")
        }
    }

    private static func testConfiguration() -> NotionMeetingNotesConfiguration {
        .init(
            token: "metadata-cache-token",
            dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
            dataSourceTitle: "Todo List",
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

private actor PrewarmedNotionCreationTransport: NotionHTTPTransport {
    private(set) var requests: [URLRequest] = []
    private var pageCount = 0

    func send(_ request: URLRequest) async throws -> NotionHTTPResponse {
        requests.append(request)
        switch request.url?.path {
        case "/v1/data_sources/3d21ae8d-910d-425e-a983-d8ee152c283a":
            return json(["properties": ["会议名称": ["type": "title"]]])
        case "/v1/data_sources/3d21ae8d-910d-425e-a983-d8ee152c283a/templates":
            return json([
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
            ])
        case "/v1/pages":
            pageCount += 1
            return json([
                "object": "page",
                "url": "https://www.notion.so/Created-Page-3d21ae8d910d425ea983d8ee152c283a-\(pageCount)"
            ])
        default:
            throw NotionMeetingNotesPageCreationError.transportFailed
        }
    }

    private func json(_ object: [String: Any]) -> NotionHTTPResponse {
        .init(statusCode: 200, body: try! JSONSerialization.data(withJSONObject: object))
    }
}
