import Foundation
import NotchUsageCore

@MainActor
enum NotionDataSourceDiscovererTests {
    static func run() async {
        await TestCase.run("Notion 收藏位置：只列出可写入的已授权数据源，并读取字段映射") {
            let transport = RecordingDataSourceTransport(responses: [
                .json([
                    "results": [
                        [
                            "object": "data_source",
                            "id": "3d21ae8d-910d-425e-a983-d8ee152c283a",
                            "title": [["plain_text": "收藏笔记"]],
                            "properties": [
                                "Name": ["type": "title"],
                                "Link": ["type": "url"],
                                "原链接": ["type": "url"]
                            ]
                        ],
                        [
                            "object": "data_source",
                            "id": "46d5deb1-8dee-4003-a60a-2fd8921ed3c2",
                            "title": [["plain_text": "没有链接字段"]],
                            "properties": ["Name": ["type": "title"]]
                        ]
                    ]
                ])
            ])
            let discoverer = NotionDataSourceDiscoverer(transport: transport)
            let choices = try await discoverer.discover(accessToken: "notion-token-must-not-print")

            TestCase.expectEqual(choices, [
                .init(
                    dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
                    title: "收藏笔记",
                    titleProperty: "Name",
                    linkProperty: "原链接",
                    originalLinkProperty: "原链接"
                )
            ])
            let request = await transport.requests.first
            TestCase.expectEqual(request?.url?.path, "/v1/search")
            TestCase.expectEqual(request?.httpMethod, "POST")
            TestCase.expectEqual(request?.value(forHTTPHeaderField: "Authorization"), "Bearer notion-token-must-not-print")
            TestCase.expectEqual(request?.value(forHTTPHeaderField: "Notion-Version"), "2026-03-11")
            let body = try requestBody(request)
            TestCase.expectEqual(body["filter"] as? [String: String], ["property": "object", "value": "data_source"])
        }

        await TestCase.run("Notion 数据库列表读取后续页并去除重复数据源") {
            let id = "3d21ae8d-910d-425e-a983-d8ee152c283a"
            let nextID = "46d5deb1-8dee-4003-a60a-2fd8921ed3c2"
            func source(_ id: String, _ name: String) -> [String: Any] {
                ["object": "data_source", "id": id, "title": [["plain_text": name]],
                 "properties": ["Name": ["type": "title"], "Link": ["type": "url"]]]
            }
            let transport = RecordingDataSourceTransport(responses: [
                .json(["has_more": true, "next_cursor": "second", "results": [source(id, "B")]]),
                .json(["has_more": false, "results": [source(id, "B"), source(nextID, "A")]])
            ])
            let choices = try await NotionDataSourceDiscoverer(transport: transport).discover(accessToken: "test-token")
            TestCase.expectEqual(choices.map(\.dataSourceID), [nextID, id])
            let requests = await transport.requests
            TestCase.expectEqual(requests.count, 2)
            TestCase.expectEqual(try requestBody(requests.last)["start_cursor"] as? String, "second")
        }

        await TestCase.run("Notion 收藏位置：不把鉴权错误或 Token 暴露到界面") {
            let secret = "notion-token-must-not-leak"
            let unauthorized = NotionDataSourceDiscoverer(
                transport: RecordingDataSourceTransport(responses: [.empty(statusCode: 401)])
            )
            do {
                _ = try await unauthorized.discover(accessToken: secret)
                TestCase.expectEqual(true, false)
            } catch let error as NotionDataSourceDiscoveryError {
                TestCase.expectEqual(error, .unauthorized)
                TestCase.expectEqual(String(describing: error).contains(secret), false)
            }
        }
    }

    private static func requestBody(_ request: URLRequest?) throws -> [String: Any] {
        guard let body = request?.httpBody,
              let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return object
    }
}

private actor RecordingDataSourceTransport: NotionHTTPTransport {
    enum Response: Sendable {
        case json([String: DataSourceTestValue])
        case empty(statusCode: Int)
    }

    private var remaining: [Response]
    private(set) var requests: [URLRequest] = []

    init(responses: [Response]) {
        remaining = responses
    }

    func send(_ request: URLRequest) async throws -> NotionHTTPResponse {
        requests.append(request)
        guard !remaining.isEmpty else { throw NotionPageWriterError.transportFailed }
        switch remaining.removeFirst() {
        case let .json(object):
            return .init(statusCode: 200, body: try JSONSerialization.data(withJSONObject: object.mapValues(\.value)))
        case let .empty(statusCode):
            return .init(statusCode: statusCode, body: Data())
        }
    }
}

private enum DataSourceTestValue: Sendable {
    case string(String)
    case bool(Bool)
    case dictionary([String: DataSourceTestValue])
    case array([DataSourceTestValue])

    var value: Any {
        switch self {
        case let .string(value): value
        case let .bool(value): value
        case let .dictionary(value): value.mapValues(\.value)
        case let .array(value): value.map(\.value)
        }
    }

    static func make(_ value: Any) -> DataSourceTestValue {
        if let text = value as? String { return .string(text) }
        if let bool = value as? Bool { return .bool(bool) }
        if let dictionary = value as? [String: Any] { return .dictionary(dictionary.mapValues(make)) }
        if let array = value as? [Any] { return .array(array.map(make)) }
        return .string("")
    }
}

private extension RecordingDataSourceTransport.Response {
    static func json(_ object: [String: Any]) -> Self {
        .json(object.mapValues(DataSourceTestValue.make))
    }
}
