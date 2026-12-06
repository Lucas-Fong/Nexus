import Foundation

public protocol TickTickDefaultProjectStoring: Sendable {
    func loadDefaultProjectID() throws -> String?
    func saveDefaultProjectID(_ projectID: String?) throws
}

public final class UserDefaultsTickTickDefaultProjectStore: TickTickDefaultProjectStoring, @unchecked Sendable {
    private let defaults: UserDefaults
    private let key = "com.lucasfong.codex-notch.ticktick.default-project-id"

    public init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    public func loadDefaultProjectID() throws -> String? {
        defaults.string(forKey: key)
    }

    public func saveDefaultProjectID(_ projectID: String?) throws {
        if let projectID {
            defaults.set(projectID, forKey: key)
        } else {
            defaults.removeObject(forKey: key)
        }
    }
}

public enum TickTickLoadState: Equatable, Sendable {
    case disconnected
    case loading(TickTickTaskSnapshot?)
    case loaded(TickTickTaskSnapshot, warning: String?)
    case failed(cached: TickTickTaskSnapshot?, message: String)
    case incompatible(cached: TickTickTaskSnapshot?, message: String)
    case reconnectRequired(cached: TickTickTaskSnapshot?)

    public var snapshot: TickTickTaskSnapshot? {
        switch self {
        case let .loading(snapshot),
             let .failed(cached: snapshot, message: _),
             let .incompatible(cached: snapshot, message: _),
             let .reconnectRequired(cached: snapshot):
            return snapshot
        case let .loaded(snapshot, warning: _):
            return snapshot
        case .disconnected:
            return nil
        }
    }

    public var canWriteTasks: Bool {
        guard case let .loaded(snapshot, warning: _) = self,
              let projectID = snapshot.defaultProjectID else {
            return false
        }
        return snapshot.projects.contains(where: { $0.id == projectID && $0.isWritable })
    }
}

public actor TickTickStore {
    private let fetcher: any DidaMCPTaskFetching
    private let tokenStore: any DidaMCPTokenStoring
    private let preferences: any TickTickDefaultProjectStoring
    private var cachedSnapshot: TickTickTaskSnapshot?
    private var inFlight: (task: Task<TickTickTaskSnapshot, Error>, writeRevision: UInt)?
    private var writeRevision: UInt = 0
    private var connectionGeneration: UInt = 0
    private var requiresReconnect = false

    public init(
        fetcher: any DidaMCPTaskFetching,
        tokenStore: any DidaMCPTokenStoring,
        preferences: any TickTickDefaultProjectStoring = UserDefaultsTickTickDefaultProjectStore()
    ) {
        self.fetcher = fetcher
        self.tokenStore = tokenStore
        self.preferences = preferences
    }

    public func snapshot() -> TickTickTaskSnapshot? {
        cachedSnapshot
    }

    public func replaceToken(_ token: String) async -> TickTickLoadState {
        do {
            try tokenStore.saveToken(token)
            try tokenStore.clearLegacyOAuthCredentials()
        } catch DidaMCPTokenError.emptyToken {
            return .failed(cached: cachedSnapshot, message: "请输入 Open API Token")
        } catch {
            return .failed(cached: cachedSnapshot, message: "暂时无法保存")
        }
        connectionGeneration &+= 1
        requiresReconnect = false
        cachedSnapshot = nil
        inFlight = nil
        await fetcher.invalidateConnection()
        return await refreshIfStale(now: Date(), maxAge: 0, calendar: .current)
    }

    public func refreshIfStale(
        now: Date,
        maxAge: TimeInterval = 300,
        calendar: Calendar = .current
    ) async -> TickTickLoadState {
        guard hasToken() else { return currentConnectionState() }
        requiresReconnect = false
        let generation = connectionGeneration
        if let cachedSnapshot, now.timeIntervalSince(cachedSnapshot.fetchedAt) <= maxAge {
            return loadedState(for: cachedSnapshot)
        }

        let refresh: (task: Task<TickTickTaskSnapshot, Error>, writeRevision: UInt)
        if let inFlight {
            refresh = inFlight
        } else {
            let fetcher = self.fetcher
            let task = Task {
                try await fetcher.fetchSnapshot(now: now, calendar: calendar)
            }
            refresh = (task, writeRevision)
            inFlight = refresh
        }

        do {
            let snapshot = try await refresh.task.value
            guard isCurrentConnection(generation) else { return currentConnectionState() }
            if inFlight?.task == refresh.task { inFlight = nil }
            // A refresh started before a confirmed write may contain the previous task list.
            guard refresh.writeRevision == writeRevision else { return currentConnectionState() }
            let normalized = normalize(snapshot)
            cachedSnapshot = normalized
            return loadedState(for: normalized)
        } catch {
            guard isCurrentConnection(generation) else { return currentConnectionState() }
            if inFlight?.task == refresh.task { inFlight = nil }
            return failureState(error, cached: cachedSnapshot)
        }
    }

    public func complete(_ task: TickTickTask) async -> TickTickLoadState {
        guard let cachedSnapshot else { return .failed(cached: nil, message: "暂时无法更新") }
        guard hasToken() else { return currentConnectionState() }
        let generation = connectionGeneration

        do {
            try await fetcher.complete(task: task)
            guard isCurrentConnection(generation) else { return currentConnectionState() }
            let latest = self.cachedSnapshot ?? cachedSnapshot
            let updated = cacheTasks(latest.tasks.filter { $0.id != task.id }, in: latest)
            return loadedState(for: updated)
        } catch {
            guard isCurrentConnection(generation) else { return currentConnectionState() }
            return failureState(error, cached: self.cachedSnapshot, message: "任务未同步")
        }
    }

    public func add(
        title: String,
        description: String? = nil,
        scheduledDate: Date? = nil,
        projectID requestedProjectID: String? = nil,
        now: Date,
        calendar: Calendar = .current
    ) async -> TickTickLoadState {
        guard let cachedSnapshot else { return .failed(cached: nil, message: "暂时无法更新") }
        guard hasToken() else { return currentConnectionState() }
        let generation = connectionGeneration
        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmedTitle.isEmpty else { return .failed(cached: cachedSnapshot, message: "请输入任务") }
        let trimmedDescription = description?.trimmingCharacters(in: .whitespacesAndNewlines)
        let content = trimmedDescription?.isEmpty == false ? trimmedDescription : nil
        let taskDate = scheduledDate ?? now
        guard let projectID = requestedProjectID ?? defaultProjectID(for: cachedSnapshot) else {
            return .failed(cached: cachedSnapshot, message: "请先选择默认清单")
        }
        if requestedProjectID != nil,
           !cachedSnapshot.projects.contains(where: { $0.id == projectID && $0.isWritable }) {
            return .failed(cached: cachedSnapshot, message: "所选清单不可用")
        }

        do {
            let createdTask = try await fetcher.createReturningTask(
                title: trimmedTitle,
                content: content,
                projectID: projectID,
                today: taskDate,
                calendar: calendar
            )
            guard isCurrentConnection(generation) else { return currentConnectionState() }
            let latest = self.cachedSnapshot ?? cachedSnapshot
            if let createdTask {
                let tasks = latest.tasks.filter { $0.id != createdTask.id } + [createdTask]
                return loadedState(for: cacheTasks(tasks, in: latest))
            }

            let pendingTask = TickTickTask(
                id: "pending-\(UUID().uuidString)",
                projectID: projectID,
                title: trimmedTitle,
                startDate: calendar.startOfDay(for: taskDate),
                isAllDay: true
            )
            let pendingSnapshot = cacheTasks(latest.tasks + [pendingTask], in: latest)
            let pendingRevision = writeRevision
            do {
                let refreshed = try await fetcher.fetchSnapshot(now: now, calendar: calendar)
                guard isCurrentConnection(generation) else { return currentConnectionState() }
                guard pendingRevision == writeRevision else { return currentConnectionState() }
                let normalized = normalize(refreshed)
                self.cachedSnapshot = normalized
                writeRevision &+= 1
                return loadedState(for: normalized)
            } catch {
                guard isCurrentConnection(generation) else { return currentConnectionState() }
                let latest = self.cachedSnapshot ?? pendingSnapshot
                if isUnauthorized(error) || isIncompatible(error) {
                    return failureState(error, cached: latest)
                }
                return .loaded(latest, warning: "已添加，暂时无法更新")
            }
        } catch {
            guard isCurrentConnection(generation) else { return currentConnectionState() }
            return failureState(error, cached: self.cachedSnapshot, message: "任务未同步")
        }
    }

    private func cacheTasks(_ tasks: [TickTickTask], in snapshot: TickTickTaskSnapshot) -> TickTickTaskSnapshot {
        let updated = TickTickTaskSnapshot(
            tasks: tasks,
            projects: snapshot.projects,
            defaultProjectID: snapshot.defaultProjectID,
            fetchedAt: snapshot.fetchedAt,
            hasPartialFailure: snapshot.hasPartialFailure
        )
        cachedSnapshot = updated
        writeRevision &+= 1
        return updated
    }

    public func setDefaultProject(_ projectID: String?) -> TickTickLoadState {
        guard let cachedSnapshot else { return .failed(cached: nil, message: "暂时无法更新") }
        if let projectID,
           !cachedSnapshot.projects.contains(where: { $0.id == projectID && $0.isWritable }) {
            return .failed(cached: cachedSnapshot, message: "默认清单不可用")
        }
        do {
            try preferences.saveDefaultProjectID(projectID)
            let updated = TickTickTaskSnapshot(
                tasks: cachedSnapshot.tasks,
                projects: cachedSnapshot.projects,
                defaultProjectID: projectID,
                fetchedAt: cachedSnapshot.fetchedAt,
                hasPartialFailure: cachedSnapshot.hasPartialFailure
            )
            self.cachedSnapshot = updated
            return loadedState(for: updated)
        } catch {
            return .failed(cached: cachedSnapshot, message: "暂时无法更新")
        }
    }

    public func disconnect() async -> TickTickLoadState {
        do {
            try tokenStore.clearToken()
            try preferences.saveDefaultProjectID(nil)
            connectionGeneration &+= 1
            requiresReconnect = false
            inFlight = nil
            cachedSnapshot = nil
            await fetcher.invalidateConnection()
            return .disconnected
        } catch {
            return .failed(cached: cachedSnapshot, message: "暂时无法更新")
        }
    }

    private func hasToken() -> Bool {
        (try? tokenStore.loadToken())?.isEmpty == false
    }

    private func isCurrentConnection(_ generation: UInt) -> Bool {
        generation == connectionGeneration && hasToken()
    }

    private func currentConnectionState() -> TickTickLoadState {
        guard hasToken() else {
            return requiresReconnect ? .reconnectRequired(cached: cachedSnapshot) : .disconnected
        }
        guard let cachedSnapshot else { return .loading(nil) }
        return loadedState(for: cachedSnapshot)
    }

    private func normalize(_ snapshot: TickTickTaskSnapshot) -> TickTickTaskSnapshot {
        let savedProjectID = try? preferences.loadDefaultProjectID()
        let selectedProjectID: String?
        if let savedProjectID, snapshot.projects.contains(where: { $0.id == savedProjectID && $0.isWritable }) {
            selectedProjectID = savedProjectID
        } else {
            selectedProjectID = snapshot.defaultProjectID
            try? preferences.saveDefaultProjectID(selectedProjectID)
        }
        return TickTickTaskSnapshot(
            tasks: snapshot.tasks,
            projects: snapshot.projects,
            defaultProjectID: selectedProjectID,
            fetchedAt: snapshot.fetchedAt,
            hasPartialFailure: snapshot.hasPartialFailure
        )
    }

    private func defaultProjectID(for snapshot: TickTickTaskSnapshot) -> String? {
        if let savedProjectID = try? preferences.loadDefaultProjectID(),
           snapshot.projects.contains(where: { $0.id == savedProjectID && $0.isWritable }) {
            return savedProjectID
        }
        return snapshot.defaultProjectID
    }

    private func loadedState(for snapshot: TickTickTaskSnapshot) -> TickTickLoadState {
        .loaded(snapshot, warning: snapshot.hasPartialFailure ? "部分清单暂时无法更新" : nil)
    }

    private func failureState(
        _ error: Error,
        cached: TickTickTaskSnapshot?,
        message: String = "暂时无法更新"
    ) -> TickTickLoadState {
        if isUnauthorized(error) {
            try? tokenStore.clearToken()
            connectionGeneration &+= 1
            requiresReconnect = true
            inFlight = nil
            return .reconnectRequired(cached: cached)
        }
        if isIncompatible(error) {
            return .incompatible(cached: cached, message: incompatibleMessage(for: error))
        }
        return .failed(cached: cached, message: message)
    }

    private func isUnauthorized(_ error: Error) -> Bool {
        (error as? MCPClientError) == .unauthorized || (error as? DidaOpenAPIError) == .unauthorized
    }

    private func isIncompatible(_ error: Error) -> Bool {
        switch error as? MCPClientError {
        case .incompatibleTools?, .protocolError?, .invalidResponse?, .unsupportedProtocolVersion?:
            true
        default:
            switch error as? DidaOpenAPIError {
            case .invalidResponse?, .rejectedRequest?: true
            default: false
            }
        }
    }

    private func incompatibleMessage(for error: Error) -> String {
        switch error as? DidaOpenAPIError {
        case .invalidResponse?:
            return "滴答清单 Open API 返回的任务数据无法解析"
        case .rejectedRequest?:
            return "滴答清单 Open API 拒绝了请求"
        default:
            break
        }
        return switch error as? MCPClientError {
        case .incompatibleTools?:
            "滴答清单 Open API 暂时不可用"
        case .protocolError?:
            "滴答清单 Open API 拒绝了请求"
        case .invalidResponse?:
            "滴答清单 Open API 返回的任务数据无法解析"
        case .unsupportedProtocolVersion?:
            "滴答清单 Open API 暂时不可用"
        default:
            "滴答清单 Open API 暂时不可用"
        }
    }
}
