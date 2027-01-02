import Foundation

package struct AIConnectionSummary: Equatable, Sendable {
    package enum Indicator: Equatable, Sendable {
        case idle, checking, available, connected, warning
    }

    package let indicator: Indicator
    package let title: String
    package let detail: String

    package init(_ indicator: Indicator, _ title: String, _ detail: String) {
        self.indicator = indicator
        self.title = title
        self.detail = detail
    }
}

extension CodexConnectionState {
    package var settingsSummary: AIConnectionSummary {
        let indicator: AIConnectionSummary.Indicator = switch self {
        case .disabled: .idle
        case .checking: .checking
        case .connected: .connected
        case .unavailable: .warning
        }
        return AIConnectionSummary(indicator, title, detail)
    }
}

package enum WorkBuddyConnectionState: Equatable, Sendable {
    case unchecked
    case checking
    case available(String)
    case unavailable(String)

    package var settingsSummary: AIConnectionSummary {
        switch self {
        case .unchecked:
            AIConnectionSummary(.idle, "尚未检测", "测试只读取本机 CodeBuddy CLI 版本。")
        case .checking:
            AIConnectionSummary(.checking, "检测中", "正在读取 CodeBuddy CLI 版本…")
        case let .available(version):
            AIConnectionSummary(.available, "CLI 可用", "CodeBuddy CLI \(version) · 未验证账号或积分授权。")
        case let .unavailable(message):
            AIConnectionSummary(.warning, "检测失败", "\(message)。可重试或查看下方的连接指引。")
        }
    }
}

extension MuseChatModel.State {
    package func settingsSummary(issue: String?, version: String?) -> AIConnectionSummary {
        let indicator: AIConnectionSummary.Indicator = switch self {
        case .disconnected: .idle
        case .opening, .reconnecting: .checking
        case .connected: .connected
        case .waitingToRetry, .authorizationRequired, .unavailable: .warning
        }
        let fallback = switch self {
        case .disconnected: "连接个人版 Muse 的主聊天。"
        case .opening, .reconnecting: "正在等待 Muse CLI 响应…"
        case .connected: "可在工作台与 Muse 主聊天收发消息。"
        case .waitingToRetry: "可立即重试或停止自动重连。"
        case .authorizationRequired: "请按下方连接指引重新授权。"
        case .unavailable: "请检查本机 Muse CLI 后重试。"
        }
        let detail = issue ?? fallback
        return AIConnectionSummary(indicator, title, version.map { "\(detail)\nmuse-cli \($0)" } ?? detail)
    }
}

package enum NaviConnectionCheck: Equatable, Sendable {
    case unchecked, checking, connected, failed(String)

    package var hasResult: Bool {
        switch self {
        case .unchecked, .checking: false
        case .connected, .failed: true
        }
    }

    package func summary(for availability: NaviDesktopAvailability) -> AIConnectionSummary {
        // 桌面端正在运行只说明可以开始检查，也要核实聊天输入框。
        switch availability {
        case .unchecked: return AIConnectionSummary(.idle, "尚未检测", "检查本机 Navi 的聊天输入框是否可用。")
        case .notInstalled: return AIConnectionSummary(.warning, "未安装 Navi", "请安装 Navi 桌面端并登录。")
        case .authorizationRequired: return AIConnectionSummary(.warning, "需要授权", "请为 Nexus 开启辅助功能权限。")
        case .notRunning: return AIConnectionSummary(.warning, "Navi 未运行", "请打开并登录 Navi，再回到 Nexus。")
        case .ready: break
        }
        switch self {
        case .unchecked: return AIConnectionSummary(.available, "Navi 正在运行", "请检查聊天输入框是否可用。")
        case .checking: return AIConnectionSummary(.checking, "检测中", "正在检查本机 Navi 的聊天输入框…")
        case .connected: return AIConnectionSummary(.connected, "已连接", "已连接本机 Navi，聊天输入框可用。")
        case let .failed(message): return AIConnectionSummary(.warning, "检测失败", message)
        }
    }
}

package enum DSHConnectionCheck: Equatable, Sendable {
    case unchecked, missingCLI, available, checking, connected, failed(String)

    package var summary: AIConnectionSummary {
        switch self {
        case .unchecked:
            AIConnectionSummary(.idle, "尚未检测", "测试连接会查找本机 DSH 并发送一条测试消息。")
        case .missingCLI:
            AIConnectionSummary(.warning, "未找到 CLI", "请检查 DSH 的安装位置或手动指定 CLI 路径。")
        case .available:
            AIConnectionSummary(.available, "CLI 可用", "尚未验证模型回复。测试连接会发送一条消息。")
        case .checking:
            AIConnectionSummary(.checking, "检测中", "正在等待 DSH 回复…")
        case .connected:
            AIConnectionSummary(.connected, "已连接", "已收到 DSH 模型回复。")
        case let .failed(message):
            AIConnectionSummary(.warning, "检测失败", Self.failureDetail(message))
        }
    }

    // CLI 的原始错误可能包含请求头和凭证，摘要只展示对应的处理建议。
    private static func failureDetail(_ message: String) -> String {
        let lower = message.lowercased()
        if lower.contains("api key") || lower.contains("credential") || lower.contains("401") || lower.contains("403") {
            return "请检查 Harness 的授权或在「访问凭证」中更新 API Key。"
        }
        if lower.contains("超时") || lower.contains("timeout") || lower.contains("timed out") {
            return "等待 DSH 回复超时，请检查网络后重试。"
        }
        if lower.contains("启动") || lower.contains("可执行") {
            return "无法启动 DSH，请检查 CLI 路径和工作目录。"
        }
        return "未收到有效的模型回复。请检查 DSH 配置后重试。"
    }
}

extension DSHConfiguration {
    package var credentialSummary: String {
        apiKeyFile.isEmpty ? "使用 Harness 官方 API 通道的凭证" : "已指定本机 API Key 文件"
    }
}

package enum DSHSetting: String, Identifiable {
    case executable = "CLI 路径"
    case directory = "工作目录"
    case credential = "访问凭证"

    package var id: Self { self }

    package func initialValue(in configuration: DSHConfiguration) -> String {
        switch self {
        case .executable: configuration.executablePath
        case .directory: configuration.workingDirectory
        case .credential: ""
        }
    }

    // 每次只改动当前字段。凭证输入只决定是否切换文件，配置本身不存储密钥。
    package func draft(in configuration: DSHConfiguration, input: String, localKeyFile: String) -> DSHConfiguration {
        var draft = configuration
        switch self {
        case .executable, .directory:
            let path = (input.trimmingCharacters(in: .whitespacesAndNewlines) as NSString).expandingTildeInPath
            if self == .executable {
                draft.executablePath = path
            } else {
                draft.workingDirectory = path
            }
        case .credential:
            if !input.isEmpty { draft.apiKeyFile = localKeyFile }
        }
        return draft
    }
}

extension PopupWorkspacePreferences {
    package func conversationDisplayDetail(for source: WorkspaceTranscriptSource, edition: NexusEdition = .current) -> String? {
        // Codex 另有输入框开关，排序提示由该行展示。
        let enabled = source == .codex ? codexUsageEnabled : source.isEnabled(in: self)
        if enabled {
            guard source != .codex, !visibleConversationSources.contains(source) else { return nil }
            return "已开启，需在「显示 → AI 对话顺序」中排入前 \(Self.visibleConversationLimit) 位。"
        }
        switch source {
        case .codex:
            return edition == .beta
                ? "已保留设置。启用后将通过本机 Codex CLI 读取额度和模型列表。"
                : "Codex 已隐藏，保留输入框、模型和工作目录设置。"
        case .workBuddy:
            return edition == .beta
                ? "已保留默认模型。启用后将检测本机 CodeBuddy CLI 并读取模型列表。"
                : "CodeBuddy 已隐藏，保留默认模型设置。"
        case .muse:
            return "已隐藏对话框。连接 Muse CLI 时会同时开启显示。"
        case .dsh, .navi, .antigravity:
            return "已隐藏对话入口。开启后将排入工作台前 \(Self.visibleConversationLimit) 位。"
        }
    }
}
