import SwiftUI
import NotchUsageCore

struct WorkspaceNotesSettingsView: View {
    @Binding var notesProvider: WorkspaceNotesProvider
    let shortcuts: NotionQuickActionShortcuts
    let hasFeishuNotesTable: Bool
    let onMeetingShortcutChanged: (NotionMeetingNotesShortcut) -> Bool
    let onNoteShortcutChanged: (NotionMeetingNotesShortcut) -> Bool

    @State private var shortcutMessage = ""
    @State private var shortcutFailed = false

    var body: some View {
        GroupBox {
            VStack(alignment: .leading, spacing: 10) {
                Picker("创建到", selection: $notesProvider) {
                    ForEach(WorkspaceNotesProvider.allCases, id: \.self) { provider in
                        Text(provider.title).tag(provider)
                    }
                }
                .pickerStyle(.segmented)

                if notesProvider == .feishu {
                    if !hasFeishuNotesTable {
                        Text("请在「工具 → 飞书」选择新建笔记使用的数据表。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    shortcutRow("会议纪要", shortcut: shortcuts.meetingRecord, defaultValue: .default, update: onMeetingShortcutChanged)
                    shortcutRow("新建笔记", shortcut: shortcuts.note, defaultValue: .noteDefault, update: onNoteShortcutChanged)
                    if !shortcutMessage.isEmpty {
                        Text(shortcutMessage)
                            .font(.caption)
                            .foregroundStyle(shortcutFailed ? Color.orange : Color.secondary)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private func shortcutRow(
        _ label: String, shortcut: NotionMeetingNotesShortcut, defaultValue: NotionMeetingNotesShortcut,
        update: @escaping (NotionMeetingNotesShortcut) -> Bool
    ) -> some View {
        HStack(spacing: 10) {
            Text(label).frame(width: 74, alignment: .leading)
            MeetingNotesShortcutRecorder(shortcut: shortcut) { candidate in
                applyShortcut(candidate, update: update)
            }
            .frame(width: 210, height: 30)
            Button("恢复默认") { applyShortcut(defaultValue, update: update) }
        }
    }

    private func applyShortcut(_ candidate: NotionMeetingNotesShortcut, update: (NotionMeetingNotesShortcut) -> Bool) {
        if candidate.isValid && update(candidate) {
            shortcutMessage = "已保存快捷键 \(candidate.displayName)。"
            shortcutFailed = false
        } else {
            shortcutMessage = "无法使用该快捷键，请检查修饰键或选择其他组合。"
            shortcutFailed = true
        }
    }

}
