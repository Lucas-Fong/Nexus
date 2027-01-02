public enum WorkspaceTranscriptSource: String, CaseIterable, Identifiable, Sendable {
    case codex
    case workBuddy
    case muse
    case dsh
    case navi
    case antigravity

    public var id: Self { self }

    public var settingsSection: PopupWorkspaceSettingsSection {
        fontApplication.settingsSection
    }

    public var fontApplication: WorkspaceFontApplication {
        switch self {
        case .codex: .codex
        case .workBuddy: .workBuddy
        case .muse: .muse
        case .dsh: .dsh
        case .navi: .navi
        case .antigravity: .antigravity
        }
    }

    public func isEnabled(in preferences: PopupWorkspacePreferences) -> Bool {
        switch self {
        case .codex: preferences.codexUsageEnabled && preferences.codexComposerEnabled
        case .workBuddy: preferences.workBuddyStatusEnabled
        case .muse: preferences.museComposerEnabled
        case .dsh: preferences.dshChatEnabled
        case .navi: preferences.naviComposerEnabled
        case .antigravity: preferences.antigravityComposerEnabled
        }
    }
}

extension PopupWorkspacePreferences {
    public static let visibleConversationLimit = 3

    public var visibleConversationSources: [WorkspaceTranscriptSource] {
        Array(conversationOrder.lazy.filter { $0.isEnabled(in: self) }.prefix(Self.visibleConversationLimit))
    }

    public func activeConversation(preferred: WorkspaceTranscriptSource?) -> WorkspaceTranscriptSource? {
        let sources = visibleConversationSources
        if let preferred, sources.contains(preferred) { return preferred }
        return sources.first
    }

    public var showsCodexSummary: Bool {
        codexUsageEnabled && !codexComposerEnabled
    }

    public func canShowTranscript(_ source: WorkspaceTranscriptSource, preferred: WorkspaceTranscriptSource?) -> Bool {
        if source == .codex && showsCodexSummary { return true }
        return source == activeConversation(preferred: preferred)
    }

    public var workspaceCardSections: [WorkspaceCardSection] {
        sectionOrder.filter { $0.isVisible(in: self) }
    }
}
