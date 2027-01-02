import Foundation

public enum WorkspaceNotesProvider: String, Codable, CaseIterable, Sendable {
    case notion
    case obsidian
    case feishu

    public var title: String {
        switch self {
        case .notion: "Notion"
        case .obsidian: "Obsidian"
        case .feishu: "飞书"
        }
    }
}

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

public enum WorkspacePalette: String, Codable, CaseIterable, Sendable {
    case classic
    case mistBlue
    case softMoss
    case mutedLavender
    case warmApricot
    case dustyRose
    case graphite
}

public struct PopupWorkspacePreferences: Codable, Equatable, Sendable {
    public static let `default` = initialPreferences(for: .current)

    public static func initialPreferences(for edition: NexusEdition) -> Self {
        guard edition == .beta else { return Self() }
        // A program installed on this Mac is not an opt-in for a new beta profile.
        var preferences = Self(
            codexUsageEnabled: false,
            codexComposerEnabled: false,
            workBuddyStatusEnabled: false,
            tickTickTasksEnabled: false,
            quickAddEnabled: false,
            webCollectionEnabled: false,
            notionMeetingNotesShortcut: NotionMeetingNotesShortcut.default.addingShift,
            notionNoteShortcut: NotionMeetingNotesShortcut.noteDefault.addingShift,
            calendarProviders: [],
            workspaceEntryMode: .floatingBall,
            floatingBallPosition: FloatingBallAnchor.bottomLeft.position
        )
        for route in WorkspacePasteRoute.allCases { preferences.pasteRouting[route] = false }
        return preferences
    }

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
    public private(set) var dshChatEnabled: Bool
    public var naviComposerEnabled: Bool
    public private(set) var antigravityComposerEnabled: Bool
    public var workBuddyStatusEnabled: Bool
    public var tickTickTasksEnabled: Bool
    public var tickTickTaskRange: TickTickTaskRange
    public var tickTickIncludesOverdue: Bool
    public var quickAddEnabled: Bool
    public var webCollectionEnabled: Bool
    public var pasteRouting = WorkspacePasteRouting()
    public var douyinSpeechMode: DouyinSpeechMode = .defaultSelection
    public var notesProvider: WorkspaceNotesProvider
    public var notionMeetingNotesShortcut: NotionMeetingNotesShortcut
    public var notionNoteShortcut: NotionMeetingNotesShortcut
    public var quickCaptureSaveShortcut: NotionMeetingNotesShortcut
    public var appearance: WorkspaceAppearance
    public var palette: WorkspacePalette
    public var fontSizes: [String: WorkspaceFontSize] = [:]
    public var codexDefaultDirectoryPath: String?
    public var codexDefaultModel: String?
    public var workBuddyDefaultModel: String?
    public var calendarEnabled: Bool
    public var calendarProviders: Set<WorkspaceCalendarProvider>
    public var localCalendarSourceIDs: Set<String>
    public var weComCalendarSourceIDs: Set<String>
    public var weComCLICalendarSourceID: String?
    public private(set) var sectionOrder: [WorkspaceCardSection]
    public private(set) var conversationOrder: [WorkspaceTranscriptSource]

    public var activeCalendarProviders: Set<WorkspaceCalendarProvider> {
        calendarEnabled ? calendarProviders : []
    }

    public var codexDefaultDirectoryURL: URL {
        if let path = codexDefaultDirectoryPath, path.hasPrefix("/") {
            return URL(fileURLWithPath: path, isDirectory: true)
        }
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Documents/Codex/\(NexusEdition.current.dataDirectoryName)", isDirectory: true)
    }

    public init(
        notchEnabled: Bool = true,
        menuBarIconEnabled: Bool = true,
        codexUsageEnabled: Bool = true,
        codexComposerEnabled: Bool = true,
        museComposerEnabled: Bool = false,
        dshChatEnabled: Bool = false,
        naviComposerEnabled: Bool = false,
        workBuddyStatusEnabled: Bool = true,
        tickTickTasksEnabled: Bool = true,
        tickTickTaskRange: TickTickTaskRange = .today,
        tickTickIncludesOverdue: Bool = true,
        quickAddEnabled: Bool = true,
        webCollectionEnabled: Bool = true,
        notesProvider: WorkspaceNotesProvider = .notion,
        notionMeetingNotesShortcut: NotionMeetingNotesShortcut = .default,
        notionNoteShortcut: NotionMeetingNotesShortcut = .noteDefault,
        quickCaptureSaveShortcut: NotionMeetingNotesShortcut = .quickCaptureSaveDefault,
        appearance: WorkspaceAppearance = .system,
        palette: WorkspacePalette = .classic,
        codexDefaultDirectoryPath: String? = nil,
        codexDefaultModel: String? = nil,
        workBuddyDefaultModel: String? = nil,
        calendarEnabled: Bool = false,
        calendarProviders: Set<WorkspaceCalendarProvider> = [.local],
        localCalendarSourceIDs: Set<String> = [],
        weComCalendarSourceIDs: Set<String> = [],
        weComCLICalendarSourceID: String? = nil,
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
        self.dshChatEnabled = dshChatEnabled
        self.naviComposerEnabled = naviComposerEnabled
        self.antigravityComposerEnabled = false
        self.workBuddyStatusEnabled = workBuddyStatusEnabled
        self.tickTickTasksEnabled = tickTickTasksEnabled
        self.tickTickTaskRange = tickTickTaskRange
        self.tickTickIncludesOverdue = tickTickIncludesOverdue
        self.quickAddEnabled = quickAddEnabled
        self.webCollectionEnabled = webCollectionEnabled
        self.notesProvider = notesProvider
        self.notionMeetingNotesShortcut = notionMeetingNotesShortcut
        self.notionNoteShortcut = notionNoteShortcut
        self.quickCaptureSaveShortcut = quickCaptureSaveShortcut
        self.appearance = appearance
        self.palette = palette
        self.codexDefaultDirectoryPath = codexDefaultDirectoryPath
        self.codexDefaultModel = codexDefaultModel
        self.workBuddyDefaultModel = workBuddyDefaultModel
        self.calendarEnabled = calendarEnabled
        self.calendarProviders = calendarProviders
        self.localCalendarSourceIDs = localCalendarSourceIDs
        self.weComCalendarSourceIDs = weComCalendarSourceIDs
        self.weComCLICalendarSourceID = weComCLICalendarSourceID
        sectionOrder = WorkspaceCardSection.allCases
        conversationOrder = WorkspaceTranscriptSource.allCases
        setDSHChatEnabled(dshChatEnabled)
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
        case dshChatEnabled
        case naviComposerEnabled
        case antigravityComposerEnabled
        case workBuddyStatusEnabled
        case tickTickTasksEnabled
        case tickTickTaskRange
        case tickTickIncludesOverdue
        case quickAddEnabled
        case webCollectionEnabled = "collectionDragEnabled"
        case pasteRouting
        case douyinSpeechMode
        case notionMeetingNotesShortcut
        case notesProvider
        case notionNoteShortcut
        case quickCaptureSaveShortcut
        case appearance
        case palette
        case fontSizes
        case codexDefaultDirectoryPath
        case codexDefaultModel
        case workBuddyDefaultModel
        case calendarEnabled
        case legacyWeComCalendarEnabled = "weComCalendarEnabled"
        case calendarProviders
        case legacyCalendarProvider = "calendarProvider"
        case localCalendarSourceIDs
        case legacyLocalCalendarSourceID = "localCalendarSourceID"
        case weComCalendarSourceIDs
        case legacyWeComCalendarSourceID = "weComCalendarSourceID"
        case weComCLICalendarSourceID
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
        dshChatEnabled = try container.decodeIfPresent(Bool.self, forKey: .dshChatEnabled) ?? false
        naviComposerEnabled = try container.decodeIfPresent(Bool.self, forKey: .naviComposerEnabled) ?? false
        antigravityComposerEnabled = try container.decodeIfPresent(Bool.self, forKey: .antigravityComposerEnabled) ?? false
        workBuddyStatusEnabled = try container.decodeIfPresent(Bool.self, forKey: .workBuddyStatusEnabled) ?? true
        tickTickTasksEnabled = try container.decode(Bool.self, forKey: .tickTickTasksEnabled)
        let storedTaskRange = try? container.decode(TickTickTaskRange.self, forKey: .tickTickTaskRange)
        tickTickTaskRange = storedTaskRange ?? .today
        // The legacy combined setting and the missing setting both defaulted to today plus overdue.
        tickTickIncludesOverdue = (try? container.decode(Bool.self, forKey: .tickTickIncludesOverdue))
            ?? (storedTaskRange == nil)
        quickAddEnabled = try container.decode(Bool.self, forKey: .quickAddEnabled)
        webCollectionEnabled = try container.decodeIfPresent(Bool.self, forKey: .webCollectionEnabled) ?? true
        pasteRouting = try container.decodeIfPresent(WorkspacePasteRouting.self, forKey: .pasteRouting) ?? .init()
        douyinSpeechMode = (try? container.decode(DouyinSpeechMode.self, forKey: .douyinSpeechMode)) ?? .defaultSelection
        notesProvider = (try? container.decode(WorkspaceNotesProvider.self, forKey: .notesProvider)) ?? .notion
        notionMeetingNotesShortcut = try container.decodeIfPresent(NotionMeetingNotesShortcut.self, forKey: .notionMeetingNotesShortcut) ?? .default
        notionNoteShortcut = try container.decodeIfPresent(NotionMeetingNotesShortcut.self, forKey: .notionNoteShortcut) ?? .noteDefault
        let savedCaptureSaveShortcut = try? container.decode(NotionMeetingNotesShortcut.self, forKey: .quickCaptureSaveShortcut)
        quickCaptureSaveShortcut = savedCaptureSaveShortcut.flatMap { $0.isValid ? $0 : nil } ?? .quickCaptureSaveDefault
        appearance = try container.decode(WorkspaceAppearance.self, forKey: .appearance)
        palette = (try? container.decode(WorkspacePalette.self, forKey: .palette)) ?? .classic
        let savedFontSizes = (try? container.decode([String: String].self, forKey: .fontSizes)) ?? [:]
        fontSizes = savedFontSizes.compactMapValues(WorkspaceFontSize.init(rawValue:))
        fontSizes.removeValue(forKey: "chatModel")
        codexDefaultDirectoryPath = try container.decodeIfPresent(String.self, forKey: .codexDefaultDirectoryPath)
        codexDefaultModel = (try? container.decode(String.self, forKey: .codexDefaultModel))?.trimmingCharacters(in: .whitespacesAndNewlines)
        if codexDefaultModel == "" { codexDefaultModel = nil }
        workBuddyDefaultModel = (try? container.decode(String.self, forKey: .workBuddyDefaultModel))?.trimmingCharacters(in: .whitespacesAndNewlines)
        if workBuddyDefaultModel == "" { workBuddyDefaultModel = nil }
        calendarEnabled = try container.decodeIfPresent(Bool.self, forKey: .calendarEnabled)
            ?? container.decodeIfPresent(Bool.self, forKey: .legacyWeComCalendarEnabled) ?? false
        let savedProviders = try container.decodeIfPresent([WorkspaceCalendarProvider].self, forKey: .calendarProviders)
        let legacyProvider = try? container.decode(WorkspaceCalendarProvider.self, forKey: .legacyCalendarProvider)
        let savedLocalSources = try container.decodeIfPresent([String].self, forKey: .localCalendarSourceIDs)
        let previousLocalSource = try container.decodeIfPresent(String.self, forKey: .legacyLocalCalendarSourceID)
        localCalendarSourceIDs = Set(savedLocalSources ?? [previousLocalSource].compactMap { $0 })
        let savedWeComSources = try container.decodeIfPresent([String].self, forKey: .weComCalendarSourceIDs)
        let previousWeComSource = legacyProvider == nil ? nil
            : try container.decodeIfPresent(String.self, forKey: .legacyWeComCalendarSourceID)
        weComCalendarSourceIDs = Set(savedWeComSources ?? [previousWeComSource].compactMap { $0 })
        weComCLICalendarSourceID = try container.decodeIfPresent(String.self, forKey: .weComCLICalendarSourceID)
        if let savedProviders {
            calendarProviders = Set(savedProviders)
        } else {
            // Keep CLI enabled only when it was the active source in the old settings.
            calendarProviders = [legacyProvider ?? .local]
            if !localCalendarSourceIDs.isEmpty { calendarProviders.insert(.local) }
            if !weComCalendarSourceIDs.isEmpty { calendarProviders.insert(.weCom) }
        }
        let storedLegacyOrder = (try? container.decode([String].self, forKey: .applicationOrder)) ?? []
        // In applicationOrder only, "dsh" referred to the retired model tab, not DeepSeek Harness.
        let legacyOrder = storedLegacyOrder
            .filter { $0 != "dsh" && $0 != "chatModel" }
            .completingOrder(with: ["codex", "workBuddy", "tickTick", "notion", "muse"])
        let storedConversations = try? container.decode([String].self, forKey: .conversationOrder)
        conversationOrder = (storedConversations ?? legacyOrder)
            .compactMap(WorkspaceTranscriptSource.init(rawValue:))
            .completingOrder(with: WorkspaceTranscriptSource.allCases)
        if let storedSections = try? container.decode([String].self, forKey: .sectionOrder) {
            let hasQuickCapturePosition = storedSections.contains(WorkspaceCardSection.quickCapture.rawValue)
            sectionOrder = storedSections.compactMap { value -> WorkspaceCardSection? in
                if value == "notion", !hasQuickCapturePosition { return .quickCapture }
                return WorkspaceCardSection(rawValue: value)
            }.completingOrder(with: WorkspaceCardSection.allCases)
        } else {
            sectionOrder = WorkspaceCardSection.allCases
            if !storedLegacyOrder.isEmpty {
                sectionOrder = migratedSectionOrder(from: legacyOrder)
            }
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
        try container.encode(dshChatEnabled, forKey: .dshChatEnabled)
        try container.encode(naviComposerEnabled, forKey: .naviComposerEnabled)
        try container.encode(antigravityComposerEnabled, forKey: .antigravityComposerEnabled)
        try container.encode(workBuddyStatusEnabled, forKey: .workBuddyStatusEnabled)
        try container.encode(tickTickTasksEnabled, forKey: .tickTickTasksEnabled)
        try container.encode(tickTickTaskRange, forKey: .tickTickTaskRange)
        try container.encode(tickTickIncludesOverdue, forKey: .tickTickIncludesOverdue)
        try container.encode(quickAddEnabled, forKey: .quickAddEnabled)
        try container.encode(webCollectionEnabled, forKey: .webCollectionEnabled)
        try container.encode(pasteRouting, forKey: .pasteRouting)
        try container.encode(douyinSpeechMode, forKey: .douyinSpeechMode)
        try container.encode(notesProvider, forKey: .notesProvider)
        try container.encode(notionMeetingNotesShortcut, forKey: .notionMeetingNotesShortcut)
        try container.encode(notionNoteShortcut, forKey: .notionNoteShortcut)
        try container.encode(quickCaptureSaveShortcut, forKey: .quickCaptureSaveShortcut)
        try container.encode(appearance, forKey: .appearance)
        try container.encode(palette, forKey: .palette)
        if !fontSizes.isEmpty { try container.encode(fontSizes, forKey: .fontSizes) }
        try container.encodeIfPresent(codexDefaultDirectoryPath, forKey: .codexDefaultDirectoryPath)
        try container.encodeIfPresent(codexDefaultModel, forKey: .codexDefaultModel)
        try container.encodeIfPresent(workBuddyDefaultModel, forKey: .workBuddyDefaultModel)
        try container.encode(calendarEnabled, forKey: .calendarEnabled)
        try container.encode(WorkspaceCalendarProvider.allCases.filter { calendarProviders.contains($0) }, forKey: .calendarProviders)
        try container.encode(localCalendarSourceIDs.sorted(), forKey: .localCalendarSourceIDs)
        try container.encode(weComCalendarSourceIDs.sorted(), forKey: .weComCalendarSourceIDs)
        try container.encodeIfPresent(weComCLICalendarSourceID, forKey: .weComCLICalendarSourceID)
        try container.encode(sectionOrder.map(\.rawValue), forKey: .sectionOrder)
        try container.encode(conversationOrder.map(\.rawValue), forKey: .conversationOrder)
    }

    public func fontSize(for application: WorkspaceFontApplication) -> WorkspaceFontSize {
        fontSizes[application.rawValue] ?? application.defaultSize
    }

    public mutating func setFontSize(_ size: WorkspaceFontSize, for application: WorkspaceFontApplication) {
        fontSizes[application.rawValue] = size == application.defaultSize ? nil : size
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

    public var showsWorkspaceRefreshButton: Bool {
        calendarEnabled || tickTickTasksEnabled
    }

    public var showsQuickAdd: Bool {
        normalized.quickAddEnabled
    }

    public var showsWorkspaceNoteActions: Bool {
        codexUsageEnabled || notesProvider != .notion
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

    public mutating func setNaviComposerEnabled(_ enabled: Bool) {
        naviComposerEnabled = enabled
        if enabled, !visibleConversationSources.contains(.navi), let last = visibleConversationSources.last {
            moveConversation(.navi, relativeTo: last, after: false)
        }
    }

    public mutating func setDSHChatEnabled(_ enabled: Bool) {
        dshChatEnabled = enabled
        let visible = visibleConversationSources
        if enabled, !visible.contains(.dsh), let last = visible.last {
            moveConversation(.dsh, relativeTo: last, after: false)
        }
    }

    public mutating func setAntigravityComposerEnabled(_ enabled: Bool) {
        antigravityComposerEnabled = enabled
        if enabled, !visibleConversationSources.contains(.antigravity), let last = visibleConversationSources.last {
            moveConversation(.antigravity, relativeTo: last, after: false)
        }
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
            if value == anchor { return .aiChat }
            if value == "notion" { return .quickCapture }
            return WorkspaceCardSection(rawValue: value)
        }.completingOrder(with: WorkspaceCardSection.allCases)
    }
}

public final class UserDefaultsPopupWorkspacePreferencesStore: @unchecked Sendable {
    private let defaults: UserDefaults
    private let key: String
    private let edition: NexusEdition
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    public init(
        defaults: UserDefaults = .standard,
        key: String = "com.lucasfong.codex-notch.popup-workspace-preferences",
        edition: NexusEdition = .current
    ) {
        self.defaults = defaults
        self.key = key
        self.edition = edition
        encoder = JSONEncoder()
        decoder = JSONDecoder()
    }

    public func load() throws -> PopupWorkspacePreferences {
        if let data = defaults.data(forKey: key),
           let saved = try? decoder.decode(PopupWorkspacePreferences.self, from: data) {
            return saved
        }
        return .initialPreferences(for: edition)
    }

    public func save(_ preferences: PopupWorkspacePreferences) throws {
        defaults.set(try encoder.encode(preferences), forKey: key)
    }
}

public enum PopupWorkspaceRefreshPolicy {
    public static func allows(
        _ module: WorkspaceModule, preferences: PopupWorkspacePreferences,
        force: Bool = false, edition: NexusEdition = .current
    ) -> Bool {
        // Preserve the local menu's CLI check. A global refresh never opts beta into a service.
        preferences.isModuleEnabled(module) || (module == .workBuddyStatus && force && edition == .local)
    }
}
