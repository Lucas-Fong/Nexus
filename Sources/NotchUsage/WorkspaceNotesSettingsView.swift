import SwiftUI
import NotchUsageCore

struct WorkspaceNotesSettingsView: View {
    private enum Destination: Identifiable {
        case capture, notes
        var id: Self { self }
    }

    @ObservedObject var captureModel: QuickCaptureModel
    @Binding var saveShortcut: NotionMeetingNotesShortcut
    @Binding var notesProvider: WorkspaceNotesProvider
    let shortcuts: NotionQuickActionShortcuts
    let loadNoteTargets: (WorkspaceNotesProvider) -> (note: String?, meeting: String?)
    let onOpenService: (PopupWorkspaceSettingsSection) -> Void
    let onMeetingShortcutChanged: (NotionMeetingNotesShortcut) -> Bool
    let onNoteShortcutChanged: (NotionMeetingNotesShortcut) -> Bool

    @State private var noteTargets: (note: String?, meeting: String?) = (nil, nil)
    @State private var editingDestination: Destination?
    @State private var pendingService: PopupWorkspaceSettingsSection?
    @State private var shortcutMessage = ""
    @State private var shortcutFailed = false

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsListGroup(title: "保存去向") {
                SettingsDetailRow(
                    symbol: "square.and.pencil", title: "速记",
                    detail: captureModel.destinationSummary,
                    status: captureModel.destination.rawValue, active: captureModel.hasConfiguredDestination
                ) { editingDestination = .capture }
                SettingsRowDivider()
                SettingsDetailRow(
                    symbol: "note.text", title: PopupWorkspaceSettingsSection.notes.rawValue,
                    detail: notesSummary, status: notesProvider.title, active: hasBothTargets
                ) { editingDestination = .notes }
            }

            VStack(alignment: .leading, spacing: 9) {
                SettingsListGroup(title: "快捷键") {
                    shortcutRow("保存速记", scope: "仅速记正文聚焦时", shortcut: saveShortcut,
                                defaultValue: .quickCaptureSaveDefault) { candidate in
                        saveShortcut = candidate
                        shortcutMessage = "保存速记的快捷键已设为 \(candidate.displayName)。"
                        shortcutFailed = false
                    }
                    SettingsRowDivider()
                    shortcutRow("新建笔记", scope: "全局快捷键", shortcut: shortcuts.note, defaultValue: .noteDefault) {
                        applyShortcut($0, action: "新建笔记", update: onNoteShortcutChanged)
                    }
                    SettingsRowDivider()
                    shortcutRow("创建会议纪要", scope: "全局快捷键", shortcut: shortcuts.meetingRecord, defaultValue: .default) {
                        applyShortcut($0, action: "创建会议纪要", update: onMeetingShortcutChanged)
                    }
                }
                Text(shortcutMessage.isEmpty
                     ? "点击快捷键框，按下包含 Control、Option 或 Command 的组合即可修改。"
                     : shortcutMessage)
                    .font(.caption)
                    .foregroundStyle(shortcutFailed ? Color.orange : Color.secondary)
            }
        }
        .onAppear {
            captureModel.refreshTargets()
            noteTargets = loadNoteTargets(notesProvider)
        }
        .onChange(of: notesProvider) { noteTargets = loadNoteTargets($0) }
        .sheet(item: $editingDestination, onDismiss: {
            if let pendingService {
                self.pendingService = nil
                onOpenService(pendingService)
            }
        }) { destination in
            switch destination {
            case .capture:
                QuickCaptureSettingsView(captureModel: captureModel, onOpenService: openService)
            case .notes:
                notesDestination
            }
        }
    }

    private var hasBothTargets: Bool {
        noteTargets.note != nil && noteTargets.meeting != nil
    }

    private var notesSummary: String {
        switch (noteTargets.note, noteTargets.meeting) {
        case let (note?, meeting?): "笔记存到 \(note) · 会议纪要存到 \(meeting)"
        case (nil, nil): notesProvider == .obsidian ? "请先连接 Obsidian 仓库" : "尚未配置保存去向"
        case (nil, _): "尚未配置笔记保存去向"
        case (_, nil): "尚未配置会议纪要保存去向"
        }
    }

    private var notesDestination: some View {
        SettingsDetailSheet(title: "笔记和会议纪要保存去向") {
            Picker("创建到", selection: $notesProvider) {
                ForEach(WorkspaceNotesProvider.allCases, id: \.self) { provider in
                    Text(provider.title).tag(provider)
                }
            }
            .pickerStyle(.segmented)
            LabeledContent("笔记", value: noteTargets.note ?? "未设置")
                .lineLimit(3).help(noteTargets.note ?? "未设置")
            LabeledContent("会议纪要", value: noteTargets.meeting ?? "未设置")
                .lineLimit(3).help(noteTargets.meeting ?? "未设置")
            if notesProvider == .obsidian {
                if !hasBothTargets {
                    Text("请先连接 Obsidian 仓库。").foregroundStyle(.orange)
                }
                Text("创建后自动在 Obsidian 中打开。").font(.callout).foregroundStyle(.secondary)
            } else if !hasBothTargets {
                Text(notesProvider == .feishu
                     ? "请在「工具 → 飞书 → 保存去向」设置笔记和会议纪要的文件夹。"
                     : "请在「工具 → Notion」设置笔记和会议纪要的数据库。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Button("设置 \(notesProvider.title)") { openService(notesProvider.settings) }
        }
    }

    private func openService(_ section: PopupWorkspaceSettingsSection) {
        pendingService = section
        editingDestination = nil
    }

    private func shortcutRow(
        _ label: String, scope: String, shortcut: NotionMeetingNotesShortcut, defaultValue: NotionMeetingNotesShortcut,
        update: @escaping (NotionMeetingNotesShortcut) -> Void
    ) -> some View {
        SettingsControlRow(symbol: "keyboard", title: label, detail: scope) {
            HStack(spacing: 10) {
                MeetingNotesShortcutRecorder(label: label, shortcut: shortcut, onShortcutCaptured: update)
                    .frame(width: 170, height: 30)
                    .help(shortcut.displayName)
                Button("恢复默认") { update(defaultValue) }
                    .buttonStyle(.bordered)
                    .accessibilityLabel("恢复\(label)的默认快捷键")
            }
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
