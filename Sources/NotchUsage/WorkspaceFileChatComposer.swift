import CoreTransferable
import NotchUsageCore
import SwiftUI
import UniformTypeIdentifiers

struct WorkspaceFileChatComposer: View {
    let title: String
    let placeholder: String
    let foreground: Color
    let fontSize: WorkspaceFontSize
    let inputEnabled: Bool
    let canSend: Bool
    let isSending: Bool
    let isStopping: Bool
    @Binding var text: String
    @Binding var isFocused: Bool
    @Binding var attachments: WorkspaceAttachmentDraft
    let chooseAttachments: () -> Void
    let requestFocus: () -> Void
    let send: () -> Void
    let stop: () -> Void

    @State private var dropTargeted = false
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: NotchCardLayout.aiChatSpacing) {
            if attachments.isVisible { attachmentRow }
            input
        }
        .contentShape(Rectangle())
        .dropDestination(for: DroppedFile.self) { files, _ in
            guard !files.isEmpty else { return false }
            attachments.add(files.map(\.url))
            requestFocus()
            return true
        } isTargeted: { dropTargeted = $0 }
        .onChange(of: attachments.pickerReturnID) { _ in requestFocus() }
        .onDisappear { isFocused = false }
        .overlay {
            RoundedRectangle(cornerRadius: 11)
                .strokeBorder(Color.accentColor.opacity(dropTargeted ? 0.85 : 0), lineWidth: 1.5)
                .allowsHitTesting(false)
        }
    }

    private var input: some View {
        let points = fontSize.points(13)
        return HStack(spacing: 6) {
            Button(action: chooseAttachments) {
                Image(systemName: "paperclip")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(foreground.opacity(0.65))
                    .frame(width: 24, height: 24)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("添加 \(title) 附件")
            .help("添加附件，也可从 Finder 拖入或复制后粘贴")

            ZStack(alignment: .leading) {
                if text.isEmpty {
                    Text(placeholder)
                        .font(.system(size: points))
                        .foregroundStyle(foreground.opacity(colorScheme == .dark ? 0.4 : 0.28))
                        .lineLimit(1)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
                WorkspaceChatTextField(
                    text: $text, isFocused: $isFocused, title: title, isEnabled: inputEnabled,
                    fontSize: points, textColor: NSColor(foreground),
                    attachFiles: { attachments.add($0) }, submit: send
                )
                .frame(height: points + 7)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: isSending ? stop : send) {
                Image(systemName: isSending ? "stop.fill" : "arrow.up")
                    .font(.system(size: isSending ? 10 : 12, weight: .semibold))
                    .foregroundStyle(canSend && !isSending ? .white : foreground.opacity(isSending ? 0.7 : 0.25))
                    .frame(width: 24, height: 24)
                    .background(canSend && !isSending ? Color.accentColor : foreground.opacity(0.08), in: Circle())
                    .contentShape(Circle())
            }
            .disabled(isSending ? isStopping : !canSend)
            .accessibilityLabel(isSending ? "停止 \(title) 回复" : "发送给 \(title)")
            .help(isSending ? (isStopping ? "正在停止…" : "停止回复") : "发送消息（回车）")
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 10)
        .frame(height: NotchCardLayout.composerHeight)
        .background(foreground.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(Color.accentColor.opacity(isFocused ? 0.65 : 0), lineWidth: 1)
                .allowsHitTesting(false)
        }
    }

    private var attachmentRow: some View {
        HStack(spacing: 6) {
            if !attachments.files.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 5) {
                        ForEach(attachments.files, id: \.self) { file in
                            HStack(spacing: 4) {
                                Image(systemName: "doc")
                                Text(file.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                Button {
                                    attachments.remove(file)
                                } label: {
                                    Image(systemName: "xmark").font(.system(size: 9, weight: .semibold))
                                        .frame(width: 18, height: NotchCardLayout.chatAttachmentRowHeight)
                                        .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("移除附件 \(file.lastPathComponent)")
                            }
                            .frame(maxWidth: 200)
                            .padding(.leading, 6)
                            .padding(.trailing, 2)
                            .background(foreground.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
                            .help(file.path)
                        }
                    }
                }
            }
            if let notice = attachments.notice {
                if attachments.files.isEmpty {
                    Text(notice).lineLimit(1).truncationMode(.middle).foregroundStyle(.orange).help(notice)
                } else {
                    Image(systemName: "exclamationmark.triangle").foregroundStyle(.orange)
                        .accessibilityLabel(notice).help(notice)
                }
            }
        }
        .font(.system(size: fontSize.points(11)))
        .frame(height: NotchCardLayout.chatAttachmentRowHeight)
    }

    private struct DroppedFile: Transferable {
        let url: URL

        static var transferRepresentation: some TransferRepresentation {
            DataRepresentation(importedContentType: .fileURL) { data in
                guard let url = URL(dataRepresentation: data, relativeTo: nil), url.isFileURL else {
                    throw CocoaError(.fileReadUnsupportedScheme)
                }
                return Self(url: url)
            }
        }
    }
}
