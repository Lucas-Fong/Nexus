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
                    if !draft.hasCredentials {
                        Spacer()
                        Link("飞书开放平台", destination: FeishuPermissionSetup.appsURL)
                    }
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

        GroupBox("保存去向") {
            VStack(alignment: .leading, spacing: 8) {
                if let listing {
                    Text("个人云空间 · \(listing.folders.count) 个文件夹")
                        .font(.subheadline.weight(.semibold))
                    if listing.inaccessibleBranches > 0 {
                        Text("\(listing.inaccessibleBranches) 个文件夹无法读取子目录。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                VStack(spacing: 0) {
                    ForEach(FeishuDocumentDestination.allCases, id: \.self) { destination in
                        if destination != .collection { Divider() }
                        folderSettings(destination)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }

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
                if accountAuthorized {
                    Button("刷新文件夹", action: refreshFolders)
                        .disabled(!draft.hasCredentials || operation != nil)
                    if hasError || !appSecret.isEmpty {
                        Button("重新授权飞书账号", action: authorizeAccount)
                            .disabled(!draft.hasCredentials || operation != nil)
                    }
                } else {
                    Button("授权飞书账号", action: authorizeAccount)
                        .buttonStyle(.borderedProminent)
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
                Text("授权后可查看个人云空间的文件夹。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !accountAuthorized || deviceAuthorization != nil {
                Text("飞书网页若显示「新增需授予的权限」，请保留勾选。「一并开通并授权」是额外选项，可取消。")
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
        }
    }

    private func folderSettings(_ destination: FeishuDocumentDestination) -> some View {
        let configuration = draft
        let savedURL = configuration.documentFolderURL(for: destination)
        let currentID = savedURL.flatMap(FeishuFolderLink.init)?.token
        let current = listing?.folders.first(where: { $0.id == currentID })
        let name = current?.path ?? configuration.personalFolderName(for: destination)
            ?? (currentID == nil ? "选择文件夹" : "已选择文件夹")
        return HStack(spacing: 12) {
            Text(destination.title)
                .font(.subheadline.weight(.medium))
            Spacer()
            if let savedURL, currentID != nil, let url = URL(string: savedURL) {
                Link("打开文件夹", destination: url)
                    .accessibilityLabel("打开\(destination.title)文件夹")
            }
            SearchableDestinationPicker(
                title: destination.title,
                resourceName: "文件夹",
                currentName: name,
                currentID: currentID,
                options: listing?.folders ?? [],
                optionName: { $0.path },
                isLoading: operation != nil,
                message: folderListMessage,
                onLoad: { force in
                    if force || listing == nil { refreshFolders() }
                },
                onSave: { try select($0, destination: destination) },
                onClear: nil
            )
            .disabled(!accountAuthorized || !configuration.hasCredentials)
        }
        .padding(.vertical, 9)
        .padding(.horizontal, 4)
    }

    private var folderListMessage: String? {
        if operation != nil { return "正在读取飞书文件夹…" }
        if hasError, listing == nil { return "无法读取文件夹，请刷新后重试。" }
        if listing?.folders.isEmpty == true { return "没有可选文件夹。" }
        return nil
    }

    private var draft: FeishuConfiguration {
        let entered = appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        if let saved, saved.appID == identifier {
            return entered.isEmpty ? saved : saved.updatingAppSecret(entered)
        }
        return .init(appID: identifier, appSecret: entered, tableURL: "", folderURL: "")
    }

    private func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard operation == nil else { return }
        message = ""
        hasError = false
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
                let authorizationError = error as? FeishuUserAuthorizationError
                if authorizationError == .expired || authorizationError == .required {
                    accountAuthorized = false
                    listing = nil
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
            saved = configuration
            appSecret = ""
            onConfigurationChanged()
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

    private func select(_ folder: FeishuPersonalFolder, destination: FeishuDocumentDestination) throws {
        guard accountAuthorized, operation == nil, listing?.folders.contains(folder) == true else {
            throw FeishuUserAuthorizationError.required
        }
        let configuration = draft.selectingPersonalFolder(folder, for: destination)
        try saveConfiguration(configuration)
        appSecret = ""
        message = "已保存\(destination.title)文件夹「\(folder.path)」。"
        hasError = false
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
