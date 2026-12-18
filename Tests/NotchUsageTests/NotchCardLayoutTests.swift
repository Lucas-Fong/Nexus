import Foundation
import CoreGraphics
import NotchUsageCore

@MainActor
enum NotchCardLayoutTests {
    static func run() {
        TestCase.run("notch task viewport follows zero to three visible rows") {
            taskViewportFollowsVisibleRowLimit()
        }
        TestCase.run("enlarged TickTick and calendar rows fit inside the workspace") {
            var preferences = PopupWorkspacePreferences(calendarEnabled: true)
            let baseline = NotchCardLayout.resolve(
                preferences: preferences, taskCount: 4, hasTickTickMessage: false, calendarEventCount: 4
            )
            preferences.setFontSize(.large, for: .tickTick)
            let largerTasks = NotchCardLayout.resolve(
                preferences: preferences, taskCount: 4, hasTickTickMessage: false, calendarEventCount: 4
            )
            let taskGrowth = 3 * (NotchCardLayout.taskRowHeight(fontSize: .large) - NotchCardLayout.taskRowHeight)
            TestCase.expectEqual(largerTasks.taskViewportHeight, baseline.taskViewportHeight + taskGrowth)
            TestCase.expectEqual(largerTasks.cardHeight, baseline.cardHeight + taskGrowth)

            preferences.setFontSize(.large, for: .calendar)
            let largerCalendar = NotchCardLayout.resolve(
                preferences: preferences, taskCount: 4, hasTickTickMessage: false, calendarEventCount: 4
            )
            let calendarGrowth = NotchCardLayout.calendarViewportHeight(eventCount: 4, fontSize: .large)
                - NotchCardLayout.calendarViewportHeight(eventCount: 4)
            TestCase.expectEqual(largerCalendar.taskViewportHeight, largerTasks.taskViewportHeight)
            TestCase.expectEqual(largerCalendar.cardHeight, largerTasks.cardHeight + calendarGrowth)
        }
        TestCase.run("速记在工作台内展开，仅为警告提示预留额外高度") {
            let preferences = PopupWorkspacePreferences()
            let collapsed = NotchCardLayout.resolve(preferences: preferences, taskCount: 1, hasTickTickMessage: false)
            let expanded = NotchCardLayout.resolve(
                preferences: preferences, taskCount: 1, hasTickTickMessage: false, quickCaptureExpanded: true
            )
            let withWarning = NotchCardLayout.resolve(
                preferences: preferences, taskCount: 1, hasTickTickMessage: false,
                quickCaptureExpanded: true, quickCaptureHasWarning: true
            )
            TestCase.expectEqual(expanded.contentSections, collapsed.contentSections)
            TestCase.expectEqual(expanded.cardHeight - collapsed.cardHeight, 138)
            TestCase.expectEqual(withWarning.cardHeight - expanded.cardHeight, 48)
        }
        TestCase.run("日历下的速记、笔记和会议纪要只占一行") {
            let preferences = PopupWorkspacePreferences(
                codexUsageEnabled: false, workBuddyStatusEnabled: false,
                tickTickTasksEnabled: false, notesProvider: .feishu, calendarEnabled: true
            )
            let layout = NotchCardLayout.resolve(
                preferences: preferences, taskCount: 0, hasTickTickMessage: false, calendarEventCount: 1
            )
            TestCase.expectEqual(layout.contentSections, [.calendar, .quickCapture])
            TestCase.expectEqual(layout.cardHeight, 133)
        }
        TestCase.run("关闭其他区块后，工作台仍保留可点击的速记行") {
            quickCaptureCanBeTheOnlySection()
        }
        TestCase.run("notch card hides when workspace hover is disabled") {
            cardHidesWhenWorkspaceHoverIsDisabled()
        }
        TestCase.run("刘海浮层外框贴齐屏幕最上沿并保留完整高度") {
            cardFrameUsesDynamicHeightAtScreenTop()
        }
        TestCase.run("AI 标题利用刘海两侧空间并让标签留在安全区内") {
            aiChatHeaderUsesSafeSpaceBesideNotch()
        }
        TestCase.run("滴答清单居首时用标题行填满刘海两侧并保护任务控件") {
            tickTickHeaderUsesSafeSpaceBesideNotch()
        }
        TestCase.run("添加日程入口跟随工作台标题，收起空任务区后仍可用") {
            calendarAddButtonFollowsHeader()
        }
        TestCase.run("日历同步时间和标题同一行并避开刘海") {
            calendarSyncTimeFitsBesideNotch()
        }
        TestCase.run("compact Codex summary reserves its bottom actions") {
            compactCodexSummaryReservesBottomActions()
        }
        TestCase.run("隐藏 Codex 输入区会收紧卡片但保留底部 Notion 操作") {
            hiddenCodexComposerUsesCompactSummaryLayout()
        }
        runSharedModelLayout()
        TestCase.run("unconfigured TickTick keeps its input without showing connection guidance") {
            unconfiguredTickTickKeepsItsInputWithoutConnectionGuidance()
        }
        TestCase.run("WorkBuddy 对话可独立于其他服务出现") {
            workBuddyChatCanBeShownOrHiddenIndependently()
        }
        TestCase.run("快捷入口仅在收藏状态可见时增加一行") {
            collectionStatusUsesQuickActionsRowOnlyWhenNeeded()
        }
        TestCase.run("隐藏滴答输入框时收起无内容的区块") {
            hidingQuickAddPreservesBottomSpacing()
        }
        TestCase.run("隐藏滴答输入框后仍完整预留底部原生按钮高度") {
            hiddenQuickAddReservesNativeFooterHeight()
        }
        TestCase.run("Codex 主卡片为对话记录和桌面入口预留固定高度") {
            singleCodexCardReservesSpaceForActions()
        }
        TestCase.run("Codex、DSH 和 Navi 的附件行使用相同的浮层高度") {
            let sources: [WorkspaceTranscriptSource] = [.codex, .dsh, .navi]
            for source in sources {
                var preferences = PopupWorkspacePreferences(
                    codexUsageEnabled: source == .codex,
                    dshChatEnabled: source == .dsh,
                    naviComposerEnabled: source == .navi,
                    workBuddyStatusEnabled: false
                )
                preferences.museComposerEnabled = false
                TestCase.expectEqual(preferences.visibleConversationSources, [source])
                let baseline = NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false)
                let withAttachment = NotchCardLayout.resolve(preferences: preferences, taskCount: 0,
                                                             hasTickTickMessage: false, showsChatAttachmentRow: true)
                TestCase.expectEqual(withAttachment.cardHeight - baseline.cardHeight, 29)
                TestCase.expectEqual(withAttachment.taskViewportHeight, baseline.taskViewportHeight)
            }
        }
        TestCase.run("多个 AI 共用一个对话区和一份高度预算") {
            multipleAIConversationsShareOneSectionHeight()
        }
        TestCase.run("每种区块顺序都只预留一行主标题") {
            reorderingSectionsPreservesCardHeight()
        }
        TestCase.run("顶部圆点汇总可见服务的就绪、进行中和故障状态") {
            TestCase.expectEqual(WorkspaceStatus.summary(of: [.ready, .ready]), .ready)
            TestCase.expectEqual(WorkspaceStatus.summary(of: [.ready, .unread]), .unread)
            TestCase.expectEqual(WorkspaceStatus.summary(of: [.ready, .unread, .busy]), .busy)
            TestCase.expectEqual(WorkspaceStatus.summary(of: [.ready, .unconfigured]), .warning)
            TestCase.expectEqual(WorkspaceStatus.summary(of: [.unconfigured, .unconfigured]), .unconfigured)
            TestCase.expectEqual(WorkspaceStatus.summary(of: [.ready, .warning, .busy, .error]), .error)
        }
        TestCase.run("AI 对话固定在一级位置，关闭 Codex 输入后保留其摘要") {
            groupedAIConversationsFollowWorkspaceOrder()
        }
    }

    static func runSharedModelLayout() {
        TestCase.run("仅开启待办识别不会在工作台预留对话区") {
            let data = Data("""
            {"codexUsageEnabled":false,"workBuddyStatusEnabled":false,"tickTickTasksEnabled":false,
             "quickAddEnabled":false,"appearance":"system","chatModelComposerEnabled":true,
             "conversationOrder":["chatModel","workBuddy","codex"]}
            """.utf8)
            let settings = try JSONDecoder().decode(PopupWorkspacePreferences.self, from: data)
            TestCase.expectEqual(settings.pasteRouting.tasks, true)
            TestCase.expectEqual(settings.visibleConversationSources, [])
            let layout = NotchCardLayout.resolve(preferences: settings, taskCount: 0, hasTickTickMessage: false)
            TestCase.expectEqual(layout.contentSections, [.quickCapture])
        }
    }

    private static func hidingQuickAddPreservesBottomSpacing() {
        var preferences = PopupWorkspacePreferences(workBuddyStatusEnabled: false)
        for taskCount in [0, 1, 3] {
            preferences.quickAddEnabled = true
            let expanded = NotchCardLayout.resolve(preferences: preferences, taskCount: taskCount, hasTickTickMessage: false)
            preferences.quickAddEnabled = false
            let collapsed = NotchCardLayout.resolve(preferences: preferences, taskCount: taskCount, hasTickTickMessage: false)
            let removedSpacing = taskCount == 0 ? NotchCardLayout.sectionDividerHeight : NotchCardLayout.taskSectionSpacing
            TestCase.expectEqual(expanded.cardHeight - collapsed.cardHeight, 36 + removedSpacing)
            TestCase.expectEqual(collapsed.contentSections.contains(.tickTick), taskCount > 0)
        }
    }

    private static func singleCodexCardReservesSpaceForActions() {
        var preferences = PopupWorkspacePreferences(workBuddyStatusEnabled: false, quickAddEnabled: false)
        let empty = NotchCardLayout.resolve(preferences: preferences, taskCount: 1, hasTickTickMessage: false)
        preferences.codexComposerEnabled = false
        let hidden = NotchCardLayout.resolve(preferences: preferences, taskCount: 1, hasTickTickMessage: false)
        // The 20pt Codex summary replaces the 91pt chat section.
        TestCase.expectEqual(empty.cardHeight - hidden.cardHeight, 71)
    }

    private static func hiddenQuickAddReservesNativeFooterHeight() {
        let preferences = PopupWorkspacePreferences(workBuddyStatusEnabled: false, quickAddEnabled: false)
        let layout = NotchCardLayout.resolve(preferences: preferences, taskCount: 1, hasTickTickMessage: false)
        // Header and padding 52, AI 91, task 36, quick actions 28, and two dividers 34.
        TestCase.expectEqual(layout.cardHeight, 241)
        TestCase.expectEqual(layout.taskViewportHeight, 36)
    }

    private static func multipleAIConversationsShareOneSectionHeight() {
        var preferences = PopupWorkspacePreferences(
            museComposerEnabled: true, tickTickTasksEnabled: false
        )
        let threeTabs = NotchCardLayout.resolve(
            preferences: preferences, taskCount: 0, hasTickTickMessage: false
        )
        preferences.museComposerEnabled = false
        let twoTabs = NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false)

        // Header and padding 52, AI 91, quick actions 28, and one divider 17.
        TestCase.expectEqual(threeTabs.cardHeight, 188)
        TestCase.expectEqual(twoTabs, threeTabs)
    }

    private static func groupedAIConversationsFollowWorkspaceOrder() {
        var preferences = PopupWorkspacePreferences(museComposerEnabled: true)
        preferences.moveSection(.tickTick, by: -1)
        preferences.moveConversation(.muse, by: -3)

        TestCase.expectEqual(preferences.workspaceCardSections, [.tickTick, .aiChat, .quickCapture])
        TestCase.expectEqual(preferences.visibleConversationSources, [.muse, .codex, .workBuddy])
        TestCase.expectEqual(preferences.activeConversation(preferred: .workBuddy), .workBuddy)

        preferences.codexComposerEnabled = false
        TestCase.expectEqual(preferences.workspaceCardSections, [.tickTick, .aiChat, .quickCapture])
        TestCase.expectEqual(preferences.visibleConversationSources, [.muse, .workBuddy])
        TestCase.expectEqual(preferences.activeConversation(preferred: .codex), .muse)
        TestCase.expectEqual(preferences.canShowTranscript(.codex, preferred: .muse), true)
        TestCase.expectEqual(preferences.canShowTranscript(.workBuddy, preferred: .muse), false)
        let withSummary = NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false)
        preferences.codexUsageEnabled = false
        let withoutSummary = NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false)
        TestCase.expectEqual(withSummary.cardHeight - withoutSummary.cardHeight, 28)
        TestCase.expectEqual(preferences.canShowTranscript(.codex, preferred: .muse), false)
        preferences.workBuddyStatusEnabled = false
        TestCase.expectEqual(preferences.workspaceCardSections, [.tickTick, .aiChat, .quickCapture])
    }

    private static func reorderingSectionsPreservesCardHeight() {
        let preferences = PopupWorkspacePreferences(calendarEnabled: true)
        let originalLayout = NotchCardLayout.resolve(
            preferences: preferences, taskCount: 1, hasTickTickMessage: false, calendarEventCount: 2
        )
        for section in preferences.workspaceCardSections {
            var reordered = preferences
            reordered.moveSection(section, by: -preferences.workspaceCardSections.count)
            let layout = NotchCardLayout.resolve(
                preferences: reordered, taskCount: 1, hasTickTickMessage: false, calendarEventCount: 2
            )
            TestCase.expectEqual(layout.cardHeight, originalLayout.cardHeight)
        }
    }

    private static func taskViewportFollowsVisibleRowLimit() {
        let preferences = PopupWorkspacePreferences()

        TestCase.expectEqual(NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false).taskViewportHeight, 0)
        TestCase.expectEqual(NotchCardLayout.resolve(preferences: preferences, taskCount: 1, hasTickTickMessage: false).taskViewportHeight, 36)
        TestCase.expectEqual(NotchCardLayout.resolve(preferences: preferences, taskCount: 2, hasTickTickMessage: false).taskViewportHeight, 72)
        TestCase.expectEqual(NotchCardLayout.resolve(preferences: preferences, taskCount: 3, hasTickTickMessage: false).taskViewportHeight, 108)
        TestCase.expectEqual(NotchCardLayout.resolve(preferences: preferences, taskCount: 4, hasTickTickMessage: false).taskViewportHeight, 108)
    }

    private static func quickCaptureCanBeTheOnlySection() {
        let preferences = PopupWorkspacePreferences(
            codexUsageEnabled: false,
            workBuddyStatusEnabled: false,
            tickTickTasksEnabled: false
        )

        let layout = NotchCardLayout.resolve(preferences: preferences, taskCount: 2, hasTickTickMessage: false)
        TestCase.expectEqual(layout.showsCard, true)
        TestCase.expectEqual(layout.contentSections, [.quickCapture])
        TestCase.expectEqual(layout.cardHeight, 80)
    }

    private static func cardHidesWhenWorkspaceHoverIsDisabled() {
        let preferences = PopupWorkspacePreferences(notchEnabled: false)

        TestCase.expectEqual(NotchCardLayout.resolve(preferences: preferences, taskCount: 2, hasTickTickMessage: false).showsCard, false)
    }

    private static func cardFrameUsesDynamicHeightAtScreenTop() {
        let screenFrame = CGRect(x: 100, y: 40, width: 1470, height: 956)
        for safeTopInset: CGFloat in [32, 40] {
            let frame = NotchLayout.cardFrame(
                screenFrame: screenFrame,
                safeTopInset: safeTopInset,
                cardHeight: 261
            )
            TestCase.expectEqual(frame, CGRect(x: 645, y: screenFrame.maxY - 261, width: 380, height: 261))
        }
    }

    private static func aiChatHeaderUsesSafeSpaceBesideNotch() {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let left = CGRect(x: 0, y: 924, width: 646, height: 32)
        let right = CGRect(x: 825, y: 924, width: 645, height: 32)
        let narrowLeft = CGRect(x: 0, y: 924, width: 600, height: 32)
        let narrowRight = CGRect(x: 900, y: 924, width: 570, height: 32)

        func inset(
            _ safeTop: CGFloat, left: CGRect?, right: CGRect?,
            leadingSection: WorkspaceCardSection? = .aiChat, showsRefreshButton: Bool = false
        ) -> CGFloat {
            NotchLayout.cardContentTopInset(
                screenFrame: screen, safeTopInset: safeTop, auxiliaryTopLeftArea: left,
                auxiliaryTopRightArea: right, leadingSection: leadingSection, showsRefreshButton: showsRefreshButton
            )
        }

        TestCase.expectEqual(inset(32, left: left, right: right), 0)
        TestCase.expectEqual(inset(48, left: left, right: right), 8)
        TestCase.expectEqual(inset(32, left: narrowLeft, right: right), 32)
        TestCase.expectEqual(inset(32, left: left, right: narrowRight), 32)
        TestCase.expectEqual(inset(32, left: nil, right: right), 32)
        TestCase.expectEqual(inset(32, left: left, right: right, leadingSection: .quickCapture), 0)
        TestCase.expectEqual(inset(32, left: left, right: right, leadingSection: .calendar, showsRefreshButton: true), 0)
        let limitedRight = CGRect(x: 856, y: 924, width: 614, height: 32)
        TestCase.expectEqual(inset(32, left: left, right: limitedRight), 0)
        TestCase.expectEqual(inset(32, left: left, right: limitedRight, showsRefreshButton: true), 32)
        TestCase.expectEqual(inset(32, left: left, right: limitedRight, leadingSection: .calendar, showsRefreshButton: true), 32)
        let calendarOnly = PopupWorkspacePreferences(tickTickTasksEnabled: false, calendarEnabled: true)
        TestCase.expectEqual(
            inset(32, left: left, right: limitedRight, showsRefreshButton: calendarOnly.showsWorkspaceRefreshButton),
            32
        )
    }

    private static func calendarAddButtonFollowsHeader() {
        var tasksFirst = PopupWorkspacePreferences(
            codexUsageEnabled: false, workBuddyStatusEnabled: false, quickAddEnabled: false,
            calendarEnabled: true, calendarProviders: [.weComCLI]
        )
        tasksFirst.setFontSize(.large, for: .calendar)
        var calendarFirst = tasksFirst
        calendarFirst.moveSection(.calendar, relativeTo: .tickTick, after: false)

        for eventCount in [0, 4] {
            let leading = NotchCardLayout.resolve(
                preferences: calendarFirst, taskCount: 0, hasTickTickMessage: false, calendarEventCount: eventCount
            )
            TestCase.expectEqual(leading.headerSection, .calendar)
            TestCase.expectEqual(leading.showsCalendarAddInList, false)

            // 滴答清单仍占用标题，即使日历已是正文第一个区块。
            let collapsed = NotchCardLayout.resolve(
                preferences: tasksFirst, taskCount: 0, hasTickTickMessage: false, calendarEventCount: eventCount
            )
            TestCase.expectEqual(collapsed.headerSection, .tickTick)
            TestCase.expectEqual(collapsed.contentSections.first, .calendar)
            TestCase.expectEqual(collapsed.showsCalendarAddInList, true)
            TestCase.expectEqual(collapsed.cardHeight, leading.cardHeight)

            let populated = NotchCardLayout.resolve(
                preferences: tasksFirst, taskCount: 1, hasTickTickMessage: false, calendarEventCount: eventCount
            )
            TestCase.expectEqual(populated.contentSections.first, .tickTick)
            TestCase.expectEqual(populated.showsCalendarAddInList, true)
        }

        calendarFirst.calendarEnabled = false
        let hidden = NotchCardLayout.resolve(preferences: calendarFirst, taskCount: 0, hasTickTickMessage: false)
        TestCase.expectEqual(hidden.headerSection, .tickTick)
        TestCase.expectEqual(hidden.showsCalendarAddInList, false)
    }

    private static func calendarSyncTimeFitsBesideNotch() {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let right = CGRect(x: 825, y: 924, width: 645, height: 32)

        func inset(leftEdge: CGFloat, reservesSyncTime: Bool) -> CGFloat {
            NotchLayout.cardContentTopInset(
                screenFrame: screen, safeTopInset: 32,
                auxiliaryTopLeftArea: CGRect(x: 0, y: 924, width: leftEdge, height: 32),
                auxiliaryTopRightArea: right, leadingSection: .calendar, showsRefreshButton: true,
                reservesCalendarSyncTime: reservesSyncTime
            )
        }

        let titleAndButton = 2 * WorkspaceFontSize.large.points(13)
            + NotchCardLayout.headerTitleSpacing + NotchCardLayout.headerActionWidth
        let withSyncTime = titleAndButton + NotchCardLayout.headerTitleSpacing + 30
        TestCase.expectEqual(NotchCardLayout.titleWidth(for: .calendar) >= titleAndButton, true)
        TestCase.expectEqual(NotchCardLayout.titleWidth(for: .calendar, reservesCalendarSyncTime: true) >= withSyncTime, true)
        TestCase.expectEqual(inset(leftEdge: 620, reservesSyncTime: false), 32)
        TestCase.expectEqual(inset(leftEdge: 621, reservesSyncTime: false), 0)
        TestCase.expectEqual(inset(leftEdge: 646, reservesSyncTime: true), 0)
        TestCase.expectEqual(inset(leftEdge: 645, reservesSyncTime: true), 0)
        TestCase.expectEqual(inset(leftEdge: 644, reservesSyncTime: true), 32)
        TestCase.expectEqual(inset(leftEdge: 644, reservesSyncTime: false), 0)
    }

    private static func tickTickHeaderUsesSafeSpaceBesideNotch() {
        let screen = CGRect(x: 0, y: 0, width: 1470, height: 956)
        let left = CGRect(x: 0, y: 924, width: 646, height: 32)
        let right = CGRect(x: 825, y: 924, width: 645, height: 32)
        let narrowRight = CGRect(x: 856, y: 924, width: 614, height: 32)

        func inset(_ safeTopInset: CGFloat, right: CGRect) -> CGFloat {
            NotchLayout.cardContentTopInset(
                screenFrame: screen, safeTopInset: safeTopInset, auxiliaryTopLeftArea: left,
                auxiliaryTopRightArea: right, leadingSection: .tickTick, showsRefreshButton: true
            )
        }

        TestCase.expectEqual(inset(32, right: right), 0)
        TestCase.expectEqual(inset(48, right: right), 8)
        TestCase.expectEqual(inset(32, right: narrowRight), 32)
    }

    private static func compactCodexSummaryReservesBottomActions() {
        let noTickTick = PopupWorkspacePreferences(workBuddyStatusEnabled: false, tickTickTasksEnabled: false, quickAddEnabled: true)
        let noCodex = PopupWorkspacePreferences(codexUsageEnabled: false, workBuddyStatusEnabled: false)
        let fourTasks = PopupWorkspacePreferences(workBuddyStatusEnabled: false)

        TestCase.expectEqual(noTickTick.showsQuickAdd, false)
        TestCase.expectEqual(
            NotchCardLayout.resolve(preferences: noTickTick, taskCount: 4, hasTickTickMessage: false).cardHeight,
            188
        )
        TestCase.expectEqual(
            NotchCardLayout.resolve(preferences: noCodex, taskCount: 2, hasTickTickMessage: false).cardHeight,
            211
        )
        TestCase.expectEqual(
            NotchCardLayout.resolve(preferences: fourTasks, taskCount: 4, hasTickTickMessage: false).taskViewportHeight,
            108
        )
    }

    private static func hiddenCodexComposerUsesCompactSummaryLayout() {
        let preferences = PopupWorkspacePreferences(
            codexComposerEnabled: false,
            workBuddyStatusEnabled: false,
            tickTickTasksEnabled: false
        )

        TestCase.expectEqual(
            NotchCardLayout.resolve(preferences: preferences, taskCount: 0, hasTickTickMessage: false).cardHeight,
            117
        )
    }

    private static func unconfiguredTickTickKeepsItsInputWithoutConnectionGuidance() {
        let preferences = PopupWorkspacePreferences(workBuddyStatusEnabled: false, quickAddEnabled: true)
        let layout = NotchCardLayout.resolve(
            preferences: preferences,
            taskCount: 0,
            hasTickTickMessage: false,
            showsTickTickContent: false
        )

        TestCase.expectEqual(layout.cardHeight, 241)
        TestCase.expectEqual(layout.taskViewportHeight, 0)
    }

    private static func workBuddyChatCanBeShownOrHiddenIndependently() {
        let visible = PopupWorkspacePreferences(
            codexUsageEnabled: false,
            workBuddyStatusEnabled: true,
            tickTickTasksEnabled: false
        )
        let hidden = PopupWorkspacePreferences(
            codexUsageEnabled: false,
            workBuddyStatusEnabled: false,
            tickTickTasksEnabled: false
        )

        let visibleLayout = NotchCardLayout.resolve(preferences: visible, taskCount: 0, hasTickTickMessage: false)
        let hiddenLayout = NotchCardLayout.resolve(preferences: hidden, taskCount: 0, hasTickTickMessage: false)

        TestCase.expectEqual(visibleLayout.showsCard, true)
        TestCase.expectEqual(visibleLayout.cardHeight, 188)
        TestCase.expectEqual(hiddenLayout.contentSections, [.quickCapture])
    }

    private static func collectionStatusUsesQuickActionsRowOnlyWhenNeeded() {
        var preferences = PopupWorkspacePreferences(workBuddyStatusEnabled: false)
        let normal = NotchCardLayout.resolve(
            preferences: preferences,
            taskCount: 1,
            hasTickTickMessage: false,
            collectionStatusRowCount: 0
        )
        let collecting = NotchCardLayout.resolve(
            preferences: preferences,
            taskCount: 1,
            hasTickTickMessage: false,
            collectionStatusRowCount: 1
        )

        TestCase.expectEqual(
            collecting.cardHeight,
            normal.cardHeight + 26
        )
        let collectingWhileTranscribing = NotchCardLayout.resolve(
            preferences: preferences, taskCount: 1, hasTickTickMessage: false,
            collectionStatusRowCount: 2
        )
        TestCase.expectEqual(
            collectingWhileTranscribing.cardHeight,
            collecting.cardHeight + NotchCardLayout.collectionStatusHeight
        )
        preferences.codexUsageEnabled = false
        let withoutNotes = NotchCardLayout.resolve(preferences: preferences, taskCount: 1, hasTickTickMessage: false)
        let withoutNotesWithStatus = NotchCardLayout.resolve(
            preferences: preferences, taskCount: 1, hasTickTickMessage: false, collectionStatusRowCount: 1
        )
        TestCase.expectEqual(withoutNotesWithStatus.cardHeight, withoutNotes.cardHeight + 26)
    }
}
