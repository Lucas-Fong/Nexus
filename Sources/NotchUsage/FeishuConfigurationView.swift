import SwiftUI
import NotchUsageCore

struct FeishuConfigurationView: View {
    let store: FileFeishuConfigurationStore
    let onConfigurationChanged: () -> Void

    @State private var saved: FeishuConfiguration?
    @State private var appID: String
    @State private var appSecret = ""
    @State private var collection: TableDraft
    @State private var notes: TableDraft
    @State private var folderURL: String
    @State private var driveChoices: [FeishuDriveChoice] = []
    @State private var busy = false
    @State private var message = ""
    @State private var hasError = false
    @State private var feedbackPurpose: FeishuTablePurpose?
    @State private var feedbackLink: (title: String, url: URL)?
    @State private var confirmsDisconnect = false

    private let client = FeishuClient()

    private struct TableDraft {
        var baseURL: String
        var tableID: String
        var mapping: FeishuFieldMapping?
        var tables: [FeishuTableChoice] = []
        var fields: [FeishuTableField] = []

        init(url: String = "", mapping: FeishuFieldMapping? = nil) {
            baseURL = url
            tableID = FeishuTableLink(url)?.tableID ?? ""
            self.mapping = mapping
        }

        var resolvedURL: String {
            FeishuBaseLink(baseURL)?.url(selecting: tableID) ?? ""
        }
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
        _folderURL = State(initialValue: configuration?.folderURL ?? "")
        _collection = State(initialValue: .init(url: configuration?.tableURL ?? "", mapping: configuration?.fieldMapping))
        _notes = State(initialValue: .init(url: configuration?.noteTableURL ?? "", mapping: configuration?.noteFieldMapping))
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

        tableSettings("网页收藏", purpose: .collection, selection: $collection)
        tableSettings("笔记数据表", purpose: .note, selection: $notes)

        GroupBox("会议纪要文件夹") {
            VStack(alignment: .leading, spacing: 10) {
                if driveChoices.contains(where: \.isFolder) {
                    drivePicker("选择文件夹", choices: driveChoices.filter(\.isFolder), selection: $folderURL)
                }
                LabeledContent("文件夹链接") {
                    TextField("粘贴飞书云空间文件夹链接", text: $folderURL)
                        .accessibilityLabel("会议纪要文件夹链接")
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

        if feedbackPurpose == nil { feedback }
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

    private func tableSettings(
        _ title: String, purpose: FeishuTablePurpose, selection: Binding<TableDraft>
    ) -> some View {
        let state = selection.wrappedValue
        let hasFeedback = feedbackPurpose == purpose
        return GroupBox(title) {
            VStack(alignment: .leading, spacing: 10) {
                let bases = driveChoices.filter { !$0.isFolder }
                if !bases.isEmpty {
                    drivePicker("选择多维表格", choices: bases, selection: selection.baseURL)
                }
                LabeledContent("多维表格链接") {
                    TextField("粘贴多维表格或知识库中的多维表格链接", text: selection.baseURL)
                        .accessibilityLabel(purpose == .note ? "笔记多维表格链接" : "收藏多维表格链接")
                }
                HStack {
                    Button("读取数据表") { readTables(for: purpose, selection: selection) }
                        .disabled(!draft.hasCredentials || state.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    if !state.tables.isEmpty {
                        Picker(purpose == .note ? "笔记数据表" : "收藏数据表", selection: Binding(
                            get: { selection.wrappedValue.tableID },
                            set: { selectTable($0, for: purpose, selection: selection) }
                        )) {
                            Text("请选择数据表").tag("")
                            ForEach(state.tables) { table in Text(table.name).tag(table.id) }
                        }
                        .pickerStyle(.menu)
                    }
                }
                if !state.resolvedURL.isEmpty {
                    HStack {
                        Button("读取字段") {
                            perform(for: purpose) { try await loadFields(for: purpose, selection: selection) }
                        }
                        Button(purpose == .note ? "套用笔记模板" : "套用收藏模板") {
                            applyTemplate(for: purpose, selection: selection)
                        }
                        .help("补齐当前数据表缺少的列并填入映射")
                        if busy && hasFeedback { ProgressView().controlSize(.small) }
                    }
                    .disabled(!draft.hasCredentials)
                }
                if hasFeedback { feedback }
                if !state.fields.isEmpty {
                    fieldMapping(for: purpose, selection: selection)
                } else if state.resolvedURL.isEmpty && !hasFeedback {
                    Text("读取多维表格后，请选择一张数据表。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .textFieldStyle(.roundedBorder)
            .disabled(busy)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.vertical, 4)
        }
        .onChange(of: state.baseURL) { newURL in
            var replacement = TableDraft(url: newURL)
            replacement.mapping = savedMapping(for: replacement.resolvedURL, purpose: purpose)
            selection.wrappedValue = replacement
            if feedbackPurpose == purpose {
                feedbackPurpose = nil
                message = ""
                feedbackLink = nil
            }
        }
    }

    private func fieldMapping(for purpose: FeishuTablePurpose, selection: Binding<TableDraft>) -> some View {
        let state = selection.wrappedValue
        return VStack(alignment: .leading, spacing: 8) {
            Text(purpose == .note ? "笔记字段映射" : "收藏字段映射").font(.subheadline.weight(.semibold))
            ForEach(purpose.fields) { field in
                let selected = state.mapping?[field] ?? ""
                let choices = state.fields.filter { field.accepts($0) }
                let unavailable = !selected.isEmpty && !choices.contains(where: { $0.id == selected })
                Picker(field.label, selection: Binding(
                    get: { selection.wrappedValue.mapping?[field] ?? "" },
                    set: { newValue in
                        var mapping = selection.wrappedValue.mapping ?? .init()
                        mapping[field] = newValue.isEmpty ? nil : newValue
                        selection.wrappedValue.mapping = mapping
                    }
                )) {
                    Text(purpose.requires(field) ? "请选择必填列" : "不保存此项").tag("")
                    if unavailable { Text("原字段不可用").tag(selected) }
                    ForEach(choices) { column in
                        Text(column.name).tag(column.id)
                            .disabled(purpose.fields.contains { $0 != field && state.mapping?[$0] == column.id })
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

    private var draft: FeishuConfiguration {
        let entered = appSecret.trimmingCharacters(in: .whitespacesAndNewlines)
        let identifier = appID.trimmingCharacters(in: .whitespacesAndNewlines)
        let previousSecret = identifier == saved?.appID ? saved?.appSecret : nil
        return .init(
            appID: identifier, appSecret: entered.isEmpty ? previousSecret ?? "" : entered,
            tableURL: collection.resolvedURL, folderURL: folderURL, fieldMapping: collection.mapping,
            noteTableURL: notes.resolvedURL, noteFieldMapping: notes.mapping
        )
    }

    private func savedMapping(for table: String, purpose: FeishuTablePurpose) -> FeishuFieldMapping? {
        guard let saved else { return nil }
        let target = TableDraft(url: saved.tableURL(for: purpose))
        guard !table.isEmpty, target.resolvedURL == table else { return nil }
        return saved.fieldMapping(for: purpose)
    }

    private func perform(for purpose: FeishuTablePurpose? = nil, _ operation: @escaping @MainActor () async throws -> String) {
        guard !busy else { return }
        busy = true
        feedbackPurpose = purpose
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
                    var components = URLComponents()
                    components.scheme = "https"
                    components.host = "open.feishu.cn"
                    components.path = "/app/\(identifier)/auth"
                    components.queryItems = suggested.map { [.init(name: "q", value: $0)] }
                    if let url = components.url { feedbackLink = ("打开飞书应用权限管理", url) }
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
            driveChoices = try await client.listDrive(configuration, in: parent)
            return driveChoices.isEmpty ? "这里没有应用可见的多维表格或子文件夹。也可以粘贴目标链接。" : "已读取云空间，请在对应下拉框选择。"
        }
    }

    private func readTables(for purpose: FeishuTablePurpose, selection: Binding<TableDraft>) {
        let configuration = draft
        let location = selection.wrappedValue.baseURL
        perform(for: purpose) {
            let tables = try await client.listTables(location, configuration: configuration)
            selection.wrappedValue.tables = tables
            if !tables.contains(where: { $0.id == selection.wrappedValue.tableID }) {
                selection.wrappedValue.tableID = tables.count == 1 ? tables[0].id : ""
                selection.wrappedValue.fields = []
                selection.wrappedValue.mapping = savedMapping(for: selection.wrappedValue.resolvedURL, purpose: purpose)
            }
            if !selection.wrappedValue.tableID.isEmpty { return try await loadFields(for: purpose, selection: selection) }
            return tables.isEmpty ? "没有可读取的数据表。" : "请选择要使用的数据表。"
        }
    }

    private func selectTable(_ id: String, for purpose: FeishuTablePurpose, selection: Binding<TableDraft>) {
        guard id != selection.wrappedValue.tableID else { return }
        selection.wrappedValue.tableID = id
        selection.wrappedValue.fields = []
        selection.wrappedValue.mapping = savedMapping(for: selection.wrappedValue.resolvedURL, purpose: purpose)
        if !id.isEmpty {
            perform(for: purpose) { try await loadFields(for: purpose, selection: selection) }
        }
    }

    private func loadFields(for purpose: FeishuTablePurpose, selection: Binding<TableDraft>) async throws -> String {
        let configuration = draft
        let columns = try await client.readFields(configuration, purpose: purpose)
        selection.wrappedValue.mapping = configuration.fieldMapping(for: purpose) ?? .init(suggesting: columns, for: purpose)
        selection.wrappedValue.fields = columns
        return columns.isEmpty ? "未读取到可映射的字段。" : "已读取字段，请核对映射后保存。"
    }

    private func applyTemplate(for purpose: FeishuTablePurpose, selection: Binding<TableDraft>) {
        let configuration = draft
        perform(for: purpose) {
            do {
                let result = try await client.applyFieldTemplate(configuration, purpose: purpose)
                selection.wrappedValue.fields = result.fields
                selection.wrappedValue.mapping = result.mapping
                return result.addedCount == 0
                    ? "已使用现有字段填好映射，请核对后保存。"
                    : "已补齐 \(result.addedCount) 个字段并填好映射，请核对后保存。"
            } catch {
                // Feishu may have created some fields before a request failed.
                _ = try? await loadFields(for: purpose, selection: selection)
                throw error
            }
        }
    }

    private func connect() {
        let configuration = draft
        perform {
            for (purpose, selection) in [(FeishuTablePurpose.collection, $collection), (.note, $notes)] {
                let table = selection.wrappedValue
                guard !table.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { continue }
                guard !table.resolvedURL.isEmpty else {
                    feedbackPurpose = purpose
                    throw FeishuError.tableLink
                }
                if table.fields.isEmpty && table.mapping == nil {
                    feedbackPurpose = purpose
                    return try await loadFields(for: purpose, selection: selection)
                }
                if !table.fields.isEmpty && table.mapping?.isValid(for: table.fields, purpose: purpose) != true {
                    feedbackPurpose = purpose
                    throw purpose == .note ? FeishuError.noteFields : FeishuError.tableFields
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
            collection = .init()
            notes = .init()
            folderURL = ""
            driveChoices = []
            feedbackPurpose = nil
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
