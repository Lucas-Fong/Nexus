import Foundation
import NotchUsageCore

@MainActor
enum NotionQuickSectionLayoutTests {
    static func run() {
        TestCase.run("Notion 区块将收藏状态固定在快捷操作下方") {
            TestCase.expectEqual(
                NotionQuickSectionLayout.rows(hasCollectionStatus: true),
                [.header, .quickActions, .collectionStatus]
            )
            TestCase.expectEqual(
                NotionQuickSectionLayout.rows(hasCollectionStatus: false),
                [.header, .quickActions]
            )
        }
    }
}
