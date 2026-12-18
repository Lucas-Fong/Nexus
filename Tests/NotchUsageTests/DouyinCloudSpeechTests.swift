import Foundation
import NotchUsageCore

@MainActor
enum DouyinCloudSpeechTests {
    static func run() async {
        TestCase.run("抖音默认使用千问，已移除的服务回退，保留显式选择") {
            var preferences = PopupWorkspacePreferences()
            let original = try JSONEncoder().encode(preferences)
            var legacy = try JSONSerialization.jsonObject(with: original) as! [String: Any]
            legacy.removeValue(forKey: "douyinSpeechMode")
            let decoded = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: JSONSerialization.data(withJSONObject: legacy))
            TestCase.expectEqual(preferences.douyinSpeechMode, .qwen)
            TestCase.expectEqual(decoded.douyinSpeechMode, .qwen)
            for removed in ["doubao", "tencent"] {
                legacy["douyinSpeechMode"] = removed
                let migrated = try JSONDecoder().decode(
                    PopupWorkspacePreferences.self, from: JSONSerialization.data(withJSONObject: legacy)
                )
                TestCase.expectEqual(migrated.douyinSpeechMode, .qwen)
            }
            for mode in DouyinSpeechMode.allCases {
                preferences.douyinSpeechMode = mode
                let saved = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: JSONEncoder().encode(preferences))
                TestCase.expectEqual(saved.douyinSpeechMode, mode)
            }
            TestCase.expectEqual(DouyinSpeechMode.allCases.map(\.rawValue), [
                "qwen", "paraformer", "qwenAudioFlash", "mandarin", "english"
            ])
            preferences.pasteRouting.collection = false
            TestCase.expectEqual(preferences.pasteRouting.disabledRoute(for: .douyin), .collection)
            TestCase.expectNil(preferences.pasteRouting.disabledRoute(for: .tasks))
            preferences.pasteRouting.collection = true
            preferences.pasteRouting.douyin = false
            TestCase.expectEqual(preferences.pasteRouting.disabledRoute(for: .douyin), .douyin)
            TestCase.expectEqual(CollectionDropPresentation(.clipboardRouteDisabled(.douyin)).detail, "可在「网页收藏 → 抖音转录」开启")
            TestCase.expectNil(preferences.pasteRouting.disabledRoute(for: .collection))
        }

        TestCase.run("旧转录凭证可升级、保存并回退到上一个正式版") {
            let legacy = Data(#"{"qwenKey":"a-test","qwenRegion":"beijing","doubaoAPIKey":"retired-fixture","doubaoLegacyAppID":"24","tencentAppID":"42","tencentSecretID":"fixture-id","tencentSecretKey":"fixture-secret"}"#.utf8)
            var configuration = try JSONDecoder().decode(DouyinSpeechConfiguration.self, from: legacy)
            TestCase.expectEqual(try configuration.route(for: .qwen).mode, .qwen)
            TestCase.expectEqual(try configuration.route(for: .paraformer).mode, .paraformer)

            configuration.qwenKey = "replacement"
            let previous = try JSONDecoder().decode(
                PreviousSpeechConfiguration.self, from: JSONEncoder().encode(configuration)
            )
            TestCase.expectEqual(previous.qwenKey, "replacement")
            TestCase.expectEqual(previous.qwenRegion, .beijing)
            TestCase.expectEqual(previous.doubaoAPIKey, "retired-fixture")
            TestCase.expectEqual(previous.doubaoLegacyAppID, "24")
            TestCase.expectEqual(previous.tencentAppID, "42")
            TestCase.expectEqual(previous.tencentSecretID, "fixture-id")
            TestCase.expectEqual(previous.tencentSecretKey, "fixture-secret")
        }

        TestCase.run("候验版保存的精简转录配置仍可回退") {
            let candidate = Data(#"{"qwenKey":"a-test","qwenRegion":"qwenPlatform"}"#.utf8)
            let current = try JSONDecoder().decode(DouyinSpeechConfiguration.self, from: candidate)
            let previous = try JSONDecoder().decode(
                PreviousSpeechConfiguration.self, from: JSONEncoder().encode(current)
            )
            TestCase.expectEqual(previous.qwenKey, "a-test")
            TestCase.expectEqual(previous.qwenRegion, .qwenPlatform)
            TestCase.expectEqual(previous.tencentAppID, "")
            TestCase.expectEqual(previous.tencentSecretID, "")
            TestCase.expectEqual(previous.tencentSecretKey, "")
        }

        await TestCase.run("Paraformer 使用共享凭证，一次转录并合并为带起点的自然段") {
            let mode = try requireParaformerMode()
            var configuration = DouyinSpeechConfiguration()
            configuration.qwenKey = "fixture-key"
            configuration.qwenRegion = .singapore
            TestCase.expectNil(try? configuration.route(for: mode))
            configuration.qwenRegion = .qwenPlatform
            let server = SpeechFixture([
                (200, #"{"data":{"upload_host":"https://one.oss-cn-beijing.aliyuncs.com","upload_dir":"temp","oss_access_key_id":"fixture-oss","signature":"sig","policy":"policy","x_oss_object_acl":"private","x_oss_forbid_overwrite":"true"}}"#),
                (204, ""),
                (200, #"{"output":{"task_id":"paraformer-123","task_status":"PENDING"}}"#),
                (200, #"{"output":{"task_status":"RUNNING"}}"#),
                (200, #"{"output":{"task_status":"SUCCEEDED","results":[{"subtask_status":"SUCCEEDED","transcription_url":"https://result.oss-cn-beijing.aliyuncs.com/paraformer.json"}]}}"#),
                (200, #"""
                {"transcripts":[{"channel_id":0,"sentences":[
                  {"begin_time":1250,"end_time":2450,"text":"We compared this week's store sales with the same report from the previous week."},
                  {"begin_time":9000,"end_time":10000,"text":"OpenAI 的结果也记录下来了。"},
                  {"begin_time":13000,"end_time":22000,"text":"接下来聊库存。先核对牛奶和咖啡豆，再决定下周要补多少。"},
                  {"begin_time":38000,"end_time":39000,"text":"供应商确认以后再下单。"}
                ]}]}
                """#)
            ])
            let client = DouyinCloudSpeechClient(send: server.send, wait: {})
            let result = try await client.transcribe(
                Data("sample audio".utf8), duration: 45, using: configuration.route(for: mode)
            )
            TestCase.expectEqual(result.map(\.seconds), [1.25, 13])
            TestCase.expectEqual(result.map(\.endSeconds), [10, 39])
            TestCase.expectEqual(result.map(\.hasTimecode), [true, true])
            TestCase.expectEqual(result.last?.text, "接下来聊库存。先核对牛奶和咖啡豆，再决定下周要补多少。供应商确认以后再下单。")

            let requests = await server.requests
            let submissions = requests.filter {
                $0.httpMethod == "POST" && $0.url?.path == "/api/v1/services/audio/asr/transcription"
            }
            TestCase.expectEqual(submissions.count, 1)
            guard let request = submissions.first else { throw URLError(.badServerResponse) }
            TestCase.expectEqual(request.value(forHTTPHeaderField: "X-DashScope-OssResourceResolve"), "enable")
            TestCase.expectEqual(request.url?.host, "maas.qianwenaiapi.com")
            TestCase.expectEqual(requests.first?.url?.query, "action=getPolicy&model=paraformer-v2")
            TestCase.expectNil(requests.last?.value(forHTTPHeaderField: "Authorization"))
            let payload = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            TestCase.expectEqual(payload?["model"] as? String, "paraformer-v2")
            let input = payload?["input"] as? [String: Any]
            TestCase.expectEqual((input?["file_urls"] as? [String])?.count, 1)
            TestCase.expectEqual((input?["file_urls"] as? [String])?.first?.hasPrefix("oss://temp/"), true)
            TestCase.expectNil(input?["file_url"])
            let parameters = payload?["parameters"] as? [String: Any]
            TestCase.expectEqual(parameters?["language_hints"] as? [String], ["zh", "en"])
            TestCase.expectEqual(parameters?["timestamp_alignment_enabled"] as? Bool, false)
        }

        let qwenEndpoints: [(DouyinQwenRegion, String)] = [
            (.beijing, "dashscope.aliyuncs.com"),
            (.qwenPlatform, "maas.qianwenaiapi.com")
        ]
        for (region, host) in qwenEndpoints {
            await TestCase.run("抖音云端转录：千问录音文件版一次识别并按话题归段（\(region.title)）") {
                let server = SpeechFixture([
                    (200, #"{"data":{"upload_host":"https://one.oss-cn-beijing.aliyuncs.com","upload_dir":"temp","oss_access_key_id":"fixture-oss","signature":"sig","policy":"policy","x_oss_object_acl":"private","x_oss_forbid_overwrite":"true"}}"#),
                    (204, ""),
                    (200, #"{"output":{"task_id":"task-123","task_status":"PENDING"}}"#),
                    (503, ""),
                    (200, #"{"output":{"task_status":"RUNNING"}}"#),
                    (200, #"{"output":{"task_status":"SUCCEEDED","result":{"transcription_url":"http://result.oss-cn-beijing.aliyuncs.com/result%20file.json?signature=temporary%2Bkey"}}}"#),
                    (200, #"""
                    {"transcripts":[{"channel_id":0,"sentences":[
                      {"begin_time":1250,"end_time":2450,"text":"We compared this week's store sales with the same report from the previous week."},
                      {"begin_time":9000,"end_time":10000,"text":"OpenAI 的结果也记录下来了。"},
                      {"begin_time":13000,"end_time":22000,"text":"接下来聊库存。先核对牛奶和咖啡豆，再决定下周要补多少。"},
                      {"begin_time":38000,"end_time":39000,"text":"供应商确认以后再下单。"}
                    ]}]}
                    """#)
                ])
                let client = DouyinCloudSpeechClient(send: server.send, wait: {})
                do {
                    let result = try await client.transcribe(
                        Data("sample audio".utf8), duration: 45, using: .qwen(apiKey: "fixture-key", region: region)
                    )
                    TestCase.expectEqual(result.map(\.seconds), [1.25, 13])
                    TestCase.expectEqual(result.map(\.endSeconds), [10, 39])
                    TestCase.expectEqual(result.map(\.hasTimecode), [true, true])
                    TestCase.expectEqual(result.map(\.text), [
                        "We compared this week's store sales with the same report from the previous week. OpenAI 的结果也记录下来了。",
                        "接下来聊库存。先核对牛奶和咖啡豆，再决定下周要补多少。供应商确认以后再下单。"
                    ])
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
                    let submissions = requests.filter {
                        $0.httpMethod == "POST" && $0.url?.path == "/api/v1/services/audio/asr/transcription"
                    }
                    TestCase.expectEqual(submissions.count, 1)
                    let submission = try JSONSerialization.jsonObject(with: requests[2].httpBody ?? Data()) as? [String: Any]
                    let parameters = submission?["parameters"] as? [String: Any]
                    TestCase.expectEqual(parameters?["enable_words"] as? Bool, true)
                    TestCase.expectNil(parameters?["language"])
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

        await TestCase.run("抖音云端转录：Audio 3.0 Flash 直接提交 WAV 并解析短音频 JSON") {
            let fixture = wavFixture(seconds: 6)
            let server = SpeechFixture([(200, #"{"output":{"sentence":{"sentence_id":1,"begin_time":430,"end_time":2690,"text":"我们测试 OpenAI。","sentence_end":true},"text":"我们测试 OpenAI。"},"usage":{"duration":6}}"#)])
            var configuration = DouyinSpeechConfiguration()
            configuration.qwenRegion = .qwenPlatform
            configuration.qwenKey = "fixture-key"
            let route = try configuration.route(for: .qwenAudioFlash)
            let result = try await DouyinCloudSpeechClient(send: server.send).transcribe(fixture, duration: 6, using: route)
            TestCase.expectEqual(result.map(\.seconds), [0.43])
            TestCase.expectEqual(result.map(\.endSeconds), [2.69])
            TestCase.expectEqual(result.map(\.text), ["我们测试 OpenAI。"])
            let requests = await server.requests
            TestCase.expectEqual(requests.count, 1)
            guard let request = requests.first, let body = request.httpBody else { throw URLError(.badServerResponse) }
            TestCase.expectEqual(request.url?.host, "maas.qianwenaiapi.com")
            TestCase.expectEqual(request.url?.path, "/api/v1/services/aigc/multimodal-generation/generation")
            TestCase.expectEqual(request.value(forHTTPHeaderField: "X-DashScope-SSE"), "enable")
            TestCase.expectEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer fixture-key")
            TestCase.expectEqual(try wavFromFlashBody(body), fixture)
        }

        await TestCase.run("抖音云端转录：短音频只有末句时间戳时保留完整文字和已知时间") {
            let server = SpeechFixture([(200, #"{"output":{"sentence":{"sentence_id":2,"begin_time":2400,"end_time":4000,"text":"最后一句。","sentence_end":true},"text":"开头这句。最后一句。"},"usage":{"duration":5}}"#)])
            let route = DouyinSpeechRoute.qwenAudioFlash(apiKey: "fixture-key", region: .qwenPlatform)
            let result = try await DouyinCloudSpeechClient(send: server.send).transcribe(wavFixture(seconds: 5), duration: 5, using: route)
            TestCase.expectEqual(result.map(\.seconds), [0, 2.4])
            TestCase.expectEqual(result.map(\.endSeconds), [2.4, 4])
            TestCase.expectEqual(result.map(\.hasTimecode), [false, true])
            TestCase.expectEqual(result.map(\.text), ["开头这句。", "最后一句。"])
        }

        await TestCase.run("千问词级标点和时间把单块中英正文拆成多行") {
            let reply = #"""
                {"output":{"text":"先看 reject 再看 project","sentence":{"sentence_id":1,"begin_time":1000,"end_time":9500,"text":"先看 reject 再看 project","sentence_end":true,"words":[
                    {"begin_time":1000,"end_time":1800,"text":"先看","punctuation":""},
                    {"begin_time":1800,"end_time":3000,"text":"reject","punctuation":"。"},
                    {"begin_time":7000,"end_time":7900,"text":"再看","punctuation":""},
                    {"begin_time":8000,"end_time":9500,"text":"project","punctuation":"。"}
                ]}}}
                """#
            let server = SpeechFixture([(200, reply)])
            let route = DouyinSpeechRoute.qwenAudioFlash(apiKey: "fixture-key", region: .qwenPlatform)
            let result = try await DouyinCloudSpeechClient(send: server.send).transcribe(wavFixture(seconds: 10), duration: 10, using: route)
            TestCase.expectEqual(result.map(\.seconds), [1, 7])
            TestCase.expectEqual(result.map(\.text), ["先看 reject。", "再看 project。"])
        }

        await TestCase.run("千问累计文本修订只影响对不上的时间，不吞掉后一段") {
            let reply = #"""
                data:{"output":{"sentence":{"sentence_id":1,"begin_time":1000,"end_time":5000,"text":"开始是草稿。","sentence_end":true}}}

                data:{"output":{"text":"开头已经修订。后面看 project。","sentence":{"sentence_id":2,"begin_time":12000,"end_time":17000,"text":"后面看 project。","sentence_end":true}}}

                """#
            let server = SpeechFixture([(200, reply)], contentTypes: ["text/event-stream"])
            let route = DouyinSpeechRoute.qwenAudioFlash(apiKey: "fixture-key", region: .qwenPlatform)
            let result = try await DouyinCloudSpeechClient(send: server.send).transcribe(wavFixture(seconds: 65), duration: 65, using: route)
            TestCase.expectEqual(result.map(\.seconds), [0, 12])
            TestCase.expectEqual(result.map(\.hasTimecode), [false, true])
            TestCase.expectEqual(result.map(\.text), ["开头已经修订。", "后面看 project。"])
        }

        await TestCase.run("抖音云端转录：Audio 3.0 Flash 分段并把流式时间戳还原到整段视频") {
            let first = """
                id:1\r
                event:result\r
                data:{"output":{"sentence":{"sentence_id":1,"begin_time":1000,"end_time":null,"text":"草稿","sentence_end":false}}}\r
                \r
                id:2\r
                event:result\r
                data:{"output":{"sentence":{"sentence_id":1,"begin_time":1000,"end_time":1400,"text":"英文术语。","sentence_end":true},"text":"英文术语。"}}\r
                \r
                data:{"output":{"sentence":{"sentence_id":2,"begin_time":1550,"end_time":3800,"text":"We tested Python.","sentence_end":true},"text":"英文术语。We tested Python."}}\r
                \r
                data:[DONE]
                """
            let last = """
                data:{"output":{"sentence":{"sentence_id":1,"begin_time":1250,"end_time":5250,"text":"后半段。","sentence_end":true},"text":"后半段。"}}
                """
            let server = SpeechFixture([(200, first), (200, last)], contentTypes: ["text/event-stream", "text/event-stream"])
            let fixture = wavFixture(seconds: 340)
            let route = DouyinSpeechRoute.qwenAudioFlash(apiKey: "fixture-key", region: .qwenPlatform)
            let result = try await DouyinCloudSpeechClient(send: server.send).transcribe(
                fixture, duration: 340, using: route, onStage: { await server.recordStage($0) }
            )
            let stages = await server.stages
            TestCase.expectEqual(stages, ["正在转录第 1/2 段", "正在转录第 2/2 段"])
            TestCase.expectEqual(result.map(\.seconds), [1, 1.55, 171.25])
            TestCase.expectEqual(result.map(\.endSeconds), [1.4, 3.8, 175.25])
            TestCase.expectEqual(result.map(\.text), ["英文术语。", "We tested Python.", "后半段。"])
            let requests = await server.requests
            TestCase.expectEqual(requests.count, 2)
            let clips = try requests.map { request in
                guard let body = request.httpBody else { throw URLError(.badServerResponse) }
                return try wavFromFlashBody(body)
            }
            TestCase.expectEqual(clips.map(\.count), [44 + 170 * 32000, 44 + 170 * 32000])
        }

        await TestCase.run("抖音云端转录：后段失败提示前段已经提交，并且只发出一次失败请求") {
            let server = SpeechFixture([
                (200, #"{"output":{"sentence":{"sentence_id":1,"begin_time":1000,"end_time":2000,"text":"第一段。","sentence_end":true},"text":"第一段。"}} "#),
                (429, "")
            ])
            let route = DouyinSpeechRoute.qwenAudioFlash(apiKey: "fixture-key", region: .qwenPlatform)
            do {
                _ = try await DouyinCloudSpeechClient(send: server.send).transcribe(wavFixture(seconds: 212), duration: 212, using: route)
                TestCase.expectEqual(true, false)
            } catch DouyinCloudSpeechError.qwenClipFailed(let index, let count, _) {
                TestCase.expectEqual(index, 2)
                TestCase.expectEqual(count, 2)
                TestCase.expectEqual(await server.requests.count, 2)
            }
        }

        await TestCase.run("抖音云端转录：充值后若免费额度开关仍阻止调用，提示具体原因") {
            let server = SpeechFixture([(403, #"{"code":"AllocationQuota.FreeTierOnly"}"#)])
            let route = DouyinSpeechRoute.qwenAudioFlash(apiKey: "fixture-key", region: .qwenPlatform)
            do {
                _ = try await DouyinCloudSpeechClient(send: server.send).transcribe(wavFixture(seconds: 2), duration: 2, using: route)
                TestCase.expectEqual(true, false)
            } catch DouyinCloudSpeechError.qwenFreeQuotaOnly {
                TestCase.expectEqual(await server.requests.count, 1)
            }
        }

    }
    private static func requireParaformerMode() throws -> DouyinSpeechMode {
        guard let mode = DouyinSpeechMode(rawValue: "paraformer") else { throw URLError(.unsupportedURL) }
        return mode
    }

    private static func wavFixture(seconds: Int) -> Data {
        let audioBytes = seconds * 32000
        var wav = Data("RIFF".utf8)
        func append<T: FixedWidthInteger>(_ value: T) {
            var littleEndian = value.littleEndian
            withUnsafeBytes(of: &littleEndian) { wav.append(contentsOf: $0) }
        }
        append(UInt32(audioBytes + 36))
        wav.append(Data("WAVEfmt ".utf8))
        append(UInt32(16))
        append(UInt16(1))
        append(UInt16(1))
        append(UInt32(16000))
        append(UInt32(32000))
        append(UInt16(2))
        append(UInt16(16))
        wav.append(Data("data".utf8))
        append(UInt32(audioBytes))
        wav.append(Data(repeating: 0, count: audioBytes))
        return wav
    }

    private static func wavFromFlashBody(_ data: Data) throws -> Data {
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              json["model"] as? String == "qwen-audio-3.0-asr-flash",
              let input = json["input"] as? [String: Any], let messages = input["messages"] as? [[String: Any]],
              let content = messages.first?["content"] as? [[String: Any]],
              let audio = content.first?["input_audio"] as? [String: String],
              let uri = audio["data"], uri.hasPrefix("data:audio/wav;base64,"),
              let wav = Data(base64Encoded: String(uri.dropFirst("data:audio/wav;base64,".count))) else {
            throw URLError(.badServerResponse)
        }
        return wav
    }

}

// The credential fields required by Nexus 1.6.0.
private struct PreviousSpeechConfiguration: Decodable {
    let qwenKey: String
    let qwenRegion: DouyinQwenRegion
    let doubaoAPIKey: String?
    let doubaoLegacyAppID: String?
    let tencentAppID: String
    let tencentSecretID: String
    let tencentSecretKey: String
}

private actor SpeechFixture {
    private var responses: [(Int, String)]
    private let contentTypes: [String]
    private(set) var requests: [URLRequest] = []
    private(set) var stages: [String] = []

    init(_ responses: [(Int, String)], contentTypes: [String] = []) {
        self.responses = responses
        self.contentTypes = contentTypes
    }

    func recordStage(_ stage: String) {
        stages.append(stage)
    }

    func send(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        requests.append(request)
        guard !responses.isEmpty, let url = request.url else { throw URLError(.badServerResponse) }
        let (code, body) = responses.removeFirst()
        let index = requests.count - 1
        let headers = ["Content-Type": contentTypes.indices.contains(index) ? contentTypes[index] : "application/json"]
        let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: headers)!
        return (Data(body.utf8), response)
    }
}
