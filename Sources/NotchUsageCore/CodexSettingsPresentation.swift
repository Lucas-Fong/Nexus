package enum CodexConnectionState: Equatable, Sendable {
    case disabled
    case checking
    case connected
    case unavailable(String)

    package var title: String {
        switch self {
        case .disabled: "未启用"
        case .checking: "检测中"
        case .connected: "已连接"
        case .unavailable: "检测失败"
        }
    }

    package var detail: String {
        switch self {
        case .disabled: "打开「在工作台显示 Codex」后可测试连接。"
        case .checking: "正在读取本机 Codex 额度…"
        case .connected: "可读取本机 Codex 额度。"
        case let .unavailable(message): "\(message)。可重试或查看下方的连接指引。"
        }
    }

    package var canTest: Bool {
        switch self {
        case .disabled, .checking: false
        case .connected, .unavailable: true
        }
    }
}

extension PopupWorkspacePreferences {
    package var codexComposerSummary: String {
        guard codexUsageEnabled else {
            return codexComposerEnabled ? "已开启，显示 Codex 后生效" : "输入框已关闭"
        }
        if !codexComposerEnabled { return "已关闭，仍可在「对话记录」查看额度" }
        if !visibleConversationSources.contains(.codex) {
            return "已开启，需在「显示」中排入前 \(Self.visibleConversationLimit) 位"
        }
        return "已开启，可在工作台发起 Codex 对话"
    }
}
