import Darwin
import Foundation
import NotchUsageCore

@MainActor
enum PicGoGitHubConfigurationTests {
    static func run() {
        TestCase.run("PicGo GitHub 配置：直接填写的参数生成标准 PicGo JSON") {
            let configuration = validConfiguration()
            TestCase.expectEqual(configuration.isValid, true)
            let data = try configuration.picGoJSONData()
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let picBed = object?["picBed"] as? [String: Any]
            let github = picBed?["github"] as? [String: Any]
            TestCase.expectEqual(picBed?["current"] as? String, "github")
            TestCase.expectEqual(github?["repo"] as? String, "owner/repository")
            TestCase.expectEqual(github?["branch"] as? String, "main")
            TestCase.expectEqual(github?["path"] as? String, "images")
            TestCase.expectEqual(github?["customUrl"] as? String, "https://images.example.com")
        }

        TestCase.run("PicGo GitHub 配置：拒绝缺失密钥、不合法仓库与非 HTTPS 自定义地址") {
            TestCase.expectEqual(validConfiguration(token: "").isValid, false)
            TestCase.expectEqual(validConfiguration(repository: "owner only").isValid, false)
            TestCase.expectEqual(validConfiguration(customURL: "http://images.example.com").isValid, false)
            TestCase.expectEqual(validConfiguration(directory: "../outside").isValid, false)
        }

        TestCase.run("PicGo GitHub 配置：运行时 JSON 是私有文件并可清除") {
            let fixture = try PicGoRuntimeFixture()
            defer { fixture.cleanup() }
            let runtimeURL = try fixture.store.write(validConfiguration())
            TestCase.expectEqual(runtimeURL.path.hasPrefix(fixture.root.path), true)
            TestCase.expectEqual(try fixture.permissions(of: runtimeURL), 0o600)
            let data = try Data(contentsOf: runtimeURL)
            let object = try JSONSerialization.jsonObject(with: data) as? [String: Any]
            let github = ((object?["picBed"] as? [String: Any])?["github"] as? [String: Any])
            TestCase.expectEqual(github?["repo"] as? String, "owner/repository")
            try fixture.store.clear()
            TestCase.expectEqual(FileManager.default.fileExists(atPath: runtimeURL.path), false)
        }
    }

    static func validConfiguration(
        token: String = "github-token-not-printed",
        repository: String = "owner/repository",
        branch: String = "main",
        directory: String = "images",
        customURL: String = "https://images.example.com"
    ) -> PicGoGitHubConfiguration {
        .init(
            token: token,
            repository: repository,
            branch: branch,
            directory: directory,
            customURL: customURL
        )
    }
}

private struct PicGoRuntimeFixture {
    let root: URL
    let store: PicGoRuntimeConfigurationStore

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("picgo-runtime-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        store = PicGoRuntimeConfigurationStore(applicationSupportRoot: root)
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
