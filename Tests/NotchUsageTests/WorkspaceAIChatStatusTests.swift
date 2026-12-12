import AppKit
import NotchUsageCore

@MainActor
enum WorkspaceAIChatStatusTests {
    static func run() {
        TestCase.run("AI 回复、未读和错误保留相同的连接状态") {
            let statuses: [WorkspaceAIChatStatus] = [
                .init(connection: .ready, connectionDetail: "已连接"),
                .init(connection: .ready, connectionDetail: "已连接", isResponding: true),
                .init(connection: .ready, connectionDetail: "已连接", isUnread: true),
                .init(connection: .ready, connectionDetail: "已连接", hasError: true)
            ]
            TestCase.expectEqual(statuses.map(\.connection), [.ready, .ready, .ready, .ready])
            TestCase.expectEqual(statuses.map(\.activity), [.idle, .responding, .unread, .failed])

            let symbols = statuses.compactMap(\.activity.symbol)
            TestCase.expectEqual(Set(symbols).count, 3)
            TestCase.expectNil(statuses[0].activity.symbol)
            TestCase.expectEqual(symbols.filter { NSImage(systemSymbolName: $0, accessibilityDescription: nil) != nil }.count, 3)
        }

        TestCase.run("AI 重连时保留未读提示并同时提供两种状态的说明") {
            let status = WorkspaceAIChatStatus(
                connection: .busy, connectionDetail: "正在重连…", isUnread: true, replyDetail: "可以继续追问"
            )
            TestCase.expectEqual(status.connection, .busy)
            TestCase.expectEqual(status.activity, .unread)
            TestCase.expectEqual(status.detail, "连接：正在重连…\n对话：有未读更新 · 可以继续追问")
        }

        TestCase.run("AI 对话错误优先于回复中和未读") {
            let status = WorkspaceAIChatStatus(
                connection: .ready, connectionDetail: "已连接", isResponding: true, isUnread: true,
                hasError: true, replyDetail: "回复中断，可以重试"
            )
            TestCase.expectEqual(status.activity, .failed)
            TestCase.expectEqual(status.detail, "连接：已连接\n对话：回复中断，可以重试")
        }
    }
}
