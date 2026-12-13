import Foundation
import NotchUsageCore

@MainActor
enum NexusUpdateTests {
    static func run() async {
        await TestCase.run("支持页检查更新以最新正式标签为准") {
            let checker = NexusUpdateChecker(transport: { path in
                guard path == "tags?per_page=100" else { throw URLError(.unsupportedURL) }
                return response(200, #"[{"name":"v1.6.0"},{"name":"v1.7.0"},{"name":"v2.0.0-rc.1"}]"#)
            })
            let state = try await checker.check(currentVersion: "1.7.0")
            TestCase.expectEqual(state, .upToDate)
        }

        await TestCase.run("支持页按数字比较版本并链接到有 DMG 的发布页") {
            let checker = NexusUpdateChecker(transport: { path in
                switch path {
                case "tags?per_page=100":
                    response(200, #"[{"name":"v1.9.0"},{"name":"v1.10.0"},{"name":"v2.0.0-beta"}]"#)
                case "releases/tags/v1.10.0":
                    response(200, #"{"tag_name":"v1.10.0","draft":false,"prerelease":false,"assets":[{"name":"Nexus-1.10.0.dmg","state":"uploaded"}]}"#)
                default:
                    response(404, "{}")
                }
            })
            let state = try await checker.check(currentVersion: "1.9.0")
            TestCase.expectEqual(state, .updateAvailable(
                version: "1.10.0", page: URL(string: "https://github.com/Lucas-Fong/Nexus/releases/tag/v1.10.0")!,
                hasDownload: true
            ))
        }

        await TestCase.run("只有正式标签、没有发布安装包时仍报告发现新版") {
            let checker = NexusUpdateChecker(transport: { path in
                path == "tags?per_page=100" ? response(200, #"[{"name":"v1.7.0"}]"#) : response(404, "{}")
            })
            let state = try await checker.check(currentVersion: "1.6.0")
            TestCase.expectEqual(state, .updateAvailable(
                version: "1.7.0", page: URL(string: "https://github.com/Lucas-Fong/Nexus/tree/v1.7.0")!,
                hasDownload: false
            ))
        }

        await TestCase.run("私有发布记录没有访问权限时不会误报已是最新") {
            let checker = NexusUpdateChecker(transport: { _ in response(404, "{}") })
            do {
                _ = try await checker.check(currentVersion: "1.7.0")
                TestCase.expectEqual(true, false)
            } catch {
                TestCase.expectEqual(error as? NexusUpdateError, .accessRequired)
            }
        }

        await TestCase.run("只存在预发行标签时不会误报已是最新") {
            let checker = NexusUpdateChecker(transport: { _ in response(200, #"[{"name":"v2.0.0-beta"}]"#) })
            do {
                _ = try await checker.check(currentVersion: "1.7.0")
                TestCase.expectEqual(true, false)
            } catch {
                TestCase.expectEqual(error as? NexusUpdateError, .unavailable)
            }
        }
    }

    private nonisolated static func response(_ statusCode: Int, _ body: String) -> (statusCode: Int, data: Data) {
        (statusCode, Data(body.utf8))
    }
}
