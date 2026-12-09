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
    @State private var operation: Task<Void, Never>?
    @State private var deviceAuthorization: FeishuDeviceAuthorization?
    @State private var message = ""
    @State private var hasError = false
    @State private var feedbackLink: (title: String, url: URL)?
    @State private var confirmsDisconnect = false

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
                feedback
                Divider()
                permissionSetup
            }
            .textFieldStyle(.roundedBorder)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .task(id: draft.appID) {
            let configuration = draft
            listing = nil
            let hasSession = await userAuthorization.hasSession(for: configuration.appID)
            guard !Task.isCancelled else { return }
            accountAuthorized = hasSession
            if configuration.hasCredentials, accountAuthorized {
                refreshFolders()
            }
        }
        .onDisappear { operation?.cancel() }

        if let listing {
            Text("个人云空间 · \(listing.folders.count) 个文件夹")
                .font(.subheadline.weight(.semibold))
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
            if !accountAuthorized || deviceAuthorization != nil {
                Text("飞书授权页若显示「一并开通并授权」，请取消勾选，只确认 Nexus 所需的权限。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var permissionSetup: some View {
        let url = FeishuPermissionSetup.userPermissionURL(appID: appID)
        return VStack(alignment: .leading, spacing: 8) {
            Link(url == FeishuPermissionSetup.appsURL ? "创建或选择飞书应用" : "在飞书开通权限", destination: url)
            if !accountAuthorized {
                Text("飞书提示应用权限不足时，打开此链接，在「用户身份权限」页全选并确认开通。按飞书提示发布后，再授权账号。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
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
        let choices = listing?.folders ?? []
        return GroupBox(title) {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    FeishuFolderPicker(title: title, name: name, selectedID: currentID, choices: choices) { folder in
                        select(folder, destination: destination, title: title)
                    }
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
                if case .missingScopes = error as? FeishuError {
                    feedbackLink = ("在飞书开通权限", FeishuPermissionSetup.userPermissionURL(appID: draft.appID))
                } else if error as? FeishuUserAuthorizationError == .missingScopes {
                    feedbackLink = ("在飞书开通权限", FeishuPermissionSetup.userPermissionURL(appID: draft.appID))
                }
            }
        }
    }

    private func authorizeAccount() {
        let configuration = draft
        perform {
            message = "正在发起飞书账号授权…"
            let authorization = try await userAuthorization.begin(for: configuration)
            try Task.checkCancellation()
            deviceAuthorization = authorization
            message = "请在飞书网页确认授权。"
            openURL(authorization.verificationURL)
            try await userAuthorization.complete(authorization, for: configuration)
            deviceAuthorization = nil
            accountAuthorized = true
            listing = nil
            if saved == nil || saved?.appID == configuration.appID {
                if saved != configuration {
                    try saveConfiguration(configuration)
                }
                appSecret = ""
            }
            try await loadFolders(configuration)
        }
    }

    private func refreshFolders() {
        let configuration = draft
        perform {
            try await loadFolders(configuration)
        }
    }

    private func loadFolders(_ configuration: FeishuConfiguration) async throws {
        message = "飞书账号已连接，正在读取文件夹…"
        let fetched = try await client.listPersonalFolders(configuration)
        try Task.checkCancellation()
        listing = fetched
        message = fetched.folders.isEmpty ? "飞书个人云空间没有可选文件夹。" : "已读取飞书文件夹，可选择保存位置。"
    }

    private func saveConfiguration(_ configuration: FeishuConfiguration) throws {
        try store.save(configuration)
        saved = configuration
        onConfigurationChanged()
    }

    private func select(_ folder: FeishuPersonalFolder, destination: FeishuDocumentDestination, title: String) {
        do {
            let configuration = draft.selectingPersonalFolder(folder, for: destination)
            try saveConfiguration(configuration)
            appSecret = ""
            message = "已保存\(title)「\(folder.path)」。"
            hasError = false
            feedbackLink = nil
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

private struct FeishuFolderPicker: View {
    let title: String
    let name: String
    let selectedID: String?
    let choices: [FeishuPersonalFolder]
    let onSelect: (FeishuPersonalFolder) -> Void

    @State private var presented = false
    @State private var search = ""
    @FocusState private var searchFocused: Bool

    private var results: [FeishuPersonalFolder] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return choices }
        return choices.filter { $0.path.localizedStandardContains(query) }
    }

    var body: some View {
        Button {
            search = ""
            presented.toggle()
        } label: {
            HStack(spacing: 8) {
                Text(name).lineLimit(1).truncationMode(.head)
                Image(systemName: "chevron.down")
                    .font(.caption.weight(.semibold))
                    .accessibilityHidden(true)
            }
        }
        .accessibilityLabel("\(title)选择")
        .accessibilityValue(name)
        .popover(isPresented: $presented, arrowEdge: .bottom) {
            let results = results
            VStack(alignment: .leading, spacing: 8) {
                TextField("搜索文件夹", text: $search)
                    .textFieldStyle(.roundedBorder)
                    .focused($searchFocused)
                    .onSubmit {
                        if results.count == 1, let folder = results.first { choose(folder) }
                    }
                if results.isEmpty {
                    Text("没有匹配的文件夹")
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, minHeight: 34, alignment: .leading)
                } else {
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            ForEach(results) { folder in
                                Button { choose(folder) } label: {
                                    HStack(spacing: 8) {
                                        Image(systemName: "checkmark")
                                            .opacity(folder.id == selectedID ? 1 : 0)
                                            .accessibilityHidden(true)
                                        Text(folder.path).lineLimit(1).truncationMode(.head)
                                    }
                                    .padding(.horizontal, 6)
                                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                .help(folder.path)
                            }
                        }
                    }
                    .frame(height: min(CGFloat(results.count) * 28, 224))
                }
            }
            .frame(width: 320)
            .padding(10)
            .onAppear { searchFocused = true }
        }
    }

    private func choose(_ folder: FeishuPersonalFolder) {
        presented = false
        onSelect(folder)
    }
}
