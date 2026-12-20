import SwiftUI
import NotchUsageCore

struct NotionConfigurationView: View {
    private let noteStores: [NotionNoteDestination: any NotionMeetingNotesConfigurationStoring]
    private let collectionStore: any NotionCollectionConfigurationStoring
    private let authorizationStore = FileNotionAuthorizationStore()
    private let databaseCatalog = NotionDatabaseCatalog()
    private let onConfigurationChanged: () -> Void

    @State private var noteConfigurations: [NotionNoteDestination: NotionMeetingNotesConfiguration]
    @State private var collection: NotionCollectionConfiguration?
    @State private var connectionToken = ""
    @State private var catalogs: [String: CatalogState] = [:]
    @State private var isAuthorizing = false
    @State private var connectionMessage: String?
    @State private var collectionFields: NotionCollectionConfigurationPresentation
    @State private var collectionMessage: String?
    @State private var detail: Detail?
    @State private var confirmsClearAuthorization = false

    init(
        notesStore: any NotionMeetingNotesConfigurationStoring,
        meetingStore: any NotionMeetingNotesConfigurationStoring,
        captureStore: any NotionMeetingNotesConfigurationStoring,
        collectionStore: any NotionCollectionConfigurationStoring,
        onConfigurationChanged: @escaping () -> Void
    ) {
        let stores: [NotionNoteDestination: any NotionMeetingNotesConfigurationStoring] = [
            .note: notesStore,
            .meetingRecord: meetingStore,
            .quickCapture: captureStore
        ]
        noteStores = stores
        self.collectionStore = collectionStore
        self.onConfigurationChanged = onConfigurationChanged
        _noteConfigurations = State(initialValue: stores.compactMapValues { try? $0.load() })
        _collection = State(initialValue: try? collectionStore.load())
        _connectionToken = State(initialValue: (try? authorizationStore.load()) ?? "")
        _collectionFields = State(initialValue: .init(store: collectionStore))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            SettingsListGroup(title: "连接") {
                SettingsDetailRow(symbol: "person.crop.circle", title: "Notion 账号", detail: authorizationSummary,
                                  status: authorizationStatus, active: !fallbackToken.isEmpty, detailLineLimit: 2) {
                    detail = .account
                }
            }

            SettingsListGroup(title: "保存去向") {
                ForEach(Use.allCases) { use in
                    if use != .note { SettingsRowDivider() }
                    let database = selectedDatabaseName(for: use)
                    SettingsDetailRow(symbol: use.symbol, title: use.title, detail: database ?? "尚未选择数据库",
                                      status: database == nil ? "未设置" : "已选择", active: database != nil,
                                      detailLineLimit: 2) {
                        detail = .destination(use)
                    }
                }
            }
        }
        .sheet(item: $detail) { detail in
            switch detail {
            case .account:
                SettingsDetailSheet(title: "Notion 账号", doneShortcut: .cancelAction) { accountSettings }
            case let .destination(use):
                SettingsDetailSheet(title: "\(use.title)保存去向", doneShortcut: .cancelAction) {
                    destinationSettings(use)
                }
            }
        }
    }

    private var authorizationSummary: String {
        if let connectionMessage { return connectionMessage }
        if !connectionToken.isEmpty { return "此授权可用于选择各功能的数据库。" }
        if !fallbackToken.isEmpty { return "可继续使用各保存去向已有的授权。" }
        return "授权后可查找并选择 Notion 数据库。"
    }

    private var authorizationStatus: String {
        if isAuthorizing { return "授权中" }
        if !connectionToken.isEmpty { return "已保存授权" }
        return fallbackToken.isEmpty ? "未授权" : "有去向授权"
    }

    private var accountSettings: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(authorizationSummary)
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                if isAuthorizing { ProgressView().controlSize(.small) }
                Spacer()
                if !connectionToken.isEmpty {
                    Button("清除共享授权", role: .destructive) { confirmsClearAuthorization = true }
                }
                Button(fallbackToken.isEmpty ? "授权 Notion" : "重新授权", action: authorize)
                    .buttonStyle(.borderedProminent)
            }
            .disabled(isAuthorizing)
        }
        .alert("清除 Notion 共享授权？", isPresented: $confirmsClearAuthorization) {
            Button("取消", role: .cancel) {}
            Button("清除共享授权", role: .destructive, action: clearAuthorization)
        } message: {
            Text("各保存去向会保留各自的数据库和授权。")
        }
    }

    private var collectionFieldSettings: some View {
        DisclosureGroup("收藏字段") {
            VStack(alignment: .leading, spacing: 10) {
                collectionField("标题属性", placeholder: "Name", text: $collectionFields.titleProperty)
                collectionField("链接属性", placeholder: "原链接", text: $collectionFields.linkProperty)
                collectionField("原链接属性（可选）", placeholder: "原链接", text: $collectionFields.originalLinkProperty)
                HStack(spacing: 8) {
                    Button("保存收藏设置", action: saveCollectionFields)
                    if let collectionMessage {
                        Text(collectionMessage).font(.caption).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(.top, 8)
        }
    }

    private func databaseID(for use: Use) -> String? {
        use.destination.flatMap { noteConfigurations[$0]?.dataSourceID.nonEmpty } ?? collectionID(for: use)
    }

    private func selectedDatabaseName(for use: Use) -> String? {
        guard let id = databaseID(for: use) else { return nil }
        return catalogs[token(for: use)]?.choices.first(where: { $0.id == id })?.title
            ?? savedTitle(for: use) ?? "已选择数据库"
    }

    private func destinationSettings(_ use: Use) -> some View {
        let token = token(for: use)
        let catalog = catalogs[token]
        let choices = (catalog?.choices ?? []).filter { use != .collection || $0.collectionChoice != nil }
        let id = databaseID(for: use)
        let hasSavedSettings = use.destination.map { noteConfigurations[$0]?.isPersistable == true } ?? (collection != nil)
        return VStack(alignment: .leading, spacing: 12) {
            if token.isEmpty {
                Text("请先在 Notion 设置页授权，再选择数据库。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            if let templateHint = use.templateHint {
                Text(templateHint)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            LabeledContent("数据库") {
                SearchableDestinationPicker(
                    title: use.title,
                    currentName: selectedDatabaseName(for: use) ?? "选择数据库",
                    currentID: id,
                    options: choices,
                    optionName: { $0.title },
                    isLoading: catalog?.isLoading ?? false,
                    message: token.isEmpty ? "请先授权 Notion。"
                        : catalog?.message(hasChoices: !choices.isEmpty, collection: use == .collection),
                    onLoad: { loadCatalog(for: use, force: $0) },
                    onSave: { try save($0, for: use, token: token) },
                    onClear: hasSavedSettings ? { try clear(use) } : nil
                )
                .frame(maxWidth: 260, alignment: .trailing)
                .disabled(isAuthorizing || (token.isEmpty && !hasSavedSettings))
            }
            if use == .collection, id != nil {
                collectionFieldSettings
            }
        }
    }

    private func collectionID(for use: Use) -> String? {
        guard use == .collection else { return nil }
        return collection?.dataSourceID.nonEmpty
    }

    private func savedTitle(for use: Use) -> String? {
        if let destination = use.destination { return noteConfigurations[destination]?.dataSourceTitle.nonEmpty }
        return collection?.dataSourceTitle.nonEmpty
    }

    private var fallbackToken: String {
        if !connectionToken.isEmpty { return connectionToken }
        for destination in NotionNoteDestination.allCases {
            if let token = noteConfigurations[destination]?.token.nonEmpty { return token }
        }
        return collection?.token ?? ""
    }

    private func token(for use: Use) -> String {
        if !connectionToken.isEmpty { return connectionToken }
        if let destination = use.destination, let token = noteConfigurations[destination]?.token.nonEmpty { return token }
        if use == .collection, let token = collection?.token.nonEmpty { return token }
        return fallbackToken
    }

    private func authorize() {
        isAuthorizing = true
        connectionMessage = nil
        Task {
            defer { isAuthorizing = false }
            do {
                let token = try await NotionCLIAuthorizer().authorize()
                try authorizationStore.save(token)
                connectionToken = token
                catalogs.removeAll()
                connectionMessage = "授权已更新。现有去向可按需重新选择。"
            } catch {
                connectionMessage = "授权未完成，请在 Notion 登录后重试。"
            }
        }
    }

    private func loadCatalog(for use: Use, force: Bool) {
        let token = token(for: use)
        guard !token.isEmpty, catalogs[token]?.isLoading != true else { return }
        if !force, case .loaded = catalogs[token] { return }
        catalogs[token] = .loading
        Task {
            do {
                catalogs[token] = .loaded(try await databaseCatalog.load(accessToken: token))
            } catch let error as NotionDataSourceDiscoveryError {
                catalogs[token] = .failed(error.settingsMessage)
            } catch {
                catalogs[token] = .failed("暂时无法读取数据库，请重试。")
            }
        }
    }

    private func save(_ choice: NotionDatabaseChoice, for use: Use, token: String) throws {
        if let destination = use.destination, let store = noteStores[destination] {
            let configuration = NotionMeetingNotesConfiguration(
                token: token, dataSourceID: choice.id, dataSourceTitle: choice.title, titleProperty: choice.titleProperty
            )
            try store.save(configuration)
            noteConfigurations[destination] = configuration
        } else if let source = choice.collectionChoice {
            try saveCollection(.init(
                token: token, dataSourceID: source.dataSourceID, titleProperty: source.titleProperty,
                linkProperty: source.linkProperty, originalLinkProperty: source.originalLinkProperty, dataSourceTitle: source.title
            ))
        }
        onConfigurationChanged()
    }

    private func clearAuthorization() {
        do {
            try authorizationStore.clear()
            connectionToken = ""
            catalogs.removeAll()
            connectionMessage = "已清除共享授权。"
        } catch {
            connectionMessage = "无法清除共享授权，请重试。"
        }
    }

    private func clear(_ use: Use) throws {
        if let destination = use.destination, let store = noteStores[destination] {
            try store.clear()
            noteConfigurations[destination] = .init()
        } else {
            try collectionStore.clear()
            collection = nil
            collectionFields = .init(store: collectionStore)
            collectionMessage = nil
        }
        onConfigurationChanged()
    }

    private func saveCollection(_ configuration: NotionCollectionConfiguration) throws {
        try collectionStore.save(configuration)
        collection = configuration
        collectionFields = .init(store: collectionStore)
        collectionMessage = nil
    }

    private func saveCollectionFields() {
        guard let collection, let id = NotionCollectionConfiguration.dataSourceID(from: collection.dataSourceID) else { return }
        let configuration = NotionCollectionConfiguration(
            token: token(for: .collection), dataSourceID: id,
            titleProperty: collectionFields.titleProperty, linkProperty: collectionFields.linkProperty,
            originalLinkProperty: collectionFields.originalLinkProperty,
            dataSourceTitle: collection.dataSourceTitle
        )
        guard configuration.hasNotionTarget else {
            collectionMessage = "请填写标题和链接属性。"
            return
        }
        do {
            try saveCollection(configuration)
            collectionMessage = "已保存收藏设置。"
            onConfigurationChanged()
        } catch {
            collectionMessage = "无法保存本机配置，请重试。"
        }
    }

    private func collectionField(_ label: String, placeholder: String, text: Binding<String>) -> some View {
        LabeledContent(label) {
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .accessibilityLabel(label)
        }
    }

    private enum Detail: Hashable, Identifiable {
        case account
        case destination(Use)

        var id: Self { self }
    }

    private enum Use: String, CaseIterable, Identifiable {
        case note = "笔记"
        case meeting = "会议纪要"
        case capture = "速记"
        case collection = "网页收藏"

        var id: Self { self }
        var title: String { rawValue }

        var symbol: String {
            switch self {
            case .note: "note.text"
            case .meeting: "calendar"
            case .capture: "square.and.pencil"
            case .collection: "bookmark"
            }
        }

        var templateHint: String? {
            switch self {
            case .note: "数据库需保留「New task」模板。"
            case .meeting: "数据库需保留包含 /meet 的「会议记录 @Now」模板。"
            case .capture, .collection: nil
            }
        }

        var destination: NotionNoteDestination? {
            switch self {
            case .note: .note
            case .meeting: .meetingRecord
            case .capture: .quickCapture
            case .collection: nil
            }
        }
    }

    private enum CatalogState {
        case loading
        case loaded([NotionDatabaseChoice])
        case failed(String)

        var choices: [NotionDatabaseChoice] {
            if case let .loaded(choices) = self { return choices }
            return []
        }

        var isLoading: Bool {
            if case .loading = self { return true }
            return false
        }

        func message(hasChoices: Bool, collection: Bool) -> String? {
            switch self {
            case .loading: "正在读取数据库…"
            case .loaded:
                hasChoices ? nil : (collection ? "没有包含标题和链接字段的数据库。" : "没有可用数据库，请检查 Notion 共享权限。")
            case let .failed(message): message
            }
        }
    }
}

private extension NotionDataSourceDiscoveryError {
    var settingsMessage: String {
        switch self {
        case .missingAuthorization, .unauthorized: "Notion 授权已失效，请重新授权。"
        case .forbidden: "当前 Notion 授权没有读取数据库的权限。"
        case .rateLimited: "Notion 请求过于频繁，请稍后刷新。"
        case .requestFailed, .invalidResponse, .transportFailed: "暂时无法读取数据库，请重试。"
        }
    }
}

private extension String {
    var nonEmpty: String? { isEmpty ? nil : self }
}
