import CoreGraphics
import NotchUsageCore

@MainActor
enum NotchCardLayoutTests {
    static func run() {
        TestCase.run("notch task viewport follows zero to three visible rows") {
            taskViewportFollowsVisibleRowLimit()
        }
        TestCase.run("notch card hides when every card module is disabled") {
            cardHidesWithoutVisibleModules()
        }
        TestCase.run("notch card hides when workspace hover is disabled") {
            cardHidesWhenWorkspaceHoverIsDisabled()
        }
        TestCase.run("notch card frame keeps a dynamic height below the top inset") {
            cardFrameUsesDynamicHeightAndTopInset()
        }
        TestCase.run("compact Codex summary reserves its bottom actions") {
            compactCodexSummaryReservesBottomActions()
        }
        TestCase.run("Notion 底部操作区为双按钮预留高度") {
            notionQuickNoteReservesDoubleActionHeight()
        }
        TestCase.run("隐藏 Codex 输入区会收紧卡片但保留底部 Notion 操作") {
            hiddenCodexComposerUsesCompactSummaryLayout()
        }
        runChatModel()
        TestCase.run("unconfigured TickTick keeps its input without showing connection guidance") {
            unconfiguredTickTickKeepsItsInputWithoutConnectionGuidance()
        }
        TestCase.run("WorkBuddy chat can be the only visible notch module") {
            workBuddyChatCanBeShownOrHiddenIndependently()
        }
        TestCase.run("收藏状态仅在 Notion 区块出现时预留一行") {
            collectionStatusUsesNotionSectionRowOnlyWhenNeeded()
        }
        TestCase.run("隐藏滴答输入框只移除输入行及其间距") {
            hidingQuickAddPreservesBottomSpacing()
        }
        TestCase.run("隐藏滴答输入框后仍完整预留底部原生按钮高度") {
            hiddenQuickAddReservesNativeFooterHeight()
        }
        TestCase.run("Codex 主卡片为对话记录和桌面入口预留固定高度") {
            singleCodexCardReservesSpaceForActions()
        }
        TestCase.run("多个 AI 共用一个对话区和一份高度预算") {
            multipleAIConversationsShareOneSectionHeight()
        }
        TestCase.run("AI 对话固定在一级位置，关闭 Codex 输入后保留其摘要") {
            groupedAIConversationsFollowWorkspaceOrder()
        }
    }

    static func runChatModel() {
        TestCase.run("仅开启对话模型时仍保留一个完整 AI 对话区") {
            chatModelComposerReservesAnIndependentCardSection()
        }
    }

    private static func hidingQuickAddPreservesBottomSpacing() {
        var preferences = PopupWorkspacePreferences(chatModelComposerEnabled: false, workBuddyStatusEnabled: false)
        for taskCount in [0, 1, 3] {
            preferences.quickAddEnabled = true
            let expanded = NotchCardLayout.resolve(preferences: preferences, taskCount: taskCount, hasTickTickMessage: false)
            preferences.quickAddEnabled = false
            let collapsed = NotchCardLayout.resolve(preferences: preferences, taskCount: taskCount, hasTickTickMessage: false)
            // The actual composer is 36pt tall; its parent adds a 6pt gap.
            TestCase.expectEqual(expanded.cardHeight - collapsed.cardHeight, 42)
        }
    }

    private static func singleCodexCardReservesSpaceForActions() {
        var preferences = PopupWorkspacePreferences(chatModelComposerEnabled: false, workBuddyStatusEnabled: false, quickAddEnabled: false)
        let empty = NotchCardLayout.resolve(preferences: preferences, taskCount: 1, hasTickTickMessage: false)
        preferences.codexComposerEnabled = false
        let hidden = NotchCardLayout.resolve(preferences: preferences, taskCount: 1, hasTickTickMessage: false)
        // The 20pt Codex summary replaces the 91pt chat section.
        TestCase.expectEqual(empty.cardHeight - hidden.cardHeight, 71)
    }

    private static func hiddenQuickAddReservesNativeFooterHeight() {
        let preferences = PopupWorkspacePreferences(chatModelComposerEnabled: false, workBuddyStatusEnabled: false, quickAddEnabled: false)
        let layout = NotchCardLayout.resolve(preferences: preferences, taskCount: 1, hasTickTickMessage: false)
        // Padding 24 + AI chat 91 + dividers 34 + TickTick 20+6+36
        // + Notion header 17, gap 8, native button 28 = 264pt.
        TestCase.expectEqual(layout.cardHeight, 264)
        TestCase.expectEqual(layout.taskViewportHeight, 36)
    }

    private static func multipleAIConversationsShareOneSectionHeight() {
        var preferences = PopupWorkspacePreferences(
            museComposerEnabled: true, chatModelComposerEnabled: false, tickTickTasksEnabled: false
        )
        let threeTabs = NotchCardLayout.resolve(
            preferences: preferences, taskCount: 0, hasTickTickMessage: false
        )
        preferences.museComposerEnabled = false
        let twoTabs = NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false)

        // Insets 24, shared AI section 91, divider 17, Notion section 53.
        TestCase.expectEqual(threeTabs.cardHeight, 185)
        TestCase.expectEqual(twoTabs, threeTabs)
    }

    private static func groupedAIConversationsFollowWorkspaceOrder() {
        var preferences = PopupWorkspacePreferences(museComposerEnabled: true, chatModelComposerEnabled: false)
        preferences.moveSection(.tickTick, by: -1)
        preferences.moveConversation(.muse, by: -3)

        TestCase.expectEqual(preferences.workspaceCardSections, [.tickTick, .aiChat, .notion])
        TestCase.expectEqual(preferences.visibleConversationSources, [.muse, .codex, .workBuddy])
        TestCase.expectEqual(preferences.activeConversation(preferred: .workBuddy), .workBuddy)

        preferences.codexComposerEnabled = false
        TestCase.expectEqual(preferences.workspaceCardSections, [.tickTick, .aiChat, .notion])
        TestCase.expectEqual(preferences.visibleConversationSources, [.muse, .workBuddy])
        TestCase.expectEqual(preferences.activeConversation(preferred: .codex), .muse)
        TestCase.expectEqual(preferences.canShowTranscript(.codex, preferred: .muse), true)
        TestCase.expectEqual(preferences.canShowTranscript(.workBuddy, preferred: .muse), false)
        let withSummary = NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false)
        preferences.codexUsageEnabled = false
        let withoutSummary = NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false)
        TestCase.expectEqual(withSummary.cardHeight - withoutSummary.cardHeight, 98)
        TestCase.expectEqual(preferences.canShowTranscript(.codex, preferred: .muse), false)
        preferences.workBuddyStatusEnabled = false
        TestCase.expectEqual(preferences.workspaceCardSections, [.tickTick, .aiChat])
    }

    private static func taskViewportFollowsVisibleRowLimit() {
        let preferences = PopupWorkspacePreferences()

        TestCase.expectEqual(NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false).taskViewportHeight, 0)
        TestCase.expectEqual(NotchCardLayout.resolve(preferences: preferences, taskCount: 1, hasTickTickMessage: false).taskViewportHeight, 36)
        TestCase.expectEqual(NotchCardLayout.resolve(preferences: preferences, taskCount: 2, hasTickTickMessage: false).taskViewportHeight, 72)
        TestCase.expectEqual(NotchCardLayout.resolve(preferences: preferences, taskCount: 3, hasTickTickMessage: false).taskViewportHeight, 108)
        TestCase.expectEqual(NotchCardLayout.resolve(preferences: preferences, taskCount: 4, hasTickTickMessage: false).taskViewportHeight, 108)
    }

    private static func cardHidesWithoutVisibleModules() {
        let preferences = PopupWorkspacePreferences(
            codexUsageEnabled: false,
            chatModelComposerEnabled: false,
            workBuddyStatusEnabled: false,
            tickTickTasksEnabled: false
        )

        TestCase.expectEqual(NotchCardLayout.resolve(preferences: preferences, taskCount: 2, hasTickTickMessage: false).showsCard, false)
    }

    private static func cardHidesWhenWorkspaceHoverIsDisabled() {
        let preferences = PopupWorkspacePreferences(notchEnabled: false)

        TestCase.expectEqual(NotchCardLayout.resolve(preferences: preferences, taskCount: 2, hasTickTickMessage: false).showsCard, false)
    }

    private static func cardFrameUsesDynamicHeightAndTopInset() {
        let frame = NotchLayout.cardFrame(
            screenFrame: CGRect(x: 0, y: 0, width: 1470, height: 956),
            safeTopInset: 32,
            cardHeight: 261
        )

        TestCase.expectEqual(frame, CGRect(x: 545, y: 691, width: 380, height: 261))
        TestCase.expectEqual(frame?.maxY, 952)
    }

    private static func compactCodexSummaryReservesBottomActions() {
        let noTickTick = PopupWorkspacePreferences(chatModelComposerEnabled: false, workBuddyStatusEnabled: false, tickTickTasksEnabled: false, quickAddEnabled: true)
        let noCodex = PopupWorkspacePreferences(codexUsageEnabled: false, chatModelComposerEnabled: false, workBuddyStatusEnabled: false)
        let fourTasks = PopupWorkspacePreferences(chatModelComposerEnabled: false, workBuddyStatusEnabled: false)

        TestCase.expectEqual(noTickTick.showsQuickAdd, false)
        TestCase.expectEqual(
            NotchCardLayout.resolve(preferences: noTickTick, taskCount: 4, hasTickTickMessage: false).cardHeight,
            185
        )
        TestCase.expectEqual(
            NotchCardLayout.resolve(preferences: noCodex, taskCount: 2, hasTickTickMessage: false).cardHeight,
            164
        )
        TestCase.expectEqual(
            NotchCardLayout.resolve(preferences: fourTasks, taskCount: 4, hasTickTickMessage: false).taskViewportHeight,
            108
        )
    }

    private static func notionQuickNoteReservesDoubleActionHeight() {
        let codexOnly = PopupWorkspacePreferences(
            chatModelComposerEnabled: false,
            workBuddyStatusEnabled: false,
            tickTickTasksEnabled: false
        )

        TestCase.expectEqual(NotchCardLayout.notionQuickNoteFooterHeight, 20)
        TestCase.expectEqual(NotchCardLayout.notionQuickNoteSectionHeaderHeight, 17)
        TestCase.expectEqual(
            NotchCardLayout.resolve(preferences: codexOnly, taskCount: 0, hasTickTickMessage: false).cardHeight,
            185
        )
    }

    private static func hiddenCodexComposerUsesCompactSummaryLayout() {
        let preferences = PopupWorkspacePreferences(
            codexComposerEnabled: false,
            chatModelComposerEnabled: false,
            workBuddyStatusEnabled: false,
            tickTickTasksEnabled: false
        )

        TestCase.expectEqual(
            NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false).cardHeight,
            114
        )
    }

    private static func unconfiguredTickTickKeepsItsInputWithoutConnectionGuidance() {
        let preferences = PopupWorkspacePreferences(chatModelComposerEnabled: false, workBuddyStatusEnabled: false, quickAddEnabled: true)
        let layout = NotchCardLayout.resolve(
            preferences: preferences,
            taskCount: 0,
            hasTickTickMessage: false,
            showsTickTickContent: false
        )

        TestCase.expectEqual(layout.cardHeight, 264)
        TestCase.expectEqual(layout.taskViewportHeight, 0)
    }

    private static func workBuddyChatCanBeShownOrHiddenIndependently() {
        let visible = PopupWorkspacePreferences(
            codexUsageEnabled: false,
            chatModelComposerEnabled: false,
            workBuddyStatusEnabled: true,
            tickTickTasksEnabled: false
        )
        let hidden = PopupWorkspacePreferences(
            codexUsageEnabled: false,
            chatModelComposerEnabled: false,
            workBuddyStatusEnabled: false,
            tickTickTasksEnabled: false
        )

        let visibleLayout = NotchCardLayout.resolve(preferences: visible, taskCount: 0, hasTickTickMessage: false)
        let hiddenLayout = NotchCardLayout.resolve(preferences: hidden, taskCount: 0, hasTickTickMessage: false)

        TestCase.expectEqual(visibleLayout.showsCard, true)
        TestCase.expectEqual(visibleLayout.cardHeight, 115)
        TestCase.expectEqual(hiddenLayout.showsCard, false)
    }

    private static func collectionStatusUsesNotionSectionRowOnlyWhenNeeded() {
        let preferences = PopupWorkspacePreferences(workBuddyStatusEnabled: false)
        let normal = NotchCardLayout.resolve(
            preferences: preferences,
            taskCount: 1,
            hasTickTickMessage: false,
            hasCollectionStatus: false
        )
        let collecting = NotchCardLayout.resolve(
            preferences: preferences,
            taskCount: 1,
            hasTickTickMessage: false,
            hasCollectionStatus: true
        )

        TestCase.expectEqual(
            collecting.cardHeight,
            normal.cardHeight + 26
        )
    }

    private static func chatModelComposerReservesAnIndependentCardSection() {
        let hidden = PopupWorkspacePreferences(
            codexUsageEnabled: false,
            chatModelComposerEnabled: false,
            workBuddyStatusEnabled: false,
            tickTickTasksEnabled: false
        )
        let visible = PopupWorkspacePreferences(
            codexUsageEnabled: false,
            chatModelComposerEnabled: true,
            workBuddyStatusEnabled: false,
            tickTickTasksEnabled: false
        )

        let hiddenLayout = NotchCardLayout.resolve(preferences: hidden, taskCount: 0, hasTickTickMessage: false)
        let visibleLayout = NotchCardLayout.resolve(preferences: visible, taskCount: 0, hasTickTickMessage: false)

        TestCase.expectEqual(hiddenLayout.showsCard, false)
        TestCase.expectEqual(visibleLayout.showsCard, true)
        TestCase.expectEqual(
            visibleLayout.cardHeight,
            115
        )
    }
}
