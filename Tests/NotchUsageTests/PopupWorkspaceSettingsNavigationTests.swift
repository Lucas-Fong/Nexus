import Foundation
import NotchUsageCore

@MainActor
enum PopupWorkspaceSettingsNavigationTests {
    static func run() {
        TestCase.run("配置窗口首次打开时按目标屏幕可用区域居中，即使初始坐标在另一屏内") {
            let primary = CGRect(x: 0, y: 0, width: 1440, height: 870)
            let external = CGRect(x: -1920, y: 54, width: 1920, height: 1000)
            let frame = PopupWorkspaceSettingsWindowLayout.frame(
                for: CGRect(x: 0, y: 0, width: 800, height: 628),
                isFirstPresentation: true,
                visibleFrames: [primary, external],
                targetVisibleFrame: external
            )
            TestCase.expectEqual(frame, CGRect(x: -1360, y: 240, width: 800, height: 628))
        }
        TestCase.run("配置窗口重复唤起保留另一屏上的手动位置和尺寸") {
            let primary = CGRect(x: 0, y: 40, width: 1440, height: 830)
            let external = CGRect(x: 1440, y: 0, width: 1920, height: 1050)
            let moved = CGRect(x: 1560, y: 100, width: 960, height: 720)
            TestCase.expectEqual(PopupWorkspaceSettingsWindowLayout.frame(
                for: moved,
                isFirstPresentation: false,
                visibleFrames: [primary, external],
                targetVisibleFrame: primary
            ), moved)
        }
        TestCase.run("原屏幕断开或配置窗口部分越界时重新居中，尺寸超出时缩至可见范围") {
            let visible = CGRect(x: 0, y: 40, width: 1440, height: 830)
            func reposition(_ frame: CGRect) -> CGRect {
                PopupWorkspaceSettingsWindowLayout.frame(
                    for: frame,
                    isFirstPresentation: false,
                    visibleFrames: [visible],
                    targetVisibleFrame: visible
                )
            }
            let centered = CGRect(x: 320, y: 141, width: 800, height: 628)
            TestCase.expectEqual(reposition(CGRect(x: -1800, y: 150, width: 800, height: 628)), centered)
            TestCase.expectEqual(reposition(CGRect(x: 550, y: 39, width: 800, height: 628)), centered)
            TestCase.expectEqual(reposition(CGRect(x: 1500, y: 0, width: 1800, height: 1000)), visible)
            TestCase.expectEqual(reposition(visible), visible)
        }
        TestCase.run("小屏高度不足时只缩短配置窗口，保留原宽度并水平居中") {
            let visible = CGRect(x: 0, y: 48, width: 1024, height: 492)
            let frame = PopupWorkspaceSettingsWindowLayout.frame(
                for: CGRect(x: 1520, y: 100, width: 800, height: 628),
                isFirstPresentation: false,
                visibleFrames: [visible],
                targetVisibleFrame: visible
            )
            TestCase.expectEqual(frame, CGRect(x: 112, y: 48, width: 800, height: 492))
        }
        TestCase.run("设置侧栏分别列出 AI 平台、工具和功能入口") {
            sectionsAreGroupedByResponsibility()
        }
        TestCase.run("Codex 本地连接标明四种状态，未启用和检测中禁止再次测试，失败后可重试") {
            let failure = CodexConnectionState.unavailable("未找到 Codex CLI")
            let states: [CodexConnectionState] = [.disabled, .checking, .connected, failure]
            TestCase.expectEqual(states.map(\.title), ["未启用", "检测中", "已连接", "检测失败"])
            TestCase.expectEqual(states.map(\.canTest), [false, false, true, true])
            TestCase.expectEqual(failure.detail.contains("未找到 Codex CLI"), true)
            TestCase.expectEqual(CodexConnectionState.connected.detail.contains("额度"), true)
        }
        TestCase.run("Codex 输入框摘要区分隐藏、关闭和对话排序，切换显示后保留新任务设置") {
            var preferences = PopupWorkspacePreferences(
                museComposerEnabled: true, naviComposerEnabled: true,
                codexDefaultDirectoryPath: "/fixture/项目目录", codexDefaultModel: "fixture-model"
            )
            TestCase.expectEqual(preferences.codexComposerSummary.contains("发起 Codex 对话"), true)
            preferences.codexUsageEnabled = false
            TestCase.expectEqual(preferences.codexComposerSummary.contains("显示 Codex 后生效"), true)
            let restored = try JSONDecoder().decode(
                PopupWorkspacePreferences.self, from: JSONEncoder().encode(preferences)
            )
            TestCase.expectEqual(restored.codexUsageEnabled, false)
            TestCase.expectEqual(restored.codexComposerEnabled, true)
            TestCase.expectEqual(restored.codexDefaultModel, "fixture-model")
            TestCase.expectEqual(restored.codexDefaultDirectoryURL.path, "/fixture/项目目录")

            preferences.codexUsageEnabled = true
            preferences.moveConversation(.codex, by: Int.max)
            TestCase.expectEqual(preferences.visibleConversationSources.contains(.codex), false)
            TestCase.expectEqual(preferences.codexComposerSummary.contains("排入前 3 位"), true)
            preferences.codexComposerEnabled = false
            TestCase.expectEqual(preferences.codexComposerSummary.contains("查看额度"), true)
            TestCase.expectEqual(preferences.showsCodexSummary, true)
        }
        TestCase.run("Codex 默认模型摘要区分未加载、读取失败和模型已从列表移除") {
            let id = "fixture-" + String(repeating: "long-model-name-", count: 10)
            let pending = WorkspaceModelSelection(id: id, options: nil)
            TestCase.expectEqual(pending.label, id)
            TestCase.expectEqual(pending.isUnavailable, false)
            TestCase.expectEqual(pending.status(isLoading: true, failed: false), "读取中")
            TestCase.expectEqual(pending.status(isLoading: false, failed: true), "读取失败")
            let missing = WorkspaceModelSelection(id: id, options: [])
            TestCase.expectEqual(missing.label, id)
            TestCase.expectEqual(missing.isUnavailable, true)
            TestCase.expectEqual(missing.status(isLoading: false, failed: false), "当前不可用")
            let automatic = WorkspaceModelSelection(id: nil, options: [])
            TestCase.expectNil(automatic.label)
            TestCase.expectEqual(automatic.isUnavailable, false)
            TestCase.expectEqual(automatic.status(isLoading: false, failed: false), "暂无模型")
        }
        TestCase.run("笔记只显示一个入口，新名称和三个旧名称均可跳转并且只匹配该页") {
            let notes = PopupWorkspaceSettingsSection.notes
            TestCase.expectEqual(notes.rawValue, "笔记")
            TestCase.expectEqual(notes.sidebarSummary, "含速记、纪要")
            TestCase.expectEqual(notes.sidebarSummary?.contains("速记"), true)
            TestCase.expectEqual(notes.subtitle.contains("速记"), true)
            TestCase.expectEqual(notes.sidebarIcon, .system("note.text"))
            TestCase.expectEqual(PopupWorkspaceSettingsSection.allCases.filter { $0 == notes }.count, 1)
            for title in ["笔记", "速记", "笔记与会议纪要", "笔记和会议纪要"] {
                TestCase.expectEqual(PopupWorkspaceSettingsSection(rawValue: title), notes)
                TestCase.expectEqual(PopupWorkspaceSettingsSection.sections(matching: title), [.notes])
            }
            for query in ["含速记、纪要", "含速记", "纪要", " 保存速记 ", "速记保存去向", "速记快捷键", "新建笔记", "会议纪要", "全局快捷键"] {
                TestCase.expectEqual(PopupWorkspaceSettingsSection.sections(matching: query), [.notes])
            }
            TestCase.expectEqual(PopupWorkspaceSettingsSection.sections(in: .tools, matching: "速记"), [])
            TestCase.expectEqual(PopupWorkspaceSettingsSection.sections(matching: "不存在的设置"), [])
            TestCase.expectEqual(PopupWorkspaceSettingsSection.sections(matching: "  "), PopupWorkspaceSettingsSection.allCases)
            TestCase.expectEqual(PopupWorkspaceSettingsSection.sections(matching: "flomo"), [.flomo])
        }
        TestCase.run("统一入口中速记和笔记的服务选择各自跳转，工作台保留快捷入口") {
            TestCase.expectEqual(QuickCaptureDestination.allCases.map(\.settings), [.flomo, .notion, .feishu, .obsidian])
            TestCase.expectEqual(WorkspaceNotesProvider.allCases.map(\.settings), [.notion, .obsidian, .feishu])
            let imagePrompt = FlomoQuickCaptureError.imagesUnsupported.errorDescription
            TestCase.expectEqual(imagePrompt?.contains(PopupWorkspaceSettingsSection.notes.rawValue), true)
            TestCase.expectEqual(imagePrompt?.contains("「笔记」"), true)
            TestCase.expectEqual(imagePrompt?.contains("Notion、飞书或 Obsidian"), true)
            for provider in QuickCaptureDestination.allCases {
                TestCase.expectEqual(provider.settings.rawValue, provider.rawValue)
            }
            for provider in WorkspaceNotesProvider.allCases {
                TestCase.expectEqual(provider.settings.rawValue, provider.title)
            }
            TestCase.expectEqual(WorkspaceCardSection.quickCapture.title, "快捷入口")
            TestCase.expectEqual(WorkspaceCardSection.quickCapture.isVisible(in: .default), true)
        }
        TestCase.run("笔记去向摘要按服务显示，Notion 的两个目标分别判断是否配置完整") {
            let ready = NotionMeetingNotesConfiguration(
                token: "fixture-token", dataSourceID: "11111111-2222-3333-4444-555555555555",
                dataSourceTitle: "项目资料", titleProperty: "标题"
            )
            let incomplete = NotionMeetingNotesConfiguration(dataSourceTitle: "尚未授权的数据库")
            let notes = WorkspaceNotesDestinationSummary(notionNote: ready, notionMeeting: incomplete)
            TestCase.expectEqual(notes.service, .notion)
            TestCase.expectEqual(notes.note, "项目资料")
            TestCase.expectNil(notes.meetingRecord)
            let meetings = WorkspaceNotesDestinationSummary(notionNote: nil, notionMeeting: ready)
            TestCase.expectNil(meetings.note)
            TestCase.expectEqual(meetings.meetingRecord, "项目资料")
        }
        TestCase.run("Obsidian 去向保留长目录名，根目录仅显示仓库名") {
            let longName = String(repeating: "项目周会记录", count: 12)
            let configuration = ObsidianCollectionConfiguration(vaultPath: "/fixture/工作",
                                                                noteFolder: "", meetingFolder: longName)
            let summary = WorkspaceNotesDestinationSummary(obsidian: configuration)
            TestCase.expectEqual(summary.service, .obsidian)
            TestCase.expectEqual(summary.note, "工作")
            TestCase.expectEqual(summary.meetingRecord, "工作 / \(longName)")
            TestCase.expectNil(WorkspaceNotesDestinationSummary(obsidian: nil).note)
        }
        TestCase.run("飞书笔记去向兼容共用文件夹，无文件夹名时不显示资源链接") {
            let configuration = FeishuConfiguration(
                appID: "cli_fixture", appSecret: "fixture", tableURL: "",
                folderURL: "https://team.feishu.cn/drive/folder/fld123"
            )
            let summary = WorkspaceNotesDestinationSummary(feishu: configuration)
            TestCase.expectEqual(summary.service, .feishu)
            TestCase.expectEqual(summary.note, "已设置文件夹")
            TestCase.expectEqual(summary.meetingRecord, summary.note)
            TestCase.expectNil(WorkspaceNotesDestinationSummary(feishu: nil).meetingRecord)
        }
        TestCase.run("设置侧栏为连接类应用保留原生图标标识") {
            connectedApplicationsUseNativeIconIdentifiers()
        }
        TestCase.run("连接类应用使用固定的随包图标资源") {
            connectedApplicationsUseBundledIconAssets()
        }
        TestCase.run("应用权限可从公共设置独立打开") {
            TestCase.expectEqual(PopupWorkspaceSettingsSection.permissions.sidebarGroup, .common)
            TestCase.expectEqual(PopupWorkspaceSettingsSection.permissions.rawValue, "应用权限")
        }
        TestCase.run("CodeBuddy 入口显示 CLI 名称与品牌图标") {
            TestCase.expectEqual(PopupWorkspaceSettingsSection.workBuddy.rawValue, "CodeBuddy")
            let icon = PopupWorkspaceSettingsSection.workBuddy.sidebarIcon
            let resourceName: String? = if case let .application(application) = icon {
                application.bundledIconResourceName
            } else {
                nil
            }
            TestCase.expectEqual(resourceName, "codebuddy")
        }
        TestCase.run("基础模型只在公共设置中出现，不占用对话和字号入口") {
            TestCase.expectEqual(PopupWorkspaceSettingsSection.sharedModel.rawValue, "基础模型")
            TestCase.expectEqual(PopupWorkspaceSettingsSection(rawValue: "对话模型"), nil)
            TestCase.expectEqual(WorkspaceTranscriptSource.allCases.map(\.settingsSection),
                                 PopupWorkspaceSettingsSection.sections(in: .aiPlatforms))
            TestCase.expectEqual(WorkspaceFontApplication.allCases.map(\.settingsSection).contains(.sharedModel), false)
            TestCase.expectEqual(CollectionDropPresentation(.taskInputUnavailable).title, "请先配置基础模型并连接滴答清单")
        }
    }

    private static func sectionsAreGroupedByResponsibility() {
        let groups = PopupWorkspaceSettingsSidebarGroup.allCases
        let expectedSections: [[PopupWorkspaceSettingsSection]] = [
            [.display, .appearance, .sharedModel, .permissions, .support],
            [.codex, .workBuddy, .muse, .dsh, .navi],
            [.tickTick, .calendar, .notion, .obsidian, .feishu, .flomo, .cubox],
            [.paste, .collection, .notes]
        ]
        TestCase.expectEqual(
            PopupWorkspaceSettingsSection.sections(in: .featureEntries).map(\.rawValue),
            ["粘贴", "网页收藏", "笔记"]
        )
        TestCase.expectEqual(groups.map(\.rawValue), ["公共设置", "AI 平台", "工具", "功能入口"])
        TestCase.expectEqual(groups.map { PopupWorkspaceSettingsSection.sections(in: $0) }, expectedSections)
        for (group, sections) in zip(groups, expectedSections) {
            TestCase.expectEqual(sections.map(\.sidebarGroup), Array(repeating: group, count: sections.count))
        }
    }

    private static func connectedApplicationsUseNativeIconIdentifiers() {
        TestCase.expectEqual(PopupWorkspaceSettingsSection.codex.sidebarIcon, .application(.codex))
        TestCase.expectEqual(PopupWorkspaceSettingsSection.dsh.sidebarIcon, .application(.dsh))
        TestCase.expectEqual(PopupWorkspaceSettingsSection.sharedModel.sidebarIcon, .system("sparkles"))
        let museIconResource: String? = if case let .application(application) = PopupWorkspaceSettingsSection.muse.sidebarIcon {
            application.bundledIconResourceName
        } else {
            nil
        }
        TestCase.expectEqual(museIconResource, "muse")
        TestCase.expectEqual(PopupWorkspaceSettingsSection.navi.sidebarIcon, .application(.navi))
        TestCase.expectEqual(PopupWorkspaceSettingsConnectedApplication.navi.bundledIconResourceName, "navi")
        TestCase.expectEqual(PopupWorkspaceSettingsSection.tickTick.sidebarIcon, .application(.tickTick))
        TestCase.expectEqual(PopupWorkspaceSettingsSection.obsidian.sidebarIcon, .application(.obsidian))
        TestCase.expectEqual(PopupWorkspaceSettingsSection.notion.sidebarIcon, .application(.notion))
        TestCase.expectEqual(PopupWorkspaceSettingsSection.collection.sidebarIcon, .system("bookmark"))
    }

    private static func connectedApplicationsUseBundledIconAssets() {
        TestCase.expectEqual(PopupWorkspaceSettingsConnectedApplication.codex.bundledIconResourceName, "codex")
        TestCase.expectEqual(PopupWorkspaceSettingsConnectedApplication.dsh.bundledIconResourceName, "dsh")
        TestCase.expectEqual(PopupWorkspaceSettingsConnectedApplication.codeBuddy.bundledIconResourceName, "codebuddy")
        TestCase.expectEqual(PopupWorkspaceSettingsConnectedApplication.tickTick.bundledIconResourceName, "ticktick")
        TestCase.expectEqual(PopupWorkspaceSettingsConnectedApplication.notion.bundledIconResourceName, "notion")
        let cuboxIconResource: String? = if case let .application(application) = PopupWorkspaceSettingsSection.cubox.sidebarIcon {
            application.bundledIconResourceName
        } else {
            nil
        }
        TestCase.expectEqual(cuboxIconResource, "cubox")
        let feishuIconResource: String? = if case let .application(application) = PopupWorkspaceSettingsSection.feishu.sidebarIcon {
            application.bundledIconResourceName
        } else {
            nil
        }
        TestCase.expectEqual(feishuIconResource, "feishu")
        let flomoIconResource: String? = if case let .application(application) = PopupWorkspaceSettingsSection.flomo.sidebarIcon {
            application.bundledIconResourceName
        } else {
            nil
        }
        TestCase.expectEqual(flomoIconResource, "flomo")
    }
}
