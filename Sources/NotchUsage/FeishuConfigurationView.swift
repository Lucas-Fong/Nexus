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
    @State private var checkedAppID: String?
    @State private var listing: FeishuPersonalFolderListing?
    @State private var operation: Task<Void, Never>?
    @State private var deviceAuthorization: FeishuDeviceAuthorization?
    @State private var message = ""
    @State private var hasError = false
    @State private var confirmsDisconnect = false
    @State private var detail: Detail?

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
        VStack(alignment: .leading, spacing: 22) {
            SettingsListGroup(title: "连接") {
                SettingsDetailRow(symbol: "person.crop.circle", title: "飞书应用与账号", detail: connectionSummary,
                                  status: connectionStatus, active: hasAuthorizationForDraft && saved?.appID == draft.appID,
                                  detailLineLimit: 2) {
                    detail = .account
                }
            }

            SettingsListGroup(title: "保存去向") {
                ForEach(FeishuDocumentDestination.allCases, id: \.self) { destination in
                    if destination != .collection { SettingsRowDivider() }
                    let folder = savedFolderName(for: destination)
                    SettingsDetailRow(symbol: destinationSymbol(destination), title: destination.title,
                                      detail: folder ?? "尚未选择文件夹", status: folder == nil ? "未设置" : "已选择",
                                      active: folder != nil, detailLineLimit: 2) {
                        detail = .folder(destination)
                    }
                }
            }
        }
        .task(id: draft.appID) {
            let configuration = draft
            listing = nil
            let hasSession = await userAuthorization.hasSession(for: configuration.appID)
            guard !Task.isCancelled, configuration.appID == draft.appID else { return }
            checkedAppID = configuration.appID
            accountAuthorized = hasSession
            if configuration.hasCredentials, hasSession {
                refreshFolders()
            }
        }
        .onDisappear { operation?.cancel() }
        .sheet(item: $detail) { detail in
            switch detail {
            case .account:
                SettingsDetailSheet(title: "飞书应用与账号", doneShortcut: .cancelAction) { connectionSettings }
            case let .folder(destination):
                SettingsDetailSheet(title: "\(destination.title)保存去向", doneShortcut: .cancelAction) {
                    folderSettings(destination)
                }
            }
        }
    }

    private var hasAuthorizationForDraft: Bool {
        accountAuthorized && checkedAppID == draft.appID
    }

    private var hasCredentialChanges: Bool {
        draft.appID != (saved?.appID ?? "") || !appSecret.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var connectionStatus: String {
        if deviceAuthorization != nil { return "授权中" }
        if operation != nil { return "处理中" }
        if hasCredentialChanges { return "有未保存更改" }
        guard saved?.hasCredentials == true else { return "未配置" }
        if checkedAppID != draft.appID { return "正在检查" }
        return hasAuthorizationForDraft ? "已有授权" : "待授权"
    }

    private var connectionSummary: String {
        if deviceAuthorization != nil { return "请在飞书网页确认授权。" }
        if hasCredentialChanges { return "打开详情完成飞书账号授权并保存更改。" }
        guard saved?.hasCredentials == true else { return "设置应用凭证，再授权读取个人云空间的文件夹。" }
        if checkedAppID != draft.appID { return "正在检查本机保存的账号授权。" }
        guard hasAuthorizationForDraft else { return "应用凭证已保存，请完成飞书账号授权。" }
        if hasError { return "请打开详情查看反馈或重试。" }
        if let listing { return "个人云空间 · \(listing.folders.count) 个文件夹" }
        return "管理应用凭证、账号授权和文件夹列表。"
    }

    private var connectionSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            if !draft.hasCredentials {
                Link("飞书开放平台", destination: FeishuPermissionSetup.appsURL)
            }
            if saved == nil || draft.appID.isEmpty {
                Text("在飞书开放平台创建企业自建应用，从「凭证与基础信息」复制 App ID 和 App Secret。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            LabeledContent("App ID") {
                TextField("cli_…", text: $appID)
                    .accessibilityLabel("飞书 App ID")
                    .disabled(operation != nil)
            }
            LabeledContent("App Secret") {
                SecureField(draft.appID == saved?.appID ? "留空沿用已保存的密钥" : "输入应用密钥", text: $appSecret)
                    .accessibilityLabel("飞书 App Secret")
                    .disabled(operation != nil)
            }
            accountActions
            feedback

            if saved != nil || hasAuthorizationForDraft {
                Divider()
                Button("断开连接", role: .destructive) { confirmsDisconnect = true }
                    .disabled(operation != nil)
            }
        }
        .textFieldStyle(.roundedBorder)
        .alert("断开飞书连接？", isPresented: $confirmsDisconnect) {
            Button("取消", role: .cancel) {}
            Button("断开连接", role: .destructive, action: disconnect)
        } message: {
            Text("从本机清除应用凭证、账号授权和保存位置。")
        }
    }

    private var accountActions: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                if hasAuthorizationForDraft {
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
            } else if !hasAuthorizationForDraft {
                Text("授权后可查看个人云空间的文件夹。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if !hasAuthorizationForDraft || deviceAuthorization != nil {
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

    private func savedFolderName(for destination: FeishuDocumentDestination) -> String? {
        guard let saved, let url = saved.documentFolderURL(for: destination),
              let id = FeishuFolderLink(url)?.token else { return nil }
        if saved.appID == checkedAppID, saved.appID == draft.appID,
           let current = listing?.folders.first(where: { $0.id == id }) {
            return current.path
        }
        return saved.personalFolderName(for: destination) ?? "已选择文件夹"
    }

    private func destinationSymbol(_ destination: FeishuDocumentDestination) -> String {
        switch destination {
        case .collection: "bookmark"
        case .note: "note.text"
        case .meetingRecord: "calendar"
        case .quickCapture: "square.and.pencil"
        }
    }

    private func folderSettings(_ destination: FeishuDocumentDestination) -> some View {
        let configuration = draft
        let savedURL = configuration.documentFolderURL(for: destination)
        let currentID = savedURL.flatMap(FeishuFolderLink.init)?.token
        let currentName = listing?.folders.first(where: { $0.id == currentID })?.path
            ?? configuration.personalFolderName(for: destination)
            ?? (currentID == nil ? "选择文件夹" : "已选择文件夹")
        let canChooseFolder = configuration.hasCredentials && hasAuthorizationForDraft
        return VStack(alignment: .leading, spacing: 12) {
            if !canChooseFolder {
                Text("请先在「飞书应用与账号」完成授权并保存凭证。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            LabeledContent("个人云空间文件夹") {
                SearchableDestinationPicker(
                    title: destination.title,
                    resourceName: "文件夹",
                    currentName: currentName,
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
                .frame(maxWidth: 260, alignment: .trailing)
                .disabled(!canChooseFolder)
            }
            if let savedURL, currentID != nil, let url = URL(string: savedURL) {
                Link("打开文件夹", destination: url)
                    .accessibilityLabel("打开\(destination.title)文件夹")
            }
            if let listing, listing.inaccessibleBranches > 0, canChooseFolder {
                Text("\(listing.inaccessibleBranches) 个文件夹无法读取子目录。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            feedback
        }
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
            checkedAppID = configuration.appID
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
        guard hasAuthorizationForDraft, operation == nil, listing?.folders.contains(folder) == true else {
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

    private enum Detail: Hashable, Identifiable {
        case account
        case folder(FeishuDocumentDestination)

        var id: Self { self }
    }
}
