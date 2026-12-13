import CryptoKit
import Foundation

public enum DouyinCloudSpeechError: LocalizedError {
    case notConfigured(DouyinSpeechMode)
    case unsupportedAudio
    case serviceRejected(DouyinSpeechMode, Int)
    case invalidResponse(DouyinSpeechMode)
    case qwenFreeQuotaOnly
    case qwenClipFailed(index: Int, count: Int, reason: String)
    case taskFailed
    case timedOut

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let mode): "请在转录服务设置中填写\(mode.title)的凭证。"
        case .unsupportedAudio: "云端转录的 WAV 音轨上限是 100 MB（约 52 分钟）。请缩短视频后重试。"
        case .serviceRejected(let mode, let code): "\(mode.title)返回错误 \(code)。请检查凭证、服务开通状态和余额。"
        case .invalidResponse(let mode): "\(mode.title)没有返回可用的时间戳转录。"
        case .qwenFreeQuotaOnly: "该模型的免费额度已用尽。可在千问权益页关闭「用尽即停」，再使用账户余额。"
        case .qwenClipFailed(let index, let count, let reason):
            "第 \(index)/\(count) 段失败。\(reason)已完成片段尚未保存，重新提取会从第一段提交。"
        case .taskFailed: "千问未能完成这次转录。请检查服务状态或换用其他转录方式。"
        case .timedOut: "等待千问转录超时。云端任务可能仍在运行。"
        }
    }
}

public struct DouyinCloudSpeechClient: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    static let audioByteLimit = 100_000_000
    static let durationLimit: Double = 7200
    private static let qwenModel = "qwen3-asr-flash-filetrans"
    private let send: Transport
    private let wait: @Sendable () async throws -> Void
    private let now: @Sendable () -> Date

    public init(
        send: @escaping Transport = Self.sendRequest,
        wait: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(2)) },
        now: @escaping @Sendable () -> Date = { .now }
    ) {
        self.send = send
        self.wait = wait
        self.now = now
    }

    public func transcribe(
        _ audio: Data, duration: Double, using route: DouyinSpeechRoute,
        onStage: @Sendable (String) async -> Void = { _ in }
    ) async throws -> [DouyinTranscriptSegment] {
        guard !audio.isEmpty, audio.count <= Self.audioByteLimit,
              duration.isFinite, duration > 0, duration <= Self.durationLimit else {
            throw DouyinCloudSpeechError.unsupportedAudio
        }
        let segments: [TimedSentence]
        switch route {
        case .qwenAudioFlash(let apiKey, let region):
            segments = try await DouyinQwenAudioFlash.transcribe(audio, apiKey: apiKey, region: region, onStage: onStage) { request in
                try await checkedResponse(request, mode: .qwenAudioFlash)
            }
        case .qwen(let apiKey, let region):
            segments = try await qwen(audio: audio, apiKey: apiKey, region: region)
        case .doubao(let apiKey, let legacyAppID):
            segments = try await doubao(audio: audio, apiKey: apiKey, legacyAppID: legacyAppID)
        case .tencent(let appID, let secretID, let secretKey):
            segments = try await tencent(audio: audio, appID: appID, secretID: secretID, secretKey: secretKey)
        case .onDevice:
            throw DouyinCloudSpeechError.invalidResponse(route.mode)
        }
        let usable = segments.compactMap { sentence -> DouyinTranscriptSegment? in
            let text = sentence.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, sentence.start.isFinite, sentence.end.isFinite,
                  sentence.start >= 0, !sentence.hasTimecode || sentence.start < duration,
                  sentence.end >= sentence.start else { return nil }
            return .init(
                seconds: min(sentence.start, duration), endSeconds: min(sentence.end, duration), text: text,
                hasTimecode: sentence.hasTimecode
            )
        }
        if usable.isEmpty && !segments.isEmpty { throw DouyinCloudSpeechError.invalidResponse(route.mode) }
        let ordered = usable.sorted { $0.seconds < $1.seconds }
        return route.mode == .qwen ? DouyinVideoNote.readingParagraphs(from: ordered) : ordered
    }

    private func qwen(audio: Data, apiKey: String, region: DouyinQwenRegion) async throws -> [TimedSentence] {
        var policyURL = URLComponents(url: region.endpoint.appendingPathComponent("uploads"), resolvingAgainstBaseURL: false)!
        policyURL.queryItems = [.init(name: "action", value: "getPolicy"), .init(name: "model", value: Self.qwenModel)]
        let policyData = try await request(bearerRequest(policyURL.url!, apiKey: apiKey), mode: .qwen)
        let policy = try decode(QwenPolicyResponse.self, from: policyData, mode: .qwen).data
        guard let uploadURL = URL(string: policy.uploadHost), Self.isAliyunStorage(uploadURL) else {
            throw DouyinCloudSpeechError.invalidResponse(.qwen)
        }
        let filename = "\(UUID().uuidString).wav"
        let objectKey = "\(policy.uploadDir)/\(filename)"
        let boundary = UUID().uuidString
        var body = Data()
        for (key, value) in [
            ("OSSAccessKeyId", policy.ossAccessKeyId), ("Signature", policy.signature), ("policy", policy.policy),
            ("x-oss-object-acl", policy.xOssObjectAcl), ("x-oss-forbid-overwrite", policy.xOssForbidOverwrite),
            ("key", objectKey), ("success_action_status", "200")
        ] {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(key)\"\r\n\r\n\(value)\r\n".utf8))
        }
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(filename)\"\r\nContent-Type: audio/wav\r\n\r\n".utf8))
        body.append(audio)
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        var upload = URLRequest(url: uploadURL, timeoutInterval: 180)
        upload.httpMethod = "POST"
        upload.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        upload.httpBody = body
        _ = try await request(upload, mode: .qwen)

        var submit = bearerRequest(region.endpoint.appendingPathComponent("services/audio/asr/transcription"), apiKey: apiKey)
        submit.httpMethod = "POST"
        submit.setValue("enable", forHTTPHeaderField: "X-DashScope-Async")
        submit.setValue("enable", forHTTPHeaderField: "X-DashScope-OssResourceResolve")
        submit.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": Self.qwenModel, "input": ["file_url": "oss://\(objectKey)"],
            "parameters": ["channel_id": [0], "enable_itn": false, "enable_words": true]
        ])
        let submission = try await qwenTask(submit)
        guard let taskID = submission.taskId,
              taskID.range(of: #"^[A-Za-z0-9_-]{1,128}$"#, options: .regularExpression) != nil else {
            throw DouyinCloudSpeechError.invalidResponse(.qwen)
        }
        let query = bearerRequest(region.endpoint.appendingPathComponent("tasks").appendingPathComponent(taskID), apiKey: apiKey)
        for _ in 0..<300 {
            try await wait()
            try Task.checkCancellation()
            let data = try await qwenRead(query)
            let task = try decode(QwenTask.self, from: data, mode: .qwen).output
            switch task.taskStatus {
            case "PENDING", "RUNNING":
                continue
            case "SUCCEEDED":
                guard let address = task.result?.transcriptionUrl, let url = Self.secureResultURL(address) else {
                    throw DouyinCloudSpeechError.invalidResponse(.qwen)
                }
                let data = try await qwenRead(URLRequest(url: url, timeoutInterval: 60))
                let result = try decode(QwenTranscripts.self, from: data, mode: .qwen)
                return result.transcripts.flatMap { channel in
                    channel.sentences.map { TimedSentence(start: $0.beginTime / 1000, end: $0.endTime / 1000, text: $0.text) }
                }
            default:
                throw DouyinCloudSpeechError.taskFailed
            }
        }
        throw DouyinCloudSpeechError.timedOut
    }

    private func qwenTask(_ request: URLRequest) async throws -> QwenTask.Output {
        let data = try await self.request(request, mode: .qwen)
        return try decode(QwenTask.self, from: data, mode: .qwen).output
    }

    private func qwenRead(_ request: URLRequest) async throws -> Data {
        for _ in 0..<2 {
            do {
                return try await self.request(request, mode: .qwen)
            } catch where Self.isTemporary(error) {
                try await wait()
            }
        }
        return try await self.request(request, mode: .qwen)
    }

    private static func isTemporary(_ error: any Error) -> Bool {
        switch error {
        case DouyinCloudSpeechError.serviceRejected(_, let code):
            return code == 408 || code == 429 || (500...599).contains(code)
        case let error as URLError:
            return [.timedOut, .networkConnectionLost, .cannotConnectToHost, .notConnectedToInternet].contains(error.code)
        default: return false
        }
    }

    private func tencent(audio: Data, appID: String, secretID: String, secretKey: String) async throws -> [TimedSentence] {
        let host = "asr.cloud.tencent.com"
        let path = "/asr/flash/v1/\(appID)"
        var endpoint = URLComponents()
        endpoint.scheme = "https"
        endpoint.host = host
        endpoint.path = path
        endpoint.queryItems = [
            .init(name: "engine_type", value: "16k_zh_en"),
            .init(name: "first_channel_only", value: "1"),
            .init(name: "secretid", value: secretID),
            .init(name: "timestamp", value: String(Int(now().timeIntervalSince1970))),
            .init(name: "voice_format", value: "wav"),
            .init(name: "word_info", value: "3")
        ]
        guard let query = endpoint.percentEncodedQuery, let url = endpoint.url else {
            throw DouyinCloudSpeechError.notConfigured(.tencent)
        }
        let message = Data("POST\(host)\(path)?\(query)".utf8)
        let key = SymmetricKey(data: Data(secretKey.utf8))
        let signature = HMAC<Insecure.SHA1>.authenticationCode(for: message, using: key)
        var upload = URLRequest(url: url, timeoutInterval: 180)
        upload.httpMethod = "POST"
        upload.setValue(Data(signature).base64EncodedString(), forHTTPHeaderField: "Authorization")
        upload.setValue("application/octet-stream", forHTTPHeaderField: "Content-Type")
        upload.httpBody = audio
        let data = try await request(upload, mode: .tencent)
        let result = try decode(TencentResult.self, from: data, mode: .tencent)
        guard result.code == 0 else { throw DouyinCloudSpeechError.serviceRejected(.tencent, result.code) }
        guard let channels = result.flashResult else { throw DouyinCloudSpeechError.invalidResponse(.tencent) }
        return channels.flatMap { channel in
            channel.sentenceList.map { TimedSentence(start: $0.startTime / 1000, end: $0.endTime / 1000, text: $0.text) }
        }
    }

    private func doubao(audio: Data, apiKey: String, legacyAppID: String?) async throws -> [TimedSentence] {
        let endpoint = URL(string: "https://openspeech.bytedance.com/api/v3/auc/bigmodel/recognize/flash")!
        var request = URLRequest(url: endpoint, timeoutInterval: 180)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("volc.bigasr.auc_turbo", forHTTPHeaderField: "X-Api-Resource-Id")
        request.setValue(UUID().uuidString, forHTTPHeaderField: "X-Api-Request-Id")
        request.setValue("-1", forHTTPHeaderField: "X-Api-Sequence")
        if let legacyAppID {
            request.setValue(legacyAppID, forHTTPHeaderField: "X-Api-App-Key")
            request.setValue(apiKey, forHTTPHeaderField: "X-Api-Access-Key")
        } else {
            request.setValue(apiKey, forHTTPHeaderField: "X-Api-Key")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: [
            "user": ["uid": "nexus"],
            "audio": ["data": audio.base64EncodedString(), "format": "wav"],
            "request": [
                "model_name": "bigmodel", "enable_punc": true, "enable_ddc": false, "show_utterances": true,
            ],
        ])
        let (data, response) = try await checkedResponse(request, mode: .doubao)
        guard let code = response.value(forHTTPHeaderField: "X-Api-Status-Code").flatMap(Int.init) else {
            throw DouyinCloudSpeechError.invalidResponse(.doubao)
        }
        if code == 20_000_003 { return [] }
        guard code == 20_000_000 else { throw DouyinCloudSpeechError.serviceRejected(.doubao, code) }
        let result = try decode(DoubaoRecognition.self, from: data, mode: .doubao).result
        guard !result.utterances.isEmpty || result.text.isEmpty else {
            throw DouyinCloudSpeechError.invalidResponse(.doubao)
        }
        return result.utterances.map {
            TimedSentence(start: $0.startTime / 1000, end: $0.endTime / 1000, text: $0.text)
        }
    }

    private func request(_ request: URLRequest, mode: DouyinSpeechMode) async throws -> Data {
        try await checkedResponse(request, mode: mode).0
    }

    private func checkedResponse(_ request: URLRequest, mode: DouyinSpeechMode) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else {
            if mode.usesQwen, response.statusCode == 403,
               let errorBody = try? JSONDecoder().decode(QwenErrorBody.self, from: data),
               errorBody.code == "AllocationQuota.FreeTierOnly" {
                throw DouyinCloudSpeechError.qwenFreeQuotaOnly
            }
            throw DouyinCloudSpeechError.serviceRejected(mode, response.statusCode)
        }
        return (data, response)
    }

    private func bearerRequest(_ url: URL, apiKey: String) -> URLRequest {
        var request = URLRequest(url: url, timeoutInterval: 30)
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        return request
    }

    private func decode<T: Decodable>(_ type: T.Type, from data: Data, mode: DouyinSpeechMode) throws -> T {
        let decoder = JSONDecoder()
        decoder.keyDecodingStrategy = .convertFromSnakeCase
        guard let value = try? decoder.decode(type, from: data) else { throw DouyinCloudSpeechError.invalidResponse(mode) }
        return value
    }

    private static func secureResultURL(_ address: String) -> URL? {
        guard var url = URLComponents(string: address), let scheme = url.scheme?.lowercased(),
              scheme == "https" || scheme == "http" else { return nil }
        // Some DashScope results provide an HTTP OSS URL. Keep its signed path and query intact.
        url.scheme = "https"
        guard let securedURL = url.url, isAliyunStorage(securedURL) else { return nil }
        return securedURL
    }

    private static func isAliyunStorage(_ url: URL) -> Bool {
        guard url.scheme == "https", url.user == nil, url.password == nil, url.port == nil,
              let host = url.host?.lowercased(), host.hasSuffix(".aliyuncs.com") else { return false }
        return host.hasPrefix("oss-") || host.contains(".oss-")
    }

    public static func sendRequest(_ request: URLRequest) async throws -> (Data, HTTPURLResponse) {
        let (data, response) = try await CloudSpeechSession.session.data(for: request)
        guard let response = response as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, response)
    }
}

private final class CloudSpeechSession: NSObject, URLSessionTaskDelegate, Sendable {
    static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        return URLSession(configuration: configuration, delegate: CloudSpeechSession(), delegateQueue: nil)
    }()

    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
}

struct TimedSentence {
    let start: Double
    let end: Double
    let text: String
    let hasTimecode: Bool

    init(start: Double, end: Double, text: String, hasTimecode: Bool = true) {
        self.start = start
        self.end = end
        self.text = text
        self.hasTimecode = hasTimecode
    }
}

private struct DoubaoRecognition: Decodable {
    struct Result: Decodable {
        struct Utterance: Decodable {
            let text: String
            let startTime: Double
            let endTime: Double
        }
        let text: String
        let utterances: [Utterance]
    }
    let result: Result
}

private struct QwenPolicyResponse: Decodable {
    struct Policy: Decodable {
        let uploadHost: String
        let uploadDir: String
        let ossAccessKeyId: String
        let signature: String
        let policy: String
        let xOssObjectAcl: String
        let xOssForbidOverwrite: String
    }
    let data: Policy
}

private struct QwenTask: Decodable {
    struct Output: Decodable {
        struct Result: Decodable { let transcriptionUrl: String? }
        let taskId: String?
        let taskStatus: String
        let result: Result?
    }
    let output: Output
}

private struct QwenTranscripts: Decodable {
    struct Channel: Decodable {
        struct Sentence: Decodable {
            let beginTime: Double
            let endTime: Double
            let text: String
        }
        let sentences: [Sentence]
    }
    let transcripts: [Channel]
}

private struct TencentResult: Decodable {
    struct Channel: Decodable {
        struct Sentence: Decodable {
            let startTime: Double
            let endTime: Double
            let text: String
        }
        let sentenceList: [Sentence]
    }
    let code: Int
    let flashResult: [Channel]?
}

private struct QwenErrorBody: Decodable {
    let code: String
}
