import Foundation

public struct DidaMCPConnectionTestResult: Equatable, Sendable {
    public let taskCount: Int
    public let projectCount: Int

    public init(taskCount: Int, projectCount: Int) {
        self.taskCount = taskCount
        self.projectCount = projectCount
    }
}

public actor DidaMCPConnectionTester {
    private let fetcher: any DidaMCPTaskFetching

    public init(fetcher: any DidaMCPTaskFetching) {
        self.fetcher = fetcher
    }

    public func test(now: Date, calendar: Calendar = .current) async throws -> DidaMCPConnectionTestResult {
        let snapshot = try await fetcher.fetchSnapshot(now: now, calendar: calendar)
        return DidaMCPConnectionTestResult(taskCount: snapshot.tasks.count, projectCount: snapshot.projects.count)
    }
}
