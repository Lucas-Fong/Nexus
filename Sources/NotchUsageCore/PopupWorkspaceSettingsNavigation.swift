import Foundation

public enum PopupWorkspaceSettingsSidebarGroup: String, CaseIterable, Identifiable, Sendable {
    case common = "公共设置"
    case aiPlatforms = "AI 平台"
    case tools = "工具"
    case featureEntries = "功能入口"

    public var id: Self { self }
}

public enum PopupWorkspaceSettingsConnectedApplication: String, Equatable, Sendable {
    case codex
    case workBuddy
    case muse
    case tickTick
    case notion
    case feishu
    case flomo
    case cubox

    public var bundledIconResourceName: String {
        switch self {
        case .codex: "codex"
        case .workBuddy: "workbuddy"
        case .muse: "muse"
        case .tickTick: "ticktick"
        case .notion: "notion"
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
        case .application(.codex):
            "chevron.left.forwardslash.chevron.right"
        case .application(.workBuddy):
            "person.2"
        case .application(.muse):
            "bubble.left.and.bubble.right"
        case .application(.tickTick):
            "checklist"
        case .application(.notion):
            "waveform"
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
    case support = "支持"
    case codex = "Codex"
    case chatModel = "对话模型"
    case workBuddy = "WorkBuddy"
    case muse = "Muse"
    case tickTick = "滴答清单"
    case calendar = "日历"
    case notion = "Notion"
    case feishu = "飞书"
    case flomo = "Flomo"
    case cubox = "Cubox"
    case collection = "网页收藏"
    case notes = "笔记与会议纪要"
    case quickCapture = "速记"

    public var id: Self { self }

    public var sidebarGroup: PopupWorkspaceSettingsSidebarGroup {
        switch self {
        case .display, .appearance, .support:
            .common
        case .codex, .chatModel, .workBuddy, .muse:
            .aiPlatforms
        case .tickTick, .calendar, .notion, .feishu, .flomo, .cubox:
            .tools
        case .collection, .notes, .quickCapture:
            .featureEntries
        }
    }

    public static func sections(in group: PopupWorkspaceSettingsSidebarGroup) -> [Self] {
        allCases.filter { $0.sidebarGroup == group }
    }

    public var sidebarIcon: PopupWorkspaceSettingsSidebarIcon {
        switch self {
        case .display: .system("rectangle.on.rectangle")
        case .appearance: .system("paintpalette")
        case .support: .system("lifepreserver")
        case .codex: .application(.codex)
        case .chatModel: .system("sparkles")
        case .muse: .application(.muse)
        case .workBuddy: .application(.workBuddy)
        case .tickTick: .application(.tickTick)
        case .calendar: .system("calendar")
        case .collection: .system("bookmark")
        case .notes: .system("note.text")
        case .quickCapture: .system("square.and.pencil")
        case .notion: .application(.notion)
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
        case .display: "设置工作台入口和菜单栏图标，调整应用显示顺序。"
        case .appearance: "设置主题和各应用在工作台中的字号。"
        case .support: "下载当前运行期间的脱敏错误日志。"
        case .codex: "检查 Codex 本地状态，设置额度显示和新任务工作目录。"
        case .chatModel: "选择 DeepSeek、OpenAI（GPT）或配置兼容接口。"
        case .muse: "连接个人版 Muse 的主聊天，设置刘海工作台显示。"
        case .workBuddy: "检测本机 WorkBuddy CLI，设置工作台状态显示。"
        case .tickTick: "管理 Open API 连接、默认清单和工作台任务。"
        case .calendar: "选择 macOS 本地日历或企业微信，在工作台查看下一场日程。"
        case .collection: "开启网页收藏并选择保存去向。"
        case .notes: "设置笔记和会议纪要的保存去向与全局快捷键。"
        case .quickCapture: "选择速记的保存去向和保存快捷键。"
        case .notion: "管理 Notion 的笔记、速记和网页收藏接入。"
        case .feishu: "连接飞书并选择网页收藏、笔记和速记的文件夹。"
        case .flomo: "连接 Flomo 记录 API。配置后可从工作台的速记直接保存。"
        case .cubox: "设置 Cubox 收藏 API 和默认收藏夹。"
        }
    }
}
