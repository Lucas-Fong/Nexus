import Foundation
import NotchUsageCore

@MainActor
enum NotionMeetingNotesLauncherTests {
    static func run() async {
        await TestCase.run("Notion 会议纪要：未配置或创建返回非法地址时不会调用打开器") {
            let store = InMemoryMeetingNotesStore(configuration: .init())
            let opener = RecordingMeetingNotesOpener()
            let launcher = NotionMeetingNotesLauncher(
                store: store,
                pageCreator: StubMeetingNotesPageCreator(result: .success(URL(string: "https://example.com/not-notion")!)),
                opener: opener.open,
                titleMaker: { _ in "会议记录 · 测试" }
            )

            TestCase.expectEqual(await launcher.createAndOpenMeeting(), .notConfigured)
            TestCase.expectEqual(opener.openedURLs, [])

            store.configuration = meetingConfiguration()
            TestCase.expectEqual(await launcher.createAndOpenMeeting(), .invalidConfiguration)
            TestCase.expectEqual(opener.openedURLs, [])
        }

        await TestCase.run("Notion 会议纪要：创建成功但桌面端无法打开时不报告成功") {
            let store = InMemoryMeetingNotesStore(configuration: meetingConfiguration())
            let opener = RecordingMeetingNotesOpener(canOpen: false)
            let launcher = NotionMeetingNotesLauncher(
                store: store,
                pageCreator: StubMeetingNotesPageCreator(result: .success(URL(string: "https://www.notion.so/meeting-3d21ae8d910d425ea983d8ee152c283a")!)),
                opener: opener.open,
                titleMaker: { _ in "会议记录 · 2026-10-31 10:30" }
            )

            TestCase.expectEqual(await launcher.createAndOpenMeeting(), .openFailed)
            TestCase.expectEqual(opener.openedURLs.count, 1)
        }

        await TestCase.run("Notion 会议纪要：创建错误不会调用打开器") {
            let store = InMemoryMeetingNotesStore(configuration: meetingConfiguration())
            let opener = RecordingMeetingNotesOpener()
            let launcher = NotionMeetingNotesLauncher(
                store: store,
                pageCreator: StubMeetingNotesPageCreator(result: .failure(.requestFailed)),
                opener: opener.open,
                titleMaker: { _ in "会议记录 · 测试" }
            )

            TestCase.expectEqual(await launcher.createAndOpenMeeting(), .creationFailed)
            TestCase.expectEqual(opener.openedURLs, [])
        }
    }

    private static func meetingConfiguration() -> NotionMeetingNotesConfiguration {
        .init(
            token: "meeting-token-for-test",
            dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
            dataSourceTitle: "会议记录",
            titleProperty: "会议名称"
        )
    }
}

private final class InMemoryMeetingNotesStore: NotionMeetingNotesConfigurationStoring, @unchecked Sendable {
    var configuration: NotionMeetingNotesConfiguration

    init(configuration: NotionMeetingNotesConfiguration) {
        self.configuration = configuration
    }

    func load() throws -> NotionMeetingNotesConfiguration { configuration }
    func save(_ configuration: NotionMeetingNotesConfiguration) throws { self.configuration = configuration }
    func clear() throws { configuration = .init() }
}

private struct StubMeetingNotesPageCreator: NotionMeetingNotesPageCreating {
    let result: Result<URL, NotionMeetingNotesPageCreationError>

    func createPage(configuration: NotionMeetingNotesConfiguration, title: String, calendarContext: NotionCalendarPageContext?) async throws -> URL {
        try result.get()
    }
}

private final class RecordingMeetingNotesOpener {
    private let canOpen: Bool
    private(set) var openedURLs: [URL] = []

    init(canOpen: Bool = true) {
        self.canOpen = canOpen
    }

    func open(_ url: URL) -> Bool {
        openedURLs.append(url)
        return canOpen
    }
}
