import Darwin
import Foundation
import NotchUsageCore

@MainActor
enum NotionMeetingNotesDatabaseDiscovererTests {
    static func run() async {
        TestCase.run("Notion 会议纪要：独立配置只保存会议目标，不触碰收藏配置") {
            let fixture = try NotionMeetingNotesDatabaseFixture()
            defer { fixture.cleanup() }
            try fixture.writeCollectionSentinel()
            let configuration = NotionMeetingNotesConfiguration(
                token: "meeting-token-for-test",
                dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
                dataSourceTitle: "会议记录",
                titleProperty: "会议名称"
            )

            try fixture.store.save(configuration)

            TestCase.expectEqual(try fixture.store.load(), configuration)
            TestCase.expectEqual(try Data(contentsOf: fixture.collectionFile), Data("collection-sentinel".utf8))
            TestCase.expectEqual(try fixture.permissions(of: fixture.meetingFile), 0o600)
        }

        TestCase.run("Notion 配置拆分：修改会议纪要时保留旧笔记去向，清除笔记不会重新继承") {
            let fixture = try NotionMeetingNotesDatabaseFixture()
            defer { fixture.cleanup() }
            let notes = FileNotionMeetingNotesConfigurationStore(applicationSupportRoot: fixture.root, destination: .note)
            let prior = NotionMeetingNotesConfiguration(
                token: "test-token", dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
                dataSourceTitle: "旧数据库", titleProperty: "名称"
            )
            let meeting = NotionMeetingNotesConfiguration(
                token: "meeting-token", dataSourceID: "46d5deb1-8dee-4003-a60a-2fd8921ed3c2",
                dataSourceTitle: "会议纪要", titleProperty: "主题"
            )
            try fixture.writeLegacyConfiguration(prior)
            TestCase.expectEqual(try notes.load(), prior)
            try fixture.store.save(meeting)
            TestCase.expectEqual(try notes.load(), prior)
            TestCase.expectEqual(try fixture.store.load(), meeting)
            try notes.clear()
            TestCase.expectEqual(try notes.load().isReady, false)
            TestCase.expectEqual(try fixture.store.load(), meeting)
        }

        TestCase.run("Notion 配置拆分：清除旧会议纪要时保留笔记，新安装独立配置") {
            let fixture = try NotionMeetingNotesDatabaseFixture()
            defer { fixture.cleanup() }
            let notes = FileNotionMeetingNotesConfigurationStore(applicationSupportRoot: fixture.root, destination: .note)
            let meeting = NotionMeetingNotesConfiguration(
                token: "test-token", dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
                dataSourceTitle: "会议纪要", titleProperty: "名称"
            )
            let fresh = try NotionMeetingNotesDatabaseFixture()
            defer { fresh.cleanup() }
            try fresh.store.save(meeting)
            let freshNotes = FileNotionMeetingNotesConfigurationStore(applicationSupportRoot: fresh.root, destination: .note)
            TestCase.expectEqual(try freshNotes.load().isReady, false)

            try fixture.writeLegacyConfiguration(meeting)
            try fixture.store.clear()
            TestCase.expectEqual(try fixture.store.load().isReady, false)
            TestCase.expectEqual(try notes.load(), meeting)
            let independent = NotionMeetingNotesConfiguration(
                token: "note-token", dataSourceID: "46d5deb1-8dee-4003-a60a-2fd8921ed3c2",
                dataSourceTitle: "笔记", titleProperty: "名称"
            )
            try notes.save(independent)
            try fixture.store.save(meeting)
            TestCase.expectEqual(try notes.load(), independent)
            TestCase.expectEqual(try fixture.store.load(), meeting)
        }

        await TestCase.run("Notion 会议纪要：有标题字段的数据源可被选择，无标题字段的结果被排除") {
            let transport = MeetingNotesDatabaseTransport(responses: [
                .json([
                    "results": [
                        [
                            "object": "data_source",
                            "id": "3d21ae8d-910d-425e-a983-d8ee152c283a",
                            "title": [["plain_text": "会议记录"]],
                            "properties": ["会议名称": ["type": "title"]]
                        ],
                        [
                            "object": "data_source",
                            "id": "46d5deb1-8dee-4003-a60a-2fd8921ed3c2",
                            "title": [["plain_text": "没有标题字段"]],
                            "properties": ["链接": ["type": "url"]]
                        ],
                        [
                            "object": "page",
                            "id": "53d0f652-e743-4d74-bd8d-6be6c4818ae2",
                            "title": [["plain_text": "普通页面"]],
                            "properties": ["Name": ["type": "title"]]
                        ]
                    ]
                ])
            ])
            let discoverer = NotionMeetingNotesDatabaseDiscoverer(transport: transport)

            let choices = try await discoverer.discover(accessToken: "meeting-token-for-test")

            TestCase.expectEqual(choices, [
                .init(
                    dataSourceID: "3d21ae8d-910d-425e-a983-d8ee152c283a",
                    title: "会议记录",
                    titleProperty: "会议名称"
                )
            ])
            let request = await transport.requests.first
            TestCase.expectEqual(request?.url?.path, "/v1/search")
            TestCase.expectEqual(request?.httpMethod, "POST")
            let body = try requestBody(request)
            TestCase.expectEqual(body["filter"] as? [String: String], ["property": "object", "value": "data_source"])
        }
    }

    private static func requestBody(_ request: URLRequest?) throws -> [String: Any] {
        guard let body = request?.httpBody,
              let object = try JSONSerialization.jsonObject(with: body) as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return object
    }
}

private struct NotionMeetingNotesDatabaseFixture {
    let root: URL
    let store: FileNotionMeetingNotesConfigurationStore

    init() throws {
        root = FileManager.default.temporaryDirectory
            .appendingPathComponent("notion-meeting-notes-test-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(
            at: root,
            withIntermediateDirectories: false,
            attributes: [.posixPermissions: 0o700]
        )
        store = FileNotionMeetingNotesConfigurationStore(applicationSupportRoot: root)
    }

    var directory: URL { root.appendingPathComponent("Nexus", isDirectory: true) }
    var meetingFile: URL { directory.appendingPathComponent("notion-meeting-notes.json") }
    var collectionFile: URL { directory.appendingPathComponent("notion-collection.json") }

    func writeLegacyConfiguration(_ configuration: NotionMeetingNotesConfiguration) throws {
        try FileManager.default.createDirectory(
            at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700]
        )
        try JSONEncoder().encode(configuration).write(to: meetingFile, options: .atomic)
        guard chmod(meetingFile.path, 0o600) == 0 else { throw CocoaError(.fileWriteNoPermission) }
    }

    func writeCollectionSentinel() throws {
        try FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.posixPermissions: 0o700]
        )
        try Data("collection-sentinel".utf8).write(to: collectionFile, options: .atomic)
        guard chmod(collectionFile.path, 0o600) == 0 else { throw CocoaError(.fileWriteNoPermission) }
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

private actor MeetingNotesDatabaseTransport: NotionHTTPTransport {
    enum Response: Sendable {
        case json([String: MeetingNotesDatabaseTestValue])
    }

    private var remaining: [Response]
    private(set) var requests: [URLRequest] = []

    init(responses: [Response]) {
        remaining = responses
    }

    func send(_ request: URLRequest) async throws -> NotionHTTPResponse {
        requests.append(request)
        guard !remaining.isEmpty else { throw NotionDataSourceDiscoveryError.transportFailed }
        switch remaining.removeFirst() {
        case let .json(object):
            return .init(statusCode: 200, body: try JSONSerialization.data(withJSONObject: object.mapValues(\.value)))
        }
    }
}

private enum MeetingNotesDatabaseTestValue: Sendable {
    case string(String)
    case dictionary([String: MeetingNotesDatabaseTestValue])
    case array([MeetingNotesDatabaseTestValue])

    var value: Any {
        switch self {
        case let .string(value): value
        case let .dictionary(value): value.mapValues(\.value)
        case let .array(value): value.map(\.value)
        }
    }

    static func make(_ value: Any) -> MeetingNotesDatabaseTestValue {
        if let text = value as? String { return .string(text) }
        if let dictionary = value as? [String: Any] { return .dictionary(dictionary.mapValues(make)) }
        if let array = value as? [Any] { return .array(array.map(make)) }
        return .string("")
    }
}

private extension MeetingNotesDatabaseTransport.Response {
    static func json(_ object: [String: Any]) -> Self {
        .json(object.mapValues(MeetingNotesDatabaseTestValue.make))
    }
}
