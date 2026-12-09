import Foundation

public enum WorkspaceModule: String, Codable, CaseIterable, Sendable {
    case codexUsage
    case workBuddyStatus
    case tickTickTasks
}

public enum WorkspaceAppearance: String, Codable, CaseIterable, Sendable {
    case system
    case dark
    case light

    public func resolved(systemIsDark: Bool) -> WorkspaceAppearance {
        switch self {
        case .system:
            systemIsDark ? .dark : .light
        case .dark, .light:
            self
        }
    }
}

public struct PopupWorkspacePreferences: Codable, Equatable, Sendable {
    public static let `default` = PopupWorkspacePreferences()

    public var workspaceEntryMode: WorkspaceEntryMode
    public var floatingBallPosition: FloatingBallPosition
    public var floatingBallDisplayID: String?
    public var notchEnabled: Bool {
        get { workspaceEntryMode != .disabled }
        set {
            if newValue != notchEnabled {
                workspaceEntryMode = newValue ? .automatic : .disabled
            }
        }
    }
    public var menuBarIconEnabled: Bool
    public var codexUsageEnabled: Bool
    public var codexComposerEnabled: Bool
    public var museComposerEnabled: Bool
    public var chatModelComposerEnabled: Bool
    public var workBuddyStatusEnabled: Bool
    public var tickTickTasksEnabled: Bool
    public var tickTickTaskRange: TickTickTaskRange
    public var tickTickIncludesOverdue: Bool
    public var quickAddEnabled: Bool
    public var webCollectionEnabled: Bool
    public var notionMeetingNotesShortcut: NotionMeetingNotesShortcut
    public var notionNoteShortcut: NotionMeetingNotesShortcut
    public var appearance: WorkspaceAppearance
    public var codexDefaultDirectoryPath: String?
    public private(set) var sectionOrder: [WorkspaceCardSection]
    public private(set) var conversationOrder: [WorkspaceTranscriptSource]

    public var codexDefaultDirectoryURL: URL {
        if let path = codexDefaultDirectoryPath, path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Documents/Codex/Nexus", isDirectory: true)
    }

    public init(
        notchEnabled: Bool = true,
        menuBarIconEnabled: Bool = true,
        codexUsageEnabled: Bool = true,
        codexComposerEnabled: Bool = true,
        museComposerEnabled: Bool = false,
        chatModelComposerEnabled: Bool = true,
        workBuddyStatusEnabled: Bool = true,
        tickTickTasksEnabled: Bool = true,
        tickTickTaskRange: TickTickTaskRange = .today,
        tickTickIncludesOverdue: Bool = true,
        quickAddEnabled: Bool = true,
        webCollectionEnabled: Bool = true,
        notionMeetingNotesShortcut: NotionMeetingNotesShortcut = .default,
        notionNoteShortcut: NotionMeetingNotesShortcut = .noteDefault,
        appearance: WorkspaceAppearance = .system,
        codexDefaultDirectoryPath: String? = nil,
        workspaceEntryMode: WorkspaceEntryMode? = nil,
        floatingBallPosition: FloatingBallPosition = FloatingBallAnchor.bottomRight.position,
        floatingBallDisplayID: String? = nil
    ) {
        self.workspaceEntryMode = workspaceEntryMode ?? (notchEnabled ? .automatic : .disabled)
        self.floatingBallPosition = floatingBallPosition
        self.floatingBallDisplayID = floatingBallDisplayID
        self.menuBarIconEnabled = menuBarIconEnabled
        self.codexUsageEnabled = codexUsageEnabled
        self.codexComposerEnabled = codexComposerEnabled
        self.museComposerEnabled = museComposerEnabled
        self.chatModelComposerEnabled = chatModelComposerEnabled
        self.workBuddyStatusEnabled = workBuddyStatusEnabled
        self.tickTickTasksEnabled = tickTickTasksEnabled
        self.tickTickTaskRange = tickTickTaskRange
        self.tickTickIncludesOverdue = tickTickIncludesOverdue
        self.quickAddEnabled = quickAddEnabled
        self.webCollectionEnabled = webCollectionEnabled
        self.notionMeetingNotesShortcut = notionMeetingNotesShortcut
        self.notionNoteShortcut = notionNoteShortcut
        self.appearance = appearance
        self.codexDefaultDirectoryPath = codexDefaultDirectoryPath
        sectionOrder = WorkspaceCardSection.allCases
        conversationOrder = WorkspaceTranscriptSource.allCases
    }

    private enum CodingKeys: String, CodingKey {
        case notchEnabled
        case workspaceEntryMode
        case floatingBallPosition
        case floatingBallDisplayID
        case menuBarIconEnabled
        case codexUsageEnabled
        case codexComposerEnabled
        case museComposerEnabled
        case chatModelComposerEnabled
        case legacyDSHComposerEnabled = "dshComposerEnabled"
        case workBuddyStatusEnabled
        case tickTickTasksEnabled
        case tickTickTaskRange
        case tickTickIncludesOverdue
        case quickAddEnabled
        case webCollectionEnabled = "collectionDragEnabled"
        case notionMeetingNotesShortcut
        case notionNoteShortcut
        case appearance
        case codexDefaultDirectoryPath
        case sectionOrder
        case conversationOrder
        case applicationOrder
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let legacyNotchEnabled = try container.decodeIfPresent(Bool.self, forKey: .notchEnabled) ?? true
        workspaceEntryMode = (try? container.decode(WorkspaceEntryMode.self, forKey: .workspaceEntryMode))
            ?? (legacyNotchEnabled ? .automatic : .disabled)
        floatingBallPosition = (try? container.decode(FloatingBallPosition.self, forKey: .floatingBallPosition))
            ?? FloatingBallAnchor.bottomRight.position
        floatingBallDisplayID = try? container.decode(String.self, forKey: .floatingBallDisplayID)
        menuBarIconEnabled = try container.decodeIfPresent(Bool.self, forKey: .menuBarIconEnabled) ?? true
        codexUsageEnabled = try container.decode(Bool.self, forKey: .codexUsageEnabled)
        codexComposerEnabled = try container.decodeIfPresent(Bool.self, forKey: .codexComposerEnabled) ?? true
        museComposerEnabled = try container.decodeIfPresent(Bool.self, forKey: .museComposerEnabled) ?? false
        chatModelComposerEnabled = try container.decodeIfPresent(Bool.self, forKey: .chatModelComposerEnabled)
            ?? container.decodeIfPresent(Bool.self, forKey: .legacyDSHComposerEnabled) ?? true
        workBuddyStatusEnabled = try container.decodeIfPresent(Bool.self, forKey: .workBuddyStatusEnabled) ?? true
        tickTickTasksEnabled = try container.decode(Bool.self, forKey: .tickTickTasksEnabled)
        let storedTaskRange = try? container.decode(TickTickTaskRange.self, forKey: .tickTickTaskRange)
        tickTickTaskRange = storedTaskRange ?? .today
        // The legacy combined setting and the missing setting both defaulted to today plus overdue.
        tickTickIncludesOverdue = (try? container.decode(Bool.self, forKey: .tickTickIncludesOverdue))
            ?? (storedTaskRange == nil)
        quickAddEnabled = try container.decode(Bool.self, forKey: .quickAddEnabled)
        webCollectionEnabled = try container.decodeIfPresent(Bool.self, forKey: .webCollectionEnabled) ?? true
        notionMeetingNotesShortcut = try container.decodeIfPresent(NotionMeetingNotesShortcut.self, forKey: .notionMeetingNotesShortcut) ?? .default
        notionNoteShortcut = try container.decodeIfPresent(NotionMeetingNotesShortcut.self, forKey: .notionNoteShortcut) ?? .noteDefault
        appearance = try container.decode(WorkspaceAppearance.self, forKey: .appearance)
        codexDefaultDirectoryPath = try container.decodeIfPresent(String.self, forKey: .codexDefaultDirectoryPath)
        let legacyOrder = ((try? container.decode([String].self, forKey: .applicationOrder)) ?? [])
            .map { $0 == "dsh" ? "chatModel" : $0 }
            .completingOrder(with: ["codex", "chatModel", "workBuddy", "tickTick", "notion", "muse"])
        let storedConversations = try? container.decode([String].self, forKey: .conversationOrder)
        conversationOrder = (storedConversations ?? legacyOrder)
            .compactMap(WorkspaceTranscriptSource.init(rawValue:))
            .completingOrder(with: WorkspaceTranscriptSource.allCases)
        if let storedSections = try? container.decode([String].self, forKey: .sectionOrder) {
            sectionOrder = storedSections.compactMap(WorkspaceCardSection.init(rawValue:))
                .completingOrder(with: WorkspaceCardSection.allCases)
        } else {
            sectionOrder = WorkspaceCardSection.allCases
            sectionOrder = migratedSectionOrder(from: legacyOrder)
        }
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(notchEnabled, forKey: .notchEnabled)
        try container.encode(workspaceEntryMode, forKey: .workspaceEntryMode)
        try container.encode(floatingBallPosition, forKey: .floatingBallPosition)
        try container.encodeIfPresent(floatingBallDisplayID, forKey: .floatingBallDisplayID)
        try container.encode(menuBarIconEnabled, forKey: .menuBarIconEnabled)
        try container.encode(codexUsageEnabled, forKey: .codexUsageEnabled)
        try container.encode(codexComposerEnabled, forKey: .codexComposerEnabled)
        try container.encode(museComposerEnabled, forKey: .museComposerEnabled)
        try container.encode(chatModelComposerEnabled, forKey: .chatModelComposerEnabled)
        try container.encode(workBuddyStatusEnabled, forKey: .workBuddyStatusEnabled)
        try container.encode(tickTickTasksEnabled, forKey: .tickTickTasksEnabled)
        try container.encode(tickTickTaskRange, forKey: .tickTickTaskRange)
        try container.encode(tickTickIncludesOverdue, forKey: .tickTickIncludesOverdue)
        try container.encode(quickAddEnabled, forKey: .quickAddEnabled)
        try container.encode(webCollectionEnabled, forKey: .webCollectionEnabled)
        try container.encode(notionMeetingNotesShortcut, forKey: .notionMeetingNotesShortcut)
        try container.encode(notionNoteShortcut, forKey: .notionNoteShortcut)
        try container.encode(appearance, forKey: .appearance)
        try container.encodeIfPresent(codexDefaultDirectoryPath, forKey: .codexDefaultDirectoryPath)
        try container.encode(sectionOrder.map(\.rawValue), forKey: .sectionOrder)
        try container.encode(conversationOrder.map(\.rawValue), forKey: .conversationOrder)
    }

    public var normalized: PopupWorkspacePreferences {
        var preferences = self
        if !preferences.tickTickTasksEnabled {
            preferences.quickAddEnabled = false
        }
        return preferences
    }

    public func isModuleEnabled(_ module: WorkspaceModule) -> Bool {
        switch module {
        case .codexUsage: codexUsageEnabled
        case .workBuddyStatus: workBuddyStatusEnabled
        case .tickTickTasks: tickTickTasksEnabled
        }
    }

    public var primaryVisibleModule: WorkspaceModule? {
        if codexUsageEnabled {
            return .codexUsage
        }
        if workBuddyStatusEnabled {
            return .workBuddyStatus
        }
        if tickTickTasksEnabled {
            return .tickTickTasks
        }
        return nil
    }

    public var showsQuickAdd: Bool {
        normalized.quickAddEnabled
    }

    public mutating func useWorkspaceOrder(from preferences: Self) {
        sectionOrder = preferences.sectionOrder
        conversationOrder = preferences.conversationOrder
    }

    public mutating func moveSection(_ section: WorkspaceCardSection, by offset: Int) {
        sectionOrder.moveOrderItem(section, by: offset)
    }

    public mutating func moveSection(_ section: WorkspaceCardSection, relativeTo target: WorkspaceCardSection, after: Bool) {
        sectionOrder.moveOrderItem(section, relativeTo: target, after: after)
    }

    public mutating func moveConversation(_ source: WorkspaceTranscriptSource, by offset: Int) {
        conversationOrder.moveOrderItem(source, by: offset)
    }

    public mutating func moveConversation(
        _ source: WorkspaceTranscriptSource, relativeTo target: WorkspaceTranscriptSource, after: Bool
    ) {
        conversationOrder.moveOrderItem(source, relativeTo: target, after: after)
    }

    private func migratedSectionOrder(from legacyOrder: [String]) -> [WorkspaceCardSection] {
        let firstVisibleAI = legacyOrder.first { value in
            guard let source = WorkspaceTranscriptSource(rawValue: value) else { return false }
            return source.isEnabled(in: self) || (source == .codex && showsCodexSummary)
        }
        let anchor = firstVisibleAI ?? legacyOrder.first { WorkspaceTranscriptSource(rawValue: $0) != nil }
        return legacyOrder.compactMap { value in
            value == anchor ? .aiChat : WorkspaceCardSection(rawValue: value)
        }.completingOrder(with: WorkspaceCardSection.allCases)
    }
}

public final class UserDefaultsPopupWorkspacePreferencesStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(
        defaults: UserDefaults = .standard,
        key: String = "com.lucasfong.codex-notch.popup-workspace-preferences"
    ) {
        self.defaults = defaults
        self.key = key
        encoder = JSONEncoder()
        decoder = JSONDecoder()
    }

    public func load() throws -> PopupWorkspacePreferences {
        guard let data = defaults.data(forKey: key) else { return .default }
        return (try? decoder.decode(PopupWorkspacePreferences.self, from: data)) ?? .default
    }

    public func save(_ preferences: PopupWorkspacePreferences) throws {
        defaults.set(try encoder.encode(preferences), forKey: key)
    }
}

public enum PopupWorkspaceRefreshPolicy {
    public static func allows(_ module: WorkspaceModule, preferences: PopupWorkspacePreferences) -> Bool {
        preferences.isModuleEnabled(module)
    }
}
