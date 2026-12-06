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
    let title: String
    let turns: [ChatModelTurn]
    let status: WorkspaceChatStatus
    let codexUsage: UsageSnapshot?
    let foreground: Color
    let background: Color
    @Binding var selectsText: Bool
    let onClose: () -> Void
    let onFocusTranscript: () -> Void

    private var transcriptText: String {
        turns.map { "你\n\($0.prompt)\n\n\(title)\n\($0.reply)" }.joined(separator: "\n\n")
    }

    var body: some View {
        ConversationTranscriptPanel(
            title: title,
            hasMessages: !turns.isEmpty,
            transcriptText: { transcriptText },
            status: status,
            foreground: foreground,
            background: background,
            selectsText: $selectsText,
            onClose: onClose,
            onFocusTranscript: onFocusTranscript
        ) {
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
                .font(.system(size: 11).monospacedDigit())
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
                            Text(turn.prompt)
                                .multilineTextAlignment(.trailing)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 7)
                                .background(Color.accentColor.opacity(0.17), in: RoundedRectangle(cornerRadius: 8))
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            if !turn.reply.isEmpty {
                                CodexReplyView(reply: turn.reply)
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 7)
                                    .background(foreground.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                            }
                        }
                    }
                    Color.clear.frame(height: 1).id("latestReply")
                }
                .font(.system(size: 12))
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
    let status: WorkspaceChatStatus
    let foreground: Color
    let background: Color
    @Binding var selectsText: Bool
    let onClose: () -> Void
    let onFocusTranscript: () -> Void
    @ViewBuilder let header: () -> Header
    @ViewBuilder let content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("\(title) 对话记录").font(.headline)
                status
                Spacer()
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
                CodexTranscriptSelection(text: transcriptText())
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
                Text("发送消息后，回复会显示在这里。").foregroundStyle(.secondary)
                Spacer()
            }
        }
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
