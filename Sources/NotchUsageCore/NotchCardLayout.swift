import CoreGraphics

public struct NotchCardLayout: Equatable, Sendable {
    public static let cardWidth: CGFloat = 380
    public static let taskRowHeight: CGFloat = 36
    public static let contentPadding: CGFloat = 12
    public static let composerSpacing: CGFloat = 6
    public static let composerActionWidth: CGFloat = 50
    public static let composerHeight: CGFloat = 36
    public static let taskSectionHeaderHeight: CGFloat = 20
    public static let taskSectionSpacing: CGFloat = 6
    public static let composerInputWidth = cardWidth - (contentPadding * 2) - composerSpacing - composerActionWidth
    public static let cardSectionSpacing: CGFloat = 8
    public static let transcriptHeight: CGFloat = 280
    public static let transcriptSpacing: CGFloat = 8
    public static let compactCodexSummaryHeight: CGFloat = 20
    public static let compactCodexSpacing: CGFloat = 4
    public static let aiChatTabsHeight: CGFloat = 27
    public static let aiChatToolbarHeight: CGFloat = 18
    public static let aiChatSpacing: CGFloat = 5
    public static let aiChatSectionHeight = aiChatTabsHeight + composerHeight + aiChatToolbarHeight + aiChatSpacing * 2
    public static let notionQuickNoteFooterHeight: CGFloat = 20
    // The native button includes vertical chrome around its 20pt label.
    public static let notionQuickNoteButtonHeight: CGFloat = 28
    public static let notionQuickNoteSectionHeaderHeight: CGFloat = 17
    public static let notionQuickNoteFooterSectionHeight = notionQuickNoteButtonHeight + notionQuickNoteSectionHeaderHeight + cardSectionSpacing
    public static let collectionStatusContentHeight: CGFloat = 18
    public static let collectionStatusHeight = collectionStatusContentHeight + cardSectionSpacing
    public static let verticalPadding = contentPadding * 2
    public static let sectionDividerHeight = cardSectionSpacing * 2 + 1

    public let taskViewportHeight: CGFloat
    public let cardHeight: CGFloat
    public let showsCard: Bool

    public static func resolve(
        preferences: PopupWorkspacePreferences,
        taskCount: Int,
        hasTickTickMessage: Bool,
        showsTickTickContent: Bool = true,
        hasCollectionStatus: Bool = false
    ) -> NotchCardLayout {
        let preferences = preferences.normalized
        let sections = preferences.workspaceCardSections
        guard preferences.workspaceEntryMode != .disabled, !sections.isEmpty else {
            return NotchCardLayout(taskViewportHeight: 0, cardHeight: 0, showsCard: false)
        }

        let rendersTickTickContent = preferences.tickTickTasksEnabled && showsTickTickContent
        let taskViewportHeight = rendersTickTickContent
            ? CGFloat(max(0, min(taskCount, 3))) * Self.taskRowHeight
            : 0
        let dividersHeight = CGFloat(sections.count - 1) * Self.sectionDividerHeight
        let cardHeight = sections.reduce(Self.verticalPadding + dividersHeight) { height, section in
            switch section {
            case .aiChat:
                let hasTabs = !preferences.visibleConversationSources.isEmpty
                let summaryHeight = preferences.showsCodexSummary ? Self.compactCodexSummaryHeight : 0
                let spacing = hasTabs && preferences.showsCodexSummary ? Self.cardSectionSpacing : 0
                return height + summaryHeight + spacing + (hasTabs ? Self.aiChatSectionHeight : 0)
            case .tickTick:
                let rows = taskViewportHeight > 0 ? Self.taskSectionSpacing + taskViewportHeight : 0
                let message: CGFloat = rendersTickTickContent && hasTickTickMessage ? 20 : 0
                let quickAdd = preferences.showsQuickAdd ? Self.taskSectionSpacing + Self.composerHeight : 0
                return height + Self.taskSectionHeaderHeight + rows + message + quickAdd
            case .notion:
                return height + Self.notionQuickNoteFooterSectionHeight + (hasCollectionStatus ? Self.collectionStatusHeight : 0)
            }
        }

        return NotchCardLayout(
            taskViewportHeight: taskViewportHeight,
            cardHeight: cardHeight,
            showsCard: true
        )
    }
}
