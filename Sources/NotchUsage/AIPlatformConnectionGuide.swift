import AppKit
import NotchUsageCore
import SwiftUI

struct AIPlatformConnectionGuide: View {
    let platform: PopupWorkspaceSettingsSection
    @Environment(\.workspaceAccent) private var accent
    @State private var expanded = false
    @State private var hovering = false

    var body: some View {
        if platform.sidebarGroup == .aiPlatforms {
            guideContent
                .background(.background, in: RoundedRectangle(cornerRadius: 12))
                .overlay {
                    RoundedRectangle(cornerRadius: 12)
                        .strokeBorder(Color(nsColor: .separatorColor).opacity(0.6), lineWidth: 0.5)
                        .allowsHitTesting(false)
                }
        } else {
            GroupBox { guideContent }
        }
    }

    private var guideContent: some View {
        VStack(alignment: .leading, spacing: 0) {
            headerButton
            if expanded {
                VStack(alignment: .leading, spacing: 8) {
                    instructions
                }
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.bottom, 14)
            }
        }
    }

    private var headerButton: some View {
        Button {
            withAnimation(.easeInOut(duration: 0.15)) { expanded.toggle() }
        } label: {
            HStack(spacing: 12) {
                SettingsRowIcon(symbol: "book.closed", active: false)
                VStack(alignment: .leading, spacing: 4) {
                    Text("连接指引").fontWeight(.medium)
                    Text("安装与授权步骤")
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: expanded ? "chevron.down" : "chevron.right")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityHidden(true)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(hovering ? accent.opacity(0.06) : Color.clear, in: RoundedRectangle(cornerRadius: 12))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityLabel("连接指引")
        .accessibilityValue(expanded ? "已展开" : "已折叠")
        .accessibilityHint("展开或折叠安装与授权步骤")
        .help("展开或折叠连接指引")
    }

    @ViewBuilder
    private var instructions: some View {
        switch platform {
        case .codex:
            Text("需要本机 Codex CLI。首次安装可先安装 Node.js LTS，再在 macOS「终端」执行：")
            TerminalCommand(command: "npm install -g @openai/codex")
            Text("执行以下命令，在浏览器中登录 ChatGPT 账号。")
            TerminalCommand(command: "codex login")
            Text("回到 Nexus，开启「在工作台显示 Codex」，点击「测试并刷新」。")
            GuideLinks {
                GuideLink(title: "下载 Node.js", destination: URL(string: "https://nodejs.org/en/download")!)
                GuideLink(title: "Codex CLI 安装说明", destination: URL(string: "https://learn.chatgpt.com/docs/codex/cli")!)
            }
        case .sharedModel:
            Text("在服务商后台获取 API Key，选择对应服务并粘贴到「Key / Token」。")
            Text("使用自定义服务时，填写服务商的 API 基础地址。接口需兼容 OpenAI 的模型列表和 Chat Completions。")
            Text("点击「获取模型」，从列表选择用于识别待办的模型。测试连接后点击「保存」。")
            GuideLinks {
                GuideLink(title: "获取 DeepSeek API Key", destination: URL(string: "https://platform.deepseek.com/api_keys")!)
                GuideLink(title: "获取 OpenAI API Key", destination: URL(string: "https://platform.openai.com/api-keys")!)
            }
        case .workBuddy:
            Text("需要本机 codebuddy 命令。已有 WorkBuddy 桌面版可先点「测试并刷新」，Nexus 也会查找其自带的 CLI。")
            Text("如需单独安装，先装 Node.js LTS，在 macOS「终端」执行：")
            TerminalCommand(command: "npm install -g @tencent-ai/codebuddy-code")
            Text("首次运行下面的命令，按终端提示选择登录方式。")
            TerminalCommand(command: "codebuddy")
            Text("登录后回到 Nexus，点击「测试并刷新」检查 CLI，再开启工作台对话。")
            GuideLinks {
                GuideLink(title: "下载 Node.js", destination: URL(string: "https://nodejs.org/en/download")!)
                GuideLink(title: "CodeBuddy CLI 安装与登录", destination: URL(string: "https://www.codebuddy.cn/docs/cli/quickstart")!)
            }
        case .muse:
            Text("先安装 uv，再在 macOS「终端」安装社区版 Muse CLI。")
            TerminalCommand(command: "uv tool install muse-cli==0.3.16")
            Text("用 Firefox 登录 Muse 网页版，再执行下面的命令，让社区 CLI 使用本机网页登录会话。")
            TerminalCommand(command: "muse-cli auth export")
            Text("回到 Nexus，点击「连接 Muse CLI」。网页会话失效时，重新登录并授权。")
            GuideLinks {
                GuideLink(title: "安装 uv", destination: URL(string: "https://docs.astral.sh/uv/getting-started/installation/")!)
                GuideLink(title: "打开 Muse", destination: URL(string: "https://muse.ai/")!)
                GuideLink(title: "Muse CLI 授权说明", destination: URL(string: "https://pypi.org/project/muse-cli/0.3.16/#log-in-once")!)
            }
        case .dsh:
            Text("安装 DeepSeek Harness 桌面版，在 Harness 的模型设置中配置官方 API 通道。")
            Text("点击「测试连接」时，Nexus 会查找内置的 dsh。需要把命令添加到终端时，在 Harness 菜单中选择「Manage dsh Command… → Install」。")
            TerminalCommand(command: "dsh --version")
            Text("如需指定 CLI 路径、工作目录或 API Key，在「运行设置」中打开对应项目，修改并保存，再点「测试连接」。测试会发送一条消息。")
            GuideLinks {
                GuideLink(title: "下载 DeepSeek Harness", destination: URL(string: "https://deepseek.com/en/harness/")!)
                GuideLink(title: "获取 DeepSeek API Key", destination: URL(string: "https://platform.deepseek.com/api_keys")!)
            }
        case .navi:
            Text("从团队的 Navi 分发渠道安装 macOS 桌面版。打开并登录 Navi，保持聊天主窗口打开。")
            Text("在 Nexus「公共设置 → 应用权限 → 辅助功能」中为 Nexus 授权。")
            Text("回到此页点击「检查连接」，再开启「在工作台显示 Navi」。")
        case .antigravity:
            Text("Nexus 使用已安装的 Antigravity CLI。先在终端打开 agy 并完成登录。")
            TerminalCommand(command: "agy --help")
            Text("点击「检查连接」检测本机命令。开启工作台入口后，发送一条消息即可验证对话。")
            Text("发送结果待核对时，可从工作台的更多操作复制原会话命令，在终端确认送达情况。")
            Text("排查回复识别问题时，可从更多操作复制 CLI 诊断。诊断包含事件字段、会话匹配状态和退出码。")
            GuideLinks {
                GuideLink(title: "Antigravity 官网", destination: URL(string: "https://antigravity.google/")!)
            }
        default:
            EmptyView()
        }
    }
}

private struct GuideLinks<Content: View>: View {
    @ViewBuilder let content: Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { content }
            VStack(alignment: .leading, spacing: 8) { content }
        }
    }
}

private struct GuideLink: View {
    @Environment(\.openURL) private var openURL
    let title: String
    let destination: URL

    var body: some View {
        Button { openURL(destination) } label: {
            Text(title)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .font(.callout)
        .foregroundStyle(Color.accentColor)
        .help(destination.absoluteString)
        .accessibilityLabel(title)
        .accessibilityHint("在浏览器中打开")
    }
}

private struct TerminalCommand: View {
    let command: String
    @State private var copied = false

    var body: some View {
        HStack(spacing: 8) {
            Text(command)
                .font(.system(.callout, design: .monospaced))
                .textSelection(.enabled)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(copied ? "已复制" : "复制命令") {
                let pasteboard = NSPasteboard.general
                pasteboard.clearContents()
                copied = pasteboard.setString(command, forType: .string)
            }
            .fixedSize()
            .accessibilityLabel(copied ? "已复制 \(command)" : "复制命令 \(command)")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 6))
    }
}
