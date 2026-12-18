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
            [.paste, .collection, .notes, .quickCapture]
        ]
        TestCase.expectEqual(
            PopupWorkspaceSettingsSection.sections(in: .featureEntries).map(\.rawValue),
            ["粘贴", "网页收藏", "笔记与会议纪要", "速记"]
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
