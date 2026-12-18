import Foundation
import NotchUsageCore

@MainActor
enum ObsidianNoteTests {
    static func run() async {
        TestCase.run("Obsidian 旧收藏配置保留原目录，并给笔记与会议纪要各自设置默认目录") {
            let old = Data(#"{"vaultPath":"/Users/example/Vault","folder":"阅读/归档"}"#.utf8)
            let configuration = try JSONDecoder().decode(ObsidianCollectionConfiguration.self, from: old)
            TestCase.expectEqual(configuration.folder, "阅读/归档")
            TestCase.expectEqual(configuration.folder(for: .note), "笔记")
            TestCase.expectEqual(configuration.folder(for: .meetingRecord), "会议纪要")
            let changed = ObsidianCollectionConfiguration(
                vaultPath: configuration.vaultPath, folder: configuration.folder, noteFolder: "", meetingFolder: "工作/会议"
            )
            TestCase.expectEqual(configuration.hasSameArticleDestination(as: changed), true)
            TestCase.expectEqual(configuration.hasSameArticleDestination(as: nil), false)
            TestCase.expectEqual(try JSONDecoder().decode(ObsidianCollectionConfiguration.self, from: JSONEncoder().encode(changed)), changed)
        }

        TestCase.run("选择 Obsidian 可独立显示笔记入口，并保留全局快捷键") {
            var prefs = PopupWorkspacePreferences(codexUsageEnabled: false)
            let shortcuts = NotionQuickActionShortcuts(meetingRecord: prefs.notionMeetingNotesShortcut, note: prefs.notionNoteShortcut)
            prefs.notesProvider = .obsidian
            let saved = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: JSONEncoder().encode(prefs))
            TestCase.expectEqual(saved.notesProvider, .obsidian)
            TestCase.expectEqual(saved.notesProvider.title, "Obsidian")
            TestCase.expectEqual(saved.showsWorkspaceNoteActions, true)
            TestCase.expectEqual(saved.notionMeetingNotesShortcut, shortcuts.meetingRecord)
            TestCase.expectEqual(saved.notionNoteShortcut, shortcuts.note)
        }

        await TestCase.run("Obsidian 笔记与会议纪要按目录分开写入，重复创建不覆盖，打开地址保留特殊字符") {
            let f = try Fixture()
            defer { f.clean() }
            let config = ObsidianCollectionConfiguration(
                vaultPath: f.vault.path, folder: "文章", noteFolder: "工作/笔记 & C++", meetingFolder: ""
            )
            try f.store.save(config)
            let note = try await f.create(.note, config)
            TestCase.expectEqual(note.fileURL.lastPathComponent, "笔记 · 2026-12-07 16.00.md")
            TestCase.expectEqual(note.fileURL.deletingLastPathComponent().path, f.vault.path + "/工作/笔记 & C++")
            TestCase.expectEqual(try Data(contentsOf: note.fileURL).isEmpty, true)
            guard let url = note.openURL, let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
                throw URLError(.badURL)
            }
            TestCase.expectEqual(parts.scheme, "obsidian")
            TestCase.expectEqual(parts.host, "open")
            TestCase.expectEqual(parts.queryItems?.first?.value, note.fileURL.path)
            TestCase.expectEqual(parts.queryItems?.last?.value, "tab")
            TestCase.expectEqual(url.absoluteString.contains("%2B%2B"), true)
            try Data("原笔记".utf8).write(to: note.fileURL)
            let next = try await f.create(.note, config)
            TestCase.expectEqual(next.fileURL.lastPathComponent, "笔记 · 2026-12-07 16.00 (2).md")
            TestCase.expectEqual(try String(contentsOf: note.fileURL, encoding: .utf8), "原笔记")
            let meeting = try await f.create(.meetingRecord, config)
            TestCase.expectEqual(meeting.fileURL.deletingLastPathComponent().path, f.vault.path)
            let text = try String(contentsOf: meeting.fileURL, encoding: .utf8)
            for value in ["时间：2026-12-07 16:00", "参会人", "## 讨论要点", "## 会议结论", "## 待办事项", "- [ ]"] {
                TestCase.expectEqual(text.contains(value), true)
            }
            TestCase.expectEqual(FileManager.default.fileExists(atPath: f.vault.appendingPathComponent("文章").path), false)
        }

        await TestCase.run("从日程创建 Obsidian 笔记与会议纪要，保留邀请内容和链接并转义嵌入") {
            let f = try Fixture()
            defer { f.clean() }
            let config = ObsidianCollectionConfiguration(vaultPath: f.vault.path)
            try f.store.save(config)
            let link = "https://work.weixin.qq.com/webapp/tm/Example?mc=123456789"
            let event = WorkspaceCalendarEvent(
                title: "评审 / 排期", start: f.date, end: f.date.addingTimeInterval(3600), isAllDay: false,
                url: URL(string: link), location: "协作厅", notes: "查看 ![[文档]] 和 https://example.com/agenda",
                calendarName: "项目日历", attendees: ["甲", "乙"]
            )
            let context = NotionCalendarPageContext(event: event, provider: .weCom, timeZone: f.zone)
            for action in NotionQuickActionShortcutTarget.allCases {
                let doc = try await f.create(action, config, context)
                TestCase.expectEqual(doc.fileURL.deletingLastPathComponent().lastPathComponent, config.folder(for: action))
                TestCase.expectEqual(doc.fileURL.lastPathComponent.hasSuffix("评审 排期.md"), true)
                let text = try String(contentsOf: doc.fileURL, encoding: .utf8)
                for value in ["# 评审 / 排期", "时间：2026-12-07 16:00 – 17:00", "项目日历", "地点：协作厅",
                              "参会人：甲、乙", "会议号：123456789", "[打开会议邀请](<\(link)>)", "https://example.com/agenda"] {
                    TestCase.expectEqual(text.contains(value) ? value : "缺少日程内容", value)
                }
                TestCase.expectEqual(text.contains("\n\n备注：查看"), true)
                TestCase.expectEqual(text.contains("![[文档]]"), false)
                TestCase.expectEqual(text.contains("## 笔记"), action == .note)
                TestCase.expectEqual(text.contains("## 会议结论"), action == .meetingRecord)
            }
        }

        await TestCase.run("Obsidian 目录失效或配置被移除时停止创建，不影响其他可用目录") {
            let f = try Fixture()
            defer { f.clean() }
            for folder in ["..", "/tmp", ".obsidian", "a/../../b"] {
                TestCase.expectNil(try? f.store.save(.init(vaultPath: f.vault.path, noteFolder: folder)))
                TestCase.expectNil(try? f.store.save(.init(vaultPath: f.vault.path, meetingFolder: folder)))
            }
            let config = ObsidianCollectionConfiguration(vaultPath: f.vault.path)
            try f.store.save(config)
            try FileManager.default.createSymbolicLink(at: f.vault.appendingPathComponent("笔记"), withDestinationURL: f.root)
            TestCase.expectNil(try? await f.create(.note, config))
            let meeting = try await f.create(.meetingRecord, config)
            try f.store.clear()
            TestCase.expectNil(try? await f.create(.meetingRecord, config))
            TestCase.expectEqual(try FileManager.default.contentsOfDirectory(atPath: meeting.fileURL.deletingLastPathComponent().path), [meeting.fileURL.lastPathComponent])
            TestCase.expectEqual(try FileManager.default.contentsOfDirectory(atPath: f.root.path).count, 2)
        }
    }

    private struct Fixture {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let date = ISO8601DateFormatter().date(from: "2026-12-07T08:00:00Z")!
        let zone = TimeZone(identifier: "Asia/Shanghai")!
        var vault: URL { root.appendingPathComponent("测试 Vault") }
        var store: FileObsidianCollectionStore { .init(applicationSupportRoot: root) }

        init() throws {
            try FileManager.default.createDirectory(at: vault.appendingPathComponent(".obsidian"), withIntermediateDirectories: true)
        }

        func create(
            _ action: NotionQuickActionShortcutTarget, _ config: ObsidianCollectionConfiguration,
            _ context: NotionCalendarPageContext? = nil
        ) async throws -> ObsidianNoteWriter.Document {
            try await ObsidianNoteWriter(store: store).create(action, configuration: config, calendarContext: context, date: date, timeZone: zone)
        }

        func clean() { try? FileManager.default.removeItem(at: root) }
    }
}
