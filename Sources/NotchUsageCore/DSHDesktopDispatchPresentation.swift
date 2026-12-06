import Foundation

/// DSH 桌面端投递的可验证结果。仅 `.delivered` 代表已经调用到 DSH 的发送按钮。
public enum DSHDesktopDispatchOutcome: Equatable, Sendable {
    case delivered
    case desktopNotRunning
    case accessibilityPermissionRequired
    case composerUnavailable
    case modelNotReady
    case failed(String)
}

public enum DSHDesktopDispatchPresentation {
    public static func status(for outcome: DSHDesktopDispatchOutcome) -> DSHDispatchStatus {
        switch outcome {
        case .delivered:
            .completed
        case .desktopNotRunning, .accessibilityPermissionRequired, .composerUnavailable, .modelNotReady, .failed:
            .warning
        }
    }

    public static func message(for outcome: DSHDesktopDispatchOutcome) -> String {
        switch outcome {
        case .delivered:
            "已投递至 DSH"
        case .desktopNotRunning:
            "请先打开 DeepSeek Harness"
        case .accessibilityPermissionRequired:
            "请允许 Nexus 控制 DeepSeek Harness"
        case .composerUnavailable:
            "DSH 消息输入区未接受自动输入"
        case .modelNotReady:
            "DSH 尚未选择模型，无法发送"
        case let .failed(message):
            message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? "DSH 投递失败"
                : message
        }
    }

    /// 顶部状态点只表达 Nexus 的 DSH 投递连接。成功投递不会“奖励”绿点；
    /// 绿点来自已经配置好的 DSH CLI 与 API Key。桌面辅助功能授权只影响
    /// 可选的桌面自动化，不能把已配置的 DSH 连接误报成未连接。
    public static func connectionStatus(
        hasConfiguredDSH: Bool,
        latestOutcome: DSHDesktopDispatchOutcome?
    ) -> DSHConnectionStatus {
        guard hasConfiguredDSH else {
            return .disconnected
        }
        guard let latestOutcome, latestOutcome != .delivered else {
            return .connected
        }
        return .warning
    }
}

public enum DSHConnectionStatus: Equatable, Sendable {
    case disconnected
    case connected
    case warning

    public var indicator: DSHStatusIndicator {
        switch self {
        case .disconnected:
            .neutral
        case .connected:
            .green
        case .warning:
            .yellow
        }
    }

    public var accessibilityMessage: String {
        switch self {
        case .disconnected:
            "DSH 未连接"
        case .connected:
            "DSH 已连接"
        case .warning:
            "DSH 已连接，但最近一次投递有错误"
        }
    }
}

/// DSH 桌面端目前公开给 macOS 辅助功能树的稳定控件标签。
/// 标签匹配同时覆盖中文与英文，以避免 DSH 切换界面语言时误报投递失败。
public enum DSHDesktopAccessibilityLabels {
    public static let bundleIdentifier = "com.deepseek.dsh"

    public static func isNewSession(_ label: String) -> Bool {
        normalized(label) == "新建会话" || normalized(label) == "new session"
    }

    public static func isComposer(_ label: String) -> Bool {
        let label = normalized(label)
        return label.contains("发消息或创建任务") || label.contains("message or create a task")
    }

    public static func isSend(_ label: String) -> Bool {
        normalized(label) == "发送消息" || normalized(label) == "send message"
    }

    private static func normalized(_ label: String) -> String {
        label.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// DSH 的本机连接准备度。它只描述 Nexus 能否启动本机 DSH CLI，
/// 不把 API Key 的存在误表述成 DeepSeek 账户、模型或任务执行成功。
public enum DSHConnectionState: Equatable, Sendable {
    case unconfigured
    case needsAPIKey
    case connected

    public static func resolve(hasExecutable: Bool, hasAPIKey: Bool) -> Self {
        guard hasExecutable else { return .unconfigured }
        return hasAPIKey ? .connected : .needsAPIKey
    }

    public var title: String {
        switch self {
        case .unconfigured:
            "未配置"
        case .needsAPIKey:
            "需要 API Key"
        case .connected:
            "已连接"
        }
    }

    public var detail: String {
        switch self {
        case .unconfigured:
            "尚未找到或配置 DSH CLI。"
        case .needsAPIKey:
            "已找到 DSH CLI，仍需保存 DeepSeek API Key。"
        case .connected:
            "DSH CLI 与 DeepSeek API Key 已配置。"
        }
    }
}
