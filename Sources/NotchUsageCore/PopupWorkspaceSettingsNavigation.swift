import Foundation

extension WorkspaceNotesProvider {
    public var settings: PopupWorkspaceSettingsSection {
        switch self {
        case .notion: .notion
        case .obsidian: .obsidian
        case .feishu: .feishu
        }
    }
}

public enum PopupWorkspaceSettingsSidebarGroup: String, CaseIterable, Identifiable, Sendable {
    case common = "公共设置"
    case aiPlatforms = "AI 平台"
    case tools = "工具"
    case featureEntries = "功能入口"

    public var id: Self { self }
}

public struct PopupWorkspaceSettingsSidebarState: Sendable {
    public private(set) var selectedSection: PopupWorkspaceSettingsSection
    public private(set) var expandedGroups: Set<PopupWorkspaceSettingsSidebarGroup>
    public private(set) var revealRequestID = UUID()
    public var search = ""

    public init(selectedSection: PopupWorkspaceSettingsSection = .display) {
        self.selectedSection = selectedSection
        expandedGroups = [selectedSection.sidebarGroup]
    }

    public var isSearching: Bool {
        !search.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    public var searchResults: [PopupWorkspaceSettingsSection] {
        isSearching ? PopupWorkspaceSettingsSection.sections(matching: search) : []
    }

    public func visibleSections(in group: PopupWorkspaceSettingsSidebarGroup) -> [PopupWorkspaceSettingsSection] {
        guard isSearching || expandedGroups.contains(group) else { return [] }
        return PopupWorkspaceSettingsSection.sections(in: group, matching: search)
    }

    public mutating func toggleGroup(_ group: PopupWorkspaceSettingsSidebarGroup) {
        guard !isSearching else { return }
        if expandedGroups.remove(group) == nil {
            expandedGroups.insert(group)
        }
    }

    public mutating func openSection(_ section: PopupWorkspaceSettingsSection) {
        selectedSection = section
        expandedGroups.insert(section.sidebarGroup)
        search = ""
        revealRequestID = UUID()
    }
}

public enum PopupWorkspaceSettingsConnectedApplication: String, Equatable, Sendable {
    case codex
    case dsh
    case codeBuddy
    case muse
    case navi
    case tickTick
    case notion
    case obsidian
    case feishu
    case flomo
    case cubox

    public var bundledIconResourceName: String {
        switch self {
        case .codex: "codex"
        case .dsh: "dsh"
        case .codeBuddy: "codebuddy"
        case .muse: "muse"
        case .navi: "navi"
        case .tickTick: "ticktick"
        case .notion: "notion"
        case .obsidian: "obsidian"
        case .feishu: "feishu"
        case .flomo: "flomo"
        case .cubox: "cubox"
        }
    }
}

public enum PopupWorkspaceSettingsSidebarIcon: Equatable, Sendable {
    case system(String)
    case application(PopupWorkspaceSettingsConnectedApplication)

    public var fallbackSystemSymbolName: String {
        switch self {
        case .system(let symbolName):
            symbolName
        case .application(.dsh):
            "terminal"
        case .application(.codex):
            "chevron.left.forwardslash.chevron.right"
        case .application(.codeBuddy):
            "terminal"
        case .application(.muse), .application(.navi):
            "bubble.left.and.bubble.right"
        case .application(.tickTick):
            "checklist"
        case .application(.notion):
            "waveform"
        case .application(.obsidian):
            "diamond.fill"
        case .application(.feishu):
            "doc.on.doc"
        case .application(.flomo):
            "square.and.pencil"
        case .application(.cubox):
            "tray.full"
        }
    }
}

public enum PopupWorkspaceSettingsSection: String, CaseIterable, Identifiable, Sendable {
    case display = "显示"
    case appearance = "外观"
    case sharedModel = "基础模型"
    case permissions = "应用权限"
    case support = "支持"
    case codex = "Codex"
    case workBuddy = "CodeBuddy"
    case muse = "Muse"
    case dsh = "DeepSeek Harness"
    case navi = "Navi"
    case antigravity = "Antigravity"
    case tickTick = "滴答清单"
    case calendar = "日历"
    case notion = "Notion"
    case obsidian = "Obsidian"
    case feishu = "飞书"
    case flomo = "Flomo"
    case cubox = "Cubox"
    case paste = "粘贴"
    case collection = "网页收藏"
    case notes = "笔记"

    public var id: Self { self }

    private var previousTitles: [String] {
        self == .notes ? ["速记", "笔记与会议纪要", "笔记和会议纪要"] : []
    }

    public init?(rawValue: String) {
        guard let section = Self.allCases.first(where: {
            $0.rawValue == rawValue || $0.previousTitles.contains(rawValue)
        }) else { return nil }
        self = section
    }

    public var sidebarGroup: PopupWorkspaceSettingsSidebarGroup {
        switch self {
        case .display, .appearance, .sharedModel, .permissions, .support:
            .common
        case .codex, .workBuddy, .muse, .dsh, .navi, .antigravity:
            .aiPlatforms
        case .tickTick, .calendar, .notion, .obsidian, .feishu, .flomo, .cubox:
            .tools
        case .paste, .collection, .notes:
            .featureEntries
        }
    }

    public var sidebarSummary: String? {
        self == .notes ? "含速记、纪要" : nil
    }

    public static func sections(in group: PopupWorkspaceSettingsSidebarGroup? = nil, matching search: String = "") -> [Self] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        return allCases.filter { section in
            if let group, section.sidebarGroup != group { return false }
            if query.isEmpty || section.rawValue.localizedStandardContains(query) { return true }
            if section.sidebarSummary?.localizedStandardContains(query) == true { return true }
            let keywords = section == .notes
                ? ["保存速记", "速记保存去向", "速记快捷键", "新建笔记", "创建会议纪要", "全局快捷键"]
                : []
            return (section.previousTitles + keywords).contains { $0.localizedStandardContains(query) }
        }
    }

    public var sidebarIcon: PopupWorkspaceSettingsSidebarIcon {
        switch self {
        case .display: .system("rectangle.on.rectangle")
        case .appearance: .system("paintpalette")
        case .sharedModel: .system("sparkles")
        case .permissions: .system("hand.raised")
        case .support: .system("lifepreserver")
        case .codex: .application(.codex)
        case .dsh: .application(.dsh)
        case .muse: .application(.muse)
        case .navi: .application(.navi)
        case .antigravity: .system("sparkles")
        case .workBuddy: .application(.codeBuddy)
        case .tickTick: .application(.tickTick)
        case .calendar: .system("calendar")
        case .paste: .system("doc.on.clipboard")
        case .collection: .system("bookmark")
        case .notes: .system("note.text")
        case .notion: .application(.notion)
        case .obsidian: .application(.obsidian)
        case .feishu: .application(.feishu)
        case .flomo: .application(.flomo)
        case .cubox: .application(.cubox)
        }
    }

    public var icon: String {
        sidebarIcon.fallbackSystemSymbolName
    }

    public var subtitle: String {
        switch self {
        case .display: "选择工作台入口，调整菜单栏图标和应用顺序。"
        case .appearance: "设置明暗模式、配色和工作台字号。"
        case .sharedModel: "设置 Nexus 识别待办时使用的模型，不影响各 AI 平台的对话。"
        case .permissions: "查看系统权限，管理各服务的连接与授权。"
        case .support: NexusEdition.current == .beta
            ? "检查内测更新，查看本次运行的最近 5 条错误或下载日志。"
            : "查看当前版本、本次运行的最近 5 条错误或下载日志。"
        case .codex: "检查本机连接，设置对话输入框、默认模型和新任务的工作目录。"
        case .dsh: "设置本机 DSH、测试连接并管理工作台对话入口。"
        case .muse: "连接个人版 Muse 的主聊天，设置刘海工作台显示。"
        case .navi: "在刘海工作台使用本机 Navi 对话。"
        case .antigravity: "检查本机 Antigravity 连接，管理工作台对话入口。"
        case .workBuddy: "检测本机 CodeBuddy CLI，设置默认模型和工作台显示。"
        case .tickTick: "管理 Open API 连接、默认清单和工作台任务。"
        case .calendar: "可启用多个来源，日程按时间合并显示。"
        case .paste: "设置工作台粘贴按钮如何处理文本、图片和链接。"
        case .collection: "设置网页收藏去向、抖音转录与图片转存。"
        case .notes: "速记可单独选择保存去向，笔记和会议纪要共用同一服务。"
        case .notion: "管理 Notion 账号和各功能的保存去向。"
        case .obsidian: "选择本机仓库，设置网页收藏、笔记、会议纪要和速记的保存目录。"
        case .feishu: "管理飞书连接和各功能的保存去向。"
        case .flomo: "连接 Flomo 记录 API。配置后可从工作台的速记直接保存。"
        case .cubox: "设置 Cubox 收藏 API 和默认收藏夹。"
        }
    }
}
