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

    private let client = WeComCLICalendarClient()
    private let store = FileWeComCalendarCredentialStore(connection: .cli)
    private var profile: String?
    private var selectedID: String?
    private var lastRequest: Date?
    private var refreshTask: Task<Void, Never>?
    private var requestID = UUID()

    var profileDirectory: URL { client.profileDirectory }

    func refresh(sourceID: String?, force: Bool = false, discover: Bool = false) {
        let currentProfile = client.profileIdentity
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
        let now = Date.now
        guard WeComCLICalendarRefreshPolicy.shouldRefresh(lastRequest: lastRequest, now: now, force: force) else { return }
        guard let currentProfile else {
            message = WeComCLICalendarError.missingAuthorization.errorDescription
            return
        }
        let request = UUID()
        requestID = request
        lastRequest = now
        isRefreshing = true
        refreshTask = Task { [weak self] in
            guard let self else { return }
            defer {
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
                    let upcoming = try response.events(sourceID: sourceID)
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
    }

    func cancelRefresh() {
        requestID = UUID()
        refreshTask?.cancel()
        refreshTask = nil
        isRefreshing = false
    }
}
