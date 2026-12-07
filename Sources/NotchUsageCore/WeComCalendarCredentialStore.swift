import Darwin
import Foundation

public struct FileWeComCalendarCredentialStore: Sendable {
    private let file: NexusPrivateJSONFile

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!,
        expectedUserID: uid_t = getuid()
    ) {
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: "wecom-calendar.json", expectedUserID: expectedUserID)
    }

    public func load() throws -> WeComCalendarCredential? {
        do {
            guard let data = try file.load() else { return nil }
            return try JSONDecoder().decode(WeComCalendarCredential.self, from: data)
        } catch {
            throw WeComCalendarCredentialStoreError.readFailed
        }
    }

    public func save(_ credential: WeComCalendarCredential) throws {
        do {
            try file.save(JSONEncoder().encode(credential))
        } catch {
            throw WeComCalendarCredentialStoreError.saveFailed
        }
    }

    public func clear() throws {
        do {
            try file.clear()
        } catch {
            throw WeComCalendarCredentialStoreError.clearFailed
        }
    }
}

public enum WeComCalendarCredentialStoreError: LocalizedError, Sendable {
    case readFailed, saveFailed, clearFailed

    public var errorDescription: String? {
        switch self {
        case .readFailed: "无法读取 Nexus 保存的企微凭证，请重新填写。"
        case .saveFailed: "无法保存企微连接，请检查 Nexus 本机配置目录的权限后重试。"
        case .clearFailed: "无法移除 Nexus 保存的企微凭证。"
        }
    }
}
