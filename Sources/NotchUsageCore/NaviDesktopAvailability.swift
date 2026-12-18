public enum NaviDesktopAvailability: Equatable, Sendable {
    case unchecked
    case notInstalled
    case authorizationRequired
    case notRunning
    case ready

    public init(installed: Bool, trusted: Bool, running: Bool) {
        if !installed {
            self = .notInstalled
        } else if !trusted {
            self = .authorizationRequired
        } else if !running {
            self = .notRunning
        } else {
            self = .ready
        }
    }

    public var message: String? {
        switch self {
        case .unchecked: "尚未检查本机 Navi 连接。"
        case .notInstalled: "请安装 Navi 桌面端并登录。"
        case .authorizationRequired: "Nexus 尚未获得辅助功能权限。"
        case .notRunning: "请打开并登录 Navi，再回到 Nexus。"
        case .ready: nil
        }
    }
}
