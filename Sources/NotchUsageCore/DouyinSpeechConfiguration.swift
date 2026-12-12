import Foundation

public enum DouyinSpeechMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case mandarin, english, qwenAudioFlash, qwen, doubao, tencent

    public var id: Self { self }

    public var title: String {
        switch self {
        case .mandarin: "本机 · 普通话"
        case .english: "本机 · 英文"
        case .qwenAudioFlash: "千问 · Audio 3.0 Flash"
        case .qwen: "千问 · 录音文件版"
        case .doubao: "豆包语音 · 极速版"
        case .tencent: "腾讯云 · 极速版"
        }
    }

    public var usesQwen: Bool { self == .qwenAudioFlash || self == .qwen }
    public var isCloud: Bool { usesQwen || self == .doubao || self == .tencent }

    public var noteLabel: String {
        switch self {
        case .mandarin: "本机自动语音转录"
        case .english: "本机英文语音转录"
        case .qwenAudioFlash: "千问 Audio 3.0 Flash 语音转录"
        case .qwen: "千问云端语音转录"
        case .doubao: "豆包语音转录"
        case .tencent: "腾讯云语音转录"
        }
    }
}

public enum DouyinQwenRegion: String, CaseIterable, Identifiable, Codable, Sendable {
    case beijing, singapore, qwenPlatform

    public var id: Self { self }

    public var title: String {
        switch self {
        case .beijing: "阿里云百炼 · 华北2（北京）"
        case .singapore: "阿里云百炼 · 新加坡"
        case .qwenPlatform: "千问 AI 平台"
        }
    }

    var endpoint: URL {
        let host: String
        switch self {
        case .beijing: host = "dashscope.aliyuncs.com"
        case .singapore: host = "dashscope-intl.aliyuncs.com"
        case .qwenPlatform: host = "maas.qianwenaiapi.com"
        }
        return URL(string: "https://\(host)/api/v1/")!
    }
}

public enum DouyinSpeechRoute: Sendable {
    case onDevice(english: Bool)
    case qwenAudioFlash(apiKey: String, region: DouyinQwenRegion)
    case qwen(apiKey: String, region: DouyinQwenRegion)
    case doubao(apiKey: String, legacyAppID: String?)
    case tencent(appID: String, secretID: String, secretKey: String)

    public var mode: DouyinSpeechMode {
        switch self {
        case .onDevice(let english): english ? .english : .mandarin
        case .qwenAudioFlash: .qwenAudioFlash
        case .qwen: .qwen
        case .doubao: .doubao
        case .tencent: .tencent
        }
    }
}

public struct DouyinSpeechConfiguration: Codable, Sendable {
    public var qwenKey = ""
    public var qwenRegion: DouyinQwenRegion = .beijing
    public var doubaoAPIKey: String?
    public var doubaoLegacyAppID: String?
    public var tencentAppID = ""
    public var tencentSecretID = ""
    public var tencentSecretKey = ""

    public init() {}

    public func route(for mode: DouyinSpeechMode) throws -> DouyinSpeechRoute {
        switch mode {
        case .mandarin, .english:
            return .onDevice(english: mode == .english)
        case .qwenAudioFlash, .qwen:
            let key = qwenKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isCredential(key) else { throw DouyinCloudSpeechError.notConfigured(mode) }
            return mode == .qwenAudioFlash
                ? .qwenAudioFlash(apiKey: key, region: qwenRegion)
                : .qwen(apiKey: key, region: qwenRegion)
        case .doubao:
            let key = doubaoAPIKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            let appID = doubaoLegacyAppID?.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isCredential(key),
                  appID.map({ $0.range(of: #"^[0-9]{1,20}$"#, options: .regularExpression) != nil }) ?? true
            else { throw DouyinCloudSpeechError.notConfigured(mode) }
            return .doubao(apiKey: key, legacyAppID: appID)
        case .tencent:
            let app = tencentAppID.trimmingCharacters(in: .whitespacesAndNewlines)
            let id = tencentSecretID.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = tencentSecretKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard app.range(of: #"^[0-9]{1,20}$"#, options: .regularExpression) != nil,
                  id.range(of: #"^[a-zA-Z0-9]{1,128}$"#, options: .regularExpression) != nil,
                  Self.isCredential(key) else { throw DouyinCloudSpeechError.notConfigured(mode) }
            return .tencent(appID: app, secretID: id, secretKey: key)
        }
    }

    private static func isCredential(_ value: String) -> Bool {
        (1...512).contains(value.utf8.count) && value.utf8.allSatisfy { (33...126).contains($0) }
    }
}

public struct DouyinSpeechConfigurationStore: Sendable {
    private let file: NexusPrivateJSONFile

    public init(applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!) {
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: "douyin-speech.json", expectedUserID: getuid())
    }

    public func load() throws -> DouyinSpeechConfiguration {
        guard let bytes = try file.load() else { return .init() }
        return try JSONDecoder().decode(DouyinSpeechConfiguration.self, from: bytes)
    }

    public func save(_ configuration: DouyinSpeechConfiguration) throws {
        try file.save(JSONEncoder().encode(configuration))
    }
}
