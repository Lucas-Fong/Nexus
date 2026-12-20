import Foundation
import NotchUsageCore

@MainActor
enum CollectionConfigurationPresentationTests {
    static func run() {
        TestCase.run("收藏配置表单：无配置时提示输入 HTTPS API 链接") {
            let fixture = try CollectionConfigurationPresentationFixture()
            defer { fixture.cleanup() }
            let form = CollectionConfigurationPresentation(store: fixture.store)
            TestCase.expectEqual(form.status, .unconfigured)
            TestCase.expectEqual(form.statusMessage, "尚未配置收藏 API 链接。")
            TestCase.expectEqual(form.canSave, false)
        }

        TestCase.run("收藏配置表单：无效链接不能保存") {
            let fixture = try CollectionConfigurationPresentationFixture()
            defer { fixture.cleanup() }
            var form = CollectionConfigurationPresentation(store: fixture.store)
            form.apiURL = "http://collection.test/api"
            TestCase.expectEqual(form.save(to: fixture.store), .invalidAPIURL)
            TestCase.expectEqual(try fixture.store.load(), nil)
            TestCase.expectEqual(form.statusMessage, "请输入有效的 HTTPS API 链接。")
        }

        TestCase.run("收藏配置表单：保存后掩码输入不回填且保留收藏夹") {
            let fixture = try CollectionConfigurationPresentationFixture()
            defer { fixture.cleanup() }
            var form = CollectionConfigurationPresentation(store: fixture.store)
            form.apiURL = "https://collection.test/api"
            form.folder = "稍后阅读"
            TestCase.expectEqual(form.save(to: fixture.store), .saved)
            TestCase.expectEqual(form.apiURL, "")
            TestCase.expectEqual(form.folder, "稍后阅读")
            TestCase.expectEqual(try fixture.store.load(), .init(apiURL: "https://collection.test/api", folder: "稍后阅读"))

            let reloaded = CollectionConfigurationPresentation(store: fixture.store)
            TestCase.expectEqual(reloaded.apiURL, "")
            TestCase.expectEqual(reloaded.folder, "稍后阅读")
            TestCase.expectEqual(reloaded.status, .configured)
        }

        TestCase.run("收藏配置表单：断开只清除 Nexus 收藏配置") {
            let fixture = try CollectionConfigurationPresentationFixture()
            defer { fixture.cleanup() }
            let unrelated = fixture.root.appendingPathComponent("other-setting.json")
            try Data("keep".utf8).write(to: unrelated)
            var form = CollectionConfigurationPresentation(store: fixture.store)
            form.apiURL = "https://collection.test/api"
            _ = form.save(to: fixture.store)
            TestCase.expectEqual(form.savedFolder, "")
            TestCase.expectEqual(form.disconnect(using: fixture.store), .unconfigured)
            TestCase.expectNil(try fixture.store.load())
            TestCase.expectNil(form.savedFolder)
            TestCase.expectEqual(FileManager.default.fileExists(atPath: unrelated.path), true)
            TestCase.expectEqual(form.folder, "")
        }

        TestCase.run("收藏配置摘要：失败的替换保留原有收藏夹") {
            let fixture = try CollectionConfigurationPresentationFixture()
            defer { fixture.cleanup() }
            let original = CollectionConfiguration(apiURL: "https://collection.test/api", folder: "稍后阅读")
            try fixture.store.save(original)
            var form = CollectionConfigurationPresentation(store: fixture.store)
            form.folder = "新收藏夹"
            form.apiURL = "http://collection.test/replacement"
            TestCase.expectEqual(form.save(to: fixture.store), .invalidAPIURL)
            TestCase.expectEqual(form.savedFolder, "稍后阅读")
            TestCase.expectEqual(try fixture.store.load(), original)

            form.apiURL = "https://collection.test/replacement"
            TestCase.expectEqual(form.save(to: FailingCollectionConfigurationStore()), .saveFailed)
            TestCase.expectEqual(form.savedFolder, "稍后阅读")
            TestCase.expectEqual(form.disconnect(using: FailingCollectionConfigurationStore()), .saveFailed)
            TestCase.expectEqual(form.savedFolder, "稍后阅读")

            form.folder = " 新收藏夹 "
            TestCase.expectEqual(form.save(to: fixture.store), .saved)
            TestCase.expectEqual(form.savedFolder, "新收藏夹")
        }

        TestCase.run("收藏配置表单：保存失败使用不含链接的错误文案") {
            var form = CollectionConfigurationPresentation(store: FailingCollectionConfigurationStore())
            form.apiURL = "https://collection.test/api"
            TestCase.expectEqual(form.save(to: FailingCollectionConfigurationStore()), .saveFailed)
            TestCase.expectEqual(form.statusMessage.contains("collection.test"), false)
        }
    }
}

private struct CollectionConfigurationPresentationFixture {
    let root: URL
    let store: FileCollectionConfigurationStore

    init() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("collection-presentation-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        store = FileCollectionConfigurationStore(applicationSupportRoot: root)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}

private struct FailingCollectionConfigurationStore: CollectionConfigurationStoring {
    func load() throws -> CollectionConfiguration? { nil }
    func save(_: CollectionConfiguration) throws { throw CollectionConfigurationStoreError.ioFailure }
    func clear() throws { throw CollectionConfigurationStoreError.ioFailure }
}
