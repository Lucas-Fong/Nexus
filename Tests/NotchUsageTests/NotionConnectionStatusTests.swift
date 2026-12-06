import Foundation
import NotchUsageCore

@MainActor
enum NotionConnectionStatusTests {
    static func run() {
        TestCase.run("Notion 状态点：任一可用的 Notion 工作流均显示已连接") {
            let empty = NotionConnectionStatus(
                collectionConfiguration: nil,
                meetingNotesConfiguration: .init()
            )
            TestCase.expectEqual(empty, .unavailable)

            let collectionReady = NotionConnectionStatus(
                collectionConfiguration: readyCollectionConfiguration(),
                meetingNotesConfiguration: .init()
            )
            TestCase.expectEqual(collectionReady, .connected)

            let meetingNotesReady = NotionConnectionStatus(
                collectionConfiguration: nil,
                meetingNotesConfiguration: .init(
                    token: "meeting-token-for-test",
                    dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
                    dataSourceTitle: "会议记录",
                    titleProperty: "名称"
                )
            )
            TestCase.expectEqual(meetingNotesReady, .connected)
        }
    }

    private static func readyCollectionConfiguration() -> NotionCollectionConfiguration {
        .init(
            token: "collection-token-for-test",
            dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
            titleProperty: "Name",
            linkProperty: "链接",
            originalLinkProperty: "原链接",
            picGo: .init(
                token: "github-token",
                repository: "owner/repository",
                branch: "main",
                directory: "images",
                customURL: ""
            )
        )
    }
}
