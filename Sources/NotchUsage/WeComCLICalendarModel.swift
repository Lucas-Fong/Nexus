import Combine
import Foundation
import NotchUsageCore

@MainActor
final class WeComCLICalendarModel: ObservableObject {
    @Published private(set) var events: [WorkspaceCalendarEvent] = []
    @Published private(set) var sources: [WeComCalendarSource] = []
    @Published private(set) var lastSyncedAt: Date?
    @Published private(set) var isRefreshing = false
    @Published private(set) var message: String?
    @Published private(set) var isConnected: Bool
    @Published private(set) var isAuthorizing = false
    @Published private(set) var isDisconnecting = false
    @Published private(set) var authorizationQRCode: Data?

    private let client: WeComCLICalendarClient
    private let store = FileWeComCalendarCredentialStore(connection: .cli)
    private var profile: String?
    private var selectedID: String?
    private var lastRequest: Date?
    private var refreshTask: Task<Void, Never>?
    private var pendingRefreshes: [UUID: Task<Void, Never>] = [:]
    private var authorizationTask: Task<Void, Never>?
    private var requestID = UUID()

    init(client: WeComCLICalendarClient = .init()) {
        self.client = client
        isConnected = client.hasSavedAuthorization
    }

    func startAuthorization() {
        guard !isConnected, !isAuthorizing, !isDisconnecting else { return }
        message = nil
        isAuthorizing = true
        authorizationTask = Task { [weak self] in
            guard let self else { return }
            defer {
                self.authorizationQRCode = nil
                self.isAuthorizing = false
                self.authorizationTask = nil
            }
            do {
                try await self.client.authorize { [weak self] image in
                    await MainActor.run { self?.authorizationQRCode = image }
                }
                self.isConnected = true
                self.isAuthorizing = false
                self.refresh(sourceID: nil, force: true, discover: true)
            } catch is CancellationError {
                return
            } catch {
                self.isConnected = self.client.hasSavedAuthorization
                self.message = (error as? WeComCLICalendarError)?.errorDescription
                    ?? WeComCLICalendarError.authorizationFailed.errorDescription
            }
        }
    }

    func cancelAuthorization() {
        authorizationTask?.cancel()
        authorizationQRCode = nil
    }

    func disconnect() async -> Bool {
        guard isConnected, !isAuthorizing, !isDisconnecting else { return false }
        isDisconnecting = true
        defer { isDisconnecting = false }
        cancelRefresh()
        // Wait for cancelled subprocesses to exit before removing credentials they can write to.
        let outstanding = Array(pendingRefreshes.values)
        for task in outstanding { await task.value }
        do {
            try client.disconnect()
            isConnected = false
            events = []
            sources = []
            profile = nil
            selectedID = nil
            lastRequest = nil
            lastSyncedAt = nil
            message = nil
            return true
        } catch {
            message = WeComCLICalendarError.disconnectFailed.errorDescription
            return false
        }
    }

    func refresh(sourceID: String?, force: Bool = false, discover: Bool = false) {
        guard !isAuthorizing, !isDisconnecting else { return }
        let currentProfile = client.profileIdentity
        let hasAuthorization = currentProfile != nil || client.hasSavedAuthorization
        if isConnected != hasAuthorization { isConnected = hasAuthorization }
        if profile != currentProfile || selectedID != sourceID {
            cancelRefresh()
            events = []
            lastSyncedAt = nil
            lastRequest = nil
            message = nil
            if profile != currentProfile { sources = [] }
            profile = currentProfile
            selectedID = sourceID
            if let currentProfile {
                if let snapshot = try? store.loadSources(for: currentProfile) { sources = snapshot.sources }
                if let sourceID, let cache = try? store.loadAgenda(for: currentProfile, sourceID: sourceID),
                   cache.isUsable(at: .now) {
                    events = WorkspaceCalendarEvent.upcoming(in: cache.events)
                    lastSyncedAt = cache.fetchedAt
                }
            }
        }
        guard sourceID != nil || discover, refreshTask == nil else { return }
        guard let currentProfile else {
            if hasAuthorization { message = "无法读取这次企微授权，请取消授权后重新扫码。" }
            return
        }
        let now = Date.now
        guard WeComCLICalendarRefreshPolicy.shouldRefresh(lastRequest: lastRequest, now: now, force: force) else { return }
        let request = UUID()
        requestID = request
        lastRequest = now
        isRefreshing = true
        let task = Task { [weak self] in
            guard let self else { return }
            defer {
                self.pendingRefreshes.removeValue(forKey: request)
                if self.requestID == request {
                    self.refreshTask = nil
                    self.isRefreshing = false
                }
            }
            do {
                let response = try await self.client.fetch()
                guard self.requestID == request else { return }
                let fetchedAt = Date.now
                // The CLI may rotate its credentials internally during this request.
                let savedProfile = self.client.profileIdentity ?? currentProfile
                let sources = self.sources + response.sources
                self.sources = Dictionary(sources.map { ($0.id, $0) }, uniquingKeysWith: { _, recent in recent })
                    .values.sorted { ($0.title, $0.id) < ($1.title, $1.id) }
                self.profile = savedProfile
                try? self.store.saveSources(self.sources, for: savedProfile, fetchedAt: fetchedAt)
                if let sourceID {
                    let upcoming = try response.events(sourceID: sourceID, knownSources: self.sources)
                    self.events = WorkspaceCalendarEvent.upcoming(in: upcoming, now: fetchedAt)
                    self.lastSyncedAt = fetchedAt
                    try? self.store.saveAgenda(upcoming, for: savedProfile, sourceID: sourceID, fetchedAt: fetchedAt)
                }
                self.message = nil
            } catch {
                guard self.requestID == request else { return }
                self.message = (error as? LocalizedError)?.errorDescription ?? WeComCLICalendarError.failed.errorDescription
            }
        }
        refreshTask = task
        pendingRefreshes[request] = task
    }

    func cancelRefresh() {
        requestID = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshing = false
    }
}
