import NotchUsageCore
import SwiftUI

struct MuseChatView: View {
    @Environment(\.workspaceAccent) private var workspaceAccent
    @ObservedObject var model: MuseChatModel
    @Binding var selectsText: Bool
    let foreground: Color
    let background: Color
    let status: WorkspaceStatusDetail
    let fontSize: WorkspaceFontSize
    let onClose: () -> Void
    let onFocusTranscript: () -> Void

    var body: some View {
        ConversationTranscriptPanel(
            title: "Muse",
            hasMessages: !model.transcript.messages.isEmpty,
            transcriptText: { transcriptText },
            status: status,
            foreground: foreground,
            background: background,
            fontSize: fontSize,
            selectsText: $selectsText,
            onClose: onClose,
            onFocusTranscript: onFocusTranscript
        ) {
            EmptyView()
        } content: {
            transcript
        }
    }

    private var transcriptText: String {
        model.transcript.messages.map { message in
            let speaker = message.role == .user ? "你" : "Muse"
            return "\(speaker)\n\(message.text)"
        }.joined(separator: "\n\n")
    }

    private var transcript: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 8) {
                    ForEach(model.transcript.messages) { message in
                        VStack(alignment: .leading, spacing: 3) {
                            Text(message.role == .user ? "你" : "Muse")
                                .font(.system(size: fontSize.points(10)))
                                .foregroundStyle(.secondary)
                            if message.role == .user {
                                Text(message.text).textSelection(.enabled)
                            } else {
                                CodexReplyView(reply: message.text, fontSize: fontSize)
                            }
                        }
                        .padding(7)
                        .background(message.role == .user ? workspaceAccent.opacity(0.15) : Color.primary.opacity(0.06),
                                    in: RoundedRectangle(cornerRadius: 7))
                        .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
                    }
                    Color.clear.frame(height: 1).id("muse-bottom")
                }
                .padding(6)
            }
            .onAppear { scroll.scrollTo("muse-bottom", anchor: .bottom) }
            .onChange(of: model.transcript.messages.last) { _ in scroll.scrollTo("muse-bottom", anchor: .bottom) }
        }
        .font(.system(size: fontSize.points(12)))
    }
}

struct MuseComposer: View {
    @Environment(\.workspaceAccent) private var workspaceAccent
    @Environment(\.workspaceControlFill) private var workspaceControlFill
    @ObservedObject var model: MuseChatModel
    @FocusState.Binding var isFocused: Bool
    let fontSize: WorkspaceFontSize
    let onOpenSettings: () -> Void
    let onSend: () -> Void

    var body: some View {
        HStack(spacing: 6) {
            TextField("", text: $model.draft, prompt: isFocused ? nil : Text("给 Muse 发消息…"))
                .textFieldStyle(.plain)
                .font(.system(size: fontSize.points(13)))
                .focused($isFocused)
                .onSubmit(onSend)
                .background {
                    ComposerReturnHandler(isFocused: $isFocused, submit: onSend)
                }
                .accessibilityLabel("给 Muse 主聊天发消息")
            if model.unsentMessage != nil {
                Button(action: model.recoverUnconfirmedMessage) {
                    Image(systemName: "arrow.uturn.backward")
                }
                .buttonStyle(.plain)
                .disabled(!model.draft.isEmpty)
                .help(model.draft.isEmpty ? "取回未确认的 Muse 消息" : "输入框清空后可取回未确认的 Muse 消息")
                .accessibilityLabel("取回未确认的 Muse 消息")
            }
            if model.state == .authorizationRequired {
                connectionButton("配置 Muse 授权", action: onOpenSettings)
            } else if model.state == .waitingToRetry {
                connectionButton("等待重连 · 立即重试", action: model.connect)
            } else if model.canConnect {
                connectionButton(model.state == .unavailable ? "连接失败 · 重试" : "连接 Muse", action: model.connect)
            }
            Button(action: onSend) {
                Image(systemName: model.sending ? "ellipsis" : "arrow.up")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(model.canSend ? Color.white : Color.secondary)
                    .frame(width: 24, height: 24)
                    .background(model.canSend ? workspaceControlFill : Color.primary.opacity(0.05), in: Circle())
            }
            .buttonStyle(.plain)
            .disabled(!model.canSend)
            .accessibilityLabel("发送给 Muse")
            .help("发送给 Muse 主聊天（回车）")
        }
        .padding(.horizontal, 10)
        .frame(height: NotchCardLayout.composerHeight)
        .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 11))
        .overlay {
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(isFocused ? workspaceAccent.opacity(0.55) : Color.clear)
                .allowsHitTesting(false)
        }
        .onAppear(perform: model.connectOnFirstUse)
    }

    private func connectionButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(label, action: action)
            .buttonStyle(.borderless)
            .font(.system(size: fontSize.points(11), weight: .medium))
            .fixedSize()
            .help(model.status)
    }
}
