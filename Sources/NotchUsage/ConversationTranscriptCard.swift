import AppKit
import NotchUsageCore
import SwiftUI

@MainActor
final class ConversationTranscriptModel: ObservableObject {
    @Published var source: WorkspaceTranscriptSource?
    @Published var selectedChat: WorkspaceTranscriptSource?
    @Published var unreadSources: Set<WorkspaceTranscriptSource> = []
    @Published var selectsText = false
    @Published var side = 1
    @Published var topInset: CGFloat = 0
}

struct ConversationTranscriptCard: View {
    @Environment(\.workspaceAccent) private var workspaceAccent
    let title: String
    let turns: [ChatModelTurn]
    let status: WorkspaceStatusDetail
    let codexUsage: UsageSnapshot?
    let foreground: Color
    let background: Color
    let fontSize: WorkspaceFontSize
    @Binding var selectsText: Bool
    var notice: String?
    var onRefreshReply: (() -> Void)?
    var canRefreshReply = false
    let onClose: () -> Void
    let onFocusTranscript: () -> Void

    private var transcriptText: String {
        turns.map { turn in
            let attachments = turn.attachmentNames.map { "附件 · \($0)" }
            return (["你", turn.prompt] + attachments + ["", title, turn.reply]).joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    var body: some View {
        ConversationTranscriptPanel(
            title: title,
            hasMessages: !turns.isEmpty,
            transcriptText: { transcriptText },
            status: status,
            foreground: foreground,
            background: background,
            fontSize: fontSize,
            selectsText: $selectsText,
            emptyMessage: notice == nil ? "发送消息后，回复会显示在这里。" : nil,
            onRefreshReply: onRefreshReply,
            canRefreshReply: canRefreshReply,
            onClose: onClose,
            onFocusTranscript: onFocusTranscript
        ) {
            if let notice {
                Text(notice)
                    .foregroundStyle(status.state == .error || status.state == .warning ? .orange : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("nexus-navi-transcript-status")
            }
            if let codexUsage {
                HStack(spacing: 8) {
                    Text(codexUsage.remainingText)
                        .fixedSize()
                    Text(codexUsage.resetCreditsText)
                        .fixedSize()
                    Spacer(minLength: 0)
                    Text(codexUsage.resetText(now: .now))
                        .lineLimit(1)
                        .minimumScaleFactor(0.85)
                        .help(codexUsage.resetText(now: .now))
                }
                .font(.system(size: fontSize.points(11)).monospacedDigit())
                .foregroundStyle(.secondary)
            }
        } content: {
            transcript
        }
    }

    private var transcript: some View {
        ScrollViewReader { scroll in
            ScrollView(.vertical, showsIndicators: true) {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(turns) { turn in
                        VStack(alignment: .leading, spacing: 7) {
                            VStack(alignment: .trailing, spacing: 4) {
                                Text(turn.prompt).multilineTextAlignment(.trailing)
                                ForEach(turn.attachmentNames.indices, id: \.self) { index in
                                    Label(turn.attachmentNames[index], systemImage: "paperclip")
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                        .font(.system(size: fontSize.points(10)))
                                        .foregroundStyle(.secondary)
                                        .help(turn.attachmentNames[index])
                                }
                            }
                                .padding(.horizontal, 9)
                                .padding(.vertical, 7)
                                .background(workspaceAccent.opacity(0.17), in: RoundedRectangle(cornerRadius: 8))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            if !turn.reply.isEmpty {
                                CodexReplyView(reply: turn.reply, fontSize: fontSize)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 7)
                                    .background(foreground.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                    Color.clear.frame(height: 1).id("latestReply")
                }
                .font(.system(size: fontSize.points(12)))
                .padding(8)
            }
            .onAppear { scroll.scrollTo("latestReply", anchor: .bottom) }
            .onChange(of: turns.last?.id) { _ in scroll.scrollTo("latestReply", anchor: .bottom) }
            .onChange(of: turns.last?.reply) { _ in scroll.scrollTo("latestReply", anchor: .bottom) }
        }
    }
}

struct ConversationTranscriptPanel<Header: View, Content: View>: View {
    let title: String
    let hasMessages: Bool
    let transcriptText: () -> String
    let status: WorkspaceStatusDetail
    let foreground: Color
    let background: Color
    let fontSize: WorkspaceFontSize
    @Binding var selectsText: Bool
    var emptyMessage: String? = "发送消息后，回复会显示在这里。"
    var onRefreshReply: (() -> Void)?
    var canRefreshReply = false
    let onClose: () -> Void
    let onFocusTranscript: () -> Void
    @ViewBuilder let header: () -> Header
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(title) 对话记录")
                    .font(.system(size: fontSize.points(13), weight: .semibold))
                    .lineLimit(1)
                status.indicator
                Spacer()
                if let onRefreshReply {
                    Button(action: onRefreshReply) {
                        Image(systemName: "arrow.clockwise")
                    }
                    .accessibilityLabel("刷新回复")
                    .accessibilityIdentifier("nexus-navi-refresh-reply")
                    .help("刷新 Navi 回复")
                    .disabled(!canRefreshReply)
                }
                if hasMessages {
                    Button(selectsText ? "返回排版" : "全选") { selectsText.toggle() }
                    Button("复制全部", action: copyTranscript)
                }
                Button(action: onClose) {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("关闭对话记录")
            }
            .controlSize(.small)
            header()
            if selectsText {
                CodexTranscriptSelection(text: transcriptText(), fontSize: fontSize.points(12))
            } else if hasMessages {
                content()
                    .frame(maxHeight: .infinity)
                    .background(foreground.opacity(0.05), in: RoundedRectangle(cornerRadius: 10))
                    .accessibilityLabel("\(title) 对话记录")
                    .simultaneousGesture(TapGesture().onEnded { _ in onFocusTranscript() })
                    .contextMenu {
                        Button("全选对话记录") { selectsText = true }
                        Button("复制全部", action: copyTranscript)
                    }
            } else {
                if let emptyMessage { Text(emptyMessage).foregroundStyle(.secondary) }
                Spacer()
            }
        }
        .font(.system(size: fontSize.points(12)))
        .padding(NotchCardLayout.contentPadding)
        .frame(width: NotchCardLayout.cardWidth, height: NotchCardLayout.transcriptHeight, alignment: .topLeading)
        .background(background, in: RoundedRectangle(cornerRadius: 18))
        .overlay {
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(foreground.opacity(0.18), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private func copyTranscript() {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(transcriptText(), forType: .string)
    }
}
