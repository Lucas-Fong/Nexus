import NotchUsageCore

@MainActor
enum NotionNoteLaunchPresentationTests {
    static func run() {
        TestCase.run("Notion 笔记：仅配置或建页问题才引导到数据库设置") {
            TestCase.expectEqual(NotionNoteLaunchResult.notConfigured.requiresConfiguration, true)
            TestCase.expectEqual(NotionNoteLaunchResult.invalidConfiguration.requiresConfiguration, true)
            TestCase.expectEqual(NotionNoteLaunchResult.creationFailed.requiresConfiguration, true)
            TestCase.expectEqual(NotionNoteLaunchResult.opened.requiresConfiguration, false)
            TestCase.expectEqual(NotionNoteLaunchResult.openFailed.requiresConfiguration, false)
        }
    }
}
