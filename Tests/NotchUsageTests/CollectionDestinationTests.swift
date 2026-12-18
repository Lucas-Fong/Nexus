import Foundation
import NotchUsageCore

@MainActor
enum CollectionDestinationTests {
    static func run() {
        TestCase.run("收藏目的地：首次读取为关闭") {
            let fixture = try CollectionDestinationFixture()
            defer { fixture.cleanup() }
            TestCase.expectEqual(try fixture.store.load(), .disabled)
        }

        TestCase.run("收藏目的地：切换 Notion 会替换 Cubox") {
            let fixture = try CollectionDestinationFixture()
            defer { fixture.cleanup() }
            try fixture.store.select(.cubox)
            try fixture.store.select(.notion)
            TestCase.expectEqual(try fixture.store.load(), .notion)
            try fixture.store.disable()
            TestCase.expectEqual(try fixture.store.load(), .disabled)
        }

        TestCase.run("收藏目的地：缺少对应配置时不允许投放") {
            TestCase.expectEqual(
                CollectionDestination.notion.acceptsDrop(cuboxConfigured: true, notionConfigured: false),
                false
            )
            TestCase.expectEqual(
                CollectionDestination.cubox.acceptsDrop(cuboxConfigured: false, notionConfigured: true),
                false
            )
            TestCase.expectEqual(
                CollectionDestination.notion.acceptsDrop(cuboxConfigured: false, notionConfigured: true),
                true
            )
            TestCase.expectEqual(
                CollectionDestination.disabled.acceptsDrop(cuboxConfigured: true, notionConfigured: true),
                false
            )
        }

        TestCase.run("网页收藏摘要区分转录停用、总开关暂停和粘贴入口暂停") {
            var routing = WorkspacePasteRouting()
            routing.tasks = false
            func summary(_ enabled: Bool) -> WebCollectionOptionSummary {
                .init(douyin: .mandarin, routing: routing, collectionEnabled: enabled)
            }
            TestCase.expectEqual(summary(true).active, true)
            TestCase.expectEqual(summary(true).detail, DouyinSpeechMode.mandarin.title)
            TestCase.expectEqual(summary(false).status, "已暂停")
            TestCase.expectEqual(summary(false).active, false)
            TestCase.expectEqual(summary(false).detail, "网页收藏已关闭")
            routing.collection = false
            TestCase.expectEqual(summary(true).status, "已暂停")
            TestCase.expectEqual(summary(true).detail.contains("粘贴"), true)
            routing.collection = true
            TestCase.expectEqual(summary(true).status, "已启用")
            routing.douyin = false
            TestCase.expectEqual(summary(true).status, "未启用")
            TestCase.expectEqual(summary(false).status, "未启用")
            TestCase.expectEqual(routing.collection, true)
            TestCase.expectEqual(routing.tasks, false)
        }

        TestCase.run("PicGo 摘要区分配置已保存、未配置和读取失败，隐藏凭证") {
            let github = PicGoGitHubConfiguration(token: "fixture-token", repository: "example/images",
                                                 branch: "main", directory: "images", customURL: "")
            let disabled = WebCollectionOptionSummary(picGo: .init(isEnabled: false, github: github))
            TestCase.expectEqual(disabled.status, "未启用")
            TestCase.expectEqual(disabled.detail, "已保存 GitHub 图床配置")
            let enabled = WebCollectionOptionSummary(picGo: .init(isEnabled: true, github: github))
            TestCase.expectEqual(enabled.active, true)
            TestCase.expectEqual(enabled.detail.contains("Notion"), true)
            TestCase.expectEqual(enabled.detail.contains(github.token), false)
            TestCase.expectEqual(WebCollectionOptionSummary(picGo: .disabled).detail, "尚未配置 GitHub 图床")
            TestCase.expectEqual(WebCollectionOptionSummary(picGo: nil).status, "读取失败")
        }

        TestCase.run("收藏目的地：不安全的配置目录会给出统一错误") {
            let fixture = try CollectionDestinationFixture()
            defer { fixture.cleanup() }
            let directory = fixture.root.appendingPathComponent("Nexus", isDirectory: true)
            try FileManager.default.createDirectory(
                at: directory,
                withIntermediateDirectories: false,
                attributes: [.posixPermissions: 0o755]
            )

            var receivedError: CollectionDestinationStoreError?
            do {
                _ = try fixture.store.load()
            } catch let error as CollectionDestinationStoreError {
                receivedError = error
            } catch {
                TestCase.expectEqual(false, true)
            }
            TestCase.expectEqual(receivedError, .insecurePath)
        }
    }
}

private struct CollectionDestinationFixture {
    let root: URL
    let store: FileCollectionDestinationStore

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("collection-destination-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        store = FileCollectionDestinationStore(applicationSupportRoot: root)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}
