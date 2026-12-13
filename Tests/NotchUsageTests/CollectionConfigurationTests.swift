import Darwin
import Foundation
import NotchUsageCore

@MainActor
enum CollectionConfigurationTests {
    static func run() {
        TestCase.run("试用版使用单独的本地配置目录") {
            TestCase.expectEqual(NexusStorageLocation.name(for: "com.lucasfong.nexus.trial"), "Nexus Trial")
            TestCase.expectEqual(NexusStorageLocation.name(for: "com.lucasfong.codex-notch"), "Nexus")
            TestCase.expectEqual(NexusStorageLocation.name(for: nil), "Nexus")
        }

        TestCase.run("收藏配置：首次读取没有本地配置") {
            let fixture = try CollectionConfigurationFixture()
            defer { fixture.cleanup() }
            TestCase.expectNil(try fixture.store.load())
        }

        TestCase.run("收藏配置：保存后只读回标准化收藏夹") {
            let fixture = try CollectionConfigurationFixture()
            defer { fixture.cleanup() }
            try fixture.store.save(.init(apiURL: "https://collection.test/save", folder: "  阅读  "))
            TestCase.expectEqual(
                try fixture.store.load(),
                .init(apiURL: "https://collection.test/save", folder: "阅读")
            )
        }

        TestCase.run("收藏配置：重复保存以同目录替换旧文件") {
            let fixture = try CollectionConfigurationFixture()
            defer { fixture.cleanup() }
            try fixture.store.save(.init(apiURL: "https://collection.test/one", folder: nil))
            let originalInode = try fixture.inode()
            try fixture.store.save(.init(apiURL: "https://collection.test/two", folder: nil))
            TestCase.expectEqual(try fixture.store.load(), .init(apiURL: "https://collection.test/two", folder: nil))
            TestCase.expectEqual(try fixture.inode() == originalInode, false)
        }

        TestCase.run("收藏配置：清除只删除本地 collection 文件") {
            let fixture = try CollectionConfigurationFixture()
            defer { fixture.cleanup() }
            try fixture.store.save(.init(apiURL: "https://collection.test/save", folder: nil))
            try fixture.store.clear()
            TestCase.expectNil(try fixture.store.load())
            TestCase.expectEqual(FileManager.default.fileExists(atPath: fixture.directory.path), true)
        }

        TestCase.run("收藏配置：目录和文件分别收紧为 0700 与 0600") {
            let fixture = try CollectionConfigurationFixture()
            defer { fixture.cleanup() }
            try fixture.store.save(.init(apiURL: "https://collection.test/save", folder: nil))
            TestCase.expectEqual(try fixture.permissions(of: fixture.directory), 0o700)
            TestCase.expectEqual(try fixture.permissions(of: fixture.file), 0o600)
        }

        TestCase.run("收藏配置：符号链接、陌生所有者和宽松权限均被拒绝") {
            let symlinkFixture = try CollectionConfigurationFixture()
            defer { symlinkFixture.cleanup() }
            try FileManager.default.createSymbolicLink(atPath: symlinkFixture.directory.path, withDestinationPath: symlinkFixture.root.path)
            try symlinkFixture.expectSaveRejected()

            let foreignFixture = try CollectionConfigurationFixture(expectedUserID: getuid() &+ 1)
            defer { foreignFixture.cleanup() }
            try foreignFixture.expectSaveRejected()

            let permissionsFixture = try CollectionConfigurationFixture()
            defer { permissionsFixture.cleanup() }
            try FileManager.default.createDirectory(at: permissionsFixture.directory, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o755])
            try permissionsFixture.expectSaveRejected()
        }
    }
}

private struct CollectionConfigurationFixture {
    let root: URL
    let store: FileCollectionConfigurationStore

    init(expectedUserID: uid_t = getuid()) throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("collection-configuration-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        store = FileCollectionConfigurationStore(applicationSupportRoot: root, expectedUserID: expectedUserID)
    }

    var directory: URL { root.appendingPathComponent("Nexus", isDirectory: true) }
    var file: URL { directory.appendingPathComponent("collection.json") }

    func inode() throws -> ino_t {
        var info = stat()
        guard lstat(file.path, &info) == 0 else { throw CocoaError(.fileReadNoSuchFile) }
        return info.st_ino
    }

    func permissions(of url: URL) throws -> mode_t {
        var info = stat()
        guard lstat(url.path, &info) == 0 else { throw CocoaError(.fileReadNoSuchFile) }
        return info.st_mode & 0o777
    }

    func expectSaveRejected() throws {
        do {
            try store.save(.init(apiURL: "https://collection.test/save", folder: nil))
            throw CocoaError(.fileWriteNoPermission)
        } catch CollectionConfigurationStoreError.insecurePath {
            return
        }
    }

    func cleanup() {
        try? FileManager.default.removeItem(at: root)
    }
}
