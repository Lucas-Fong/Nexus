import Foundation
import NotchUsageCore

@MainActor
enum DouyinCloudSpeechTests {
    static func run() async {
        let qwenEndpoints: [(DouyinQwenRegion, String)] = [
            (.beijing, "dashscope.aliyuncs.com"),
            (.qwenPlatform, "maas.qianwenaiapi.com")
        ]
        for (region, host) in qwenEndpoints {
            await TestCase.run("抖音云端转录：千问上传、排队和读回保留真实时间点（\(region.title)）") {
                let server = SpeechFixture([
                    (200, #"{"data":{"upload_host":"https://one.oss-cn-beijing.aliyuncs.com","upload_dir":"temp","oss_access_key_id":"fixture-oss","signature":"sig","policy":"policy","x_oss_object_acl":"private","x_oss_forbid_overwrite":"true"}}"#),
                    (204, ""),
                    (200, #"{"output":{"task_id":"task-123","task_status":"PENDING"}}"#),
                    (503, ""),
                    (200, #"{"output":{"task_status":"RUNNING"}}"#),
                    (200, #"{"output":{"task_status":"SUCCEEDED","result":{"transcription_url":"http://result.oss-cn-beijing.aliyuncs.com/result%20file.json?signature=temporary%2Bkey"}}}"#),
                    (200, #"{"transcripts":[{"channel_id":0,"sentences":[{"begin_time":1250,"end_time":2450,"text":"OpenAI 发布了新版本。"},{"begin_time":3000,"end_time":4350,"text":"We tested it."}]}]}"#)
                ])
                let client = DouyinCloudSpeechClient(send: server.send, wait: {})
                do {
                    let result = try await client.transcribe(
                        Data("sample audio".utf8), duration: 5, using: .qwen(apiKey: "fixture-key", region: region)
                    )
                    TestCase.expectEqual(result.map(\.seconds), [1.25, 3])
                    TestCase.expectEqual(result.map(\.endSeconds), [2.45, 4.35])
                    TestCase.expectEqual(result.map(\.text), ["OpenAI 发布了新版本。", "We tested it."])
                    let requests = await server.requests
                    TestCase.expectEqual(requests.count, 7)
                    guard requests.count == 7 else { return }
                    TestCase.expectEqual(requests.first?.url?.path, "/api/v1/uploads")
                    TestCase.expectNil(requests[1].value(forHTTPHeaderField: "Authorization"))
                    let authorized = requests.filter { $0.value(forHTTPHeaderField: "Authorization") == "Bearer fixture-key" }
                    TestCase.expectEqual(authorized.map { $0.url?.host }, [host, host, host, host, host])
                    let upload = String(decoding: requests[1].httpBody ?? Data(), as: UTF8.self)
                    TestCase.expectEqual(upload.contains("sample audio"), true)
                    TestCase.expectEqual(upload.contains("fixture-key"), false)
                    TestCase.expectEqual(requests[2].value(forHTTPHeaderField: "X-DashScope-OssResourceResolve"), "enable")
                    let submission = String(decoding: requests[2].httpBody ?? Data(), as: UTF8.self)
                    TestCase.expectEqual(submission.contains("language"), false)
                    TestCase.expectEqual(requests[3].url, requests[4].url)
                    TestCase.expectEqual(requests[5].url?.path, "/api/v1/tasks/task-123")
                    TestCase.expectEqual(requests[6].url?.absoluteString,
                        "https://result.oss-cn-beijing.aliyuncs.com/result%20file.json?signature=temporary%2Bkey")
                    TestCase.expectNil(requests[6].value(forHTTPHeaderField: "Authorization"))
                } catch {
                    TestCase.expectNil(error)
                }
            }
        }

        await TestCase.run("抖音云端转录：上传地址必须属于阿里云 OSS") {
            let server = SpeechFixture([
                (200, #"{"data":{"upload_host":"https://oss-cn-beijing.aliyuncs.com.example.org","upload_dir":"temp","oss_access_key_id":"fixture-oss","signature":"sig","policy":"policy","x_oss_object_acl":"private","x_oss_forbid_overwrite":"true"}}"#)
            ])
            let client = DouyinCloudSpeechClient(send: server.send, wait: {})
            do {
                _ = try await client.transcribe(Data("sample audio".utf8), duration: 5, using: .qwen(apiKey: "fixture", region: .singapore))
                TestCase.expectEqual(true, false)
            } catch DouyinCloudSpeechError.invalidResponse(.qwen) {
                let requests = await server.requests
                TestCase.expectEqual(requests.count, 1)
                TestCase.expectEqual(requests.first?.url?.host, "dashscope-intl.aliyuncs.com")
            }
        }

        TestCase.run("抖音云端转录：凭证选项持久化，本机默认可直接使用") {
            let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
            defer { try? FileManager.default.removeItem(at: root) }
            let store = DouyinSpeechConfigurationStore(applicationSupportRoot: root)
            var configuration = try store.load()
            TestCase.expectEqual(try configuration.route(for: .mandarin).mode, .mandarin)
            TestCase.expectNil(try? configuration.route(for: .qwen))
            configuration.qwenRegion = .singapore
            configuration.qwenKey = "fixture-key"
            try store.save(configuration)
            let reloaded = try store.load()
            TestCase.expectEqual(reloaded.qwenRegion, .singapore)
            TestCase.expectEqual(try reloaded.route(for: .qwen).mode, .qwen)
            configuration.qwenRegion = .qwenPlatform
            try store.save(configuration)
            TestCase.expectEqual(try store.load().qwenRegion, .qwenPlatform)
            let file = root.appendingPathComponent("Nexus/douyin-speech.json")
            let permissions = try FileManager.default.attributesOfItem(atPath: file.path)[.posixPermissions] as? NSNumber
            TestCase.expectEqual(permissions?.intValue, 0o600)
        }

        await TestCase.run("抖音云端转录：腾讯云签名和句段时间戳") {
            let server = SpeechFixture([(200, #"{"code":0,"audio_duration":5100,"flash_result":[{"channel_id":0,"sentence_list":[{"start_time":2010,"end_time":4870,"text":"可以测试 Python。"}]}]}"#)])
            let client = DouyinCloudSpeechClient(send: server.send, now: { Date(timeIntervalSince1970: 1_700_000_000) })
            do {
                let result = try await client.transcribe(
                    Data("sample WAV".utf8), duration: 5.1,
                    using: .tencent(appID: "1234567890", secretID: "fixtureID", secretKey: "fixtureKey")
                )
                TestCase.expectEqual(result.map(\.seconds), [2.01])
                TestCase.expectEqual(result.map(\.endSeconds), [4.87])
                let request = await server.requests.first
                TestCase.expectEqual(request?.url?.absoluteString,
                    "https://asr.cloud.tencent.com/asr/flash/v1/1234567890?engine_type=16k_zh_en&first_channel_only=1&secretid=fixtureID&timestamp=1700000000&voice_format=wav&word_info=3")
                TestCase.expectEqual(request?.value(forHTTPHeaderField: "Authorization"), "c1YlFusy4bDjv1vAUlkJdyDHsdk=")
                TestCase.expectEqual(request?.httpBody, Data("sample WAV".utf8))
            } catch {
                TestCase.expectNil(error)
            }
        }
    }
}

private actor SpeechFixture {
    private var responses: [(Int, String)]
    private(set) var requests: [URLRequest] = []

    init(_ responses: [(Int, String)]) { self.responses = responses }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !responses.isEmpty, let url = request.url else { throw URLError(.badServerResponse) }
        let (code, body) = responses.removeFirst()
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)!
        return (Data(body.utf8), response)
    }
}
