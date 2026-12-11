import Foundation
import NotchUsageCore

@MainActor
enum PopupWorkspaceSettingsNavigationTests {
    static func run() {
        TestCase.run("设置侧栏分别列出 AI 平台、工具和功能入口") {
            sectionsAreGroupedByResponsibility()
        }
        TestCase.run("设置侧栏为连接类应用保留原生图标标识") {
            connectedApplicationsUseNativeIconIdentifiers()
        }
        TestCase.run("连接类应用使用固定的随包图标资源") {
            connectedApplicationsUseBundledIconAssets()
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
        TestCase.run("对话模型是独立的应用设置入口") {
            chatModelIsAnIndependentApplicationSetting()
        }
    }

    private static func sectionsAreGroupedByResponsibility() {
        let groups = PopupWorkspaceSettingsSidebarGroup.allCases
        let expectedSections: [[PopupWorkspaceSettingsSection]] = [
            [.display, .appearance, .support],
            [.codex, .chatModel, .workBuddy, .muse],
            [.tickTick, .calendar, .notion, .feishu, .cubox],
            [.collection, .notes]
        ]
        TestCase.expectEqual(
            PopupWorkspaceSettingsSection.sections(in: .featureEntries).map(\.rawValue),
            ["网页收藏", "笔记与会议纪要"]
        )
        TestCase.expectEqual(groups.map(\.rawValue), ["公共设置", "AI 平台", "工具", "功能入口"])
        TestCase.expectEqual(groups.map { PopupWorkspaceSettingsSection.sections(in: $0) }, expectedSections)
        for (group, sections) in zip(groups, expectedSections) {
            TestCase.expectEqual(sections.map(\.sidebarGroup), Array(repeating: group, count: sections.count))
        }
    }

    private static func connectedApplicationsUseNativeIconIdentifiers() {
        TestCase.expectEqual(PopupWorkspaceSettingsSection.codex.sidebarIcon, .application(.codex))
        TestCase.expectEqual(PopupWorkspaceSettingsSection.chatModel.sidebarIcon, .system("sparkles"))
        let museIconResource: String? = if case let .application(application) = PopupWorkspaceSettingsSection.muse.sidebarIcon {
            application.bundledIconResourceName
        } else {
            nil
        }
        TestCase.expectEqual(museIconResource, "muse")
        TestCase.expectEqual(PopupWorkspaceSettingsSection.tickTick.sidebarIcon, .application(.tickTick))
        TestCase.expectEqual(PopupWorkspaceSettingsSection.notion.sidebarIcon, .application(.notion))
        TestCase.expectEqual(PopupWorkspaceSettingsSection.collection.sidebarIcon, .system("bookmark"))
    }

    private static func connectedApplicationsUseBundledIconAssets() {
        TestCase.expectEqual(PopupWorkspaceSettingsConnectedApplication.codex.bundledIconResourceName, "codex")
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
    }

    private static func chatModelIsAnIndependentApplicationSetting() {
        TestCase.expectEqual(PopupWorkspaceSettingsSection.chatModel.rawValue, "对话模型")
        TestCase.expectEqual(
            PopupWorkspaceSettingsSection.chatModel.subtitle,
            "选择 DeepSeek、OpenAI（GPT）或配置兼容接口。"
        )
    }
}
