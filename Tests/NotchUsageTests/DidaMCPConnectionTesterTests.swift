import Foundation
import NotchUsageCore

@MainActor
enum DidaMCPConnectionTesterTests {
    static func run() async {
        await TestCase.run("Dida MCP connection tester reads a snapshot without saving a token") {
            try await testsTaskCardConnectivity()
        }
    }

    private static func testsTaskCardConnectivity() async throws {
        let fetcher = ConnectionTestFetcher()
        let tester = DidaMCPConnectionTester(fetcher: fetcher)

        let result = try await tester.test(now: Date(timeIntervalSince1970: 1_790_000_000), calendar: .current)

        TestCase.expectEqual(result.taskCount, 2)
        TestCase.expectEqual(result.projectCount, 1)
        TestCase.expectEqual(await fetcher.fetchCount, 1)
    }
}

private actor ConnectionTestFetcher: DidaMCPTaskFetching {
    private(set) var fetchCount = 0

    func fetchSnapshot(now: Date, calendar: Calendar) async throws -> TickTickTaskSnapshot {
        fetchCount += 1
        return TickTickTaskSnapshot(
            tasks: [
                TickTickTask(id: "overdue", projectID: "inbox", title: "逾期任务"),
                TickTickTask(id: "today", projectID: "inbox", title: "今日任务"),
            ],
            projects: [TickTickProject(id: "inbox", name: "收集箱")],
            defaultProjectID: "inbox",
            fetchedAt: now
        )
    }

    func complete(task: TickTickTask) async throws {}
    func create(title: String, projectID: String, today: Date, calendar: Calendar) async throws {}
}
