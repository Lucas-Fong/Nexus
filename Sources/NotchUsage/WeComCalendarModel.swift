import Foundation
import Combine
import NotchUsageCore

@MainActor
final class WeComCalendarModel: ObservableObject {
    @Published private(set) var sources: [WeComCalendarSource] = []
    @Published private(set) var events: [WorkspaceCalendarEvent] = []
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var hasLoadedFirstDay = false
    @Published private(set) var isConnecting = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var needsCredentials = false
    @Published private(set) var settingsMessage: String?
    @Published private(set) var calendarMessage: String?

    private let client = WeComCalendarClient()
    private let credentialStore = FileWeComCalendarCredentialStore()
    @Published private var credential: WeComCalendarCredential?
    private var sourceSnapshot: WeComCalendarSourceSnapshot?
    private var sourceTask: Task<Void, Never>?
    private var currentSourceID: String?
    private var lastRequest: Date?
    private var refreshTask: Task<Void, Never>?
    private var refreshID = UUID()

    var hasSavedConnection: Bool { credential != nil && !needsCredentials }

    init() {
        restoreConnection()
    }

    func loadSources(selectedSourceID: String?, force: Bool = false) {
        guard sourceTask == nil, !isConnecting else { return }
        restoreConnection()
        guard selectedSourceID == nil || force else { return }
        guard hasSavedConnection, let credential else { return }
        if !force, sourceSnapshot?.isFresh(at: .now) == true { return }

        sourceTask = Task { [weak self] in
            guard let self else { return }
            defer { self.sourceTask = nil }
            await self.connect(using: credential, save: false)
        }
    }

    func connect(account: String, password: String) async -> Bool {
        await connect(using: .init(account: account, password: password), save: true)
    }

    @discardableResult
    private func connect(using candidate: WeComCalendarCredential, save: Bool) async -> Bool {
        guard !isConnecting, !Task.isCancelled else { return false }
        isConnecting = true
        settingsMessage = nil
        defer { isConnecting = false }
        do {
            let found = try await client.calendars(credential: candidate)
            try Task.checkCancellation()
            if save {
                try credentialStore.save(candidate)
                cancelRefresh()
                try? credentialStore.clearAgenda()
                clearDisplayedAgenda()
                calendarMessage = nil
            }
            let fetchedAt = Date.now
            try? credentialStore.saveSources(found, for: candidate.account, fetchedAt: fetchedAt)
            sourceSnapshot = .init(sources: found, fetchedAt: fetchedAt)
            needsCredentials = false
            credential = candidate
            sources = found
            settingsMessage = save ? "连接已保存，找到 \(found.count) 个企微日历。" : nil
            if save {
                let selected = found.first(where: { $0.id == currentSourceID })
                refresh(sourceID: selected?.id, force: true)
            }
            return true
        } catch {
            guard !Task.isCancelled else { return false }
            if !save, requiresCredentialEntry(after: error) {
                requireCredentialsAgain()
            }
            settingsMessage = message(for: error)
            return false
        }
    }

    private func restoreConnection() {
        guard credential == nil else { return }
        do {
            credential = try credentialStore.load()
            needsCredentials = credential == nil
            if let credential, let saved = try? credentialStore.loadSources(for: credential.account) {
                sourceSnapshot = saved
                sources = saved.sources
            }
        } catch {
            needsCredentials = true
            settingsMessage = message(for: error)
        }
    }

    func refresh(sourceID: String?, force: Bool = false) {
        if sourceID != currentSourceID {
            cancelRefresh()
            currentSourceID = sourceID
            clearDisplayedAgenda()
            calendarMessage = nil
            lastRequest = nil
            if let sourceID { restoreAgenda(sourceID: sourceID) }
        }
        guard let sourceID, refreshTask == nil else { return }
        if !force, let lastRequest, Date().timeIntervalSince(lastRequest) < 60 { return }

        let id = UUID()
        refreshID = id
        lastRequest = .now
        isRefreshing = true
        refreshTask = Task { [weak self] in
            guard let self else { return }
            defer {
                if self.refreshID == id {
                    self.refreshTask = nil
                    self.isRefreshing = false
                }
            }
            do {
                self.restoreConnection()
                guard let credential = self.credential else {
                    self.needsCredentials = true
                    self.calendarMessage = "请填写企微日历同步账号和同步密码。"
                    return
                }
                let onFirstDay: (@Sendable ([WorkspaceCalendarEvent]) async -> Void)?
                if WorkspaceCalendarEvent.upcoming(in: self.events).isEmpty {
                    self.hasLoadedFirstDay = false
                    onFirstDay = { [weak self] events in
                        await self?.showFirstDay(events, refreshID: id)
                    }
                } else {
                    onFirstDay = nil
                }
                let fetched = try await self.client.events(credential: credential, sourceID: sourceID, onFirstDay: onFirstDay)
                guard self.refreshID == id else { return }
                let fetchedAt = Date.now
                self.needsCredentials = false
                self.events = fetched
                self.hasLoadedFirstDay = false
                self.lastSyncedAt = fetchedAt
                self.calendarMessage = nil
                try? self.credentialStore.saveAgenda(fetched, for: credential.account, sourceID: sourceID, fetchedAt: fetchedAt)
            } catch {
                guard self.refreshID == id else { return }
                if self.requiresCredentialEntry(after: error) {
                    self.requireCredentialsAgain()
                }
                self.calendarMessage = self.message(for: error)
            }
        }
    }

    func reply(to event: WorkspaceCalendarEvent, with choice: WorkspaceCalendarEvent.ParticipationStatus,
               sourceID: String) async throws {
        guard currentSourceID == sourceID, hasSavedConnection, let credential else {
            throw WeComCalendarReplyError.unavailable
        }
        defer {
            if currentSourceID == sourceID, self.credential?.account == credential.account {
                cancelRefresh()
                refresh(sourceID: sourceID, force: true)
            }
        }
        try await client.reply(to: event, with: choice, credential: credential, sourceID: sourceID)
        if currentSourceID == sourceID, self.credential?.account == credential.account,
           let index = events.firstIndex(where: { $0.calDAVInvitation == event.calDAVInvitation && $0.start == event.start }) {
            events[index].participationStatus = choice
            try? credentialStore.saveAgenda(events, for: credential.account, sourceID: sourceID, fetchedAt: lastSyncedAt ?? .now)
        }
    }

    func disconnect() -> Bool {
        do {
            try credentialStore.clear()
            sourceTask?.cancel()
            cancelRefresh()
            credential = nil
            sourceSnapshot = nil
            sources = []
            clearDisplayedAgenda()
            needsCredentials = true
            calendarMessage = nil
            settingsMessage = nil
            return true
        } catch {
            settingsMessage = message(for: error)
            return false
        }
    }

    private func requiresCredentialEntry(after error: Error) -> Bool {
        if case .credentialsRejected? = error as? WeComCalendarError { return true }
        return error is WeComCalendarCredentialStoreError
    }

    private func restoreAgenda(sourceID: String) {
        restoreConnection()
        guard hasSavedConnection, let credential,
              let snapshot = try? credentialStore.loadAgenda(for: credential.account, sourceID: sourceID) else { return }
        let now = Date.now
        guard snapshot.isUsable(at: now) else { return }
        events = WorkspaceCalendarEvent.upcoming(in: snapshot.events, now: now)
        lastSyncedAt = snapshot.fetchedAt
    }

    private func clearDisplayedAgenda() {
        events = []
        hasLoadedFirstDay = false
        lastSyncedAt = nil
    }

    private func showFirstDay(_ today: [WorkspaceCalendarEvent], refreshID: UUID) {
        guard self.refreshID == refreshID else { return }
        events = today
        hasLoadedFirstDay = true
    }

    private func requireCredentialsAgain() {
        needsCredentials = true
        cancelRefresh()
        clearDisplayedAgenda()
        try? credentialStore.clearAgenda()
    }

    func cancelRefresh() {
        refreshID = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshing = false
    }

    private func message(for error: Error) -> String {
        if (error as? URLError)?.code == .timedOut { return "企业微信同步超时，稍后自动重试" }
        return (error as? LocalizedError)?.errorDescription ?? "企业微信日历暂时无法读取，请重试。"
    }
}
