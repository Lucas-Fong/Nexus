import Foundation

public enum DouyinSpeechMode: String, Codable, CaseIterable, Identifiable, Sendable {
    case qwen, paraformer, qwenAudioFlash, mandarin, english

    public static let defaultSelection: Self = .qwen

    public var id: Self { self }

    public var title: String {
        switch self {
        case .mandarin: "本机 · 普通话"
        case .english: "本机 · 英文"
        case .qwenAudioFlash: "千问 · Audio 3.0 Flash"
        case .qwen: "千问 · 录音文件版"
        case .paraformer: "Paraformer v2 · 低价"
        }
    }

    public var isCloud: Bool { self != .mandarin && self != .english }
    public var usesReadingParagraphs: Bool { self == .qwen || self == .paraformer }

    // Published usage rates before free quotas or discounts.
    public func pricePerMinute(in region: DouyinQwenRegion) -> String? {
        switch self {
        case .qwen, .qwenAudioFlash: region == .singapore ? "¥0.0156/分钟" : "¥0.0132/分钟"
        case .paraformer: region.supportsParaformer ? "¥0.0048/分钟" : nil
        case .mandarin, .english: nil
        }
    }

    public var noteLabel: String {
        switch self {
        case .mandarin: "本机自动语音转录"
        case .english: "本机英文语音转录"
        case .qwenAudioFlash: "千问 Audio 3.0 Flash 语音转录"
        case .qwen: "千问云端语音转录"
        case .paraformer: "Paraformer v2 云端语音转录"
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

    public var supportsParaformer: Bool { self != .singapore }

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
    case paraformer(apiKey: String, region: DouyinQwenRegion)

    public var mode: DouyinSpeechMode {
        switch self {
        case .onDevice(let english): english ? .english : .mandarin
        case .qwenAudioFlash: .qwenAudioFlash
        case .qwen: .qwen
        case .paraformer: .paraformer
        }
    }
}

public struct DouyinSpeechConfiguration: Codable, Sendable {
    public var qwenKey = ""
    public var qwenRegion: DouyinQwenRegion = .beijing

    // Keep the on-disk schema readable by Nexus 1.6.0 after a rollback.
    private var doubaoAPIKey: String?
    private var doubaoLegacyAppID: String?
    private var tencentAppID = ""
    private var tencentSecretID = ""
    private var tencentSecretKey = ""

    public init() {}

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        qwenKey = try container.decode(String.self, forKey: .qwenKey)
        qwenRegion = try container.decode(DouyinQwenRegion.self, forKey: .qwenRegion)
        doubaoAPIKey = try container.decodeIfPresent(String.self, forKey: .doubaoAPIKey)
        doubaoLegacyAppID = try container.decodeIfPresent(String.self, forKey: .doubaoLegacyAppID)
        tencentAppID = try container.decodeIfPresent(String.self, forKey: .tencentAppID) ?? ""
        tencentSecretID = try container.decodeIfPresent(String.self, forKey: .tencentSecretID) ?? ""
        tencentSecretKey = try container.decodeIfPresent(String.self, forKey: .tencentSecretKey) ?? ""
    }

    public func route(for mode: DouyinSpeechMode) throws -> DouyinSpeechRoute {
        switch mode {
        case .mandarin, .english:
            return .onDevice(english: mode == .english)
        case .qwenAudioFlash, .qwen, .paraformer:
            if mode == .paraformer && !qwenRegion.supportsParaformer {
                throw DouyinCloudSpeechError.paraformerRegionUnavailable
            }
            let key = qwenKey.trimmingCharacters(in: .whitespacesAndNewlines)
            guard Self.isCredential(key) else { throw DouyinCloudSpeechError.notConfigured(mode) }
            switch mode {
            case .qwenAudioFlash: return .qwenAudioFlash(apiKey: key, region: qwenRegion)
            case .paraformer: return .paraformer(apiKey: key, region: qwenRegion)
            default: return .qwen(apiKey: key, region: qwenRegion)
            }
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
