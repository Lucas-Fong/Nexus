import Foundation

public protocol CodexUsageFetching: Sendable {
    func fetch(now: Date) async throws -> UsageSnapshot
}

public enum LoadState: Equatable, Sendable {
    case loading(UsageSnapshot?)
    case loaded(UsageSnapshot)
    case failed(cached: UsageSnapshot?, message: String)

    public var snapshot: UsageSnapshot? {
        switch self {
        case let .loading(snapshot), let .failed(cached: snapshot, message: _):
            return snapshot
        case let .loaded(snapshot):
            return snapshot
        }
    }
}

public actor UsageStore {
    private let fetcher: any CodexUsageFetching
    private var cachedSnapshot: UsageSnapshot?
    private var inFlight: Task<UsageSnapshot, Error>?

    public init(fetcher: any CodexUsageFetching) {
        self.fetcher = fetcher
    }

    public func snapshot() -> UsageSnapshot? {
        cachedSnapshot
    }

    public func refreshIfStale(
        now: Date,
        maxAge: TimeInterval = 300
    ) async -> LoadState {
        if let cachedSnapshot,
           now.timeIntervalSince(cachedSnapshot.fetchedAt) <= maxAge {
            return .loaded(cachedSnapshot)
        }

        return await refresh(now: now)
    }

    public func refresh(now: Date) async -> LoadState {

        let task: Task<UsageSnapshot, Error>
        if let inFlight {
            task = inFlight
        } else {
            let fetcher = self.fetcher
            task = Task {
                try await fetcher.fetch(now: now)
            }
            inFlight = task
        }

        do {
            let snapshot = try await task.value
            cachedSnapshot = snapshot
            inFlight = nil
            return .loaded(snapshot)
        } catch {
            inFlight = nil
            return .failed(cached: cachedSnapshot, message: failureMessage(for: error))
        }
    }

    private func failureMessage(for error: Error) -> String {
        if let error = error as? UsageClientError {
            switch error {
            case .cliNotFound:
                return "未找到 Codex CLI"
            case .timedOut:
                return "本机 Codex 状态检查超时"
            case .processFailed:
                return "本机 Codex 状态检查未响应"
            case .invalidResponse:
                return "本机 Codex 状态检查返回无效结果"
            }
        }
        return "暂时无法更新"
    }
}
