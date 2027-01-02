import Foundation
import NotchUsageCore

@MainActor
enum WorkspaceApplicationOrderTests {
    static func run() {
        TestCase.run("开启 DSH 后进入可见的三个 AI 并保留被移到下方的应用") {
            var preferences = PopupWorkspacePreferences(museComposerEnabled: true)
            TestCase.expectEqual(preferences.visibleConversationSources, [.codex, .workBuddy, .muse])
            preferences.setDSHChatEnabled(true)
            let encoded = try JSONEncoder().encode(preferences)
            preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: encoded)
            TestCase.expectEqual(preferences.visibleConversationSources, [.codex, .workBuddy, .dsh])
            TestCase.expectEqual(preferences.workBuddyStatusEnabled, true)
            preferences.setDSHChatEnabled(false)
            TestCase.expectEqual(preferences.visibleConversationSources, [.codex, .workBuddy, .muse])
        }
        TestCase.run("四个 AI 已开启时仅显示前三个，重排后当前对话按可见顺序回退") {
            var preferences = PopupWorkspacePreferences(museComposerEnabled: true, naviComposerEnabled: true)
            TestCase.expectEqual(preferences.activeConversation(preferred: .navi), .codex)
            TestCase.expectEqual(preferences.visibleConversationSources, [.codex, .workBuddy, .muse])
            preferences.moveConversation(.navi, relativeTo: .workBuddy, after: true)
            TestCase.expectEqual(preferences.visibleConversationSources, [.codex, .workBuddy, .navi])
            TestCase.expectEqual(preferences.activeConversation(preferred: .navi), .navi)
            TestCase.expectEqual(preferences.canShowTranscript(.muse, preferred: .muse), false)
            preferences.workBuddyStatusEnabled = false
            TestCase.expectEqual(preferences.visibleConversationSources, [.codex, .navi, .muse])
            TestCase.expectEqual(preferences.conversationOrder, [.codex, .workBuddy, .navi, .muse, .dsh, .antigravity])
        }
        TestCase.run("缺少旧排序时补全两级顺序并保留其他偏好") {
            let data = Data(#"{"notchEnabled":true,"codexUsageEnabled":true,"tickTickTasksEnabled":false,"quickAddEnabled":true,"appearance":"dark"}"#.utf8)
            let preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: data)
            TestCase.expectEqual(preferences.sectionOrder, [.aiChat, .tickTick, .calendar, .quickCapture])
            TestCase.expectEqual(preferences.conversationOrder, [.codex, .workBuddy, .muse, .dsh, .navi, .antigravity])
            TestCase.expectEqual(preferences.appearance, .dark)
            TestCase.expectEqual(preferences.tickTickTasksEnabled, false)
        }
        TestCase.run("合并快捷入口时优先保留已保存的速记位置") {
            let data = Data(#"{"codexUsageEnabled":true,"tickTickTasksEnabled":true,"quickAddEnabled":true,"appearance":"system","calendarEnabled":true,"sectionOrder":["calendar","notion","tickTick","aiChat","quickCapture"]}"#.utf8)
            var preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: data)
            TestCase.expectEqual(preferences.sectionOrder, [.calendar, .tickTick, .aiChat, .quickCapture])
            let layout = NotchCardLayout.resolve(preferences: preferences, taskCount: 1, hasTickTickMessage: false)
            TestCase.expectEqual(layout.contentSections.last, .quickCapture)
            preferences.moveSection(.quickCapture, relativeTo: .calendar, after: false)
            let encoded = try JSONEncoder().encode(preferences)
            let restored = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: encoded)
            let reordered = NotchCardLayout.resolve(preferences: restored, taskCount: 1, hasTickTickMessage: false)
            TestCase.expectEqual(reordered.contentSections, [.quickCapture, .calendar, .tickTick, .aiChat])
            TestCase.expectEqual(reordered.cardHeight, layout.cardHeight)
        }
        TestCase.run("旧版散排跳过已下线的模型并保留可见 AI 位置和顺序") {
            let data = Data(#"{"codexUsageEnabled":true,"tickTickTasksEnabled":true,"quickAddEnabled":true,"appearance":"system","applicationOrder":["dsh","tickTick","muse","notion","codex","workBuddy"],"dshComposerEnabled":false,"museComposerEnabled":true}"#.utf8)
            let preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: data)
            TestCase.expectEqual(preferences.sectionOrder, [.tickTick, .aiChat, .quickCapture, .calendar])
            TestCase.expectEqual(preferences.conversationOrder, [.muse, .codex, .workBuddy, .dsh, .navi, .antigravity])
            TestCase.expectEqual(preferences.visibleConversationSources, [.muse, .codex, .workBuddy])
        }
        TestCase.run("一级区块和二级标签独立移动并在重载后生效") {
            let suite = "NexusTests.ApplicationOrder.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }

            var preferences = PopupWorkspacePreferences(museComposerEnabled: true)
            preferences.moveSection(.aiChat, relativeTo: .quickCapture, after: true)
            TestCase.expectEqual(preferences.visibleConversationSources, [.codex, .workBuddy, .muse])
            preferences.moveConversation(.muse, relativeTo: .codex, after: false)
            TestCase.expectEqual(preferences.workspaceCardSections, [.tickTick, .quickCapture, .aiChat])

            try UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults).save(preferences)
            let restored = try UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults).load()
            TestCase.expectEqual(restored.workspaceCardSections, [.tickTick, .quickCapture, .aiChat])
            TestCase.expectEqual(restored.conversationOrder, [.muse, .codex, .workBuddy, .dsh, .navi, .antigravity])
            TestCase.expectEqual(restored.visibleConversationSources, [.muse, .codex, .workBuddy])
        }
        TestCase.run("未知、重复和缺失的排序项可恢复且保留其他设置") {
            let data = Data(#"{"notchEnabled":false,"codexUsageEnabled":true,"tickTickTasksEnabled":false,"quickAddEnabled":true,"appearance":"dark","sectionOrder":["notion","future","notion"],"conversationOrder":["muse","future","muse"]}"#.utf8)
            let preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: data)
            TestCase.expectEqual(preferences.sectionOrder, [.quickCapture, .aiChat, .tickTick, .calendar])
            TestCase.expectEqual(preferences.conversationOrder, [.muse, .codex, .workBuddy, .dsh, .navi, .antigravity])
            TestCase.expectEqual(preferences.notchEnabled, false)
            TestCase.expectEqual(preferences.appearance, .dark)
            TestCase.expectEqual(preferences.quickAddEnabled, true)
        }
        TestCase.run("两级排序的上下移动均限制在同级首尾") {
            var preferences = PopupWorkspacePreferences()
            preferences.moveSection(.aiChat, by: -1)
            preferences.moveSection(.quickCapture, by: Int.max)
            preferences.moveConversation(.codex, by: Int.min)
            preferences.moveConversation(.antigravity, by: 1)
            TestCase.expectEqual(preferences.sectionOrder, [.aiChat, .tickTick, .calendar, .quickCapture])
            TestCase.expectEqual(preferences.conversationOrder, [.codex, .workBuddy, .muse, .dsh, .navi, .antigravity])
            preferences.moveSection(.tickTick, by: -1)
            preferences.moveConversation(.workBuddy, by: 1)
            TestCase.expectEqual(preferences.sectionOrder, [.tickTick, .aiChat, .calendar, .quickCapture])
            TestCase.expectEqual(preferences.conversationOrder, [.codex, .muse, .workBuddy, .dsh, .navi, .antigravity])
        }
        TestCase.run("开启 Navi 后显示入口，关闭后恢复现有 AI 的相对顺序") {
            var preferences = PopupWorkspacePreferences(museComposerEnabled: true)
            TestCase.expectEqual(preferences.naviComposerEnabled, false)
            preferences.setNaviComposerEnabled(true)
            TestCase.expectEqual(preferences.visibleConversationSources, [.codex, .workBuddy, .navi])
            let restored = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: JSONEncoder().encode(preferences))
            TestCase.expectEqual(restored.visibleConversationSources, [.codex, .workBuddy, .navi])
            preferences.setNaviComposerEnabled(false)
            TestCase.expectEqual(preferences.visibleConversationSources, [.codex, .workBuddy, .muse])
        }
        TestCase.run("重排非首位区块和 AI 标签保留卡片高度及 Notion 收藏状态空间") {
            var preferences = PopupWorkspacePreferences()
            let before = NotchCardLayout.resolve(preferences: preferences, taskCount: 2, hasTickTickMessage: false, collectionStatusRowCount: 1)
            preferences.moveSection(.quickCapture, by: -2)
            preferences.moveConversation(.workBuddy, by: -2)
            TestCase.expectEqual(preferences.workspaceCardSections, [.aiChat, .quickCapture, .tickTick])
            let after = NotchCardLayout.resolve(preferences: preferences, taskCount: 2, hasTickTickMessage: false, collectionStatusRowCount: 1)
            TestCase.expectEqual(after.cardHeight, before.cardHeight)
            TestCase.expectEqual(after.contentSections, [.aiChat, .quickCapture, .tickTick])
            TestCase.expectEqual(after.taskViewportHeight, 72)
            let withoutStatus = NotchCardLayout.resolve(preferences: preferences, taskCount: 2, hasTickTickMessage: false)
            TestCase.expectEqual(after.cardHeight - withoutStatus.cardHeight, 26)
        }
    }
}
