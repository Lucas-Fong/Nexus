import Foundation

public enum DouyinCloudSpeechError: LocalizedError {
    case notConfigured(DouyinSpeechMode)
    case unsupportedAudio
    case serviceRejected(DouyinSpeechMode, Int)
    case invalidResponse(DouyinSpeechMode)
    case paraformerRegionUnavailable
    case qwenFreeQuotaOnly
    case qwenClipFailed(index: Int, count: Int, reason: String)
    case taskFailed(DouyinSpeechMode)
    case timedOut(DouyinSpeechMode)

    public var errorDescription: String? {
        switch self {
        case .notConfigured(let mode): "请在转录服务设置中填写\(mode.title)的凭证。"
        case .unsupportedAudio: "云端转录的 WAV 音轨上限是 100 MB（约 52 分钟）。请缩短视频后重试。"
        case .serviceRejected(let mode, let code): "\(mode.title)返回错误 \(code)。请检查凭证、服务开通状态和余额。"
        case .invalidResponse(let mode): "\(mode.title)没有返回可用的时间戳转录。"
        case .paraformerRegionUnavailable: "Paraformer v2 支持千问 AI 平台和阿里云百炼北京地域。请使用对应平台的 API Key。"
        case .qwenFreeQuotaOnly: "该模型的免费额度已用尽。可在千问权益页关闭「用尽即停」，再使用账户余额。"
        case .qwenClipFailed(let index, let count, let reason):
            "第 \(index)/\(count) 段失败。\(reason)已完成片段尚未保存，重新提取会从第一段提交。"
        case .taskFailed(let mode): "\(mode.title)未能完成这次转录。请检查服务状态或换用其他转录方式。"
        case .timedOut(let mode): "等待\(mode.title)转录超时。云端任务可能仍在运行。"
        }
    }
}

public struct DouyinCloudSpeechClient: Sendable {
    public typealias Transport = @Sendable (URLRequest) async throws -> (Data, HTTPURLResponse)
    static let audioByteLimit = 100_000_000
    static let durationLimit: Double = 7200
    private let send: Transport
    private let wait: @Sendable () async throws -> Void

    public init(
        send: @escaping Transport = Self.sendRequest,
        wait: @escaping @Sendable () async throws -> Void = { try await Task.sleep(for: .seconds(2)) }
    ) {
        self.send = send
        self.wait = wait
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
            segments = try await transcribeFile(audio, model: .qwen, apiKey: apiKey, region: region)
        case .paraformer(let apiKey, let region):
            guard region.supportsParaformer else { throw DouyinCloudSpeechError.paraformerRegionUnavailable }
            segments = try await transcribeFile(audio, model: .paraformer, apiKey: apiKey, region: region)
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
        return route.mode.usesReadingParagraphs ? DouyinVideoNote.readingParagraphs(from: ordered) : ordered
    }

    private func transcribeFile(
        _ audio: Data, model: FileTranscriptionModel, apiKey: String, region: DouyinQwenRegion
    ) async throws -> [TimedSentence] {
        let mode = model.mode
        var policyURL = URLComponents(url: region.endpoint.appendingPathComponent("uploads"), resolvingAgainstBaseURL: false)!
        policyURL.queryItems = [.init(name: "action", value: "getPolicy"), .init(name: "model", value: model.rawValue)]
        let policyData = try await request(bearerRequest(policyURL.url!, apiKey: apiKey), mode: mode)
        let policy = try decode(FileUploadPolicy.self, from: policyData, mode: mode).data
        guard let uploadURL = URL(string: policy.uploadHost), Self.isAliyunStorage(uploadURL) else {
            throw DouyinCloudSpeechError.invalidResponse(mode)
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
        _ = try await request(upload, mode: mode)

        var submit = bearerRequest(region.endpoint.appendingPathComponent("services/audio/asr/transcription"), apiKey: apiKey)
        submit.httpMethod = "POST"
        submit.setValue("enable", forHTTPHeaderField: "X-DashScope-Async")
        submit.setValue("enable", forHTTPHeaderField: "X-DashScope-OssResourceResolve")
        submit.httpBody = try JSONSerialization.data(withJSONObject: model.payload(file: "oss://\(objectKey)"))
        let data = try await request(submit, mode: mode)
        let submission = try decode(FileTranscriptionTask.self, from: data, mode: mode).output
        guard let taskID = submission.taskId,
              taskID.range(of: #"^[A-Za-z0-9_-]{1,128}$"#, options: .regularExpression) != nil else {
            throw DouyinCloudSpeechError.invalidResponse(mode)
        }
        let query = bearerRequest(region.endpoint.appendingPathComponent("tasks").appendingPathComponent(taskID), apiKey: apiKey)
        for _ in 0..<300 {
            try await wait()
            try Task.checkCancellation()
            let data = try await readFileTranscription(query, mode: mode)
            let task = try decode(FileTranscriptionTask.self, from: data, mode: mode).output
            switch task.taskStatus {
            case "PENDING", "RUNNING":
                continue
            case "SUCCEEDED":
                let address: String?
                switch model {
                case .qwen:
                    address = task.result?.transcriptionUrl
                case .paraformer:
                    guard let results = task.results, results.count == 1, let result = results.first else {
                        throw DouyinCloudSpeechError.invalidResponse(mode)
                    }
                    guard result.subtaskStatus == "SUCCEEDED" else { throw DouyinCloudSpeechError.taskFailed(mode) }
                    address = result.transcriptionUrl
                }
                guard let address, let url = Self.secureResultURL(address) else {
                    throw DouyinCloudSpeechError.invalidResponse(mode)
                }
                let data = try await readFileTranscription(URLRequest(url: url, timeoutInterval: 60), mode: mode)
                let result = try decode(FileTranscripts.self, from: data, mode: mode)
                return result.transcripts.flatMap { channel in
                    channel.sentences.map { TimedSentence(start: $0.beginTime / 1000, end: $0.endTime / 1000, text: $0.text) }
                }
            default:
                throw DouyinCloudSpeechError.taskFailed(mode)
            }
        }
        throw DouyinCloudSpeechError.timedOut(mode)
    }

    private func readFileTranscription(_ request: URLRequest, mode: DouyinSpeechMode) async throws -> Data {
        for _ in 0..<2 {
            do {
                return try await self.request(request, mode: mode)
            } catch where Self.isTemporary(error) {
                try await wait()
            }
        }
        return try await self.request(request, mode: mode)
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

    private func request(_ request: URLRequest, mode: DouyinSpeechMode) async throws -> Data {
        try await checkedResponse(request, mode: mode).0
    }

    private func checkedResponse(_ request: URLRequest, mode: DouyinSpeechMode) async throws -> (Data, HTTPURLResponse) {
        try Task.checkCancellation()
        let (data, response) = try await send(request)
        guard (200..<300).contains(response.statusCode) else {
            if response.statusCode == 403,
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

private enum FileTranscriptionModel: String {
    case qwen = "qwen3-asr-flash-filetrans"
    case paraformer = "paraformer-v2"

    var mode: DouyinSpeechMode { self == .qwen ? .qwen : .paraformer }

    func payload(file: String) -> [String: Any] {
        switch self {
        case .qwen:
            [
                "model": rawValue, "input": ["file_url": file],
                "parameters": ["channel_id": [0], "enable_itn": false, "enable_words": true],
            ]
        case .paraformer:
            [
                "model": rawValue, "input": ["file_urls": [file]],
                "parameters": [
                    "channel_id": [0], "language_hints": ["zh", "en"],
                    "timestamp_alignment_enabled": false, "disfluency_removal_enabled": false,
                ],
            ]
        }
    }
}

private struct FileUploadPolicy: Decodable {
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

private struct FileTranscriptionTask: Decodable {
    struct Output: Decodable {
        struct Result: Decodable {
            let transcriptionUrl: String?
            let subtaskStatus: String?
        }
        let taskId: String?
        let taskStatus: String
        let result: Result?
        let results: [Result]?
    }
    let output: Output
}

private struct FileTranscripts: Decodable {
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

private struct QwenErrorBody: Decodable {
    let code: String
}
