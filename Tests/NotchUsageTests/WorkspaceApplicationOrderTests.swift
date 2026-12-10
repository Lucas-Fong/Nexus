import Foundation
import NotchUsageCore

@MainActor
enum WorkspaceApplicationOrderTests {
    static func run() {
        TestCase.run("四个 AI 已开启时仅显示前三个，重排后当前对话按可见顺序回退") {
            var preferences = PopupWorkspacePreferences(museComposerEnabled: true)
            TestCase.expectEqual(preferences.activeConversation(preferred: .muse), .codex)
            TestCase.expectEqual(preferences.visibleConversationSources, [.codex, .chatModel, .workBuddy])
            preferences.moveConversation(.muse, by: -1)
            TestCase.expectEqual(preferences.visibleConversationSources, [.codex, .chatModel, .muse])
            TestCase.expectEqual(preferences.activeConversation(preferred: .muse), .muse)
            TestCase.expectEqual(preferences.canShowTranscript(.workBuddy, preferred: .workBuddy), false)
            preferences.chatModelComposerEnabled = false
            TestCase.expectEqual(preferences.visibleConversationSources, [.codex, .muse, .workBuddy])
            TestCase.expectEqual(preferences.conversationOrder, [.codex, .chatModel, .muse, .workBuddy])
        }
        TestCase.run("缺少旧排序时补全两级顺序并保留其他偏好") {
            let data = Data(#"{"notchEnabled":true,"codexUsageEnabled":true,"tickTickTasksEnabled":false,"quickAddEnabled":true,"appearance":"dark"}"#.utf8)
            let preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: data)
            TestCase.expectEqual(preferences.sectionOrder, [.aiChat, .tickTick, .notion, .calendar, .quickCapture])
            TestCase.expectEqual(preferences.conversationOrder, [.codex, .chatModel, .workBuddy, .muse])
            TestCase.expectEqual(preferences.appearance, .dark)
            TestCase.expectEqual(preferences.tickTickTasksEnabled, false)
        }
        TestCase.run("现有工作台顺序会补上可见的速记区块") {
            let data = Data(#"{"codexUsageEnabled":true,"tickTickTasksEnabled":true,"quickAddEnabled":true,"appearance":"system","calendarEnabled":true,"sectionOrder":["calendar","tickTick","aiChat","notion"]}"#.utf8)
            var preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: data)
            TestCase.expectEqual(preferences.sectionOrder, [.calendar, .tickTick, .aiChat, .notion, .quickCapture])
            let layout = NotchCardLayout.resolve(preferences: preferences, taskCount: 1, hasTickTickMessage: false)
            TestCase.expectEqual(layout.contentSections.last, .quickCapture)
            preferences.moveSection(.quickCapture, relativeTo: .calendar, after: false)
            let encoded = try JSONEncoder().encode(preferences)
            let restored = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: encoded)
            let reordered = NotchCardLayout.resolve(preferences: restored, taskCount: 1, hasTickTickMessage: false)
            TestCase.expectEqual(reordered.contentSections, [.quickCapture, .calendar, .tickTick, .aiChat, .notion])
            TestCase.expectEqual(reordered.cardHeight, layout.cardHeight)
        }
        TestCase.run("旧版散排保留可见 AI 位置、隐藏模型和组内顺序") {
            let data = Data(#"{"codexUsageEnabled":true,"tickTickTasksEnabled":true,"quickAddEnabled":true,"appearance":"system","applicationOrder":["dsh","tickTick","muse","notion","codex","workBuddy"],"dshComposerEnabled":false,"museComposerEnabled":true}"#.utf8)
            let preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: data)
            TestCase.expectEqual(preferences.sectionOrder, [.tickTick, .aiChat, .notion, .calendar, .quickCapture])
            TestCase.expectEqual(preferences.conversationOrder, [.chatModel, .muse, .codex, .workBuddy])
            TestCase.expectEqual(preferences.visibleConversationSources, [.muse, .codex, .workBuddy])
        }
        TestCase.run("一级区块和二级标签独立移动并在重载后生效") {
            let suite = "NexusTests.ApplicationOrder.\(UUID().uuidString)"
            let defaults = UserDefaults(suiteName: suite)!
            defer { defaults.removePersistentDomain(forName: suite) }

            var preferences = PopupWorkspacePreferences(museComposerEnabled: true)
            preferences.moveSection(.aiChat, relativeTo: .notion, after: true)
            TestCase.expectEqual(preferences.visibleConversationSources, [.codex, .chatModel, .workBuddy])
            preferences.moveConversation(.muse, relativeTo: .codex, after: false)
            TestCase.expectEqual(preferences.workspaceCardSections, [.tickTick, .notion, .aiChat, .quickCapture])

            try UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults).save(preferences)
            let restored = try UserDefaultsPopupWorkspacePreferencesStore(defaults: defaults).load()
            TestCase.expectEqual(restored.workspaceCardSections, [.tickTick, .notion, .aiChat, .quickCapture])
            TestCase.expectEqual(restored.conversationOrder, [.muse, .codex, .chatModel, .workBuddy])
            TestCase.expectEqual(restored.visibleConversationSources, [.muse, .codex, .chatModel])
        }
        TestCase.run("未知、重复和缺失的排序项可恢复且保留其他设置") {
            let data = Data(#"{"notchEnabled":false,"codexUsageEnabled":true,"tickTickTasksEnabled":false,"quickAddEnabled":true,"appearance":"dark","sectionOrder":["notion","future","notion"],"conversationOrder":["muse","future","muse"]}"#.utf8)
            let preferences = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: data)
            TestCase.expectEqual(preferences.sectionOrder, [.notion, .aiChat, .tickTick, .calendar, .quickCapture])
            TestCase.expectEqual(preferences.conversationOrder, [.muse, .codex, .chatModel, .workBuddy])
            TestCase.expectEqual(preferences.notchEnabled, false)
            TestCase.expectEqual(preferences.appearance, .dark)
            TestCase.expectEqual(preferences.quickAddEnabled, true)
        }
        TestCase.run("两级排序的上下移动均限制在同级首尾") {
            var preferences = PopupWorkspacePreferences()
            preferences.moveSection(.aiChat, by: -1)
            preferences.moveSection(.quickCapture, by: Int.max)
            preferences.moveConversation(.codex, by: Int.min)
            preferences.moveConversation(.muse, by: 1)
            TestCase.expectEqual(preferences.sectionOrder, [.aiChat, .tickTick, .notion, .calendar, .quickCapture])
            TestCase.expectEqual(preferences.conversationOrder, [.codex, .chatModel, .workBuddy, .muse])
            preferences.moveSection(.tickTick, by: -1)
            preferences.moveConversation(.chatModel, by: 1)
            TestCase.expectEqual(preferences.sectionOrder, [.tickTick, .aiChat, .notion, .calendar, .quickCapture])
            TestCase.expectEqual(preferences.conversationOrder, [.codex, .workBuddy, .chatModel, .muse])
        }
        TestCase.run("重排非首位区块和 AI 标签保留卡片高度及 Notion 收藏状态空间") {
            var preferences = PopupWorkspacePreferences()
            let before = NotchCardLayout.resolve(preferences: preferences, taskCount: 2, hasTickTickMessage: false, hasCollectionStatus: true)
            preferences.moveSection(.notion, by: -1)
            preferences.moveConversation(.workBuddy, by: -2)
            TestCase.expectEqual(preferences.workspaceCardSections, [.aiChat, .notion, .tickTick, .quickCapture])
            let after = NotchCardLayout.resolve(preferences: preferences, taskCount: 2, hasTickTickMessage: false, hasCollectionStatus: true)
            TestCase.expectEqual(after.cardHeight, before.cardHeight)
            TestCase.expectEqual(after.contentSections, [.aiChat, .notion, .tickTick, .quickCapture])
            TestCase.expectEqual(after.taskViewportHeight, 72)
            let withoutStatus = NotchCardLayout.resolve(preferences: preferences, taskCount: 2, hasTickTickMessage: false)
            TestCase.expectEqual(after.cardHeight - withoutStatus.cardHeight, 26)
        }
    }
}
