import AppKit
import SwiftUI
import NotchUsageCore

struct FeishuConfigurationView: View {
    let store: FileFeishuConfigurationStore
    let onConfigurationChanged: () -> Void

    @State private var saved: FeishuConfiguration?
    @State private var appID: String
    @State private var appSecret = ""
    @State private var collectionFolderURL: String
    @State private var noteFolderURL: String
    @State private var collectionFolderChoices: [FeishuDriveChoice] = []
    @State private var noteFolderChoices: [FeishuDriveChoice] = []
    @State private var busy = false
    @State private var message = ""
    @State private var hasError = false
    @State private var feedbackLink: (title: String, url: URL)?
    @State private var confirmsDisconnect = false
    @State private var permissionCopySucceeded: Bool?

    private let client = FeishuClient()

    private enum SettingsError: LocalizedError {
        case saveFailed

        var errorDescription: String? { "飞书连接已验证，写入本机设置失败。" }
    }

    init(store: FileFeishuConfigurationStore, onConfigurationChanged: @escaping () -> Void) {
        self.store = store
        self.onConfigurationChanged = onConfigurationChanged
        let configuration = try? store.load()
        _saved = State(initialValue: configuration)
        _appID = State(initialValue: configuration?.appID ?? "")
        _collectionFolderURL = State(initialValue: configuration?.collectionFolderURL ?? "")
        _noteFolderURL = State(initialValue: configuration?.folderURL ?? "")
    }

    var body: some View {
        GroupBox("飞书连接") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(saved == nil ? "尚未连接" : "已保存连接")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Link("飞书开放平台", destination: FeishuPermissionSetup.appsURL)
                }

                if saved == nil || appID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    Text("在飞书开放平台创建企业自建应用，从「凭证与基础信息」复制 App ID 和 App Secret。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("App ID") {
                    TextField("cli_…", text: $appID)
                        .accessibilityLabel("飞书 App ID")
                }
                LabeledContent("App Secret") {
                    SecureField(saved == nil ? "输入应用密钥" : "留空沿用已保存的密钥", text: $appSecret)
                        .accessibilityLabel("飞书 App Secret")
                }
                HStack(spacing: 10) {
                    Button("读取云空间") { browseDrive() }
                        .disabled(!draft.hasCredentials)
                    Text("读取应用可见的云空间文件夹。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Divider()
                permissionSetup
            }
            .textFieldStyle(.roundedBorder)
            .disabled(busy)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }

        folderSettings("网页收藏文件夹", selection: $collectionFolderURL, choices: $collectionFolderChoices)
        folderSettings("笔记文件夹", selection: $noteFolderURL, choices: $noteFolderChoices, includesMeetingNotes: true)

        HStack(spacing: 10) {
            Button(busy ? "正在读取…" : "验证并保存", action: connect)
                .buttonStyle(.borderedProminent)
                .disabled(busy || !draft.hasCredentials)
            Button("断开连接", role: .destructive) { confirmsDisconnect = true }
                .disabled(busy || saved == nil)
            if busy { ProgressView().controlSize(.small) }
        }
        .confirmationDialog("断开飞书连接？", isPresented: $confirmsDisconnect) {
            Button("断开连接", role: .destructive, action: disconnect)
        } message: {
            Text("从本机清除飞书应用凭证与保存位置。")
        }

        feedback
    }

    private var permissionSetup: some View {
        let url = FeishuPermissionSetup.managementURL(appID: appID)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button("复制权限 JSON") {
                    let pasteboard = NSPasteboard.general
                    pasteboard.clearContents()
                    permissionCopySucceeded = pasteboard.setString(FeishuPermissionSetup.importJSON, forType: .string)
                }
                Link(url == FeishuPermissionSetup.appsURL ? "创建或选择飞书应用" : "打开权限管理", destination: url)
                if let permissionCopySucceeded {
                    Text(permissionCopySucceeded ? "已复制权限 JSON" : "复制失败，请重试")
                        .font(.caption)
                        .foregroundStyle(permissionCopySucceeded ? Color.secondary : Color.orange)
                }
            }
            Text("在「权限管理」选择「批量处理 → 批量导入/导出权限」，粘贴 JSON 并确认开通，再到「版本管理与发布」发布应用。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text("在飞书云空间打开目标文件夹的「分享」，添加应用并设为「可编辑」，然后回到 Nexus 验证并保存。")
                .font(.caption)
                .foregroundStyle(.secondary)
            Link("查看飞书云文档授权说明", destination: URL(string: "https://open.feishu.cn/document/server-docs/docs/docs-overview")!)
                .font(.caption)
        }
    }

    @ViewBuilder
    private var feedback: some View {
        if !message.isEmpty {
            Text(message)
                .font(.caption)
                .foregroundStyle(hasError ? Color.orange : Color.secondary)
                .textSelection(.enabled)
            if let feedbackLink {
                Link(feedbackLink.title, destination: feedbackLink.url)
                    .font(.caption)
            }
        }
    }

    private func folderSettings(
        _ title: String, selection: Binding<String>, choices: Binding<[FeishuDriveChoice]>,
        includesMeetingNotes: Bool = false
    ) -> some View {
        GroupBox(title) {
            VStack(alignment: .leading, spacing: 10) {
                if !choices.wrappedValue.isEmpty {
                    drivePicker("选择文件夹", choices: choices.wrappedValue, selection: selection)
                }
                LabeledContent("文件夹链接") {
                    TextField("粘贴飞书云空间文件夹链接", text: selection)
                        .accessibilityLabel(title + "链接")
                }
                HStack {
                    let folder = FeishuFolderLink(selection.wrappedValue)
                    Button("读取子文件夹") {
                        browseDrive(in: selection.wrappedValue, updating: choices)
                    }
                    .disabled(!draft.hasCredentials || folder == nil)
                    if let url = URL(string: selection.wrappedValue), folder != nil {
                        Link("打开文件夹", destination: url)
                    }
                    if includesMeetingNotes {
                        Text("新建笔记和会议纪要都保存到这个文件夹。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(busy)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private func drivePicker(
        _ label: String, choices: [FeishuDriveChoice], selection: Binding<String>
    ) -> some View {
        Picker(label, selection: Binding(
            get: { choices.first(where: { $0.url == selection.wrappedValue })?.id ?? "" },
            set: { id in
                if let choice = choices.first(where: { $0.id == id }) { selection.wrappedValue = choice.url }
            }
        )) {
            Text("请选择").tag("")
            ForEach(choices) { Text($0.name).tag($0.id) }
        }
        .pickerStyle(.menu)
    }

    private var draft: FeishuConfiguration {
        let entered = appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        let previousSecret = identifier == saved?.appID ? saved?.appSecret : nil
        return .init(
            appID: identifier, appSecret: entered.isEmpty ? previousSecret ?? "" : entered,
            tableURL: saved?.tableURL ?? "", folderURL: noteFolderURL, fieldMapping: saved?.fieldMapping,
            noteTableURL: saved?.noteTableURL, noteFieldMapping: saved?.noteFieldMapping,
            collectionFolderURL: collectionFolderURL
        )
    }

    private func perform(_ operation: @escaping @MainActor () async throws -> String) {
        guard !busy else { return }
        busy = true
        message = ""
        feedbackLink = nil
        let identifier = draft.appID
        Task { @MainActor in
            defer { busy = false }
            do {
                message = try await operation()
                hasError = false
            } catch {
                message = error.localizedDescription
                hasError = true
                if case let .missingScopes(_, _, suggested) = error as? FeishuError {
                    let url = FeishuPermissionSetup.managementURL(appID: identifier, scope: suggested)
                    feedbackLink = ("打开飞书应用权限管理", url)
                } else if case .resourceForbidden = error as? FeishuError,
                          let url = URL(string: "https://open.feishu.cn/document/server-docs/docs/docs-overview?lang=zh-CN") {
                    feedbackLink = ("查看飞书资源授权说明", url)
                }
            }
        }
    }

    private func browseDrive(in parent: String? = nil, updating target: Binding<[FeishuDriveChoice]>? = nil) {
        let configuration = draft
        perform {
            let folders = try await client.listDrive(configuration, in: parent).filter(\.isFolder)
            if let target {
                target.wrappedValue = folders
            } else {
                collectionFolderChoices = folders
                noteFolderChoices = folders
            }
            return folders.isEmpty ? "这里没有应用可见的文件夹。也可以粘贴已授权的文件夹链接。" : "已读取云空间，请选择文件夹。"
        }
    }

    private func connect() {
        let configuration = draft
        perform {
            try await client.validateDocuments(configuration)
            do {
                try store.save(configuration)
            } catch {
                throw SettingsError.saveFailed
            }
            saved = configuration
            appSecret = ""
            onConfigurationChanged()
            return "已验证填写的目标并保存设置。"
        }
    }

    private func disconnect() {
        do {
            try store.clear()
            saved = nil
            appID = ""
            appSecret = ""
            collectionFolderURL = ""
            noteFolderURL = ""
            collectionFolderChoices = []
            noteFolderChoices = []
            message = "已断开飞书连接。"
            feedbackLink = nil
            hasError = false
            onConfigurationChanged()
        } catch {
            message = "无法清除本机飞书设置，请稍后重试。"
            hasError = true
        }
    }
}
