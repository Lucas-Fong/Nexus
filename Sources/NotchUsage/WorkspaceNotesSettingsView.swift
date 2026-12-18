import SwiftUI
import NotchUsageCore

struct WorkspaceNotesSettingsView: View {
    @Binding var notesProvider: WorkspaceNotesProvider
    let shortcuts: NotionQuickActionShortcuts
    let obsidian: ObsidianCollectionConfiguration?
    let openObsidian: () -> Void
    let hasFeishuNoteFolders: Bool
    let onMeetingShortcutChanged: (NotionMeetingNotesShortcut) -> Bool
    let onNoteShortcutChanged: (NotionMeetingNotesShortcut) -> Bool

    @State private var shortcutMessage = ""
    @State private var shortcutFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            GroupBox {
                VStack(alignment: .leading, spacing: 10) {
                    Picker("创建到", selection: $notesProvider) {
                        ForEach(WorkspaceNotesProvider.allCases, id: \.self) { provider in
                            Text(provider.title).tag(provider)
                        }
                    }
                    .pickerStyle(.segmented)

                    if notesProvider == .obsidian {
                        if let obsidian {
                            LabeledContent("笔记", value: obsidian.displayName(for: obsidian.noteFolder))
                            LabeledContent("会议纪要", value: obsidian.displayName(for: obsidian.meetingFolder))
                        } else {
                            Text("请先连接 Obsidian 仓库。").foregroundStyle(.orange)
                        }
                        HStack {
                            Text("创建后自动在 Obsidian 中打开。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("设置 Obsidian", action: openObsidian)
                        }
                    }
                    if notesProvider == .feishu && !hasFeishuNoteFolders {
                        Text("请在「工具 → 飞书 → 保存去向」设置笔记和会议纪要的文件夹。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }

            GroupBox("全局快捷键") {
                VStack(alignment: .leading, spacing: 8) {
                    shortcutRow("创建会议纪要", shortcut: shortcuts.meetingRecord, defaultValue: .default, update: onMeetingShortcutChanged)
                    shortcutRow("新建笔记", shortcut: shortcuts.note, defaultValue: .noteDefault, update: onNoteShortcutChanged)
                    Text("点击快捷键框，按下包含 Control、Option 或 Command 的组合即可修改。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if !shortcutMessage.isEmpty {
                        Text(shortcutMessage)
                            .font(.caption)
                            .foregroundStyle(shortcutFailed ? Color.orange : Color.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 4)
            }
        }
    }

    private func shortcutRow(
        _ label: String, shortcut: NotionMeetingNotesShortcut, defaultValue: NotionMeetingNotesShortcut,
        update: @escaping (NotionMeetingNotesShortcut) -> Bool
    ) -> some View {
        HStack(spacing: 10) {
            Text(label).frame(width: 94, alignment: .leading)
            MeetingNotesShortcutRecorder(label: label, shortcut: shortcut) { candidate in
                applyShortcut(candidate, action: label, update: update)
            }
            .frame(width: 210, height: 30)
            Button("恢复默认") { applyShortcut(defaultValue, action: label, update: update) }
                .buttonStyle(.bordered)
                .accessibilityLabel("恢复\(label)的默认快捷键")
        }
    }

    private func applyShortcut(
        _ candidate: NotionMeetingNotesShortcut,
        action: String,
        update: (NotionMeetingNotesShortcut) -> Bool
    ) {
        if update(candidate) {
            shortcutMessage = "\(action)的快捷键已保存为 \(candidate.displayName)。"
            shortcutFailed = false
        } else {
            shortcutMessage = "无法使用 \(candidate.displayName)，可能已被系统或其他应用占用。请试试其他组合。"
            shortcutFailed = true
        }
    }
}
