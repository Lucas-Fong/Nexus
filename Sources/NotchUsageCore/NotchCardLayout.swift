import CoreGraphics

public struct NotchCardLayout: Equatable, Sendable {
    public static let cardWidth: CGFloat = 380
    public static let taskRowHeight: CGFloat = 36
    public static let contentPadding: CGFloat = 12
    public static let composerSpacing: CGFloat = 6
    public static let composerActionWidth: CGFloat = 50
    public static let composerHeight: CGFloat = 36
    public static let taskSectionSpacing: CGFloat = 6
    public static let taskMessageHeight: CGFloat = 14
    public static let composerInputWidth = cardWidth - (contentPadding * 2) - composerSpacing - composerActionWidth
    public static let cardSectionSpacing: CGFloat = 8
    public static let headerHeight: CGFloat = 20
    public static let headerWideTitleWidth: CGFloat = 84
    public static let headerTitleWidth: CGFloat = 64
    public static let headerCalendarTitleWidth: CGFloat = 88
    public static let headerActionWidth: CGFloat = 20
    public static let headerStatusSize: CGFloat = 8
    public static let headerActionSpacing: CGFloat = 5
    public static let calendarRowHeight: CGFloat = 36
    public static let maximumVisibleCalendarRows = 3
    public static let transcriptHeight: CGFloat = 280
    public static let transcriptSpacing: CGFloat = 8
    public static let compactCodexSummaryHeight: CGFloat = 20
    public static let compactCodexSpacing: CGFloat = 4
    public static let aiChatTabsHeight: CGFloat = 27
    public static let aiChatToolbarHeight: CGFloat = 18
    public static let aiChatSpacing: CGFloat = 5
    public static let aiChatSectionHeight = aiChatTabsHeight + composerHeight + aiChatToolbarHeight + aiChatSpacing * 2
    public static let codexAttachmentRowHeight: CGFloat = 24
    public static let notionQuickNoteFooterHeight: CGFloat = 20
    // The native button includes vertical chrome around its 20pt label.
    public static let notionQuickNoteButtonHeight: CGFloat = 28
    public static let quickCaptureRowHeight: CGFloat = 28
    public static let quickCaptureEditorHeight: CGFloat = 96
    public static let quickCaptureToolbarHeight: CGFloat = 28
    public static let quickCaptureWarningHeight: CGFloat = 42
    public static let collectionStatusContentHeight: CGFloat = 18
    public static let collectionStatusHeight = collectionStatusContentHeight + cardSectionSpacing
    public static let verticalPadding = contentPadding * 2
    public static let sectionDividerHeight = cardSectionSpacing * 2 + 1

    public let taskViewportHeight: CGFloat
    public let cardHeight: CGFloat
    public let showsCard: Bool
    public let contentSections: [WorkspaceCardSection]

    public static func titleWidth(for section: WorkspaceCardSection, reservesCalendarSyncTime: Bool = false) -> CGFloat {
        switch section {
        case .tickTick: headerWideTitleWidth
        case .calendar where reservesCalendarSyncTime: headerCalendarTitleWidth
        default: headerTitleWidth
        }
    }

    public static func headerActionsWidth(showsTaskRefresh: Bool) -> CGFloat {
        let actionsWidth = headerStatusSize + headerActionWidth + headerActionSpacing
        return actionsWidth + (showsTaskRefresh ? headerActionSpacing + headerActionWidth : 0)
    }

    public static func taskRowHeight(fontSize: WorkspaceFontSize) -> CGFloat {
        taskRowHeight + (fontSize == .large ? 4 : 0)
    }

    public static func calendarRowHeight(fontSize: WorkspaceFontSize) -> CGFloat {
        calendarRowHeight + (fontSize == .large ? 4 : 0)
    }

    public static func calendarViewportHeight(eventCount: Int, fontSize: WorkspaceFontSize = .standard) -> CGFloat {
        CGFloat(max(1, min(eventCount, maximumVisibleCalendarRows))) * calendarRowHeight(fontSize: fontSize)
    }

    public static func resolve(
        preferences: PopupWorkspacePreferences,
        taskCount: Int,
        hasTickTickMessage: Bool,
        showsTickTickContent: Bool = true,
        hasCollectionStatus: Bool = false,
        calendarEventCount: Int = 0,
        showsCodexAttachmentRow: Bool = false,
        quickCaptureExpanded: Bool = false,
        quickCaptureHasWarning: Bool = false
    ) -> NotchCardLayout {
        let preferences = preferences.normalized
        let sections = preferences.workspaceCardSections
        guard preferences.workspaceEntryMode != .disabled, !sections.isEmpty else {
            return NotchCardLayout(taskViewportHeight: 0, cardHeight: 0, showsCard: false, contentSections: [])
        }

        let rendersTickTickContent = preferences.tickTickTasksEnabled && showsTickTickContent
        let taskViewportHeight = rendersTickTickContent
            ? CGFloat(max(0, min(taskCount, 3))) * Self.taskRowHeight(fontSize: preferences.fontSize(for: .tickTick))
            : 0
        let messageHeight = rendersTickTickContent && hasTickTickMessage ? Self.taskMessageHeight : 0
        let quickAddHeight = preferences.showsQuickAdd ? Self.composerHeight : 0
        let taskRows = [taskViewportHeight, messageHeight, quickAddHeight].filter { $0 > 0 }
        let taskHeight = taskRows.reduce(0, +) + CGFloat(max(0, taskRows.count - 1)) * Self.taskSectionSpacing
        let contentSections = sections.filter { $0 != .tickTick || taskHeight > 0 }
        let dividersHeight = CGFloat(max(0, contentSections.count - 1)) * Self.sectionDividerHeight
        let headerGap = contentSections.isEmpty ? 0 : Self.cardSectionSpacing
        let baseHeight = Self.verticalPadding + Self.headerHeight + headerGap + dividersHeight
        let cardHeight = contentSections.reduce(baseHeight) { height, section in
            switch section {
            case .aiChat:
                let hasTabs = !preferences.visibleConversationSources.isEmpty
                let summaryHeight = preferences.showsCodexSummary ? Self.compactCodexSummaryHeight : 0
                let spacing = hasTabs && preferences.showsCodexSummary ? Self.cardSectionSpacing : 0
                let attachmentHeight = showsCodexAttachmentRow && preferences.visibleConversationSources.contains(.codex)
                    ? Self.codexAttachmentRowHeight + Self.aiChatSpacing : 0
                return height + summaryHeight + spacing + attachmentHeight + (hasTabs ? Self.aiChatSectionHeight : 0)
            case .tickTick:
                return height + taskHeight
            case .notion:
                return height + Self.notionQuickNoteButtonHeight + (hasCollectionStatus ? Self.collectionStatusHeight : 0)
            case .calendar:
                return height + Self.calendarViewportHeight(eventCount: calendarEventCount, fontSize: preferences.fontSize(for: .calendar))
            case .quickCapture:
                guard quickCaptureExpanded else { return height + Self.quickCaptureRowHeight }
                let editorHeight = Self.cardSectionSpacing + Self.quickCaptureEditorHeight
                    + Self.composerSpacing + Self.quickCaptureToolbarHeight
                let warningHeight = quickCaptureHasWarning ? Self.composerSpacing + Self.quickCaptureWarningHeight : 0
                return height + Self.quickCaptureRowHeight + editorHeight + warningHeight
            }
        }

        return NotchCardLayout(
            taskViewportHeight: taskViewportHeight,
            cardHeight: cardHeight,
            showsCard: true,
            contentSections: contentSections
        )
    }
}
