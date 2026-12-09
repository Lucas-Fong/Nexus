import Darwin
import Foundation

public struct WeComCalendarSourceSnapshot: Codable, Sendable {
    public let sources: [WeComCalendarSource]
    public let fetchedAt: Date

    public init(sources: [WeComCalendarSource], fetchedAt: Date) {
        self.sources = sources
        self.fetchedAt = fetchedAt
    }

    public func isFresh(at now: Date) -> Bool {
        (0..<(15 * 60)).contains(now.timeIntervalSince(fetchedAt))
    }
}

public struct WeComCalendarAgendaSnapshot: Codable, Sendable {
    public let events: [WorkspaceCalendarEvent]
    public let fetchedAt: Date

    public func isUsable(at now: Date) -> Bool {
        (0..<(24 * 60 * 60)).contains(now.timeIntervalSince(fetchedAt))
    }
}

public struct FileWeComCalendarCredentialStore: Sendable {
    public enum Connection: Sendable { case calDAV, cli }

    private struct SavedSources: Codable {
        let account: String
        let snapshot: WeComCalendarSourceSnapshot
    }

    private struct SavedAgenda: Codable {
        let account: String
        let sourceID: String
        let snapshot: WeComCalendarAgendaSnapshot
    }

    private let file: NexusPrivateJSONFile
    private let sourcesFile: NexusPrivateJSONFile
    private let agendaFile: NexusPrivateJSONFile

    public init(
        applicationSupportRoot: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!,
        expectedUserID: uid_t = getuid(),
        connection: Connection = .calDAV
    ) {
        let prefix = connection == .calDAV ? "wecom-calendar" : "wecom-cli-calendar"
        file = .init(applicationSupportRoot: applicationSupportRoot, fileName: "\(prefix).json", expectedUserID: expectedUserID)
        sourcesFile = .init(applicationSupportRoot: applicationSupportRoot, fileName: "\(prefix)-sources.json", expectedUserID: expectedUserID)
        agendaFile = .init(applicationSupportRoot: applicationSupportRoot, fileName: "\(prefix)-agenda.json", expectedUserID: expectedUserID)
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
        try? sourcesFile.clear()
        try? clearAgenda()
    }

    public func loadSources(for account: String) throws -> WeComCalendarSourceSnapshot? {
        guard let data = try sourcesFile.load() else { return nil }
        let saved = try JSONDecoder().decode(SavedSources.self, from: data)
        return saved.account == account ? saved.snapshot : nil
    }

    public func saveSources(_ sources: [WeComCalendarSource], for account: String, fetchedAt: Date) throws {
        let snapshot = WeComCalendarSourceSnapshot(sources: sources, fetchedAt: fetchedAt)
        try sourcesFile.save(JSONEncoder().encode(SavedSources(account: account, snapshot: snapshot)))
    }

    public func loadAgenda(for account: String, sourceID: String) throws -> WeComCalendarAgendaSnapshot? {
        guard let data = try agendaFile.load() else { return nil }
        let saved = try JSONDecoder().decode(SavedAgenda.self, from: data)
        guard saved.account == account, saved.sourceID == sourceID else { return nil }
        return saved.snapshot
    }

    public func saveAgenda(_ events: [WorkspaceCalendarEvent], for account: String, sourceID: String, fetchedAt: Date) throws {
        let snapshot = WeComCalendarAgendaSnapshot(events: WorkspaceCalendarEvent.upcoming(in: events, now: fetchedAt), fetchedAt: fetchedAt)
        try agendaFile.save(JSONEncoder().encode(SavedAgenda(account: account, sourceID: sourceID, snapshot: snapshot)))
    }

    public func clearAgenda() throws {
        try agendaFile.clear()
    }

    func clearSnapshots() throws {
        try sourcesFile.clear()
        try agendaFile.clear()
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
