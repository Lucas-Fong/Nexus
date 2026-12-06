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
