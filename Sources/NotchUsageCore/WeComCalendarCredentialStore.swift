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

    // A weekly meeting disappears after it ends, hours before the next
    // occurrence enters the seven-day window. Keep only its DAV link across
    // that gap, never the ended event. Optional for pre-existing snapshots.
    private let seriesEndingToday: Set<URL>?
    package var seriesURLs: Set<URL> { seriesEndingToday ?? [] }

    package init(events: [WorkspaceCalendarEvent], fetchedAt: Date,
                 previous: Self? = nil, calendar: Calendar = .current) {
        self.events = events
        self.fetchedAt = fetchedAt
        var links: Set<URL> = []
        if let previous {
            if calendar.isDate(previous.fetchedAt, inSameDayAs: fetchedAt) { links = previous.seriesURLs }
            for event in previous.events where event.end <= fetchedAt && calendar.isDate(event.end, inSameDayAs: fetchedAt) {
                if let item = event.calDAVOccurrence, item.recurring == true, !item.fromInbox, let url = item.resourceURL {
                    links.insert(url)
                }
            }
        }
        seriesEndingToday = links.isEmpty ? nil : links
    }

    public func isUsable(at now: Date) -> Bool {
        (0..<(24 * 60 * 60)).contains(now.timeIntervalSince(fetchedAt))
    }

    package func hasVisibleEvents(at now: Date) -> Bool {
        isUsable(at: now) && !WorkspaceCalendarAgenda(events: events, now: now).isEmpty
    }

    package static func mergedEvents(
        from eventsBySource: [String: [WorkspaceCalendarEvent]], selected: Set<String>,
        sources: [WeComCalendarSource], now: Date = .now
    ) -> [WorkspaceCalendarEvent] {
        let titles = Dictionary(sources.map { ($0.id, $0.title) }, uniquingKeysWith: { first, _ in first })
        let allEvents = selected.sorted().flatMap { sourceID in
            (eventsBySource[sourceID] ?? []).map { event in
                var event = event
                event.calDAVSourceID = sourceID
                event.calendarName = titles[sourceID] ?? event.calendarName
                return event
            }
        }
        var merged: [WorkspaceCalendarEvent] = []
        struct OccurrenceKey: Hashable {
            let uid: String
            let originalStart: Date
        }
        var invitationIndex: [OccurrenceKey: Int] = [:]
        for event in allEvents {
            // Backward-compatible with snapshots that only recorded replyable invitations.
            guard let uid = event.calDAVOccurrence?.uid ?? event.calDAVInvitation?.uid else {
                merged.append(event)
                continue
            }
            let key = OccurrenceKey(uid: uid, originalStart: event.calDAVOccurrence?.originalStart ?? event.start)
            guard let index = invitationIndex[key] else {
                invitationIndex[key] = merged.count
                merged.append(event)
                continue
            }
            let existing = merged[index]
            // A reissued invitation can require a fresh response. Compare
            // revisions before applying the decline rule to matching copies.
            let revision = event.calDAVOccurrence?.sequence ?? 0
            let previous = existing.calDAVOccurrence?.sequence ?? 0
            if revision != previous {
                if revision > previous { merged[index] = event }
                continue
            }
            if existing.participationStatus == .declined { continue }
            if event.participationStatus == .declined {
                merged[index] = event
                continue
            }
            if existing.isFromCalDAVInbox != event.isFromCalDAVInbox {
                if existing.isFromCalDAVInbox { merged[index] = event }
                continue
            }
            if (existing.participationStatus == nil && event.participationStatus != nil)
                || (existing.participationStatus == .needsAction
                    && (event.participationStatus == .accepted || event.participationStatus == .tentative)) {
                merged[index] = event
            }
        }
        return WorkspaceCalendarEvent.upcoming(in: merged, now: now)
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

    private struct SavedAgendas: Codable {
        let account: String
        let snapshots: [String: WeComCalendarAgendaSnapshot]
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

    package func loadAgendas(for account: String) throws -> [String: WeComCalendarAgendaSnapshot] {
        guard let data = try agendaFile.load() else { return [:] }
        let decoder = JSONDecoder()
        if let saved = try? decoder.decode(SavedAgendas.self, from: data) {
            return saved.account == account ? saved.snapshots : [:]
        }
        let legacy = try decoder.decode(SavedAgenda.self, from: data)
        return legacy.account == account ? [legacy.sourceID: legacy.snapshot] : [:]
    }

    package func saveAgendas(_ snapshots: [String: WeComCalendarAgendaSnapshot], for account: String) throws {
        try agendaFile.save(JSONEncoder().encode(SavedAgendas(account: account, snapshots: snapshots)))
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
