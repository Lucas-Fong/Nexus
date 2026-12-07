import Foundation
import NotchUsageCore

@MainActor
enum NotionNoteLauncherTests {
    static func run() async {
        await TestCase.run("Notion 笔记：未配置或返回非法地址时不会调用打开器") {
            let store = InMemoryQuickNoteStore(configuration: .init())
            let opener = RecordingQuickNoteOpener()
            let launcher = NotionNoteLauncher(
                store: store,
                pageCreator: StubQuickNotePageCreator(result: .success(URL(string: "https://example.com/not-notion")!)),
                opener: opener.open,
                titleMaker: { _ in "笔记 · 测试" }
            )

            TestCase.expectEqual(await launcher.createAndOpenNote(), .notConfigured)
            TestCase.expectEqual(opener.openedURLs, [])

            store.configuration = noteConfiguration()
            TestCase.expectEqual(await launcher.createAndOpenNote(), .invalidConfiguration)
            TestCase.expectEqual(opener.openedURLs, [])
        }

        await TestCase.run("Notion 笔记：创建失败不会调用打开器") {
            let store = InMemoryQuickNoteStore(configuration: noteConfiguration())
            let opener = RecordingQuickNoteOpener()
            let launcher = NotionNoteLauncher(
                store: store,
                pageCreator: StubQuickNotePageCreator(result: .failure(.requestFailed)),
                opener: opener.open,
                titleMaker: { _ in "笔记 · 测试" }
            )

            TestCase.expectEqual(await launcher.createAndOpenNote(), .creationFailed)
            TestCase.expectEqual(opener.openedURLs, [])
        }

        await TestCase.run("Notion 笔记：有效页面只打开一次且打开失败不报告成功") {
            let store = InMemoryQuickNoteStore(configuration: noteConfiguration())
            let opener = RecordingQuickNoteOpener(canOpen: false)
            let pageURL = URL(string: "https://www.notion.so/Quick-Note-3d21ae8d910d425ea983d8ee152c283a")!
            let launcher = NotionNoteLauncher(
                store: store,
                pageCreator: StubQuickNotePageCreator(result: .success(pageURL)),
                opener: opener.open,
                titleMaker: { _ in "笔记 · 测试" }
            )

            TestCase.expectEqual(await launcher.createAndOpenNote(), .openFailed)
            TestCase.expectEqual(opener.openedURLs, [pageURL])
        }
    }

    private static func noteConfiguration() -> NotionMeetingNotesConfiguration {
        .init(
            token: "meeting-token-for-test",
            dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
            dataSourceTitle: "会议记录",
            titleProperty: "会议名称"
        )
    }
}

private final class InMemoryQuickNoteStore: NotionMeetingNotesConfigurationStoring, @unchecked Sendable {
    var configuration: NotionMeetingNotesConfiguration

    init(configuration: NotionMeetingNotesConfiguration) {
        self.configuration = configuration
    }

    func load() throws -> NotionMeetingNotesConfiguration { configuration }
    func save(_ configuration: NotionMeetingNotesConfiguration) throws { self.configuration = configuration }
    func clear() throws { configuration = .init() }
}

private struct StubQuickNotePageCreator: NotionNotePageCreating {
    let result: Result<URL, NotionMeetingNotesPageCreationError>

    func createPage(configuration: NotionMeetingNotesConfiguration, title: String, calendarContext: NotionCalendarPageContext?) async throws -> URL {
        try result.get()
    }
}

private final class RecordingQuickNoteOpener {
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
