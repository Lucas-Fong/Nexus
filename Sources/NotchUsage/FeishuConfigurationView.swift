import SwiftUI
import NotchUsageCore

struct FeishuConfigurationView: View {
    let store: FileFeishuConfigurationStore
    @Binding var notesProvider: WorkspaceNotesProvider
    let shortcuts: NotionQuickActionShortcuts
    let onMeetingShortcutChanged: (NotionMeetingNotesShortcut) -> Bool
    let onNoteShortcutChanged: (NotionMeetingNotesShortcut) -> Bool
    let onConfigurationChanged: () -> Void

    @State private var saved: FeishuConfiguration?
    @State private var appID: String
    @State private var appSecret = ""
    @State private var tableURL: String
    @State private var folderURL: String
    @State private var busy = false
    @State private var message = ""
    @State private var hasError = false
    @State private var confirmsDisconnect = false

    init(
        store: FileFeishuConfigurationStore,
        notesProvider: Binding<WorkspaceNotesProvider>,
        shortcuts: NotionQuickActionShortcuts,
        onMeetingShortcutChanged: @escaping (NotionMeetingNotesShortcut) -> Bool,
        onNoteShortcutChanged: @escaping (NotionMeetingNotesShortcut) -> Bool,
        onConfigurationChanged: @escaping () -> Void
    ) {
        self.store = store
        _notesProvider = notesProvider
        self.shortcuts = shortcuts
        self.onMeetingShortcutChanged = onMeetingShortcutChanged
        self.onNoteShortcutChanged = onNoteShortcutChanged
        self.onConfigurationChanged = onConfigurationChanged
        let configuration = try? store.load()
        _saved = State(initialValue: configuration)
        _appID = State(initialValue: configuration?.appID ?? "")
        _tableURL = State(initialValue: configuration?.tableURL ?? "")
        _folderURL = State(initialValue: configuration?.folderURL ?? "")
    }

    var body: some View {
        GroupBox("飞书连接") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(saved == nil ? "尚未连接" : "已保存连接")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Link("飞书开放平台", destination: URL(string: "https://open.feishu.cn/app")!)
                }

                Grid(alignment: .leading, horizontalSpacing: 12, verticalSpacing: 10) {
                    GridRow {
                        Text("App ID")
                        TextField("cli_…", text: $appID)
                            .accessibilityLabel("飞书 App ID")
                    }
                    GridRow {
                        Text("App Secret")
                        SecureField(saved == nil ? "输入应用密钥" : "留空沿用已保存的密钥", text: $appSecret)
                            .accessibilityLabel("飞书 App Secret")
                    }
                    GridRow {
                        Text("收藏数据表")
                        TextField("目标多维表格或知识库数据表链接", text: $tableURL)
                            .accessibilityLabel("收藏数据表链接")
                    }
                    GridRow {
                        Text("笔记文件夹")
                        TextField("飞书云空间文件夹链接", text: $folderURL)
                            .accessibilityLabel("笔记文件夹链接")
                    }
                }
                .textFieldStyle(.roundedBorder)
                .disabled(busy)

                Text("按需填写两个目标。收藏表使用文本索引列和「来源链接」列。添加文本列「正文」即可保存网页正文。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 10) {
                    Button(busy ? "正在验证…" : "验证并保存", action: connect)
                        .buttonStyle(.borderedProminent)
                        .disabled(busy || !draft.hasCredentials)
                    Button("断开连接", role: .destructive) { confirmsDisconnect = true }
                        .disabled(busy || saved == nil)
                    if busy { ProgressView().controlSize(.small) }
                }

                if !message.isEmpty {
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(hasError ? Color.orange : Color.secondary)
                        .textSelection(.enabled)
                }
                Text("在开放平台创建企业自建应用，开通所需 API 权限，再把应用添加为目标数据表或文件夹的协作者。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link("查看飞书云文档授权说明", destination: URL(string: "https://open.feishu.cn/document/server-docs/docs/docs-overview")!)
                    .font(.caption)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .confirmationDialog("断开飞书连接？", isPresented: $confirmsDisconnect) {
            Button("断开连接", role: .destructive, action: disconnect)
        } message: {
            Text("从本机清除飞书应用凭证与保存位置。")
        }

        GroupBox("笔记与会议纪要") {
            VStack(alignment: .leading, spacing: 10) {
                Picker("创建到", selection: $notesProvider) {
                    ForEach(WorkspaceNotesProvider.allCases, id: \.self) { provider in
                        Text(provider.title).tag(provider)
                    }
                }
                .pickerStyle(.segmented)
                if notesProvider == .feishu {
                    if saved?.notesEnabled != true {
                        Text("请配置上方的笔记文件夹。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    shortcutRow("会议纪要", shortcut: shortcuts.meetingRecord, defaultValue: .default, update: onMeetingShortcutChanged)
                    shortcutRow("新建笔记", shortcut: shortcuts.note, defaultValue: .noteDefault, update: onNoteShortcutChanged)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private var draft: FeishuConfiguration {
        let entered = appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let previousSecret = appID.trimmingCharacters(in: .whitespacesAndNewlines) == saved?.appID ? saved?.appSecret : nil
        return .init(appID: appID, appSecret: entered.isEmpty ? previousSecret ?? "" : entered, tableURL: tableURL, folderURL: folderURL)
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
            message = "已保存快捷键 \(candidate.displayName)。"
            hasError = false
        } else {
            message = "无法使用该快捷键，请检查修饰键或选择其他组合。"
            hasError = true
        }
    }

    private func connect() {
        let configuration = draft
        busy = true
        message = ""
        Task { @MainActor in
            defer { busy = false }
            do {
                try await FeishuClient().validate(configuration)
            } catch {
                message = error.localizedDescription
                hasError = true
                return
            }
            do {
                try store.save(configuration)
                saved = configuration
                appSecret = ""
                message = "凭证已验证，已检查填写的目标并保存设置。"
                hasError = false
                onConfigurationChanged()
            } catch {
                message = "飞书连接已验证，写入本机设置失败。"
                hasError = true
            }
        }
    }

    private func disconnect() {
        do {
            try store.clear()
            saved = nil
            appID = ""
            appSecret = ""
            tableURL = ""
            folderURL = ""
            message = "已断开飞书连接。"
            hasError = false
            onConfigurationChanged()
        } catch {
            message = "无法清除本机飞书设置，请稍后重试。"
            hasError = true
        }
    }
}
