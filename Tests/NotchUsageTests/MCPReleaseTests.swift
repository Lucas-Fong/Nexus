import Foundation

@MainActor
enum MCPReleaseTests {
    static func run() {
        TestCase.run("release metadata removes OAuth callback and documents Open API token setup") {
            try validatesMetadataAndReadme()
        }
    }

    private static func validatesMetadataAndReadme() throws {
        let infoURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("Resources/Info.plist")
        let readmeURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent("README.md")
        let infoData = try Data(contentsOf: infoURL)
        let info = try PropertyListSerialization.propertyList(from: infoData, format: nil) as? [String: Any]
        let urlTypes = info?["CFBundleURLTypes"] as? [[String: Any]] ?? []
        let schemes = urlTypes.flatMap { $0["CFBundleURLSchemes"] as? [String] ?? [] }
        let readme = try String(contentsOf: readmeURL, encoding: .utf8)

        TestCase.expectEqual(schemes.contains("codexnotch"), false)
        TestCase.expectEqual(readme.contains("https://api.dida365.com/open/v1"), true)
        TestCase.expectEqual(readme.contains("https://mcp.dida365.com"), false)
        TestCase.expectEqual(readme.contains("头像 → 设置 → 账户与安全 → API Token"), true)
        TestCase.expectEqual(readme.localizedCaseInsensitiveContains("Client Secret"), false)
        TestCase.expectEqual(readme.localizedCaseInsensitiveContains("OAuth"), false)
        TestCase.expectEqual(info?["LSUIElement"] as? Bool, false)
    }
}
