import Foundation
import NotchUsageCore

@MainActor
enum CollectionRequestTests {
    static func run() async {
        TestCase.run("收藏入口：将微信 HTTP 旧文章链接升级为 HTTPS 并保留参数") {
            let article = "mp.weixin.qq.com/s?__biz=ZGVtbw==&mid=123&idx=1&sn=abc%2Fdef&scene=0#rd"
            TestCase.expectEqual(
                CollectionURLValidation.webCollectionInputURL("http://" + article)?.absoluteString,
                "https://" + article
            )
            TestCase.expectEqual(
                CollectionURLValidation.webCollectionInputURL("http://mp.weixin.qq.com:80/s/abc_123-def")?.absoluteString,
                "https://mp.weixin.qq.com/s/abc_123-def"
            )
        }

        TestCase.run("收藏入口：保留 HTTPS 并拒绝不匹配的 HTTP 链接和多个链接") {
            let https = "https://example.com/article?id=7"
            TestCase.expectEqual(CollectionURLValidation.webCollectionInputURL(https)?.absoluteString, https)
            for source in [
                "http://example.com/s?id=7",
                "http://mp.weixin.qq.com.example.com/s",
                "http://someone@mp.weixin.qq.com/s",
                "http://mp.weixin.qq.com:8080/s",
                "http://mp.weixin.qq.com/redirect",
                "http://mp.weixin.qq.com/s https://example.com/article"
            ] {
                TestCase.expectNil(CollectionURLValidation.webCollectionInputURL(source))
            }
        }

        await TestCase.run("收藏请求：固定 POST JSON 并省略空收藏夹") {
            let transport = RecordingCollectionTransport(result: .response(statusCode: 202))
            let service = CollectionSubmissionService(
                configurationStore: FixedCollectionConfigurationStore(
                    configuration: .init(apiURL: "https://collection.test/api", folder: "  ")
                ),
                transport: transport
            )
            let result = await service.submit(sourceText: "https://example.com/read?id=7")
            TestCase.expectEqual(result, .submitted(domain: "example.com"))

            let request = try await transport.firstRequest()
            TestCase.expectEqual(request.httpMethod, "POST")
            TestCase.expectEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/json")
            TestCase.expectEqual(request.url?.absoluteString, "https://collection.test/api")
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            TestCase.expectEqual(body?["type"] as? String, "url")
            TestCase.expectEqual(body?["content"] as? String, "https://example.com/read?id=7")
            TestCase.expectNil(body?["folder"])
        }

        await TestCase.run("收藏请求：保留非空默认收藏夹") {
            let transport = RecordingCollectionTransport(result: .response(statusCode: 200))
            let service = CollectionSubmissionService(
                configurationStore: FixedCollectionConfigurationStore(
                    configuration: .init(apiURL: "https://collection.test/api", folder: "稍后阅读")
                ),
                transport: transport
            )
            _ = await service.submit(sourceText: "https://example.com/post")
            let request = try await transport.firstRequest()
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            TestCase.expectEqual(body?["folder"] as? String, "稍后阅读")
        }

        await TestCase.run("收藏请求：非公开或多链接来源不发出网络请求") {
            let transport = RecordingCollectionTransport(result: .response(statusCode: 200))
            let service = CollectionSubmissionService(
                configurationStore: FixedCollectionConfigurationStore(
                    configuration: .init(apiURL: "https://collection.test/api", folder: nil)
                ),
                transport: transport
            )
            let candidates = [
                "http://example.com/post",
                "https://localhost/post",
                "https://192.168.1.20/post",
                "https://user:password@example.com/post",
                "https://example.com/one\nhttps://example.com/two"
            ]
            for candidate in candidates {
                TestCase.expectEqual(await service.submit(sourceText: candidate), .invalidLink)
            }
            TestCase.expectEqual(await transport.requestCount, 0)
        }

        await TestCase.run("收藏请求：无效本地端点不会发出网络请求") {
            let transport = RecordingCollectionTransport(result: .response(statusCode: 200))
            let service = CollectionSubmissionService(
                configurationStore: FixedCollectionConfigurationStore(
                    configuration: .init(apiURL: "http://collection.test/api", folder: nil)
                ),
                transport: transport
            )
            TestCase.expectEqual(await service.submit(sourceText: "https://example.com/post"), .notConfigured)
            TestCase.expectEqual(await transport.requestCount, 0)
        }

        await TestCase.run("收藏请求：401、403 和异常回执不会泄露 URL") {
            for statusCode in [401, 403] {
                let endpoint = "https://collection.test/\(statusCode)"
                let source = "https://example.com/\(statusCode)"
                let service = CollectionSubmissionService(
                    configurationStore: FixedCollectionConfigurationStore(
                        configuration: .init(apiURL: endpoint, folder: nil)
                    ),
                    transport: RecordingCollectionTransport(result: .response(statusCode: statusCode))
                )
                let result = await service.submit(sourceText: source)
                TestCase.expectEqual(result, .failed)
                TestCase.expectEqual(String(describing: result).contains(endpoint), false)
                TestCase.expectEqual(String(describing: result).contains(source), false)
            }
        }

        await TestCase.run("收藏请求：网络错误与异常响应返回未确认") {
            for outcome in [RecordingCollectionTransport.Outcome.error, .malformed] {
                let service = CollectionSubmissionService(
                    configurationStore: FixedCollectionConfigurationStore(
                        configuration: .init(apiURL: "https://collection.test/api", folder: nil)
                    ),
                    transport: RecordingCollectionTransport(result: outcome)
                )
                TestCase.expectEqual(await service.submit(sourceText: "https://example.com/post"), .unconfirmed)
            }
        }

        await TestCase.run("收藏请求：已取消的投放不发出网络请求") {
            let transport = RecordingCollectionTransport(result: .response(statusCode: 200))
            let service = CollectionSubmissionService(
                configurationStore: FixedCollectionConfigurationStore(
                    configuration: .init(apiURL: "https://collection.test/api", folder: nil)
                ),
                transport: transport
            )
            let task = Task { () -> CollectionSubmissionResult in
                try? await Task.sleep(nanoseconds: 100_000_000)
                return await service.submit(sourceText: "https://example.com/post")
            }
            task.cancel()
            TestCase.expectEqual(await task.value, .unconfirmed)
            TestCase.expectEqual(await transport.requestCount, 0)
        }

        await TestCase.run("收藏请求：投放期间拒绝第二次提交") {
            let transport = BlockingCollectionTransport()
            let service = CollectionSubmissionService(
                configurationStore: FixedCollectionConfigurationStore(
                    configuration: .init(apiURL: "https://collection.test/api", folder: nil)
                ),
                transport: transport
            )
            let first = Task { await service.submit(sourceText: "https://example.com/first") }
            await transport.waitUntilStarted()
            TestCase.expectEqual(await service.submit(sourceText: "https://example.com/second"), .inProgress)
            await transport.finish(statusCode: 201)
            TestCase.expectEqual(await first.value, .submitted(domain: "example.com"))
            TestCase.expectEqual(await transport.requestCount, 1)
        }
    }
}

private struct FixedCollectionConfigurationStore: CollectionConfigurationStoring {
    let configuration: CollectionConfiguration?

    func load() throws -> CollectionConfiguration? { configuration }
    func save(_: CollectionConfiguration) throws {}
    func clear() throws {}
}

private actor RecordingCollectionTransport: CollectionHTTPTransport {
    enum Outcome: Sendable {
        case response(statusCode: Int)
        case error
        case malformed
    }

    private let result: Outcome
    private var requests: [URLRequest] = []

    init(result: Outcome) {
        self.result = result
    }

    var requestCount: Int { requests.count }

    func send(_ request: URLRequest) async throws -> CollectionHTTPResponse {
        requests.append(request)
        switch result {
        case let .response(statusCode): return .init(statusCode: statusCode)
        case .error: throw URLError(.notConnectedToInternet)
        case .malformed: throw CollectionHTTPTransportError.invalidResponse
        }
    }

    func firstRequest() throws -> URLRequest {
        guard let request = requests.first else { throw CocoaError(.fileReadNoSuchFile) }
        return request
    }
}

private actor BlockingCollectionTransport: CollectionHTTPTransport {
    private var continuation: CheckedContinuation<CollectionHTTPResponse, Error>?
    private var startedContinuation: CheckedContinuation<Void, Never>?
    private var started = false
    private(set) var requestCount = 0

    func send(_: URLRequest) async throws -> CollectionHTTPResponse {
        requestCount += 1
        started = true
        startedContinuation?.resume()
        startedContinuation = nil
        return try await withCheckedThrowingContinuation { continuation in
            self.continuation = continuation
        }
    }

    func waitUntilStarted() async {
        guard !started else { return }
        await withCheckedContinuation { continuation in
            startedContinuation = continuation
        }
    }

    func finish(statusCode: Int) {
        continuation?.resume(returning: .init(statusCode: statusCode))
        continuation = nil
    }
}
