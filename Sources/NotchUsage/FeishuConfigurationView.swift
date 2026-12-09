import SwiftUI
import NotchUsageCore

struct FeishuConfigurationView: View {
    let store: FileFeishuConfigurationStore
    let onConfigurationChanged: () -> Void

    @State private var saved: FeishuConfiguration?
    @State private var appID: String
    @State private var appSecret = ""
    @State private var tableURL: String
    @State private var folderURL: String
    @State private var tableID: String
    @State private var mapping: FeishuFieldMapping
    @State private var driveChoices: [FeishuDriveChoice] = []
    @State private var tables: [FeishuTableChoice] = []
    @State private var fields: [FeishuTableField] = []
    @State private var busy = false
    @State private var message = ""
    @State private var hasError = false
    @State private var collectionFeedback = false
    @State private var permissionURL: URL?
    @State private var confirmsDisconnect = false

    private let client = FeishuClient()

    private enum SettingsError: LocalizedError {
        case saveFailed

        var errorDescription: String? { "飞书连接已验证，写入本机设置失败。" }
    }

    init(store: FileFeishuConfigurationStore, onConfigurationChanged: @escaping () -> Void) {
        self.store = store
        self.onConfigurationChanged = onConfigurationChanged
        let configuration = try? store.load()
        let target = configuration?.tableURL ?? ""
        _saved = State(initialValue: configuration)
        _appID = State(initialValue: configuration?.appID ?? "")
        _tableURL = State(initialValue: target)
        _folderURL = State(initialValue: configuration?.folderURL ?? "")
        _tableID = State(initialValue: FeishuTableLink(target)?.tableID ?? "")
        _mapping = State(initialValue: configuration?.fieldMapping ?? .init())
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
                    Text("读取应用云空间中的多维表格和文件夹。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Text("请为企业自建应用开通所需 API 权限，并授予目标数据表或文件夹的协作权限。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Link("查看飞书云文档授权说明", destination: URL(string: "https://open.feishu.cn/document/server-docs/docs/docs-overview")!)
                    .font(.caption)
            }
            .textFieldStyle(.roundedBorder)
            .disabled(busy)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }

        GroupBox("网页收藏") {
            VStack(alignment: .leading, spacing: 10) {
                if driveChoices.contains(where: { !$0.isFolder }) {
                    drivePicker("选择多维表格", choices: driveChoices.filter { !$0.isFolder }, selection: $tableURL)
                }
                LabeledContent("多维表格链接") {
                    TextField("粘贴多维表格或知识库中的多维表格链接", text: $tableURL)
                        .accessibilityLabel("多维表格链接")
                }
                HStack {
                    Button("读取数据表") { readTables() }
                        .disabled(!draft.hasCredentials || tableURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if !tables.isEmpty {
                        Picker("收藏数据表", selection: Binding(get: { tableID }, set: { selectTable($0) })) {
                            Text("请选择数据表").tag("")
                            ForEach(tables) { table in Text(table.name).tag(table.id) }
                        }
                        .pickerStyle(.menu)
                    }
                }
                if !resolvedTableURL.isEmpty {
                    HStack {
                        Button("读取字段") { perform(inCollection: true) { try await loadFields() } }
                        Button("套用收藏模板", action: applyTemplate)
                            .help("在当前数据表补齐缺少的收藏列，并填入字段映射")
                        if busy && collectionFeedback { ProgressView().controlSize(.small) }
                    }
                    .disabled(!draft.hasCredentials)
                }
                if collectionFeedback { feedback }
                if !fields.isEmpty {
                    fieldMapping
                } else if resolvedTableURL.isEmpty && !collectionFeedback {
                    Text("读取多维表格后，选择要收藏到的数据表。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(busy)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .onChange(of: tableURL) { newURL in
            tables = []
            tableID = FeishuTableLink(newURL)?.tableID ?? ""
            fields = []
            mapping = savedMapping(for: resolvedTableURL) ?? .init()
            if collectionFeedback {
                message = ""
                permissionURL = nil
            }
        }

        GroupBox("笔记文件夹") {
            VStack(alignment: .leading, spacing: 10) {
                if driveChoices.contains(where: \.isFolder) {
                    drivePicker("选择文件夹", choices: driveChoices.filter(\.isFolder), selection: $folderURL)
                }
                LabeledContent("文件夹链接") {
                    TextField("粘贴飞书云空间文件夹链接", text: $folderURL)
                        .accessibilityLabel("笔记文件夹链接")
                }
                HStack {
                    Button("读取子文件夹") { browseDrive(in: folderURL) }
                        .disabled(!draft.hasCredentials || FeishuFolderLink(folderURL) == nil)
                    Text("从应用云空间选择，或粘贴已授权的文件夹链接。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(busy)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }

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

        if !collectionFeedback { feedback }
    }

    @ViewBuilder
    private var feedback: some View {
        if !message.isEmpty {
            Text(message)
                .font(.caption)
                .foregroundStyle(hasError ? Color.orange : Color.secondary)
                .textSelection(.enabled)
            if let permissionURL {
                Link("打开飞书应用权限管理", destination: permissionURL)
                    .font(.caption)
            }
        }
    }

    private var fieldMapping: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("收藏字段映射").font(.subheadline.weight(.semibold))
            ForEach(FeishuArticleField.allCases) { field in
                let selected = mapping[field] ?? ""
                let choices = fields.filter { field.accepts($0) }
                let unavailable = !selected.isEmpty && !choices.contains(where: { $0.id == selected })
                Picker(field.label, selection: Binding(
                    get: { mapping[field] ?? "" },
                    set: { mapping[field] = $0.isEmpty ? nil : $0 }
                )) {
                    Text(field.required ? "请选择必填列" : "不保存此项").tag("")
                    if unavailable { Text("原字段不可用").tag(selected) }
                    ForEach(choices) { column in
                        Text(column.name).tag(column.id)
                            .disabled(FeishuArticleField.allCases.contains { $0 != field && mapping[$0] == column.id })
                    }
                }
                .pickerStyle(.menu)
            }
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

    private var resolvedTableURL: String {
        FeishuBaseLink(tableURL)?.url(selecting: tableID) ?? ""
    }

    private var draft: FeishuConfiguration {
        let entered = appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        let previousSecret = identifier == saved?.appID ? saved?.appSecret : nil
        return .init(
            appID: identifier, appSecret: entered.isEmpty ? previousSecret ?? "" : entered,
            tableURL: resolvedTableURL, folderURL: folderURL,
            fieldMapping: fields.isEmpty ? savedMapping(for: resolvedTableURL) : mapping
        )
    }

    private func savedMapping(for table: String) -> FeishuFieldMapping? {
        guard let saved, let previousID = FeishuTableLink(saved.tableURL)?.tableID,
              FeishuBaseLink(saved.tableURL)?.url(selecting: previousID) == table else { return nil }
        return saved.fieldMapping
    }

    private func perform(inCollection: Bool = false, _ operation: @escaping @MainActor () async throws -> String) {
        guard !busy else { return }
        busy = true
        collectionFeedback = inCollection
        message = ""
        permissionURL = nil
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
                    var components = URLComponents()
                    components.scheme = "https"
                    components.host = "open.feishu.cn"
                    components.path = "/app/\(identifier)/auth"
                    components.queryItems = suggested.map { [.init(name: "q", value: $0)] }
                    permissionURL = components.url
                }
            }
        }
    }

    private func browseDrive(in parent: String? = nil) {
        let configuration = draft
        perform {
            driveChoices = try await client.listDrive(configuration, in: parent)
            return driveChoices.isEmpty ? "这里没有应用可见的多维表格或子文件夹。也可以粘贴目标链接。" : "已读取云空间，请在对应下拉框选择。"
        }
    }

    private func readTables() {
        let location = tableURL
        let configuration = draft
        perform(inCollection: true) {
            tables = try await client.listTables(location, configuration: configuration)
            if !tables.contains(where: { $0.id == tableID }) {
                tableID = tables.count == 1 ? tables[0].id : ""
                fields = []
            }
            if !tableID.isEmpty { return try await loadFields() }
            return tables.isEmpty ? "这个多维表格没有可读取的数据表。" : "请选择要保存收藏的数据表。"
        }
    }

    private func selectTable(_ id: String) {
        guard id != tableID else { return }
        tableID = id
        fields = []
        mapping = .init()
        if !id.isEmpty { perform(inCollection: true) { try await loadFields() } }
    }

    private func loadFields() async throws -> String {
        let configuration = draft
        let columns = try await client.readFields(configuration)
        mapping = configuration.fieldMapping ?? .init(suggesting: columns)
        fields = columns
        return columns.isEmpty ? "未读取到可映射的字段。" : "已读取字段，请核对映射后保存。"
    }

    private func applyTemplate() {
        let configuration = draft
        perform(inCollection: true) {
            do {
                let result = try await client.applyArticleTemplate(configuration)
                fields = result.fields
                mapping = result.mapping
                return result.addedCount == 0
                    ? "已使用现有字段填好映射，请核对后保存。"
                    : "已补齐 \(result.addedCount) 个字段并填好映射，请核对后保存。"
            } catch {
                // A request may fail after Feishu has already created some of the fields.
                _ = try? await loadFields()
                throw error
            }
        }
    }

    private func connect() {
        let configuration = draft
        perform {
            if !tableURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard !configuration.tableURL.isEmpty else { throw FeishuError.tableLink }
                if fields.isEmpty && configuration.fieldMapping == nil {
                    collectionFeedback = true
                    return try await loadFields()
                }
                if !fields.isEmpty && !mapping.isValid(for: fields) {
                    collectionFeedback = true
                    throw FeishuError.tableFields
                }
            }
            try await client.validate(configuration)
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
            tableURL = ""
            folderURL = ""
            tableID = ""
            driveChoices = []
            tables = []
            fields = []
            mapping = .init()
            collectionFeedback = false
            message = "已断开飞书连接。"
            permissionURL = nil
            hasError = false
            onConfigurationChanged()
        } catch {
            message = "无法清除本机飞书设置，请稍后重试。"
            hasError = true
        }
    }
}
