import Darwin
import Foundation
import NotchUsageCore

@MainActor
enum NotionCollectionConfigurationTests {
    static func run() {
        TestCase.run("Notion 收藏配置：可从数据源链接规范化 ID") {
            TestCase.expectEqual(
                NotionCollectionConfiguration.dataSourceID(from: "https://app.notion.com/p/3d21ae8d910d425ea983d8ee152c283a?pvs=4"),
                "3d21ae8d-910d-425e-a983-d8ee152c283a"
            )
            TestCase.expectEqual(
                NotionCollectionConfiguration.dataSourceID(from: "3D21AE8D-910D-425E-A983-D8EE152C283A"),
                "3d21ae8d-910d-425e-a983-d8ee152c283a"
            )
            TestCase.expectNil(NotionCollectionConfiguration.dataSourceID(from: "not-a-data-source"))
        }

        TestCase.run("Notion 收藏配置：旧 PicGo 路径无需补配图床即可使用 Notion") {
            let legacy: [String: Any] = [
                "token": "legacy-token-not-printed",
                "dataSourceID": "3d21ae8d-910d-425e-a983-d8ee152c283a",
                "titleProperty": "title",
                "linkProperty": "Link",
                "originalLinkProperty": "原链接",
                "picGoConfigPath": "/Users/example/picgo.json"
            ]
            let data = try JSONSerialization.data(withJSONObject: legacy)
            let configuration = try JSONDecoder().decode(NotionCollectionConfiguration.self, from: data)
            TestCase.expectEqual(configuration.dataSourceID, "3d21ae8d-910d-425e-a983-d8ee152c283a")
            TestCase.expectEqual(configuration.titleProperty, "title")
            TestCase.expectEqual(configuration.isReady, true)
        }

        TestCase.run("Notion 收藏配置：保存后不回填 Token") {
            let fixture = try NotionCollectionConfigurationFixture()
            defer { fixture.cleanup() }
            let token = "ntn_secret_for_test_only"
            let configuration = fixture.configuration(token: token)
            try fixture.store.save(configuration)

            let presentation = NotionCollectionConfigurationPresentation(store: fixture.store)
            TestCase.expectEqual(presentation.token, "")
            TestCase.expectEqual(presentation.isConfigured, true)
            TestCase.expectEqual(presentation.tokenStatus, "Notion 已授权")
            TestCase.expectEqual(presentation.dataSourceID, configuration.dataSourceID)

            TestCase.expectEqual(presentation.isReady, true)
        }

        TestCase.run("Notion 收藏配置：保存始终可触发，并明确提示尚未补齐的配置") {
            let fixture = try NotionCollectionConfigurationFixture()
            defer { fixture.cleanup() }

            let empty = NotionCollectionConfigurationPresentation(store: fixture.store)
            TestCase.expectEqual(empty.saveReadinessMessage, "请先授权 Notion。")

            try fixture.store.save(fixture.configuration())
            let stored = NotionCollectionConfigurationPresentation(store: fixture.store)
            TestCase.expectEqual(stored.saveReadinessMessage, "配置已完整，可以保存。")
        }

        TestCase.run("网页收藏配置：旧图床迁移为独立设置，保留 Notion 授权与字段") {
            let fixture = try NotionCollectionConfigurationFixture()
            defer { fixture.cleanup() }
            let notion = fixture.configuration()
            let github = PicGoGitHubConfigurationTests.validConfiguration()
            try fixture.writeLegacyConfiguration(notion: notion, github: github)
            let picGoStore = FilePicGoCollectionConfigurationStore(applicationSupportRoot: fixture.root)

            TestCase.expectEqual(try picGoStore.load(), .init(isEnabled: true, github: github))
            TestCase.expectEqual(try fixture.store.load(), notion)
            TestCase.expectEqual(try fixture.permissions(of: fixture.directory.appendingPathComponent("picgo-collection.json")), 0o600)
            let migrated = try JSONSerialization.jsonObject(with: Data(contentsOf: fixture.file)) as? [String: Any]
            TestCase.expectNil(migrated?["picGo"])

            try picGoStore.save(.init(isEnabled: false, github: github))
            TestCase.expectEqual(try picGoStore.load(), .init(isEnabled: false, github: github))
            TestCase.expectEqual(try fixture.store.load(), notion)
            try picGoStore.clear()
            TestCase.expectEqual(try picGoStore.load(), .disabled)
            TestCase.expectEqual(try fixture.store.load(), notion)
        }

        TestCase.run("网页收藏配置：先清除 Notion 也能保留已有 PicGo") {
            let fixture = try NotionCollectionConfigurationFixture()
            defer { fixture.cleanup() }
            let github = PicGoGitHubConfigurationTests.validConfiguration()
            try fixture.writeLegacyConfiguration(notion: fixture.configuration(), github: github)
            try fixture.store.clear()

            let picGoStore = FilePicGoCollectionConfigurationStore(applicationSupportRoot: fixture.root)
            TestCase.expectNil(try fixture.store.load())
            TestCase.expectEqual(try picGoStore.load(), .init(isEnabled: true, github: github))
        }

        TestCase.run("Notion 收藏配置：目录与文件限制为私有权限") {
            let fixture = try NotionCollectionConfigurationFixture()
            defer { fixture.cleanup() }
            try fixture.store.save(fixture.configuration())
            TestCase.expectEqual(try fixture.permissions(of: fixture.directory), 0o700)
            TestCase.expectEqual(try fixture.permissions(of: fixture.file), 0o600)
        }

        TestCase.run("Notion 收藏配置：符号链接和不安全配置被拒绝且不暴露 Token") {
            let token = "ntn_secret_must_not_appear"
            let symlinkFixture = try NotionCollectionConfigurationFixture()
            defer { symlinkFixture.cleanup() }
            try FileManager.default.createSymbolicLink(
                atPath: symlinkFixture.directory.path,
                withDestinationPath: symlinkFixture.root.path
            )
            do {
                try symlinkFixture.store.save(symlinkFixture.configuration(token: token))
                throw CocoaError(.fileWriteNoPermission)
            } catch let error as NotionCollectionConfigurationStoreError {
                TestCase.expectEqual(error, .insecurePath)
                TestCase.expectEqual(String(describing: error).contains(token), false)
            }

            let permissionsFixture = try NotionCollectionConfigurationFixture()
            defer { permissionsFixture.cleanup() }
            try FileManager.default.createDirectory(
                at: permissionsFixture.directory,
                withIntermediateDirectories: true,
                attributes: [.posixPermissions: 0o755]
            )
            do {
                try permissionsFixture.store.save(permissionsFixture.configuration(token: token))
                throw CocoaError(.fileWriteNoPermission)
            } catch let error as NotionCollectionConfigurationStoreError {
                TestCase.expectEqual(error, .insecurePath)
                TestCase.expectEqual(String(describing: error).contains(token), false)
            }
        }
    }
}

private struct NotionCollectionConfigurationFixture {
    let root: URL
    let store: FileNotionCollectionConfigurationStore

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("notion-collection-configuration-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        store = FileNotionCollectionConfigurationStore(applicationSupportRoot: root)
    }

    var directory: URL { root.appendingPathComponent("Nexus", isDirectory: true) }
    var file: URL { directory.appendingPathComponent("notion-collection.json") }

    func configuration(token: String = "ntn_test_token") -> NotionCollectionConfiguration {
        .init(
            token: token,
            dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
            titleProperty: "Name",
            linkProperty: "Link",
            originalLinkProperty: "原链接"
        )
    }

    func writeLegacyConfiguration(notion: NotionCollectionConfiguration, github: PicGoGitHubConfiguration) throws {
        try store.save(notion)
        var legacy = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as! [String: Any]
        legacy["picGo"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(github))
        try JSONSerialization.data(withJSONObject: legacy).write(to: file)
    }

    func permissions(of url: URL) throws -> Int {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw CocoaError(.fileNoSuchFile) }
        return Int(info.st_mode & 0o777)
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}
