import CoreGraphics

public enum WorkspaceFontSize: String, CaseIterable, Codable, Sendable {
    case small
    case standard
    case large

    public var title: String {
        switch self {
        case .small: "较小"
        case .standard: "标准"
        case .large: "较大"
        }
    }

    public func points(_ standardSize: CGFloat) -> CGFloat {
        switch self {
        case .small: standardSize - 1
        case .standard: standardSize
        case .large: standardSize + 2
        }
    }
}

public enum WorkspaceFontApplication: String, CaseIterable, Identifiable, Sendable {
    case codex, workBuddy, muse, dsh, navi, antigravity, tickTick, calendar, notion, cubox

    public var id: Self { self }

    public var settingsSection: PopupWorkspaceSettingsSection {
        switch self {
        case .codex: .codex
        case .workBuddy: .workBuddy
        case .muse: .muse
        case .dsh: .dsh
        case .navi: .navi
        case .antigravity: .antigravity
        case .tickTick: .tickTick
        case .calendar: .calendar
        case .notion: .notion
        case .cubox: .cubox
        }
    }

    var defaultSize: WorkspaceFontSize { self == .tickTick ? .small : .standard }
}
