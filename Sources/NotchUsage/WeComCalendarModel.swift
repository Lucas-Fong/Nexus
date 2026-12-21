import Foundation
import Combine
import NotchUsageCore

@MainActor
final class WeComCalendarModel: ObservableObject {
    @Published private(set) var sources: [WeComCalendarSource] = []
    @Published private(set) var events: [WorkspaceCalendarEvent] = []
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var hasAgendaPreview = false
    @Published private(set) var isConnecting = false
    @Published private(set) var isRefreshing = false
    @Published private(set) var needsCredentials = false
    @Published private(set) var settingsMessage: String?
    @Published private(set) var calendarMessage: String?

    private let client = WeComCalendarClient()
    private let credentialStore = FileWeComCalendarCredentialStore()
    @Published private var credential: WeComCalendarCredential?
    private var sourceSnapshot: WeComCalendarSourceSnapshot?
    @Published private var sourceTask: Task<Void, Never>?
    @Published private var currentSourceIDs: Set<String> = []
    private var creationConnection = UUID()
    private var snapshots: [String: WeComCalendarAgendaSnapshot] = [:]
    private var previewEvents: [String: [WorkspaceCalendarEvent]] = [:]
    private var lastRequest: Date?
    private var refreshTask: Task<Void, Never>?
    private var refreshID = UUID()

    var hasSavedConnection: Bool { credential != nil && !needsCredentials }

    init() {
        restoreConnection()
    }

    func loadSources(force: Bool = false) {
        guard sourceTask == nil, !isConnecting else { return }
        restoreConnection()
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
            let found = try await client.calendars(credential: candidate, checkCreationFor: save ? [] : currentSourceIDs)
            try Task.checkCancellation()
            if save {
                try credentialStore.save(candidate)
                creationConnection = UUID()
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
            updateDisplayedAgenda()
            settingsMessage = save ? "连接已保存，找到 \(found.count) 个企微日历。" : nil
            if save {
                refresh(sourceIDs: currentSourceIDs.intersection(found.map(\.id)), force: true)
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

    var isCheckingCreationAccess: Bool {
        !currentSourceIDs.isEmpty && (sourceTask != nil || isConnecting)
    }

    func reloadCreationDestinations() {
        guard !currentSourceIDs.isEmpty, hasSavedConnection else { return }
        let known = Set(sources.filter { $0.allowsEventCreation != nil }.map(\.id))
        loadSources(force: !currentSourceIDs.isSubset(of: known))
    }

    func creationDestinations(including local: LocalCalendarDestinations) -> CalendarEventDestinations {
        CalendarEventDestinations(local: local, connection: hasSavedConnection ? creationConnection : nil,
                                  selectedIDs: currentSourceIDs, sources: sources)
    }

    private func canCreate(in sourceID: String, connection: UUID) -> Bool {
        connection == creationConnection && hasSavedConnection && currentSourceIDs.contains(sourceID)
            && sources.contains { $0.id == sourceID && $0.allowsEventCreation == true }
    }

    func createEvent(connection: UUID, sourceID: String, event: WorkspaceCalendarEvent, timeZone: TimeZone) async throws {
        guard let credential, canCreate(in: sourceID, connection: connection) else {
            throw LocalCalendarCreationError.destinationUnavailable
        }
        do {
            try await client.createEvent(event, credential: credential, sourceID: sourceID, timeZone: timeZone) { [weak self] in
                self?.canCreate(in: sourceID, connection: connection) == true
            }
        } catch {
            if connection == creationConnection {
                if requiresCredentialEntry(after: error) {
                    requireCredentialsAgain()
                } else if let failure = error as? WeComCalendarCreationError {
                    if failure == .unavailable {
                        sourceSnapshot = nil
                        sources = sources.map {
                            $0.id == sourceID ? WeComCalendarSource(id: $0.id, title: $0.title, allowsEventCreation: false) : $0
                        }
                    } else if failure == .unconfirmed {
                        refreshAfterCreation(sourceID, connection: connection)
                    }
                }
            }
            if error is URLError { throw WeComCalendarCreationError.checkFailed }
            throw error
        }
        refreshAfterCreation(sourceID, connection: connection)
    }

    private func refreshAfterCreation(_ sourceID: String, connection: UUID) {
        guard connection == creationConnection, currentSourceIDs.contains(sourceID) else { return }
        cancelRefresh()
        refresh(sourceIDs: currentSourceIDs, force: true)
    }

    func refresh(sourceIDs: Set<String>, force: Bool = false) {
        if sourceIDs != currentSourceIDs {
            cancelRefresh()
            currentSourceIDs = sourceIDs
            snapshots = snapshots.filter { sourceIDs.contains($0.key) }
            previewEvents = previewEvents.filter { sourceIDs.contains($0.key) }
            if !sourceIDs.isEmpty { restoreAgenda() }
            updateDisplayedAgenda()
            calendarMessage = nil
            lastRequest = nil
        }
        guard !sourceIDs.isEmpty, refreshTask == nil else { return }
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
            // Let a run of checkbox changes settle before starting network requests.
            if !force {
                do { try await Task.sleep(for: .milliseconds(250)) }
                catch { return }
            }
            self.restoreConnection()
            guard let credential = self.credential else {
                self.needsCredentials = true
                self.calendarMessage = "请填写企微日历同步账号和同步密码。"
                return
            }
            await self.fetchAgendas(sourceIDs, credential: credential, refreshID: id)
        }
    }

    private func fetchAgendas(_ sourceIDs: Set<String>, credential: WeComCalendarCredential, refreshID id: UUID) async {
        let now = Date.now
        snapshots = snapshots.filter { $0.value.isUsable(at: now) }
        updateDisplayedAgenda()
        let previewIDs = sourceIDs.filter { sourceID in
            snapshots[sourceID]?.hasVisibleEvents(at: now) != true
        }
        let failed = await withTaskGroup(of: (String, Result<[WorkspaceCalendarEvent], Error>).self) { group in
            var remaining = sourceIDs.sorted().makeIterator()
            var failures: [Error] = []
            func enqueueNext() {
                guard let sourceID = remaining.next() else { return }
                group.addTask {
                    await self.fetchAgenda(sourceID, credential: credential, preview: previewIDs.contains(sourceID),
                                           refreshID: id, now: now)
                }
            }
            for _ in 0..<min(3, sourceIDs.count) { enqueueNext() }
            for await (sourceID, result) in group {
                guard self.refreshID == id else { group.cancelAll(); break }
                switch result {
                case .success(let events):
                    self.snapshots[sourceID] = .init(events: events, fetchedAt: .now, previous: self.snapshots[sourceID])
                    self.previewEvents.removeValue(forKey: sourceID)
                    self.needsCredentials = false
                    self.updateDisplayedAgenda()
                case .failure(let error):
                    failures.append(error)
                }
                enqueueNext()
            }
            return failures
        }
        guard refreshID == id else { return }
        let successfulCount = sourceIDs.count - failed.count
        if successfulCount > 0 {
            try? credentialStore.saveAgendas(snapshots, for: credential.account)
        }
        if let firstError = failed.first {
            if failed.allSatisfy(requiresCredentialEntry), successfulCount == 0 {
                requireCredentialsAgain()
            }
            if sourceIDs.count == 1 {
                calendarMessage = message(for: firstError)
            } else if successfulCount > 0 {
                calendarMessage = "\(failed.count) 个日历同步失败，已显示可用日程。"
            } else {
                calendarMessage = "所选日历同步失败。\(message(for: firstError))"
            }
        } else {
            calendarMessage = nil
        }
    }

    private func fetchAgenda(_ sourceID: String, credential: WeComCalendarCredential, preview: Bool,
                             refreshID id: UUID, now: Date) async -> (String, Result<[WorkspaceCalendarEvent], Error>) {
        let onAgendaPreview: (@Sendable ([WorkspaceCalendarEvent]) async -> Void)?
        if preview {
            onAgendaPreview = { [weak self] events in
                await self?.showPreview(events, sourceID: sourceID, refreshID: id)
            }
        } else {
            onAgendaPreview = nil
        }
        do {
            try Task.checkCancellation()
            let hasCachedInbox = snapshots[sourceID]?.events.contains(where: { $0.isFromCalDAVInbox && $0.end > now }) == true
            let events = try await client.events(
                credential: credential, sourceID: sourceID, now: now,
                includeUnassignedInbox: sourceID == currentSourceIDs.min(), hasCachedInbox: hasCachedInbox,
                previousEvents: snapshots[sourceID]?.events ?? [], previousSeries: snapshots[sourceID]?.seriesURLs ?? [],
                onAgendaPreview: onAgendaPreview
            )
            return (sourceID, .success(events))
        } catch {
            return (sourceID, .failure(error))
        }
    }

    func reply(to event: WorkspaceCalendarEvent, with choice: WorkspaceCalendarEvent.ParticipationStatus) async throws {
        guard let sourceID = event.calDAVSourceID, currentSourceIDs.contains(sourceID),
              hasSavedConnection, let credential else {
            throw WeComCalendarReplyError.unavailable
        }
        defer {
            if currentSourceIDs.contains(sourceID), self.credential?.account == credential.account {
                cancelRefresh()
                refresh(sourceIDs: currentSourceIDs, force: true)
            }
        }
        try await client.reply(to: event, with: choice, credential: credential, sourceID: sourceID)
        if currentSourceIDs.contains(sourceID), self.credential?.account == credential.account {
            if let snapshot = snapshots[sourceID] {
                var events = snapshot.events
                updateReply(in: &events, for: event, choice: choice)
                snapshots[sourceID] = .init(events: events, fetchedAt: snapshot.fetchedAt, previous: snapshot)
                try? credentialStore.saveAgendas(snapshots, for: credential.account)
            }
            if var events = previewEvents[sourceID] {
                updateReply(in: &events, for: event, choice: choice)
                previewEvents[sourceID] = events
            }
            updateDisplayedAgenda()
        }
    }

    private func updateReply(in events: inout [WorkspaceCalendarEvent], for event: WorkspaceCalendarEvent,
                             choice: WorkspaceCalendarEvent.ParticipationStatus) {
        if let index = events.firstIndex(where: { $0.calDAVInvitation == event.calDAVInvitation && $0.start == event.start }) {
            events[index].participationStatus = choice
        }
    }

    func disconnect() -> Bool {
        do {
            try credentialStore.clear()
            creationConnection = UUID()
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

    private func restoreAgenda() {
        restoreConnection()
        guard hasSavedConnection, let credential,
              let saved = try? credentialStore.loadAgendas(for: credential.account) else { return }
        let now = Date.now
        for (sourceID, snapshot) in saved where currentSourceIDs.contains(sourceID) && snapshot.isUsable(at: now) {
            if snapshots[sourceID] == nil { snapshots[sourceID] = snapshot }
        }
    }

    private func clearDisplayedAgenda() {
        snapshots.removeAll()
        previewEvents.removeAll()
        updateDisplayedAgenda()
    }

    private func updateDisplayedAgenda() {
        let bySource = snapshots.mapValues(\.events).merging(previewEvents) { _, preview in preview }
        events = WeComCalendarAgendaSnapshot.mergedEvents(from: bySource, selected: currentSourceIDs, sources: sources)
        hasAgendaPreview = !previewEvents.isEmpty
        lastSyncedAt = snapshots.values.map(\.fetchedAt).max()
    }

    private func showPreview(_ events: [WorkspaceCalendarEvent], sourceID: String, refreshID: UUID) {
        guard self.refreshID == refreshID, currentSourceIDs.contains(sourceID),
              !WorkspaceCalendarAgenda(events: events).isEmpty else { return }
        previewEvents[sourceID] = events
        updateDisplayedAgenda()
    }

    private func requireCredentialsAgain() {
        creationConnection = UUID()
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
