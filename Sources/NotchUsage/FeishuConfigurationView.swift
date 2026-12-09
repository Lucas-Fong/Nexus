import AppKit
import SwiftUI
import NotchUsageCore

struct FeishuConfigurationView: View {
    let store: FileFeishuConfigurationStore
    let onConfigurationChanged: () -> Void

    @Environment(\.openURL) private var openURL
    @State private var saved: FeishuConfiguration?
    @State private var appID: String
    @State private var appSecret = ""
    @State private var accountAuthorized = false
    @State private var listing: FeishuPersonalFolderListing?
    @State private var folderSearch = ""
    @State private var operation: Task<Void, Never>?
    @State private var deviceAuthorization: FeishuDeviceAuthorization?
    @State private var message = ""
    @State private var hasError = false
    @State private var feedbackLink: (title: String, url: URL)?
    @State private var confirmsDisconnect = false
    @State private var permissionCopySucceeded: Bool?

    private let client = FeishuClient()
    private let userAuthorization = FeishuUserAuthorization.shared

    init(store: FileFeishuConfigurationStore, onConfigurationChanged: @escaping () -> Void) {
        self.store = store
        self.onConfigurationChanged = onConfigurationChanged
        let configuration = try? store.load()
        _saved = State(initialValue: configuration)
        _appID = State(initialValue: configuration?.appID ?? "")
    }

    var body: some View {
        GroupBox("飞书连接") {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(saved == nil ? "尚未保存连接" : "已保存连接")
                        .font(.subheadline.weight(.semibold))
                    Spacer()
                    Link("飞书开放平台", destination: FeishuPermissionSetup.appsURL)
                }

                if saved == nil || draft.appID.isEmpty {
                    Text("在飞书开放平台创建企业自建应用，从「凭证与基础信息」复制 App ID 和 App Secret。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                LabeledContent("App ID") {
                    TextField("cli_…", text: $appID)
                        .accessibilityLabel("飞书 App ID")
                        .disabled(operation != nil)
                }
                LabeledContent("App Secret") {
                    SecureField(saved == nil ? "输入应用密钥" : "留空沿用已保存的密钥", text: $appSecret)
                        .accessibilityLabel("飞书 App Secret")
                        .disabled(operation != nil)
                }
                accountActions
                Divider()
                permissionSetup
            }
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }

        if let listing {
            HStack(spacing: 12) {
                Text("个人云空间 · \(listing.folders.count) 个文件夹")
                    .font(.subheadline.weight(.semibold))
                if listing.folders.count > 12 {
                    TextField("按名称搜索文件夹", text: $folderSearch)
                        .textFieldStyle(.roundedBorder)
                }
            }
            if listing.inaccessibleBranches > 0 {
                Text("\(listing.inaccessibleBranches) 个文件夹无法读取子目录。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }

        folderSettings("网页收藏文件夹", destination: .collection)
        folderSettings("笔记文件夹", destination: .note)

        Button("断开连接", role: .destructive) { confirmsDisconnect = true }
            .disabled(operation != nil || (saved == nil && !accountAuthorized))
            .confirmationDialog("断开飞书连接？", isPresented: $confirmsDisconnect) {
                Button("断开连接", role: .destructive, action: disconnect)
            } message: {
                Text("从本机清除应用凭证、账号授权和保存位置。")
            }

        feedback
            .task(id: draft.appID) {
                let configuration = draft
                listing = nil
                folderSearch = ""
                let hasSession = await userAuthorization.hasSession(for: configuration.appID)
                guard !Task.isCancelled else { return }
                accountAuthorized = hasSession
                if configuration.hasCredentials, accountAuthorized {
                    refreshFolders()
                }
            }
            .onDisappear { operation?.cancel() }
    }

    private var accountActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Button(accountAuthorized ? "重新授权飞书账号" : "授权飞书账号", action: authorizeAccount)
                    .buttonStyle(.borderedProminent)
                    .disabled(!draft.hasCredentials || operation != nil)
                if accountAuthorized {
                    Button("刷新文件夹", action: refreshFolders)
                        .disabled(!draft.hasCredentials || operation != nil)
                }
                if operation != nil {
                    ProgressView().controlSize(.small)
                    Button("取消") { operation?.cancel() }
                }
            }
            if let deviceAuthorization {
                Link("打开飞书授权页", destination: deviceAuthorization.verificationURL)
                if let code = deviceAuthorization.userCode {
                    Text("飞书授权码 \(code)")
                        .font(.caption.monospaced())
                        .textSelection(.enabled)
                }
            } else if !accountAuthorized {
                Text("授权后可查看个人云空间的文件夹，选中的去向会自动保存。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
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
            Text("在「权限管理」批量导入权限 JSON，发布应用版本，再回到 Nexus 授权飞书账号。")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var feedback: some View {
        VStack(alignment: .leading, spacing: 4) {
            if !message.isEmpty {
                Text(message)
                    .font(.caption)
                    .foregroundStyle(hasError ? Color.orange : Color.secondary)
                    .textSelection(.enabled)
            }
            if let feedbackLink {
                Link(feedbackLink.title, destination: feedbackLink.url)
                    .font(.caption)
            }
        }
    }

    private func folderSettings(_ title: String, destination: FeishuDocumentDestination) -> some View {
        let configuration = draft
        let savedURL = destination == .collection ? configuration.collectionFolderURL : configuration.folderURL
        let currentID = savedURL.flatMap(FeishuFolderLink.init)?.token
        let current = listing?.folders.first(where: { $0.id == currentID })
        let name = current?.path ?? configuration.personalFolderName(for: destination)
            ?? (currentID == nil ? "选择文件夹" : "\(title)（已保存）")
        let filter = folderSearch.trimmingCharacters(in: .whitespacesAndNewlines)
        let choices = listing?.folders.filter { filter.isEmpty || $0.path.localizedStandardContains(filter) } ?? []
        return GroupBox(title) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Menu(name) {
                        ForEach(choices) { folder in
                            Button { select(folder, destination: destination, title: title) } label: {
                                if folder.id == currentID { Label(folder.path, systemImage: "checkmark") }
                                else { Text(folder.path) }
                            }
                        }
                    }
                    .accessibilityLabel("\(title)选择")
                    .accessibilityValue(name)
                    .disabled(!accountAuthorized || !configuration.hasCredentials || choices.isEmpty || operation != nil)

                    if let savedURL, currentID != nil, let url = URL(string: savedURL) {
                        Link("打开文件夹", destination: url)
                    }
                }
                if destination == .note {
                    Text("新建笔记和会议纪要都保存到这个文件夹。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
    }

    private var draft: FeishuConfiguration {
        let entered = appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        let previous = saved?.appID == identifier ? saved : nil
        return .init(
            appID: identifier, appSecret: entered.isEmpty ? previous?.appSecret ?? "" : entered,
            tableURL: previous?.tableURL ?? "", folderURL: previous?.folderURL ?? "", fieldMapping: previous?.fieldMapping,
            noteTableURL: previous?.noteTableURL, noteFieldMapping: previous?.noteFieldMapping,
            collectionFolderURL: previous?.collectionFolderURL,
            personalCollectionFolderName: previous?.personalFolderName(for: .collection),
            personalNoteFolderName: previous?.personalFolderName(for: .note)
        )
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard operation == nil else { return }
        message = ""
        hasError = false
        feedbackLink = nil
        operation = Task { @MainActor in
            defer {
                deviceAuthorization = nil
                operation = nil
            }
            do {
                try await action()
            } catch is CancellationError {
                message = "飞书操作已取消。"
            } catch {
                message = error.localizedDescription
                hasError = true
                if case let .missingScopes(_, _, suggested) = error as? FeishuError {
                    let url = FeishuPermissionSetup.managementURL(appID: draft.appID, scope: suggested)
                    feedbackLink = ("打开飞书应用权限管理", url)
                } else if error as? FeishuUserAuthorizationError == .missingScopes {
                    feedbackLink = ("打开飞书应用权限管理", FeishuPermissionSetup.managementURL(appID: draft.appID))
                }
            }
        }
    }

    private func authorizeAccount() {
        let configuration = draft
        perform {
            let authorization = try await userAuthorization.begin(for: configuration)
            try Task.checkCancellation()
            deviceAuthorization = authorization
            openURL(authorization.verificationURL)
            try await userAuthorization.complete(authorization, for: configuration)
            deviceAuthorization = nil
            accountAuthorized = true
            listing = nil
            listing = try await client.listPersonalFolders(configuration)
        }
    }

    private func refreshFolders() {
        let configuration = draft
        perform {
            listing = try await client.listPersonalFolders(configuration)
        }
    }

    private func select(_ folder: FeishuPersonalFolder, destination: FeishuDocumentDestination, title: String) {
        do {
            let configuration = draft.selectingPersonalFolder(folder, for: destination)
            try store.save(configuration)
            saved = configuration
            appSecret = ""
            message = "已保存\(title)「\(folder.path)」。"
            hasError = false
            feedbackLink = nil
            onConfigurationChanged()
        } catch {
            message = "保存飞书文件夹失败，请重试。"
            hasError = true
        }
    }

    private func disconnect() {
        perform {
            try await userAuthorization.clear()
            try store.clear()
            saved = nil
            appID = ""
            appSecret = ""
            accountAuthorized = false
            listing = nil
            message = "已断开飞书连接。"
            onConfigurationChanged()
        }
    }
}
