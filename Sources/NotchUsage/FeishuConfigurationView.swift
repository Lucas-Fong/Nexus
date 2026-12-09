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
    @State private var folderListings: [String: [FeishuDriveChoice]] = [:]
    @State private var showsCollectionFolderLink = false
    @State private var showsNoteFolderLink = false
    @State private var busy = false
    @State private var message = ""
    @State private var hasError = false
    @State private var feedbackLink: (title: String, url: URL)?
    @State private var confirmsDisconnect = false
    @State private var permissionCopySucceeded: Bool?

    private let client = FeishuClient()

    private enum FolderDestination: String {
        case collection = "网页收藏文件夹"
        case note = "笔记文件夹"
    }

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
        .task {
            guard let configuration = saved, configuration.hasCredentials,
                  let folders = try? await client.listDrive(configuration), !Task.isCancelled,
                  configuration.appID == draft.appID, folderListings[""] == nil else { return }
            folderListings[""] = folders.filter(\.isFolder)
        }
        .onChange(of: appID) { _ in folderListings.removeAll() }

        folderSettings(.collection, selection: $collectionFolderURL, showsLink: $showsCollectionFolderLink)
        folderSettings(.note, selection: $noteFolderURL, showsLink: $showsNoteFolderLink)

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
        _ destination: FolderDestination, selection: Binding<String>, showsLink: Binding<Bool>
    ) -> some View {
        let folder = FeishuFolderLink(selection.wrappedValue)
        let options = folderOptions(for: destination)
        let name = options.first(where: { $0.id == folder?.token })?.name ?? "选择文件夹"
        return GroupBox(destination.rawValue) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Menu {
                        ForEach(options) { option in
                            Button {
                                selection.wrappedValue = option.url
                                showsLink.wrappedValue = false
                            } label: {
                                if option.id == folder?.token { Label(option.name, systemImage: "checkmark") }
                                else { Text(option.name) }
                            }
                        }
                        if !options.isEmpty { Divider() }
                        Button(showsLink.wrappedValue ? "隐藏链接输入" : "粘贴文件夹链接…") {
                            showsLink.wrappedValue.toggle()
                        }
                        if !selection.wrappedValue.isEmpty {
                            Button("清除选择") {
                                selection.wrappedValue = ""
                                showsLink.wrappedValue = false
                            }
                        }
                    } label: {
                        Text(name)
                    }
                    .accessibilityLabel("\(destination.rawValue)选择")
                    .accessibilityValue(name)

                    Button("读取子文件夹") {
                        browseDrive(in: selection.wrappedValue)
                    }
                    .disabled(!draft.hasCredentials || folder == nil)
                    if folder != nil, let url = URL(string: selection.wrappedValue.trimmingCharacters(in: .whitespacesAndNewlines)) {
                        Link("打开文件夹", destination: url)
                    }
                }
                if showsLink.wrappedValue {
                    LabeledContent("文件夹链接") {
                        TextField("粘贴飞书云空间文件夹链接", text: selection)
                            .accessibilityLabel(destination.rawValue + "链接")
                    }
                }
                if destination == .note {
                    Text("新建笔记和会议纪要都保存到这个文件夹。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(busy)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private func folderOptions(for destination: FolderDestination) -> [FeishuDriveChoice] {
        let collection = [
            (name: "网页收藏文件夹（已保存）", url: saved?.collectionFolderURL ?? ""),
            (name: "网页收藏文件夹（链接）", url: collectionFolderURL)
        ]
        let notes = [
            (name: "笔记文件夹（已保存）", url: saved?.folderURL ?? ""),
            (name: "笔记文件夹（链接）", url: noteFolderURL)
        ]
        let known = destination == .collection ? collection + notes : notes + collection
        let listed = folderListings.keys.sorted().flatMap { folderListings[$0] ?? [] }
        return FeishuDriveChoice.folderOptions(listed, including: known)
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

    private func browseDrive(in parent: String? = nil) {
        let configuration = draft
        perform {
            let folders = try await client.listDrive(configuration, in: parent).filter(\.isFolder)
            folderListings[parent.flatMap(FeishuFolderLink.init)?.token ?? ""] = folders
            if folders.isEmpty {
                return parent == nil
                    ? "应用云空间没有列出文件夹。可在下拉菜单中粘贴已授权的文件夹链接。"
                    : "所选文件夹下没有可见的子文件夹。"
            }
            return "已读取文件夹，请在下拉菜单中选择。"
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
            showsCollectionFolderLink = false
            showsNoteFolderLink = false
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
            folderListings.removeAll()
            showsCollectionFolderLink = false
            showsNoteFolderLink = false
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
